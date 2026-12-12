package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/go-webauthn/webauthn/protocol"
	"github.com/go-webauthn/webauthn/webauthn"
	_ "modernc.org/sqlite"
)

const host = "fin.mypeer.com.br"

type owner struct {
	ID          []byte
	Credentials []webauthn.Credential
}

func (u owner) WebAuthnID() []byte                         { return u.ID }
func (owner) WebAuthnName() string                         { return "mypeer" }
func (owner) WebAuthnDisplayName() string                  { return "MyPeer Finanças" }
func (u owner) WebAuthnCredentials() []webauthn.Credential { return u.Credentials }

type ceremony struct {
	Data   webauthn.SessionData
	Enroll bool
	Until  time.Time
}

type relay struct {
	db                  *sql.DB
	auth                *webauthn.WebAuthn
	enrollment          []byte
	mu                  sync.Mutex
	challenges          map[string]ceremony
	sessions            map[[32]byte]time.Time
	androidFingerprints []string
	androidPackage      string
	appleAppID          string
}

func store(path string) (*sql.DB, error) {
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	_, err = db.Exec(`
		PRAGMA journal_mode=WAL;
		PRAGMA synchronous=FULL;
		PRAGMA busy_timeout=5000;
		CREATE TABLE IF NOT EXISTS configuration (
			id INTEGER PRIMARY KEY CHECK(id=1), owner_id BLOB NOT NULL, credential BLOB
		);
		CREATE TABLE IF NOT EXISTS envelopes (
			seq INTEGER PRIMARY KEY, op_id TEXT NOT NULL UNIQUE,
			nonce BLOB NOT NULL, ciphertext BLOB NOT NULL
		);
	`)
	if err == nil {
		_, err = db.Exec("INSERT OR IGNORE INTO configuration(id,owner_id) VALUES (1,?)", random(32))
	}
	if err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

func random(size int) []byte {
	result := make([]byte, size)
	if _, err := rand.Read(result); err != nil {
		panic("secure random unavailable")
	}
	return result
}

func makeToken() string { return base64.RawURLEncoding.EncodeToString(random(32)) }

func (s *relay) loadOwner(ctx context.Context) (owner, error) {
	var u owner
	var raw []byte
	err := s.db.QueryRowContext(ctx, "SELECT owner_id,credential FROM configuration WHERE id=1").Scan(&u.ID, &raw)
	if err != nil {
		return u, err
	}
	if len(raw) != 0 {
		var credential webauthn.Credential
		if err := json.Unmarshal(raw, &credential); err != nil {
			return u, err
		}
		u.Credentials = []webauthn.Credential{credential}
	}
	return u, nil
}

func (s *relay) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		if err := s.db.PingContext(r.Context()); err != nil {
			problem(w, 503, "unavailable")
			return
		}
		reply(w, 200, map[string]string{"status": "ok"})
	})
	mux.HandleFunc("POST /v1/passkeys/enroll/options", s.begin(true))
	mux.HandleFunc("POST /v1/passkeys/enroll/verify", s.finish(true))
	mux.HandleFunc("POST /v1/passkeys/login/options", s.begin(false))
	mux.HandleFunc("POST /v1/passkeys/login/verify", s.finish(false))
	mux.HandleFunc("POST /v1/sync/push", s.authorize(s.push))
	mux.HandleFunc("GET /v1/sync/pull", s.authorize(s.pull))
	if len(s.androidFingerprints) > 0 {
		mux.HandleFunc("GET /.well-known/assetlinks.json", func(w http.ResponseWriter, r *http.Request) {
			reply(w, 200, []any{map[string]any{
				"relation": []string{"delegate_permission/common.get_login_creds"},
				"target": map[string]any{"namespace": "android_app", "package_name": s.androidPackage,
					"sha256_cert_fingerprints": s.androidFingerprints},
			}})
		})
	}
	if s.appleAppID != "" {
		mux.HandleFunc("GET /.well-known/apple-app-site-association", func(w http.ResponseWriter, r *http.Request) {
			reply(w, 200, map[string]any{"webcredentials": map[string]any{"apps": []string{s.appleAppID}}})
		})
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		mux.ServeHTTP(w, r)
	})
}

func bearer(r *http.Request) string {
	v := r.Header.Get("Authorization")
	if !strings.HasPrefix(v, "Bearer ") {
		return ""
	}
	return strings.TrimPrefix(v, "Bearer ")
}

func (s *relay) canEnroll(r *http.Request) bool {
	if len(s.enrollment) < 32 {
		return false
	}
	a, b := sha256.Sum256([]byte(bearer(r))), sha256.Sum256(s.enrollment)
	return subtle.ConstantTimeCompare(a[:], b[:]) == 1
}

func (s *relay) begin(enroll bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if enroll && !s.canEnroll(r) {
			problem(w, 401, "unauthorized")
			return
		}
		u, err := s.loadOwner(r.Context())
		if err != nil {
			problem(w, 503, "unavailable")
			return
		}
		var data *webauthn.SessionData
		var options any
		if enroll {
			if len(u.Credentials) > 0 {
				problem(w, 409, "already_enrolled")
				return
			}
			options, data, err = s.auth.BeginRegistration(u)
		} else {
			if len(u.Credentials) == 0 {
				problem(w, 404, "not_enrolled")
				return
			}
			options, data, err = s.auth.BeginLogin(u, webauthn.WithUserVerification(protocol.VerificationRequired))
		}
		if err != nil {
			problem(w, 503, "unavailable")
			return
		}
		token := makeToken()
		now := time.Now()
		s.mu.Lock()
		for id, prior := range s.challenges {
			if !now.Before(prior.Until) {
				delete(s.challenges, id)
			}
		}
		if len(s.challenges) >= 128 {
			s.mu.Unlock()
			problem(w, 429, "try_later")
			return
		}
		s.challenges[token] = ceremony{Data: *data, Enroll: enroll, Until: now.Add(2 * time.Minute)}
		s.mu.Unlock()
		if enroll {
			log.Print("passkey enrollment: challenge issued")
		}
		reply(w, 200, map[string]any{"request_id": token, "options": options})
	}
}

func (s *relay) finish(enroll bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if enroll && !s.canEnroll(r) {
			problem(w, 401, "unauthorized")
			return
		}
		if enroll {
			log.Print("passkey enrollment: verification received")
		}
		var body struct {
			ID       string          `json:"request_id"`
			Response json.RawMessage `json:"response"`
		}
		if !decode(w, r, 32<<10, &body) {
			return
		}
		s.mu.Lock()
		c, ok := s.challenges[body.ID]
		delete(s.challenges, body.ID)
		s.mu.Unlock()
		if !ok || c.Enroll != enroll || !time.Now().Before(c.Until) {
			if enroll {
				log.Print("passkey enrollment: challenge unavailable")
			}
			problem(w, 401, "challenge_expired")
			return
		}
		u, err := s.loadOwner(r.Context())
		if err != nil {
			problem(w, 503, "unavailable")
			return
		}
		var credential *webauthn.Credential
		if enroll {
			if len(u.Credentials) != 0 {
				problem(w, 409, "already_enrolled")
				return
			}
			message, err := protocol.ParseCredentialCreationResponseBytes(body.Response)
			if err != nil {
				log.Print("passkey enrollment: malformed credential")
				problem(w, 400, "invalid_response")
				return
			}
			credential, err = s.auth.CreateCredential(u, c.Data, message)
			if err != nil {
				var verificationError *protocol.Error
				if errors.As(err, &verificationError) {
					log.Printf("passkey enrollment: verification rejected (%s)", verificationError.Type)
				} else {
					log.Print("passkey enrollment: verification rejected")
				}
				problem(w, 401, "verification_failed")
				return
			}
		} else {
			message, err := protocol.ParseCredentialRequestResponseBytes(body.Response)
			if err != nil {
				problem(w, 400, "invalid_response")
				return
			}
			credential, err = s.auth.ValidateLogin(u, c.Data, message)
			if err != nil || credential.Authenticator.CloneWarning {
				problem(w, 401, "verification_failed")
				return
			}
		}
		raw, err := json.Marshal(credential)
		if err != nil {
			problem(w, 503, "unavailable")
			return
		}
		var result sql.Result
		if enroll {
			result, err = s.db.ExecContext(r.Context(),
				"UPDATE configuration SET credential=? WHERE id=1 AND credential IS NULL", raw)
		} else {
			prior, marshalErr := json.Marshal(u.Credentials[0])
			if marshalErr != nil {
				problem(w, 503, "unavailable")
				return
			}
			result, err = s.db.ExecContext(r.Context(),
				"UPDATE configuration SET credential=? WHERE id=1 AND credential=?", raw, prior)
		}
		if err != nil {
			problem(w, 503, "unavailable")
			return
		}
		if count, countErr := result.RowsAffected(); countErr != nil || count != 1 {
			problem(w, 409, "restart_ceremony")
			return
		}
		if enroll {
			log.Print("passkey enrollment: credential saved")
		}
		token := s.newSession()
		if token == "" {
			problem(w, 429, "try_later")
			return
		}
		reply(w, 200, map[string]any{"access_token": token, "expires_in": 1200})
	}
}

func (s *relay) newSession() string {
	now := time.Now()
	s.mu.Lock()
	defer s.mu.Unlock()
	for key, until := range s.sessions {
		if !now.Before(until) {
			delete(s.sessions, key)
		}
	}
	if len(s.sessions) >= 128 {
		return ""
	}
	token := makeToken()
	s.sessions[sha256.Sum256([]byte(token))] = now.Add(20 * time.Minute)
	return token
}

func (s *relay) authorize(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		t := bearer(r)
		if len(t) != 43 {
			problem(w, 401, "unauthorized")
			return
		}
		s.mu.Lock()
		until, ok := s.sessions[sha256.Sum256([]byte(t))]
		s.mu.Unlock()
		if !ok || !time.Now().Before(until) {
			problem(w, 401, "unauthorized")
			return
		}
		next(w, r)
	}
}

type envelope struct {
	ID      string `json:"id"`
	Nonce   []byte `json:"nonce"`
	Content []byte `json:"ciphertext"`
}
type sequenced struct {
	Envelope envelope `json:"envelope"`
	Sequence int64    `json:"seq"`
}

var operationID = regexp.MustCompile("^[a-f0-9]{32}$")

func (s *relay) push(w http.ResponseWriter, r *http.Request) {
	var data struct {
		Envelopes []envelope `json:"envelopes"`
	}
	if !decode(w, r, 512<<10, &data) {
		return
	}
	if len(data.Envelopes) == 0 || len(data.Envelopes) > 64 {
		problem(w, 400, "invalid_batch")
		return
	}
	tx, err := s.db.BeginTx(r.Context(), nil)
	if err != nil {
		problem(w, 503, "unavailable")
		return
	}
	defer tx.Rollback()
	ctx := r.Context()
	acks := make(map[string]int64, len(data.Envelopes))
	for _, item := range data.Envelopes {
		if !operationID.MatchString(item.ID) || len(item.Nonce) != 12 ||
			len(item.Content) < 17 || len(item.Content) > 4096 {
			problem(w, 400, "invalid_envelope")
			return
		}
		_, err = tx.ExecContext(ctx,
			"INSERT INTO envelopes (op_id,nonce,ciphertext) VALUES(?,?,?) ON CONFLICT(op_id) DO NOTHING",
			item.ID, item.Nonce, item.Content)
		if err != nil {
			problem(w, 503, "unavailable")
			return
		}
		var seq int64
		var nonce, content []byte
		err = tx.QueryRowContext(ctx, "SELECT seq,nonce,ciphertext FROM envelopes WHERE op_id=?", item.ID).
			Scan(&seq, &nonce, &content)
		if err != nil {
			problem(w, 503, "unavailable")
			return
		}
		if !bytes.Equal(nonce, item.Nonce) || !bytes.Equal(content, item.Content) {
			problem(w, 409, "operation_conflict")
			return
		}
		acks[item.ID] = seq
	}
	if err = tx.Commit(); err != nil {
		problem(w, 503, "unavailable")
		return
	}
	reply(w, 200, map[string]any{"acks": acks})
}

func (s *relay) pull(w http.ResponseWriter, r *http.Request) {
	var cursor int64
	if value := r.URL.Query().Get("after"); value != "" {
		parsed, err := strconv.ParseInt(value, 10, 64)
		if err != nil || parsed < 0 {
			problem(w, 400, "invalid_cursor")
			return
		}
		cursor = parsed
	}
	rows, err := s.db.QueryContext(r.Context(),
		"SELECT seq,op_id,nonce,ciphertext FROM envelopes WHERE seq>? ORDER BY seq LIMIT 65", cursor)
	if err != nil {
		problem(w, 503, "unavailable")
		return
	}
	defer rows.Close()
	items := make([]sequenced, 0, 65)
	for rows.Next() {
		var row sequenced
		if err = rows.Scan(&row.Sequence, &row.Envelope.ID, &row.Envelope.Nonce, &row.Envelope.Content); err != nil {
			problem(w, 503, "unavailable")
			return
		}
		items = append(items, row)
	}
	if err = rows.Err(); err != nil {
		problem(w, 503, "unavailable")
		return
	}
	hasMore := len(items) == 65
	if hasMore {
		items = items[:64]
	}
	if len(items) > 0 {
		cursor = items[len(items)-1].Sequence
	}
	reply(w, 200, map[string]any{"items": items, "cursor": cursor, "has_more": hasMore})
}

func decode(w http.ResponseWriter, r *http.Request, size int64, dst any) bool {
	if strings.SplitN(r.Header.Get("Content-Type"), ";", 2)[0] != "application/json" {
		problem(w, 415, "expected_json")
		return false
	}
	parser := json.NewDecoder(http.MaxBytesReader(w, r.Body, size))
	parser.DisallowUnknownFields()
	if parser.Decode(dst) != nil || parser.Decode(new(any)) != io.EOF {
		problem(w, 400, "invalid_json")
		return false
	}
	return true
}
func reply(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}
func problem(w http.ResponseWriter, status int, code string) {
	reply(w, status, map[string]string{"error": code})
}

func androidCertificates(value string) (origins, fingerprints []string, err error) {
	if value == "" {
		return nil, nil, nil
	}
	for item := range strings.SplitSeq(value, ",") {
		hash := strings.TrimSpace(item)
		decoded, err := base64.RawURLEncoding.Strict().DecodeString(hash)
		if len(hash) != 43 || err != nil || len(decoded) != sha256.Size {
			return nil, nil, errors.New("invalid Android certificate hash")
		}
		origin := "android:apk-key-hash:" + hash
		if slices.Contains(origins, origin) {
			continue
		}
		origins = append(origins, origin)
		segments := make([]string, len(decoded))
		for i, b := range decoded {
			segments[i] = fmt.Sprintf("%02X", b)
		}
		fingerprints = append(fingerprints, strings.Join(segments, ":"))
	}
	return origins, fingerprints, nil
}

func run() error {
	path := os.Getenv("FIN_DB")
	if path == "" {
		path = "/data/relay.db"
	}
	db, err := store(path)
	if err != nil {
		return fmt.Errorf("storage initialization failed: %w", err)
	}
	defer db.Close()
	if len(os.Args) != 1 {
		if len(os.Args) != 3 || os.Args[1] != "backup" {
			return errors.New("usage: fin-sync [backup /directory/new-file.db]")
		}
		dest := os.Args[2]
		if !filepath.IsAbs(dest) {
			return errors.New("backup destination must be absolute")
		}
		if _, err := os.Lstat(dest); !errors.Is(err, os.ErrNotExist) {
			return errors.New("backup destination already exists or cannot be checked")
		}
		_, err := db.Exec("VACUUM INTO ?", dest)
		return err
	}
	var enrollment []byte
	if file := os.Getenv("FIN_ENROLL_TOKEN_FILE"); file != "" {
		input, err := os.ReadFile(file)
		if err != nil || len(input) > 512 {
			return errors.New("invalid enrollment token file")
		}
		enrollment = bytes.TrimSpace(input)
		decoded, err := base64.RawURLEncoding.DecodeString(string(enrollment))
		if err != nil || len(decoded) != 32 {
			return errors.New("enrollment token must encode 32 random bytes")
		}
	}
	config := &webauthn.Config{
		RPID: host, RPDisplayName: "MyPeer Finanças", RPOrigins: []string{"https://" + host},
		AuthenticatorSelection: protocol.AuthenticatorSelection{UserVerification: protocol.VerificationRequired},
	}
	var appleAppID string
	androidPackage := os.Getenv("FIN_ANDROID_PACKAGE_NAME")
	switch androidPackage {
	case "":
		androidPackage = "br.com.mypeer.financas"
	case "br.com.mypeer.financas", "br.com.mypeer.financas.preview":
	default:
		return errors.New("invalid Android package name")
	}
	androidOrigins, androidFingerprints, err := androidCertificates(os.Getenv("FIN_ANDROID_CERT_HASH"))
	if err != nil {
		return err
	}
	config.RPOpaqueOrigins = androidOrigins
	if team := os.Getenv("FIN_APPLE_TEAM_ID"); team != "" {
		if !regexp.MustCompile("^[A-Z0-9]{10}$").MatchString(team) {
			return errors.New("invalid Apple team ID")
		}
		appleAppID = team + ".br.com.mypeer.financas"
	}
	wa, err := webauthn.New(config)
	if err != nil {
		return errors.New("invalid WebAuthn configuration")
	}
	s := &relay{db: db, auth: wa, enrollment: enrollment,
		challenges: make(map[string]ceremony), sessions: make(map[[32]byte]time.Time),
		androidFingerprints: androidFingerprints, androidPackage: androidPackage, appleAppID: appleAppID}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	server := &http.Server{Addr: ":8080", Handler: s.routes(),
		ReadHeaderTimeout: 3 * time.Second, ReadTimeout: 10 * time.Second,
		WriteTimeout: 10 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 16 << 10}
	go func() {
		<-ctx.Done()
		timeout, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		_ = server.Shutdown(timeout)
	}()
	log.Print("MyPeer sync listening on port 8080 (TLS must terminate at the proxy)")
	err = server.ListenAndServe()
	if errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}

func main() {
	syscall.Umask(0077)
	if err := run(); err != nil {
		log.Fatal(err)
	}
}

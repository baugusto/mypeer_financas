package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/go-webauthn/webauthn/protocol"
	"github.com/go-webauthn/webauthn/webauthn"
)

func TestAndroidAssetLinks(t *testing.T) {
	first := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	second := base64.RawURLEncoding.EncodeToString(bytes.Repeat([]byte{255}, 32))
	fingerprints := []string{strings.Repeat("00:", 31) + "00", strings.Repeat("FF:", 31) + "FF"}
	origins, parsed, err := androidCertificates(first + ", " + second + "," + first)
	if err != nil {
		t.Fatal(err)
	}
	if want := []string{"android:apk-key-hash:" + first, "android:apk-key-hash:" + second}; !slices.Equal(origins, want) {
		t.Fatalf("unexpected WebAuthn origins: %v", origins)
	}
	if !slices.Equal(parsed, fingerprints) {
		t.Fatalf("unexpected certificate fingerprints: %v", parsed)
	}
	for _, packageName := range []string{"br.com.mypeer.financas", "br.com.mypeer.financas.preview"} {
		t.Run(packageName, func(t *testing.T) {
			s := &relay{androidFingerprints: parsed, androidPackage: packageName}
			w := httptest.NewRecorder()
			s.routes().ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/.well-known/assetlinks.json", nil))
			var links []struct {
				Target struct {
					Package      string   `json:"package_name"`
					Fingerprints []string `json:"sha256_cert_fingerprints"`
				} `json:"target"`
			}
			if err := json.Unmarshal(w.Body.Bytes(), &links); err != nil {
				t.Fatal(err)
			}
			if w.Code != http.StatusOK || len(links) != 1 || links[0].Target.Package != packageName ||
				!slices.Equal(links[0].Target.Fingerprints, fingerprints) {
				t.Fatalf("unexpected Android association: status=%d body=%s", w.Code, w.Body)
			}
		})
	}
	t.Run("single certificate", func(t *testing.T) {
		origins, parsed, err := androidCertificates(first)
		if err != nil || len(origins) != 1 || !slices.Equal(parsed, fingerprints[:1]) {
			t.Fatalf("unexpected single-certificate association: %v, %v, %v", origins, parsed, err)
		}
	})
	t.Run("invalid certificate lists fail closed", func(t *testing.T) {
		for _, input := range []string{first + ",", first + ",*", first[:42] + "B"} {
			origins, parsed, err := androidCertificates(input)
			if err == nil || len(origins) != 0 || len(parsed) != 0 {
				t.Fatalf("invalid certificate list accepted: %q", input)
			}
		}
	})
}

func TestRelay(t *testing.T) {
	db, err := store(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	auth, err := webauthn.New(&webauthn.Config{
		RPID: host, RPDisplayName: "MyPeer Finanças", RPOrigins: []string{"https://" + host},
		AuthenticatorSelection: protocol.AuthenticatorSelection{UserVerification: protocol.VerificationRequired},
	})
	if err != nil {
		t.Fatal(err)
	}
	s := &relay{
		db: db, auth: auth, enrollment: []byte(makeToken()),
		challenges: make(map[string]ceremony), sessions: make(map[[32]byte]time.Time),
	}
	handler := s.routes()
	request := func(method, path, token string, data any) *httptest.ResponseRecorder {
		t.Helper()
		input, err := json.Marshal(data)
		if err != nil {
			t.Fatal(err)
		}
		r := httptest.NewRequest(method, path, bytes.NewReader(input))
		r.Header.Set("Content-Type", "application/json")
		if token != "" {
			r.Header.Set("Authorization", "Bearer "+token)
		}
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		return w
	}
	assert := func(w *httptest.ResponseRecorder, status int) {
		t.Helper()
		if w.Code != status {
			t.Fatalf("expected %d, got %d: %s", status, w.Code, w.Body)
		}
	}
	assert(request(http.MethodGet, "/v1/sync/pull", "", nil), 401)
	assert(request(http.MethodPost, "/v1/passkeys/enroll/options", "", nil), 401)
	options := request(http.MethodPost, "/v1/passkeys/enroll/options", string(s.enrollment), nil)
	assert(options, 200)
	if !strings.Contains(options.Body.String(), `"userVerification":"required"`) {
		t.Fatal("enrollment accepted without required user verification")
	}

	// Inject a session at the server boundary. Production sessions are issued only
	// after the credential verification ceremony.
	session := s.newSession()
	send := func(items ...envelope) *httptest.ResponseRecorder {
		return request(http.MethodPost, "/v1/sync/push", session, map[string]any{"envelopes": items})
	}
	first := envelope{ID: "abcdef0123456789abcdef0123456789", Nonce: random(12), Content: random(45)}
	initial := send(first)
	assert(initial, 200)
	retried := send(first)
	assert(retried, 200)
	if initial.Body.String() != retried.Body.String() {
		t.Fatal("retry changed sequence")
	}
	conflict := first
	conflict.Content = random(45)
	second := envelope{ID: "abcdef0123456789abcdef0123456790", Nonce: random(12), Content: random(45)}
	assert(send(second, conflict), 409)
	pull := request(http.MethodGet, "/v1/sync/pull?after=0", session, nil)
	assert(pull, 200)
	var got struct {
		Items  []sequenced `json:"items"`
		Cursor int64       `json:"cursor"`
	}
	if err := json.Unmarshal(pull.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if len(got.Items) != 1 || got.Items[0].Envelope.ID != first.ID || got.Cursor != 1 {
		t.Fatalf("expected one durable event, got %+v", got)
	}

	snapshot := filepath.Join(t.TempDir(), "snapshot.db")
	if _, err := db.ExecContext(context.Background(), "VACUUM INTO ?", snapshot); err != nil {
		t.Fatal(err)
	}
	restore, err := store(snapshot)
	if err != nil {
		t.Fatal(err)
	}
	defer restore.Close()
	var restored int
	if err := restore.QueryRow("SELECT count(*) FROM envelopes").Scan(&restored); err != nil || restored != 1 {
		t.Fatalf("invalid backup: %d rows, error %v", restored, err)
	}
}

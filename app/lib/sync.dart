import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

import 'ledger.dart';
import 'storage.dart';
import 'wire.dart';

const syncHost = 'fin.mypeer.com.br';

class SyncClient {
  SyncClient()
    : _http = HttpClient()..connectionTimeout = const Duration(seconds: 9);
  final HttpClient _http;

  Future<Map<String, Object?>> _request(
    String path, {
    Map<String, Object?>? body,
    String? token,
    Map<String, String>? query,
  }) async {
    final url = Uri.https(syncHost, path, query);
    final request = await _http
        .openUrl(body == null ? 'GET' : 'POST', url)
        .timeout(const Duration(seconds: 12));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    if (token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (body != null) request.write(jsonEncode(body));
    final response = await request.close().timeout(const Duration(seconds: 25));
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 15))) {
      if (bytes.length + chunk.length > 512 * 1024) {
        throw const FormatException('Resposta de sincronização grande demais.');
      }
      bytes.addAll(chunk);
    }
    final Map<String, Object?> data;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) {
        throw const FormatException(
          'Resposta do servidor em formato inesperado.',
        );
      }
      data = decoded;
    } on FormatException {
      throw FormatException(
        'O servidor retornou uma resposta inválida (HTTP ${response.statusCode}).',
      );
    }
    if (response.statusCode != 200) {
      final message = switch (data['error']) {
        'already_enrolled' => 'Já existe uma passkey neste servidor. Volte à etapa de ativação e selecione Usar passkey existente.',
        'not_enrolled' =>
          'Cadastre a primeira passkey com o código inicial do servidor.',
        'challenge_expired' || 'restart_ceremony' =>
          'O pedido de autenticação expirou. Inicie a sincronização novamente.',
        'verification_failed' || 'invalid_response' => 'O servidor recebeu a resposta do gerenciador e recusou a verificação da passkey.',
        'unauthorized' when path.startsWith('/v1/passkeys/enroll/') =>
          'O código inicial foi recusado. Confira o código do servidor.',
        'unauthorized' => 'A sessão de sincronização expirou. Autentique-se com a passkey novamente.',
        _ => 'O servidor recusou a solicitação (HTTP ${response.statusCode}).',
      };
      throw FormatException(message);
    }
    return data;
  }

  Future<String> passkey({String? enrollToken}) async {
    final flow = enrollToken == null ? 'login' : 'enroll';
    final start = await _request(
      '/v1/passkeys/$flow/options',
      body: {},
      token: enrollToken,
    );
    final options =
        (start['options'] as Map<String, dynamic>)['publicKey']
            as Map<String, dynamic>;
    final authenticator = PasskeyAuthenticator();
    final response = enrollToken == null
        ? (await authenticator.authenticate(
            AuthenticateRequestType.fromJson(
              options,
              preferImmediatelyAvailableCredentials: false,
            ),
          )).toJson()
        : (await authenticator.register(RegisterRequestType.fromJson(options)))
              .toJson();
    final end = await _request(
      '/v1/passkeys/$flow/verify',
      token: enrollToken,
      body: {'request_id': start['request_id'], 'response': response},
    );
    final session = end['access_token'];
    if (session is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(session)) {
      throw const FormatException('Sessão inválida.');
    }
    return session;
  }

  Future<int> sync(Vault vault, String session, String recoveryCode) async {
    final key = parseRecoveryKey(recoveryCode);
    try {
      final existing = await vault.recoveryKey();
      if (existing != null && existing != recoveryCode) {
        throw const FormatException(
          'Este aparelho está vinculado a outra chave de recuperação.',
        );
      }

      var cursor = 0;
      var received = 0;
      // Reopen the complete journal in this version. No persisted cursor can
      // skip a restored server row if the standby snapshot is older.
      for (var page = 0; ; page++) {
        if (page >= 800) {
          throw const FormatException(
            'Limite do histórico de sincronização atingido.',
          );
        }
        final data = await _request(
          '/v1/sync/pull',
          token: session,
          query: {'after': '$cursor'},
        );
        final list = data['items'] as List<dynamic>;
        if (list.length > 64) {
          throw const FormatException('Lote remoto inválido.');
        }
        final records = <LedgerRecord>[];
        for (final element in list) {
          final item = element as Map<String, Object?>;
          final seq = item['seq'] as int;
          if (seq <= cursor) {
            throw const FormatException('Histórico remoto fora de ordem.');
          }
          cursor = seq;
          records.add(
            await openRecord(
              Envelope.fromJson(item['envelope'] as Map<String, Object?>),
              key,
            ),
          );
        }
        if (data['cursor'] != cursor ||
            (data['has_more'] == true && list.isEmpty)) {
          throw const FormatException('Histórico remoto incompleto.');
        }
        await vault.applyRemote(records);
        received += records.length;
        if (data['has_more'] != true) break;
      }

      await vault.keepRecoveryKey(recoveryCode);
      while (true) {
        final pending = await vault.nextBatch();
        if (pending.isEmpty) break;
        final envelopes = <Envelope>[];
        for (final record in pending) {
          var envelope = await vault.findEnvelope(record.id);
          if (envelope == null) {
            envelope = await sealRecord(record, key);
            await vault.rememberEnvelope(envelope);
          }
          envelopes.add(envelope);
        }
        final response = await _request(
          '/v1/sync/push',
          token: session,
          body: {'envelopes': envelopes.map((e) => e.toJson()).toList()},
        );
        final acks = response['acks'] as Map<String, Object?>;
        if (acks.length != envelopes.length ||
            envelopes.any(
              (e) => acks[e.id] is! int || (acks[e.id] as int) < 1,
            )) {
          throw const FormatException('O servidor não confirmou todo o lote.');
        }
        await vault.acknowledge(envelopes.map((e) => e.id));
      }
      return received;
    } on SecretBoxAuthenticationError {
      throw const FormatException(
        'Não foi possível abrir o histórico com esta chave de recuperação.',
      );
    } finally {
      key.destroy();
    }
  }

  void close() => _http.close(force: true);
}

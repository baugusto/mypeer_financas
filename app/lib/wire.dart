import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'ledger.dart';

final _operationId = RegExp(r'^[a-f0-9]{32}$');
final _cipher = AesGcm.with256bits();

class Envelope {
  Envelope(this.id, this.nonce, this.ciphertext) {
    if (!_operationId.hasMatch(id) ||
        nonce.length != 12 ||
        ciphertext.length < 17 ||
        ciphertext.length > 4096) {
      throw const FormatException('Pacote de sincronização inválido.');
    }
  }

  final String id;
  final List<int> nonce, ciphertext;

  factory Envelope.fromJson(Map<String, Object?> data) => Envelope(
    data['id'] as String,
    base64Decode(data['nonce'] as String),
    base64Decode(data['ciphertext'] as String),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'nonce': base64Encode(nonce),
    'ciphertext': base64Encode(ciphertext),
  };
}

String generateRecoveryKey() {
  final random = Random.secure();
  return base64UrlEncode(List.generate(32, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

SecretKeyData parseRecoveryKey(String input) {
  final key = input.trim();
  if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(key)) {
    throw const FormatException(
      'A chave de recuperação deve ter 43 caracteres.',
    );
  }
  final bytes = base64Url.decode('$key=');
  if (base64Url.encode(bytes) != '$key=') {
    throw const FormatException('Chave de recuperação inválida.');
  }
  return SecretKeyData(bytes);
}

List<int> _context(String id) => utf8.encode('fin.mypeer.com.br/entry/v1/$id');

Future<Envelope> sealEntry(Entry entry, SecretKey key) async {
  final box = await _cipher.encrypt(
    utf8.encode(jsonEncode(entry.toMap())),
    secretKey: key,
    aad: _context(entry.id),
  );
  return Envelope(entry.id, box.nonce, [...box.cipherText, ...box.mac.bytes]);
}

Future<Entry> openEntry(Envelope envelope, SecretKey key) async {
  final cut = envelope.ciphertext.length - 16;
  final plaintext = await _cipher.decrypt(
    SecretBox(
      envelope.ciphertext.sublist(0, cut),
      nonce: envelope.nonce,
      mac: Mac(envelope.ciphertext.sublist(cut)),
    ),
    secretKey: key,
    aad: _context(envelope.id),
  );
  final entry = Entry.fromMap(
    jsonDecode(utf8.decode(plaintext)) as Map<String, Object?>,
  );
  if (entry.id != envelope.id) {
    throw const FormatException('Identificador incompatível.');
  }
  return entry;
}

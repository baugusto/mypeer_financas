import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:financas/import_ofx.dart';
import 'package:financas/ledger.dart';
import 'package:financas/wire.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('OFX legado mantém FITID estável e trata nome como texto', () {
    const document = '''OFXHEADER:100
<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS>
<CURDEF>BRL
<BANKTRANLIST><STMTTRN>
<DTPOSTED>20261222120000[-3:BRT]
<TRNAMT>-70.35
<FITID>transacao-demo-1
<NAME>Mercado local
</STMTTRN></BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>''';
    final first = decodeOfx(utf8.encode(document), Account.itau).single;
    expect(first.cashDelta, -7035);
    expect(first.date, '2026-12-22');
    expect(decodeOfx(utf8.encode(document), Account.itau).single.id, first.id);
    expect(
      () => decodeOfx(
        utf8.encode(document.replaceFirst('BRL', 'USD')),
        Account.itau,
      ),
      throwsFormatException,
    );
    expect(
      () => decodeOfx(utf8.encode('<!DOCTYPE OFX>$document'), Account.itau),
      throwsFormatException,
    );
  });

  test(
    'Envelope cifrado só abre com a chave e o identificador originais',
    () async {
      final key = parseRecoveryKey(generateRecoveryKey());
      final other = parseRecoveryKey(generateRecoveryKey());
      addTearDown(key.destroy);
      addTearDown(other.destroy);
      final entry = Entry(
        id: randomId(),
        date: '2026-12-22',
        type: Movement.expense,
        payment: Payment.pix,
        account: Account.nubank,
        currency: Money.brl,
        center: CostCenter.personal,
        amount: 8732,
        fx: 1000000,
        description: 'Compra ilustrativa',
      );
      final envelope = await sealEntry(entry, key);
      expect(envelope.nonce, hasLength(12));
      expect(
        (await openEntry(Envelope.fromJson(envelope.toJson()), key)).toMap(),
        entry.toMap(),
      );
      await expectLater(
        openEntry(envelope, other),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
      final unrelated = Envelope(
        randomId(),
        envelope.nonce,
        envelope.ciphertext,
      );
      await expectLater(
        openEntry(unrelated, key),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    },
  );
}

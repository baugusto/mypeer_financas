import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:financas/import_ofx.dart';
import 'package:financas/ledger.dart';
import 'package:financas/wire.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'centro de custo customizado preserva a referência no envelope',
    () async {
      final key = parseRecoveryKey(generateRecoveryKey());
      addTearDown(key.destroy);
      final center = CostCenter(randomId(), 'Viagens em família');
      final opened = await openRecord(await sealRecord(center, key), key);
      expect(opened.toMap(), center.toMap());
      expect(
        CenterCatalog(legacy: [opened as CostCenter]).nameOf(center.id),
        center.name,
      );
    },
  );

  test(
    'centro inicial removido mantém nome histórico após sincronização',
    () async {
      final key = parseRecoveryKey(generateRecoveryKey());
      addTearDown(key.destroy);
      final renamed = CenterCatalog().revise(
        CostCenter(CostCenter.personal, 'Família'),
        null,
      );
      final edited = CenterCatalog(changes: {CostCenter.personal: renamed});
      final removed = edited.revise(
        CostCenter(CostCenter.personal, 'Família', removed: true),
        renamed.id,
      );
      final synced = await openRecord(
        await sealRecord(removed, key),
        key,
      ) as CostCenterChange;
      final catalog = CenterCatalog(changes: {CostCenter.personal: synced});
      expect(synced.toMap(), removed.toMap());
      expect(catalog.nameOf(CostCenter.personal), 'Família');
      expect(catalog.select(CostCenter.personal), CostCenter.business);
      expect(
        () => catalog.revise(
          CostCenter(CostCenter.business, 'Empresa', removed: true),
          null,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'revisões de conta chegam cifradas com o mesmo saldo e identificador',
    () async {
      final key = parseRecoveryKey(generateRecoveryKey());
      addTearDown(key.destroy);
      final account = FinanceAccount(
        id: randomId(),
        name: 'Carteira pessoal',
        kind: AccountKind.cash,
        openingDay: '2026-12-12',
        openingCents: 55000,
        archived: true,
      );
      final change = AccountChange(randomId(), account, 2);
      final envelope = await sealRecord(change, key);
      final recovered = await openRecord(envelope, key);
      expect(recovered, isA<AccountChange>());
      expect(recovered.toMap(), change.toMap());
    },
  );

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
    final first = decodeOfx(utf8.encode(document), 'itau').single;
    expect(first.cashDelta, -7035);
    expect(first.date, '2026-12-22');
    expect(decodeOfx(utf8.encode(document), 'itau').single.id, first.id);
    expect(
      () => decodeOfx(utf8.encode(document.replaceFirst('BRL', 'USD')), 'itau'),
      throwsFormatException,
    );
    expect(
      () => decodeOfx(utf8.encode('<!DOCTYPE OFX>$document'), 'itau'),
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
        account: 'nubank',
        currency: Money.brl,
        center: CostCenter.personal,
        amount: 8732,
        fx: 1000000,
        description: 'Compra ilustrativa',
      );
      final envelope = await sealRecord(entry, key);
      expect(envelope.nonce, hasLength(12));
      expect(
        (await openRecord(Envelope.fromJson(envelope.toJson()), key)).toMap(),
        entry.toMap(),
      );
      await expectLater(
        openRecord(envelope, other),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
      final unrelated = Envelope(
        randomId(),
        envelope.nonce,
        envelope.ciphertext,
      );
      await expectLater(
        openRecord(unrelated, key),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    },
  );
}

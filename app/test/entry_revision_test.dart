import 'package:financas/ledger.dart';
import 'package:financas/wire.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'revisão mantém a identidade e substitui o valor nos cálculos',
    () async {
      final original = Entry(
        id: randomId(),
        date: '2026-12-18',
        type: Movement.expense,
        payment: Payment.card,
        account: 'itau',
        currency: Money.eur,
        center: CostCenter.personal,
        amount: 2000,
        fx: 6000000,
        description: 'Reserva',
        invoice: '2026-12',
        installments: 2,
      );
      final updated = Entry.fromMap({
        ...original.toMap(),
        'amount': 3000,
        'invoice': '2027-01',
      });
      final revision = EntryRevision(randomId(), updated, 1);
      final key = parseRecoveryKey(generateRecoveryKey());
      final decoded = await openRecord(
        await sealRecord(revision, key),
        key,
      ) as EntryRevision;
      final ledger = Ledger([original], entryRevisions: {original.id: decoded});

      expect(decoded.id, revision.id);
      expect(decoded.entry.id, original.id);
      expect(ledger.originalEntries.single.amount, 2000);
      expect(ledger.entries.single.amount, 3000);
      expect(ledger.cardSpending('2026-12'), 0);
      expect(ledger.cardSpending('2027-01'), 9000);
      expect(ledger.cardSpending('2027-02'), 9000);
    },
  );
}

import 'dart:convert';

import 'package:financas/import_csv.dart';
import 'package:financas/ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'variação usa o mês anterior como base, inclusive para saldo negativo',
    () {
      expect(monthlyVariation(125, 100), 0.25);
      expect(monthlyVariation(75, 100), -0.25);
      expect(monthlyVariation(-75, -100), 0.25);
      expect(monthlyVariation(0, 0), 0);
      expect(monthlyVariation(100, 0), isNull);
    },
  );

  test(
    'valor excedente pago em um cartão não reduz o saldo de outra fatura',
    () {
      const month = '2026-12';
      Entry cardEntry(String account, Movement type, int cents) => Entry(
        id: randomId(),
        date: '$month-12',
        type: type,
        payment: type == Movement.expense ? Payment.card : Payment.pix,
        account: account,
        currency: Money.brl,
        center: CostCenter.personal,
        amount: cents,
        fx: 1000000,
        description: '',
        invoice: month,
      );
      final total = Ledger([
        cardEntry('itau', Movement.expense, 100),
        cardEntry('itau', Movement.settlement, 200),
        cardEntry('nubank', Movement.expense, 300),
      ]).allInvoices(['itau', 'nubank'], month);
      expect(total.charges, 400);
      expect(total.paid, 200);
      expect(total.outstanding, 300);
    },
  );

  test('parcelamento conserva centavos e pagamento reduz apenas o caixa', () {
    final purchase = Entry(
      id: randomId(),
      date: '2026-12-20',
      type: Movement.expense,
      payment: Payment.card,
      account: 'itau',
      currency: Money.brl,
      center: CostCenter.personal,
      amount: 10000,
      fx: 1000000,
      description: 'Compra',
      invoice: '2027-01',
      installments: 3,
    );
    final settlement = Entry(
      id: randomId(),
      date: '2027-01-20',
      type: Movement.settlement,
      payment: Payment.pix,
      account: 'itau',
      currency: Money.brl,
      center: CostCenter.personal,
      amount: 3334,
      fx: 1000000,
      description: 'Fatura',
      invoice: '2027-01',
    );
    final ledger = Ledger([purchase, settlement]);
    expect(purchase.invoiceDelta('2027-01'), 3334);
    expect(purchase.invoiceDelta('2027-02'), 3333);
    expect(purchase.invoiceDelta('2027-03'), 3333);
    expect(ledger.spending('2027-01'), 3334);
    expect(ledger.invoice('itau', '2027-01').outstanding, 0);
    expect(ledger.balance('2027-01'), -3334);
  });

  test('reimportar CSV preserva a identidade das linhas e não executa texto', () {
    const input =
        'data;valor;descricao\n20/12/2026;-128,90;Descrição literal\n20/12/2026;-128,90;Descrição literal';
    final rows = decodeCsv(utf8.encode(input), 'itau');
    expect(rows.first.cashDelta, -12890);
    expect(rows.map((e) => e.id).toSet().length, 2);
    expect(
      decodeCsv(utf8.encode(input), 'itau').map((e) => e.id),
      rows.map((e) => e.id),
    );
    expect(
      () => decodeCsv(
        utf8.encode('data;valor;descricao\n31/02/2026;12;inválido'),
        'itau',
      ),
      throwsFormatException,
    );
    expect(
      () => decodeCsv(
        utf8.encode('data;valor;descricao\n2026-12-20;9e9;inválido'),
        'itau',
      ),
      throwsFormatException,
    );
  });

  test('câmbio usa decimal em escala fixa', () {
    final entry = Entry(
      id: randomId(),
      date: '2026-12-20',
      type: Movement.expense,
      payment: Payment.pix,
      account: 'wize',
      currency: Money.eur,
      center: CostCenter.personal,
      amount: 2490,
      fx: decimalUnits('6,20', 6),
      description: 'Viagem',
    );
    expect(entry.amountBrl, 15438);
  });

  test(
    'saldo inicial e ajuste só alteram o saldo a partir das datas corretas',
    () {
      final account = FinanceAccount(
        id: randomId(),
        name: 'Conta pessoal',
        kind: AccountKind.checking,
        openingDay: '2026-12-12',
        openingCents: -20000,
        archived: true,
      );
      Entry record(Movement type, Payment payment, String date, int amount) =>
          Entry(
            id: randomId(),
            date: date,
            type: type,
            payment: payment,
            account: account.id,
            currency: Money.brl,
            center: CostCenter.personal,
            amount: amount,
            fx: 1000000,
            description: '',
          );
      final ledger = Ledger(
        [
          record(Movement.income, Payment.pix, '2026-11-29', 9000),
          record(Movement.income, Payment.pix, '2026-12-11', 4000),
          record(Movement.income, Payment.pix, '2026-12-12', 25000),
          record(Movement.adjustmentOut, Payment.balance, '2026-12-13', 550),
          record(Movement.adjustmentIn, Payment.balance, '2027-01-13', 300),
        ],
        accountChanges: {account.id: AccountChange(randomId(), account, 1)},
      );
      expect(ledger.balance('2026-11'), 9000);
      expect(ledger.balanceOn(DateTime(2026, 12, 12)), 5000);
      expect(ledger.balance('2026-12', account: account.id), 4450);
      expect(ledger.balance('2027-01'), 4750);
      expect(ledger.income('2026-12'), 29000);
      expect(ledger.spending('2026-12'), 0);
      expect(ledger.income('2027-01'), 0);
    },
  );

  test('fatura de cartão separado é paga pelo saldo da conta escolhida', () {
    final card = randomId(), bank = randomId();
    final purchase = Entry(
      id: randomId(),
      date: '2026-12-20',
      type: Movement.expense,
      payment: Payment.card,
      account: card,
      currency: Money.brl,
      center: CostCenter.personal,
      amount: 1500,
      fx: 1000000,
      description: '',
      invoice: '2027-01',
    );
    final payment = Entry(
      id: randomId(),
      date: '2027-01-07',
      type: Movement.settlement,
      payment: Payment.pix,
      account: bank,
      currency: Money.brl,
      center: CostCenter.personal,
      amount: 1500,
      fx: 1000000,
      description: '',
      invoice: '2027-01',
      settlementCard: card,
    );
    final ledger = Ledger([purchase, Entry.fromMap(payment.toMap())]);
    expect(ledger.invoice(card, '2027-01').outstanding, 0);
    expect(ledger.balance('2027-01', account: card), 0);
    expect(ledger.balance('2027-01', account: bank), -1500);
    expect(ledger.spending('2027-01'), 1500);
  });
}

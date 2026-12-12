import 'dart:convert';

import 'package:financas/import_csv.dart';
import 'package:financas/ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parcelamento conserva centavos e pagamento reduz apenas o caixa', () {
    final purchase = Entry(
      id: randomId(),
      date: '2026-12-20',
      type: Movement.expense,
      payment: Payment.card,
      account: Account.itau,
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
      account: Account.itau,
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
    expect(ledger.invoice(Account.itau, '2027-01').outstanding, 0);
    expect(ledger.balance('2027-01'), -3334);
  });

  test('reimportar CSV preserva a identidade das linhas e não executa texto', () {
    const input =
        'data;valor;descricao\n20/12/2026;-128,90;Descrição literal\n20/12/2026;-128,90;Descrição literal';
    final rows = decodeCsv(utf8.encode(input), Account.itau);
    expect(rows.first.cashDelta, -12890);
    expect(rows.map((e) => e.id).toSet().length, 2);
    expect(
      decodeCsv(utf8.encode(input), Account.itau).map((e) => e.id),
      rows.map((e) => e.id),
    );
    expect(
      () => decodeCsv(
        utf8.encode('data;valor;descricao\n31/02/2026;12;inválido'),
        Account.itau,
      ),
      throwsFormatException,
    );
    expect(
      () => decodeCsv(
        utf8.encode('data;valor;descricao\n2026-12-20;9e9;inválido'),
        Account.itau,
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
      account: Account.wize,
      currency: Money.eur,
      center: CostCenter.personal,
      amount: 2490,
      fx: decimalUnits('6,20', 6),
      description: 'Viagem',
    );
    expect(entry.amountBrl, 15438);
  });
}

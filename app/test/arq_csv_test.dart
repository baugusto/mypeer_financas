import 'dart:convert';

import 'package:financas/import_csv.dart';
import 'package:financas/ledger.dart';
import 'package:flutter_test/flutter_test.dart';

const header =
    '\uFEFFEURc custom account statement\r\n'
    'Account holder;Conta fictícia\r\n'
    'Statement period;10/01/2026 to 16/01/2026\r\n'
    'Starting balance;0.00\r\n'
    'Statement balance;951.50\r\n\r\n'
    'Completed at (UTC);Created at (UTC);Type;Description;EURc amount\r\n';

const movements =
    '10/01/2026 11:22:33;10/01/2026 11:22:33;EURc purchase;;1,234.50\r\n'
    '12/01/2026 11:03:02;12/01/2026 10:59:00;EURc sale;"Pessoa; fictícia";-200.00\r\n'
    '13/01/2026;;Credit settlement;Daily credit card payments;-80.00\r\n'
    ';16/01/2026 14:00:01;Fee;;-3.00\r\n';

void main() {
  test('CSV ARQ preserva moeda, data UTC, cotação de compra e saldo', () async {
    final parsed = await readCsv(utf8.encode(header + movements), 'arq');
    final arq = parsed.arq!;
    final rows = arq.entriesAt(6000000);
    expect(arq.currency, Money.eur);
    expect(arq.balanceDifference, 0);
    expect(rows.map((entry) => entry.amount), [123450, 20000, 8000, 300]);
    expect(rows.map((entry) => entry.cashDelta), [
      740700,
      -120000,
      -48000,
      -1800,
    ]);
    expect(rows.map((entry) => entry.type), [
      Movement.adjustmentIn,
      Movement.adjustmentOut,
      Movement.adjustmentOut,
      Movement.expense,
    ]);
    expect(rows[0].date, '2026-01-10');
    expect(rows[2].description, 'Liquidação diária do cartão');
    expect(rows[3].date, '2026-01-16');
    expect(rows[1].description, contains('Pessoa; fictícia'));
    final ledger = Ledger(rows);
    expect(ledger.balance('2026-01', account: 'arq'), 570900);
    expect(ledger.income('2026-01', account: 'arq'), 0);
    expect(ledger.spending('2026-01', account: 'arq'), 1800);
  });

  test(
    'CSV ARQ mantém identificadores em extratos sobrepostos e taxas diferentes',
    () {
      final all = decodeStatementCsv(
        utf8.encode(header + movements),
        'arq',
      ).arq!;
      final subset = decodeStatementCsv(
        utf8.encode(header + movements.split('\r\n')[2]),
        'arq',
      ).arq!;
      expect(subset.entriesAt(7000000).single.id, all.entriesAt(6000000)[2].id);
      expect(
        subset.entriesAt(7000000, alreadyImported: all.ids.toSet()),
        isEmpty,
      );

      final identicalRows = movements.split('\r\n').first;
      final twice = decodeStatementCsv(
        utf8.encode('$header$identicalRows\r\n$identicalRows'),
        'arq',
      ).arq!;
      expect(twice.ids.toSet(), hasLength(2));
    },
  );

  test('CSV ARQ sinaliza diferença de centavos sem alterar lançamentos', () {
    final arq = decodeStatementCsv(
      utf8.encode(header.replaceFirst('951.50', '951.51') + movements),
      'arq',
    ).arq!;
    expect(arq.balanceDifference, 1);
    expect(arq.entriesAt(6000000), hasLength(4));
  });

  test('CSV ARQ recusa moeda ou valor ambíguo e datas inválidas', () {
    expect(
      () => decodeStatementCsv(
        utf8.encode(header.replaceAll('EURc amount', 'BRL amount') + movements),
        'arq',
      ),
      throwsFormatException,
    );
    expect(
      () => decodeStatementCsv(
        utf8.encode(header + movements.replaceFirst('1,234.50', '1.234,50')),
        'arq',
      ),
      throwsFormatException,
    );
    expect(
      () => decodeStatementCsv(
        utf8.encode(header + movements.replaceFirst('11:22:33', '28:10:10')),
        'arq',
      ),
      throwsFormatException,
    );
  });
}

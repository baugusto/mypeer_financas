import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'ledger.dart';
import 'statement_rows.dart';

class ArqCsvProfile {
  const ArqCsvProfile(this.code, this.currency);

  final String code;
  final Money currency;

  static ArqCsvProfile? identify(String title) => switch (statementLabel(
    title,
  )) {
    'eurc custom account statement' => const ArqCsvProfile('EURc', Money.eur),
    'usds custom account statement' => const ArqCsvProfile('USDs', Money.usd),
    'usdc custom account statement' => const ArqCsvProfile('USDc', Money.usd),
    _ => null,
  };
}

class ArqStatement {
  const ArqStatement._(
    this.currency,
    this.account,
    this._rows,
    this.balanceDifference,
  );

  final Money currency;
  final String account;
  final List<_ArqRow> _rows;
  final int balanceDifference;

  Iterable<String> get ids => _rows.map((row) => row.id);

  List<Entry> entriesAt(int fx, {Set<String> alreadyImported = const {}}) => [
    for (final row in _rows)
      if (!alreadyImported.contains(row.id))
        Entry(
          id: row.id,
          date: row.date,
          type: row.type,
          payment: isAdjustment(row.type) ? Payment.balance : Payment.debit,
          account: account,
          currency: currency,
          center: CostCenter.personal,
          amount: row.cents.abs(),
          fx: fx,
          description: row.description,
        ),
  ];
}

class _ArqRow {
  const _ArqRow(this.id, this.date, this.type, this.cents, this.description);

  final String id, date, description;
  final int cents;
  final Movement type;
}

final _arqAmountPattern = RegExp(
  r'^[+-]?(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$',
);
final _arqTimestampPattern = RegExp(
  r'^(\d{2}/\d{2}/\d{4})(?: ([01]\d|2[0-3]):([0-5]\d):([0-5]\d))?$',
);

String _arqTimestamp(String value) {
  if (value.isEmpty) return '';
  final match = _arqTimestampPattern.firstMatch(value);
  if (match == null) throw const FormatException('Data ou horário inválido.');
  final date = statementDate(match[1]!);
  return match[2] == null ? date : '$date ${match[2]}:${match[3]}:${match[4]}';
}

int _arqCents(String value) {
  if (!_arqAmountPattern.hasMatch(value)) {
    throw const FormatException('Valor ARQ inválido.');
  }
  return statementAmount(value.replaceAll(',', ''));
}

ArqStatement decodeArqRows(
  List<List<dynamic>> values,
  String account,
  ArqCsvProfile profile,
) {
  final amountColumn = '${profile.code.toLowerCase()} amount';
  final required = {
    'completed at utc',
    'created at utc',
    'type',
    'description',
    amountColumn,
  };
  var headerRow = -1;
  var columns = <String, int>{};
  for (var index = 1; index < values.length && index < 20; index++) {
    final row = values[index];
    final labels = row.map((cell) => statementLabel(cell.toString())).toList();
    if (row.length == required.length && labels.toSet().containsAll(required)) {
      headerRow = index;
      columns = {
        for (final cell in labels.asMap().entries) cell.value: cell.key,
      };
      break;
    }
  }
  if (headerRow < 0) {
    throw const FormatException('O CSV do ARQ não tem o cabeçalho esperado.');
  }
  if (values.length - headerRow - 1 > maxImportRows) {
    throw const FormatException('O extrato excede 3.000 lançamentos.');
  }

  final rows = <_ArqRow>[];
  final occurrences = <String, int>{};
  for (var i = headerRow + 1; i < values.length; i++) {
    final row = values[i];
    if (row.every((value) => value.toString().trim().isEmpty)) continue;
    String cell(String key) => row[columns[key]!].toString().trim();
    try {
      if (row.length != columns.length) {
        throw const FormatException('Colunas inválidas.');
      }
      final completed = _arqTimestamp(cell('completed at utc'));
      final created = _arqTimestamp(cell('created at utc'));
      final timestamp = completed.isNotEmpty ? completed : created;
      if (timestamp.isEmpty) throw const FormatException('Data ausente.');
      final cents = _arqCents(cell(amountColumn));
      if (cents == 0 || cents.abs() > maxAmount) {
        throw const FormatException('Valor fora do limite.');
      }
      final kind = statementLabel(cell('type'));
      final code = profile.code.toLowerCase();
      final label = switch (kind) {
        'credit settlement' => 'Liquidação diária do cartão',
        'fee' => 'Tarifa ARQ',
        _ when kind == '$code purchase' => 'Compra de ${profile.code}',
        _ when kind == '$code sale' => 'Venda de ${profile.code}',
        _ => throw const FormatException('Tipo de transação não reconhecido.'),
      };
      final description = cell('description');
      final detail = switch ((kind, description)) {
        ('credit settlement', _) || (_, '') => label,
        _ => '$label · $description',
      };
      if (detail.runes.length > maxDescription ||
          RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]')
              .hasMatch(detail)) {
        throw const FormatException('Descrição inválida.');
      }
      final signature = jsonEncode([
        account,
        profile.code,
        completed,
        created,
        kind,
        cents,
        description,
      ]);
      final occurrence = occurrences.update(
        signature,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
      final id = sha256
          .convert(
            utf8.encode(jsonEncode(['arq-csv-v1', signature, occurrence])),
          )
          .toString()
          .substring(0, 32);
      final type = kind == 'fee'
          ? (cents < 0 ? Movement.expense : Movement.income)
          : (cents < 0 ? Movement.adjustmentOut : Movement.adjustmentIn);
      rows.add(_ArqRow(id, timestamp.substring(0, 10), type, cents, detail));
    } on FormatException catch (error) {
      throw FormatException('Linha ${i + 1} do CSV do ARQ: ${error.message}');
    }
  }
  if (rows.isEmpty) {
    throw const FormatException('O CSV do ARQ não contém lançamentos.');
  }
  final balances = <String, int>{};
  for (final row in values.take(headerRow)) {
    if (row.length != 2) continue;
    final label = statementLabel(row.first.toString());
    if (label == 'starting balance' || label == 'statement balance') {
      balances[label] = _arqCents(row[1].toString().trim());
    }
  }
  final start = balances['starting balance'];
  final end = balances['statement balance'];
  final difference = start != null && end != null
      ? (start + rows.fold<int>(0, (total, row) => total + row.cents) - end)
            .abs()
      : 0;
  return ArqStatement._(profile.currency, account, rows, difference);
}

import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';

import 'ledger.dart';

const maxImportBytes = 2 * 1024 * 1024;
const maxImportRows = 3000;

Future<List<Entry>> readCsv(List<int> bytes, Account account) =>
    Isolate.run(() => decodeCsv(bytes, account));

List<Entry> decodeCsv(List<int> bytes, Account account) {
  if (bytes.isEmpty || bytes.length > maxImportBytes || bytes.contains(0)) {
    throw const FormatException(
      'Arquivo CSV vazio, inválido ou maior que 2 MB.',
    );
  }
  final raw = utf8
      .decode(bytes, allowMalformed: false)
      .replaceFirst('\uFEFF', '');
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final header = text.split('\n').first.trim().toLowerCase();
  final delimiter = switch (header) {
    'data;valor;descricao' => ';',
    'data,valor,descricao' => ',',
    _ => throw const FormatException('Use o cabeçalho data;valor;descricao.'),
  };
  final values = const CsvToListConverter().convert(
    text,
    fieldDelimiter: delimiter,
    eol: '\n',
    shouldParseNumbers: false,
    allowInvalid: false,
  );
  if (values.length <= 1 || values.length > maxImportRows + 1) {
    throw const FormatException('O CSV deve conter de 1 a 3.000 lançamentos.');
  }
  final occurrences = <String, int>{};
  final entries = <Entry>[];
  for (var i = 1; i < values.length; i++) {
    final row = values[i];
    try {
      if (row.length != 3) throw const FormatException('Colunas inválidas.');
      final input = row[0].toString().trim();
      final brDate = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(input);
      final date = brDate == null
          ? input
          : '${brDate[3]}-${brDate[2]}-${brDate[1]}';
      exactDay(date);
      final value = row[1].toString().trim();
      final debit = value.startsWith('-');
      final cents = decimalUnits(debit ? value.substring(1) : value, 2);
      final detail = row[2].toString().trim();
      final signature = jsonEncode([
        account.name,
        date,
        debit ? -cents : cents,
        detail,
      ]);
      final number = occurrences.update(
        signature,
        (n) => n + 1,
        ifAbsent: () => 1,
      );
      final id = sha256
          .convert(utf8.encode(jsonEncode(['csv-v1', signature, number])))
          .toString()
          .substring(0, 32);
      entries.add(
        Entry(
          id: id,
          date: date,
          type: debit ? Movement.expense : Movement.income,
          payment: Payment.pix,
          account: account,
          currency: Money.brl,
          center: CostCenter.personal,
          amount: cents,
          fx: 1000000,
          description: detail,
        ),
      );
    } on FormatException {
      throw FormatException(
        'Linha ${i + 1} inválida. Confira data, valor e descrição.',
      );
    }
  }
  return entries;
}

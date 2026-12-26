import 'dart:convert';
import 'dart:isolate';

import 'package:csv/csv.dart';

import 'import_arq_csv.dart';
import 'ledger.dart';
import 'statement_rows.dart';

const _csvConverter = CsvToListConverter(
  eol: '\n',
  shouldParseNumbers: false,
  allowInvalid: false,
);

Future<({List<Entry> entries, ArqStatement? arq})> readCsv(
  List<int> bytes,
  String account,
) => Isolate.run(() => decodeStatementCsv(bytes, account));

({List<Entry> entries, ArqStatement? arq}) decodeStatementCsv(
  List<int> bytes,
  String account,
) {
  final text = _csvText(bytes);
  final firstBreak = text.indexOf('\n');
  final title = firstBreak < 0 ? text : text.substring(0, firstBreak);
  final profile = ArqCsvProfile.identify(title);
  if (profile == null) {
    return (entries: _decodeStandardCsv(text, account), arq: null);
  }
  final List<List<dynamic>> rows;
  try {
    rows = _csvConverter.convert(text, fieldDelimiter: ';');
  } on FormatException {
    throw const FormatException(
      'Confira as aspas e separadores do CSV do ARQ.',
    );
  }
  return (entries: const [], arq: decodeArqRows(rows, account, profile));
}

List<Entry> decodeCsv(List<int> bytes, String account) =>
    _decodeStandardCsv(_csvText(bytes), account);

String _csvText(List<int> bytes) {
  if (bytes.isEmpty || bytes.length > maxImportBytes || bytes.contains(0)) {
    throw const FormatException(
      'Arquivo CSV vazio, inválido ou maior que 2 MB.',
    );
  }
  final raw = utf8.decode(bytes, allowMalformed: false);
  return (raw.startsWith('\uFEFF') ? raw.substring(1) : raw)
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
}

List<Entry> _decodeStandardCsv(String text, String account) {
  final firstBreak = text.indexOf('\n');
  final header = firstBreak < 0 ? text : text.substring(0, firstBreak);
  final formats = <(String, Map<String, int>)>[];
  for (final delimiter in [';', ',']) {
    final List<List<dynamic>> cells;
    try {
      cells = _csvConverter.convert(header, fieldDelimiter: delimiter);
    } on FormatException {
      continue;
    }
    if (cells.isEmpty) continue;
    final columns = statementColumns(
      cells.single.map((value) => value.toString()).toList().asMap().entries,
    );
    if (columns != null) formats.add((delimiter, columns));
  }
  if (formats.length != 1) {
    throw const FormatException(
      'Use um CSV com Data, Descrição e Valor, ou com Débito e Crédito.',
    );
  }
  final (delimiter, columns) = formats.single;
  final List<List<dynamic>> values;
  try {
    values = _csvConverter.convert(text, fieldDelimiter: delimiter);
  } on FormatException {
    throw const FormatException('Confira as aspas e separadores do CSV.');
  }
  if (values.length <= 1 || values.length > maxImportRows + 1) {
    throw const FormatException('O CSV deve conter de 1 a 3.000 lançamentos.');
  }
  final result = StatementRows(account);
  for (var i = 1; i < values.length; i++) {
    final row = values[i];
    if (row.every((value) => value.toString().trim().isEmpty)) continue;
    String cell(String column) => row[columns[column]!].toString().trim();
    try {
      if (row.length != values.first.length) {
        throw const FormatException('Colunas inválidas.');
      }
      final cents = columns.containsKey('amount')
          ? statementAmount(cell('amount'))
          : statementDebitCredit(cell('debit'), cell('credit'));
      if (cents == 0) throw const FormatException('Valor zerado.');
      result.add(
        statementDate(cell('date')),
        cents,
        cell('detail'),
        preserveSpacing: true,
      );
    } on FormatException {
      throw FormatException(
        'Linha ${i + 1} inválida. Confira data, valor e descrição.',
      );
    }
  }
  if (result.entries.isEmpty) {
    throw const FormatException('O CSV não contém lançamentos.');
  }
  return result.entries;
}

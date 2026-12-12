import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'import_csv.dart';
import 'ledger.dart';

Future<List<Entry>> readOfx(List<int> bytes, Account account) =>
    Isolate.run(() => decodeOfx(bytes, account));

List<Entry> decodeOfx(List<int> bytes, Account account) {
  if (bytes.isEmpty || bytes.length > maxImportBytes || bytes.contains(0)) {
    throw const FormatException(
      'Arquivo OFX vazio, inválido ou maior que 2 MB.',
    );
  }
  String raw;
  try {
    raw = utf8.decode(bytes);
  } on FormatException {
    // Many Brazilian institutions still encode legacy OFX in ISO-8859-1.
    raw = latin1.decode(bytes);
  }
  raw = raw.replaceFirst('\uFEFF', '');
  if (raw.toUpperCase().contains('<!DOCTYPE') ||
      raw.toUpperCase().contains('<!ENTITY')) {
    throw const FormatException('O OFX contém declarações XML não permitidas.');
  }
  final begin = RegExp(r'<OFX\s*>', caseSensitive: false).firstMatch(raw);
  if (begin == null ||
      begin.start > 1024 ||
      !RegExp(r'</OFX>\s*$', caseSensitive: false).hasMatch(raw)) {
    throw const FormatException('Estrutura OFX inválida.');
  }
  final content = raw.substring(begin.start).trim();
  if (!content.toUpperCase().contains('<BANKMSGSRSV1>') ||
      content.toUpperCase().contains('<CREDITCARDMSGSRSV1>')) {
    throw const FormatException('Importe um extrato de conta corrente em OFX.');
  }
  final financial = <Map<String, String>>[];
  if (raw.trimLeft().startsWith('<?xml')) {
    final document = XmlDocument.parse(content);
    if (document
                .findAllElements('CURDEF')
                .map((e) => e.innerText.trim())
                .toSet()
                .singleOrNull !=
            'BRL' ||
        document.findAllElements('STMTTRNRS').length != 1) {
      throw const FormatException(
        'Selecione um extrato em reais de uma única conta.',
      );
    }
    for (final row in document.findAllElements('STMTTRN')) {
      final values = <String, String>{};
      for (final cell in row.children.whereType<XmlElement>()) {
        if (cell.childElements.isNotEmpty) {
          throw const FormatException('Estrutura de transação OFX inválida.');
        }
        if (values.containsKey(cell.name.local)) {
          throw const FormatException('Campo OFX repetido.');
        }
        values[cell.name.local] = cell.innerText.trim();
      }
      financial.add(values);
      if (financial.length > maxImportRows) {
        throw const FormatException('O OFX excede 3.000 lançamentos.');
      }
    }
  } else {
    String? field(String block, String name) {
      final matches = RegExp(
        '<$name>[ \t]*([^<\r\n]+)',
        caseSensitive: false,
      ).allMatches(block).toList();
      if (matches.length > 1) {
        throw const FormatException('Campo OFX repetido.');
      }
      return matches.firstOrNull?.group(1)?.trim();
    }

    if (field(content, 'CURDEF') != 'BRL' ||
        RegExp(
              r'<STMTTRNRS>',
              caseSensitive: false,
            ).allMatches(content).length !=
            1) {
      throw const FormatException(
        'Selecione um extrato em reais de uma única conta.',
      );
    }
    final rows = RegExp(
      r'<STMTTRN>([\s\S]*?)</STMTTRN>',
      caseSensitive: false,
    ).allMatches(content);
    if (rows.length !=
        RegExp(r'<STMTTRN>', caseSensitive: false).allMatches(content).length) {
      throw const FormatException('Transação OFX incompleta.');
    }
    for (final row in rows) {
      if (financial.length >= maxImportRows) {
        throw const FormatException('O OFX excede 3.000 lançamentos.');
      }
      final block = row.group(1)!;
      financial.add({
        for (final name in ['DTPOSTED', 'TRNAMT', 'FITID', 'NAME', 'MEMO'])
          name: field(block, name) ?? '',
      });
    }
  }
  if (financial.isEmpty) {
    throw const FormatException('O OFX não contém lançamentos.');
  }
  final ids = <String>{};
  return financial.map((row) {
    final date = row['DTPOSTED'] ?? '';
    final value = row['TRNAMT'] ?? '';
    final fit = row['FITID'] ?? '';
    if (!RegExp(r'^\d{8}').hasMatch(date) ||
        value.isEmpty ||
        fit.isEmpty ||
        fit.length > 160) {
      throw const FormatException('Data, valor ou identificador OFX inválido.');
    }
    if (!ids.add(fit)) {
      throw const FormatException(
        'O OFX contém um identificador de transação repetido.',
      );
    }
    final debit = value.startsWith('-');
    final amount = decimalUnits(
      debit || value.startsWith('+') ? value.substring(1) : value,
      2,
    );
    final day =
        '${date.substring(0, 4)}-${date.substring(4, 6)}-${date.substring(6, 8)}';
    final memo = row['NAME']?.isNotEmpty == true
        ? row['NAME']!
        : row['MEMO'] ?? '';
    final identifier = sha256
        .convert(utf8.encode(jsonEncode(['ofx-v1', account.name, fit])))
        .toString()
        .substring(0, 32);
    return Entry(
      id: identifier,
      date: day,
      type: debit ? Movement.expense : Movement.income,
      payment: Payment.pix,
      account: account,
      currency: Money.brl,
      center: CostCenter.personal,
      amount: amount,
      fx: 1000000,
      description: memo,
    );
  }).toList();
}

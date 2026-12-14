import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'ledger.dart';
import 'statement_rows.dart';

const maxPdfBytes = 10 * 1024 * 1024;
const _maxPdfText = 500000;

Future<List<Entry>> readPdf(List<int> bytes, String account) async {
  await Isolate.run(() => inspectStatementPdf(bytes));
  await pdfrxFlutterInitialize();
  final document = await PdfDocument.openData(
    Uint8List.fromList(bytes),
    sourceName: 'statement',
  );
  final pages = <String>[];
  var length = 0;
  try {
    if (document.pages.length > 64) {
      throw const FormatException('O PDF excede 64 páginas.');
    }
    for (final page in document.pages) {
      final text = await page.loadSearchText(ensureLoaded: true) ?? '';
      length += text.length;
      if (length > _maxPdfText) {
        throw const FormatException('O PDF excede o limite de texto.');
      }
      pages.add(text);
    }
  } finally {
    await document.dispose();
  }
  return Isolate.run(() => decodeStatementPdfText(pages, account));
}

void inspectStatementPdf(List<int> bytes) {
  if (bytes.length < 16 || bytes.length > maxPdfBytes) {
    throw const FormatException('Escolha um PDF de até 10 MB.');
  }
  final raw = latin1.decode(bytes);
  if (!raw.startsWith('%PDF-') || !RegExp(r'%%EOF\s*$').hasMatch(raw)) {
    throw const FormatException('O arquivo não é um PDF válido.');
  }
  final names = raw.replaceAllMapped(
    RegExp(r'#([0-9a-fA-F]{2})'),
    (match) => String.fromCharCode(int.parse(match[1]!, radix: 16)),
  );
  if (RegExp(
    r'/(?:JavaScript|JS|Launch|EmbeddedFiles?|RichMedia|XFA|AA|OpenAction|Encrypt)\b',
    caseSensitive: false,
  ).hasMatch(names)) {
    throw const FormatException(
      'Use um PDF de extrato sem senha, anexos ou ações incorporadas.',
    );
  }
}

List<Entry> decodeStatementPdfText(List<String> pages, String account) {
  final result = StatementRows(account);
  final dates = RegExp(
    r'(?<!\d)[0-3]?\d[./-][01]?\d[./-]((?:19|20)\d\d)(?!\d)',
  );
  final years = pages
      .expand((page) => dates.allMatches(page).map((match) => match[1]!))
      .toSet();
  final year = years.length == 1 ? years.first : null;
  final prefix = RegExp(
    r'^(\d{4}-\d{2}-\d{2}|\d{1,2}[./-]\d{1,2}(?:[./-](?:\d{4}|\d{2}))?)\s+(.+)$',
  );
  final money = RegExp(
    r'(?:^|\s)([+−-]?\s*(?:R\$\s*)?\(?[0-9][0-9.,]*[,.][0-9]{2}\)?(?:\s*[CD+−-])?)\s*$',
    caseSensitive: false,
  );
  final summary = RegExp(
    r'^(saldo (anterior|inicial|final|do dia|disponivel|atual)|totais?|total de (entradas|saidas|lancamentos))\b',
  );
  final foreignCurrency = RegExp(
    r'(?:^|\s)(?:USD|EUR|US\s*\$|€)\s*$',
    caseSensitive: false,
  );
  final foreignHeader = RegExp(r'\bvalor\s+(?:usd|eur|dolar(?:es)?|euros?)\b');
  var hasText = false;
  var trailingBalance = false;
  for (final page in pages) {
    for (final raw in const LineSplitter().convert(page)) {
      final line = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (line.isEmpty) continue;
      hasText = true;
      final row = prefix.firstMatch(line);
      if (row == null) {
        final label = statementLabel(line);
        if (RegExp(r'\bdata\b.*\bvalor\b').hasMatch(label)) {
          if (foreignHeader.hasMatch(label)) {
            throw const FormatException('Use um extrato em reais.');
          }
          trailingBalance = RegExp(r'\bvalor\b.*\bsaldo\b').hasMatch(label);
        }
        continue;
      }
      final tail = row[2]!;
      if (summary.hasMatch(statementLabel(tail))) continue;
      var amount = money.firstMatch(tail);
      var detail = amount == null ? '' : tail.substring(0, amount.start).trim();
      if (trailingBalance && amount != null) {
        amount = money.firstMatch(detail);
        detail = amount == null ? '' : detail.substring(0, amount.start).trim();
      }
      if (amount == null || detail.isEmpty || money.hasMatch(detail)) {
        throw const FormatException(
          'O formato do extrato PDF é ambíguo. Use o XLSX, CSV ou OFX do banco.',
        );
      }
      if (foreignCurrency.hasMatch(detail)) {
        throw const FormatException('Use um extrato em reais.');
      }
      result.add(
        statementDate(row[1]!, year: year),
        statementAmount(amount[1]!),
        detail,
      );
    }
  }
  if (!hasText) {
    throw const FormatException(
      'O PDF precisa ter texto selecionável. Arquivos escaneados não são lidos.',
    );
  }
  if (result.entries.isEmpty) {
    throw const FormatException(
      'O PDF não contém linhas reconhecíveis de data, descrição e valor.',
    );
  }
  return result.entries;
}

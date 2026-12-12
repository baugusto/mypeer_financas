import 'dart:convert';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import 'import_csv.dart';
import 'ledger.dart';
import 'statement_rows.dart';

const maxXlsxBytes = 8 * 1024 * 1024;
const _maxXmlBytes = 5 * 1024 * 1024;

Future<List<Entry>> readXlsx(List<int> bytes, String account) =>
    Isolate.run(() => decodeXlsx(bytes, account));

List<Entry> decodeXlsx(List<int> bytes, String account) {
  if (bytes.length < 22 ||
      bytes.length > maxXlsxBytes ||
      bytes[0] != 0x50 ||
      bytes[1] != 0x4b ||
      bytes[2] != 3 ||
      bytes[3] != 4) {
    throw const FormatException('Escolha um XLSX de até 8 MB, sem senha.');
  }
  try {
    final files = _XlsxParts(bytes);
    final types = files.xml('[Content_Types].xml');
    final workbookType = types
        .findAllElements('Override')
        .any(
          (item) =>
              item.getAttribute('PartName') == '/xl/workbook.xml' &&
              item.getAttribute('ContentType') == 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml',
        );
    if (!workbookType) {
      throw const FormatException('Formato de planilha XLSX não reconhecido.');
    }
    final workbook = files.xml('xl/workbook.xml');
    final epoch = workbook
        .findAllElements('workbookPr')
        .firstOrNull
        ?.getAttribute('date1904');
    final relations = files.xml('xl/_rels/workbook.xml.rels');
    final sheets = <String, String>{};
    for (final relation in relations.findAllElements('Relationship')) {
      if (relation.getAttribute('Type')?.endsWith('/worksheet') != true) {
        continue;
      }
      final id = relation.getAttribute('Id');
      final target = relation.getAttribute('Target');
      if (id == null || target == null || sheets.containsKey(id)) {
        throw const FormatException('Referência de aba inválida.');
      }
      final path = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      if (!RegExp(r'^xl/worksheets/[\w.-]+\.xml$').hasMatch(path)) {
        throw const FormatException('Referência de aba inválida.');
      }
      sheets[id] = path;
    }
    final shared = files.paths.contains('xl/sharedStrings.xml')
        ? files
              .xml('xl/sharedStrings.xml')
              .findAllElements('si')
              .map(_cellText)
              .toList()
        : const <String>[];
    List<Entry>? result;
    for (final sheet in workbook.findAllElements('sheet')) {
      final id = sheet.attributes
          .where((item) => item.name.local == 'id')
          .firstOrNull
          ?.value;
      final path = sheets[id];
      if (path == null) continue;
      final records = _readSheet(
        files.xml(path),
        shared,
        epoch == '1' || epoch == 'true',
        account,
      );
      if (records == null || records.isEmpty) continue;
      if (result != null) {
        throw const FormatException(
          'Há mais de uma aba de extrato. Envie uma aba por arquivo.',
        );
      }
      result = records;
    }
    if (result == null) {
      throw const FormatException(
        'Use uma aba com Data, Descrição e Valor, ou Débito e Crédito.',
      );
    }
    return result;
  } on ArchiveException {
    throw const FormatException(
      'A estrutura do XLSX está danificada ou não é permitida.',
    );
  } on XmlException {
    throw const FormatException('O XLSX contém XML inválido.');
  }
}

class _XlsxParts {
  _XlsxParts(List<int> bytes) {
    final directory = ZipDirectory();
    final names = <String>{};
    var total = 0;
    for (final entry in directory.headers(
      InputMemoryStream(bytes),
      verify: true,
    )) {
      final path = entry.filename;
      final lower = path.toLowerCase();
      final unixType = (entry.externalFileAttributes >> 16) & 0xf000;
      total += entry.uncompressedSize;
      if (names.length >= 128 ||
          !names.add(lower) ||
          !RegExp(r'^[A-Za-z0-9_./\[\]-]+$').hasMatch(path) ||
          path.startsWith('/') ||
          path.split('/').any((part) => part == '.' || part == '..') ||
          entry.generalPurposeBitFlag & 1 != 0 ||
          entry.diskNumberStart != 0 ||
          unixType == 0xa000 ||
          !{0, 8}.contains(entry.compressionMethod) ||
          entry.uncompressedSize < 0 ||
          entry.uncompressedSize > _maxXmlBytes ||
          total > 20 * 1024 * 1024 ||
          lower.endsWith('.bin') ||
          lower.contains('externallinks/') ||
          lower.contains('embeddings/') ||
          lower.contains('activex/') ||
          lower.contains('macrosheets/')) {
        throw const FormatException(
          'O XLSX excede os limites ou contém conteúdo não permitido.',
        );
      }
      _parts[path] = entry;
    }
    for (final path in _parts.keys.where((item) => item.endsWith('.rels'))) {
      if (xml(path)
          .findAllElements('Relationship')
          .any(
            (item) =>
                item.getAttribute('TargetMode')?.toLowerCase() == 'external',
          )) {
        throw const FormatException(
          'Remova as referências externas antes de importar o XLSX.',
        );
      }
    }
  }

  final _parts = <String, ZipFileHeader>{};
  final _documents = <String, XmlDocument>{};
  Iterable<String> get paths => _parts.keys;

  XmlDocument xml(String path) => _documents.putIfAbsent(path, () {
    final part = _parts[path];
    final file = part?.file;
    if (file == null ||
        file.filename != path ||
        file.uncompressedSize != part!.uncompressedSize ||
        file.flags & 1 != 0) {
      throw const FormatException('Parte inválida ou ausente no XLSX.');
    }
    file.verify = true;
    file.throwOnError = true;
    final raw = utf8.decode(file.getStream().toUint8List());
    var depth = 0, events = 0;
    for (final event in parseEvents(raw, validateNesting: true)) {
      if (event is XmlDoctypeEvent ||
          event is XmlProcessingEvent ||
          ++events > 200000) {
        throw const FormatException('XML não permitido no XLSX.');
      }
      if (event is XmlStartElementEvent && !event.isSelfClosing) depth++;
      if (event is XmlEndElementEvent) depth--;
      if (depth > 32) {
        throw const FormatException('Estrutura XLSX complexa demais.');
      }
    }
    return XmlDocument.parse(raw);
  });
}

String _cellText(XmlNode element) => element
    .findAllElements('t')
    .where((node) => node.parentElement?.name.local != 'rPh')
    .map((node) => node.innerText)
    .join();

typedef _Cell = ({String value, bool numeric, bool formula});

List<Entry>? _readSheet(
  XmlDocument sheet,
  List<String> shared,
  bool epoch1904,
  String account,
) {
  final result = StatementRows(account);
  Map<String, int>? headers;
  var index = 0;
  for (final row in sheet.findAllElements('row')) {
    if (++index > maxImportRows + 100) {
      throw const FormatException('A aba excede o limite de linhas.');
    }
    final cells = <int, _Cell>{};
    var column = -1;
    for (final cell in row.findElements('c')) {
      final reference = cell.getAttribute('r');
      if (reference == null) {
        column++;
      } else {
        final address = RegExp(r'^([A-Z]{1,3})[1-9][0-9]{0,6}$')
            .firstMatch(reference);
        if (address == null) {
          throw const FormatException('Referência de célula inválida.');
        }
        column =
            address[1]!.codeUnits.fold(
              0,
              (index, char) => index * 26 + char - 64,
            ) -
            1;
      }
      if (column >= 256 || cells.containsKey(column)) {
        throw const FormatException(
          'A aba excede o limite de colunas ou contém célula repetida.',
        );
      }
      final type = cell.getAttribute('t');
      final raw = cell.getElement('v')?.innerText ?? '';
      var value = raw;
      if (type == 's') {
        final offset = int.tryParse(raw);
        if (offset == null || offset < 0 || offset >= shared.length) {
          throw const FormatException('Texto de célula inválido.');
        }
        value = shared[offset];
      } else if (type == 'inlineStr') {
        value = _cellText(cell);
      }
      cells[column] = (
        value: value.trim(),
        numeric: type == null || type == 'n',
        formula: cell.getElement('f') != null,
      );
    }
    if (headers == null) {
      final found = <String, int>{};
      for (final cell in cells.entries) {
        final name = switch (statementLabel(cell.value.value)) {
          'data' ||
          'data do lancamento' ||
          'data da transacao' ||
          'date' => 'date',
          'descricao' ||
          'historico' ||
          'lancamento' ||
          'movimentacao' ||
          'description' => 'detail',
          'valor' ||
          'valor r' ||
          'valor brl' ||
          'valor do lancamento' ||
          'amount' => 'amount',
          'credito' || 'credito r' || 'entrada' => 'credit',
          'debito' || 'debito r' || 'saida' => 'debit',
          _ => null,
        };
        if (name != null) found.putIfAbsent(name, () => cell.key);
      }
      if (found.containsKey('date') &&
          found.containsKey('detail') &&
          (found.containsKey('amount') ||
              (found.containsKey('credit') && found.containsKey('debit')))) {
        headers = found;
      }
      continue;
    }
    if (cells.values.every((cell) => cell.value.isEmpty && !cell.formula)) {
      continue;
    }
    final detail = cells[headers['detail']]?.value ?? '';
    if (RegExp(
      r'^(saldo (anterior|inicial|final|do dia)|total( geral| de lancamentos)?)$',
    ).hasMatch(statementLabel(detail))) {
      continue;
    }
    final day = cells[headers['date']];
    if (day == null ||
        day.value.isEmpty ||
        headers.values.any((column) => cells[column]?.formula == true)) {
      throw FormatException(
        'Linha $index do XLSX inválida. Use datas e valores sem fórmulas.',
      );
    }
    final date =
        day.numeric && RegExp(r'^\d{1,6}(?:\.\d+)?$').hasMatch(day.value)
        ? _excelDay(int.parse(day.value.split('.').first), epoch1904)
        : statementDate(day.value.split('T').first);
    final amount = cells[headers['amount']]?.value;
    if (headers.containsKey('amount') && (amount == null || amount.isEmpty)) {
      throw FormatException('Informe o valor na linha $index do XLSX.');
    }
    final credit = cells[headers['credit']]?.value ?? '';
    final debit = cells[headers['debit']]?.value ?? '';
    final creditCents = credit.isEmpty ? 0 : statementAmount(credit).abs();
    final debitCents = debit.isEmpty ? 0 : statementAmount(debit).abs();
    if (amount == null && creditCents != 0 && debitCents != 0) {
      throw FormatException(
        'Débito e crédito preenchidos na linha $index do XLSX.',
      );
    }
    result.add(
      date,
      amount == null ? creditCents - debitCents : statementAmount(amount),
      detail,
    );
  }
  return headers == null ? null : result.entries;
}

String _excelDay(int serial, bool epoch1904) {
  if (serial > 109574 || (!epoch1904 && (serial < 1 || serial == 60))) {
    throw const FormatException('Data numérica inválida no XLSX.');
  }
  final epoch = epoch1904
      ? DateTime.utc(1904)
      : DateTime.utc(1899, 12, serial < 60 ? 31 : 30);
  return dayKey(epoch.add(Duration(days: serial)));
}

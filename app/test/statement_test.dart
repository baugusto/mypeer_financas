import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:financas/import_csv.dart';
import 'package:financas/import_pdf.dart';
import 'package:financas/import_xlsx.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

List<int> workbook({bool formula = false, bool external = false}) {
  final entries = {
    '[Content_Types].xml':
        '<Types><Override PartName="/xl/workbook.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/></Types>',
    'xl/workbook.xml':
        '<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets><sheet name="Extrato" sheetId="1" r:id="rId1"/></sheets></workbook>',
    'xl/_rels/workbook.xml.rels':
        '<Relationships><Relationship Id="rId1" Type="office/worksheet" Target="worksheets/sheet1.xml"/>'
        '${external ? '<Relationship Id="rId2" Type="office/hyperlink" Target="https://example.invalid" TargetMode="External"/>' : ''}</Relationships>',
    'xl/sharedStrings.xml': '<sst><si><t>Data</t></si><si><t>Descrição</t></si><si><t>Valor (R\$)</t></si></sst>',
    'xl/worksheets/sheet1.xml':
        '<worksheet><sheetData>'
        '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c></row>'
        '<row r="2"><c r="A2"><v>46377</v></c><c r="B2" t="inlineStr"><is><t>Mercado</t></is></c>'
        '<c r="C2">${formula ? '<f>10+2</f>' : ''}<v>-1234.5</v></c></row>'
        '</sheetData></worksheet>',
  };
  final archive = Archive();
  for (final item in entries.entries) {
    archive.addFile(ArchiveFile.bytes(item.key, utf8.encode(item.value)));
  }
  return ZipEncoder().encode(archive);
}

List<int> textPdf() {
  const stream =
      'BT /F1 11 Tf 14 TL 35 780 Td (Data Historico Valor) Tj T* '
      '(21/12/2026 Mercado -1.234,50) Tj ET';
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final pdf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  final parts = [
    ...objects,
    '<< /Length ${stream.length} >>\nstream\n$stream\nendstream',
  ];
  for (var index = 0; index < parts.length; index++) {
    offsets.add(pdf.length);
    pdf.writeln('${index + 1} 0 obj\n${parts[index]}\nendobj');
  }
  final xref = pdf.length;
  pdf.writeln('xref\n0 ${offsets.length + 1}\n0000000000 65535 f ');
  for (final position in offsets) {
    pdf.writeln('${position.toString().padLeft(10, '0')} 00000 n ');
  }
  pdf.writeln(
    'trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF',
  );
  return ascii.encode(pdf.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('CSV aceita ordem variável, aspas, BOM e colunas de débito e crédito', () {
    final entries = decodeCsv(
      utf8.encode(
        '\uFEFF"Histórico","Crédito","Data do lançamento","Débito","Saldo"\r\n'
        '"Mercado, bairro",,21/12/2026,"1.234,50","500,00"\r\n'
        'Salário,"3.000,00",22/12/2026,,"3.500,00"\r\n',
      ),
      'itau',
    );
    expect(entries.map((row) => row.cashDelta), [-123450, 300000]);
    expect(entries.first.description, 'Mercado, bairro');
    expect(entries.last.date, '2026-12-22');
    expect(
      () => decodeCsv(
        utf8.encode('Data;Descrição;Débito;Crédito\n21/12/2026;Ambíguo;20;10'),
        'itau',
      ),
      throwsFormatException,
    );
    expect(
      () => decodeCsv(
        utf8.encode('Data,Valor,Descrição\n21/12/2026,-10,50,Valor sem aspas'),
        'itau',
      ),
      throwsFormatException,
    );
    expect(
      () => decodeCsv(
        utf8.encode(
          'Data;Data da transação;Descrição;Valor\n21/12/2026;22/12/2026;Ambíguo;20',
        ),
        'itau',
      ),
      throwsFormatException,
    );
  });

  test('CSV já importado mantém o identificador e o espaçamento originais', () {
    final result = decodeCsv(
      utf8.encode('data;valor;descricao\n21/12/2026;-1234,50;Mercado  Bairro'),
      'itau',
    );
    expect(result.single.id, 'b1887b212ff6e8d808561400ce2d0938');
    expect(result.single.description, 'Mercado  Bairro');
  });

  test('PDFium extrai e importa um PDF de texto completo', () async {
    final cache = await Directory.systemTemp.createTemp('fin_pdf_test');
    final previous = Pdfrx.cacheDirectoryPath;
    Pdfrx.cacheDirectoryPath = cache.path;
    addTearDown(() async {
      Pdfrx.cacheDirectoryPath = previous;
      await cache.delete(recursive: true);
    });
    final items = await readPdf(textPdf(), 'itau');
    expect(items.single.date, '2026-12-21');
    expect(items.single.cashDelta, -123450);
    expect(items.single.description, 'Mercado');
  });

  test(
    'XLSX lê datas seriais e compartilha deduplicação com CSV equivalente',
    () {
      final items = decodeXlsx(workbook(), 'itau');
      expect(items.single.date, '2026-12-21');
      expect(items.single.cashDelta, -123450);
      expect(items.single.description, 'Mercado');
      final csv = decodeCsv(
        utf8.encode('data;valor;descricao\n21/12/2026;-1234,50;Mercado'),
        'itau',
      );
      expect(items.single.id, csv.single.id);
    },
  );

  test('XLSX bloqueia fórmulas nas linhas e relacionamentos externos', () {
    expect(
      () => decodeXlsx(workbook(formula: true), 'itau'),
      throwsFormatException,
    );
    expect(
      () => decodeXlsx(workbook(external: true), 'itau'),
      throwsFormatException,
    );
  });

  test('PDF distingue o valor da movimentação do saldo exibido na linha', () {
    final items = decodeStatementPdfText([
      'Período 01/12/2026 a 31/12/2026\nData Histórico Valor Saldo\n'
          '19/12 Saldo anterior 800,00\n20/12 Mercado 1.234,50 D -434,50\n'
          '21/12 Pagamento recebido 2.500,00 C 2.065,50',
    ], 'itau');
    expect(items.map((item) => item.cashDelta), [-123450, 250000]);
    expect(items.first.date, '2026-12-20');
    expect(items.last.description, 'Pagamento recebido');
    expect(() => decodeStatementPdfText([''], 'itau'), throwsFormatException);
    expect(
      () =>
          inspectStatementPdf(utf8.encode('%PDF-1.7\n/OpenAction null\n%%EOF')),
      throwsFormatException,
    );
  });

  test('PDF com moeda explícita diferente de BRL é recusado', () {
    expect(
      () => decodeStatementPdfText([
        'Data Histórico Valor (USD)\n21/12/2026 Compra 10,50',
      ], 'itau'),
      throwsFormatException,
    );
    expect(
      () => decodeStatementPdfText([
        'Data Histórico Valor\n21/12/2026 Compra EUR 10,50',
      ], 'itau'),
      throwsFormatException,
    );
  });
}

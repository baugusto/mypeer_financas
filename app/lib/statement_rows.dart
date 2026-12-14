import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'ledger.dart';

const maxImportBytes = 2 * 1024 * 1024;
const maxImportRows = 3000;

String statementLabel(String text) {
  const accents = {
    'á': 'a',
    'à': 'a',
    'ã': 'a',
    'â': 'a',
    'é': 'e',
    'ê': 'e',
    'í': 'i',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ú': 'u',
    'ç': 'c',
  };
  return text
      .toLowerCase()
      .split('')
      .map((letter) => accents[letter] ?? letter)
      .join()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();
}

Map<String, int>? statementColumns(Iterable<MapEntry<int, String>> cells) {
  final columns = <String, int>{};
  var duplicated = false;
  for (final cell in cells) {
    final column = switch (statementLabel(cell.value)) {
      'data' || 'data do lancamento' || 'data da transacao' || 'date' => 'date',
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
    if (column == null) continue;
    duplicated |= columns.containsKey(column);
    columns[column] = cell.key;
  }
  if (!columns.containsKey('date') ||
      !columns.containsKey('detail') ||
      !(columns.containsKey('amount') ||
          (columns.containsKey('debit') && columns.containsKey('credit')))) {
    return null;
  }
  if (duplicated) {
    throw const FormatException(
      'O extrato contém colunas de mesmo significado.',
    );
  }
  return columns;
}

String statementDate(String raw, {String? year}) {
  final text = raw.trim();
  final parts = RegExp(r'^(\d{1,2})[./-](\d{1,2})(?:[./-](\d{2}|\d{4}))?$')
      .firstMatch(text);
  if (parts == null) return dayKey(exactDay(text));
  final supplied = parts[3] ?? year;
  if (supplied == null) {
    throw const FormatException(
      'O extrato deve informar o ano das transações.',
    );
  }
  final full = supplied.length == 2 ? '20$supplied' : supplied;
  return dayKey(
    exactDay('$full-${parts[2]!.padLeft(2, '0')}-${parts[1]!.padLeft(2, '0')}'),
  );
}

int statementAmount(String raw) {
  var value = raw
      .toUpperCase()
      .replaceAll(r'R$', '')
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('−', '-');
  var sign = 0;
  if (value.startsWith('(') && value.endsWith(')')) {
    sign = -1;
    value = value.substring(1, value.length - 1);
  }
  if (value.isNotEmpty && '+-'.contains(value[0])) {
    if (sign != 0) throw const FormatException('Sinal do valor inválido.');
    sign = value.startsWith('-') ? -1 : 1;
    value = value.substring(1);
  }
  if (value.isNotEmpty && 'CD+-'.contains(value[value.length - 1])) {
    final suffix = value[value.length - 1];
    final suffixSign = suffix == 'D' || suffix == '-' ? -1 : 1;
    if (sign != 0 && sign != suffixSign) {
      throw const FormatException('Sinal do valor ambíguo.');
    }
    sign = suffixSign;
    value = value.substring(0, value.length - 1);
  }
  if (RegExp(r'^\d{1,3}(?:\.\d{3})+(?:,\d{1,2})?$').hasMatch(value)) {
    value = value.replaceAll('.', '');
  } else if (RegExp(r'^\d{1,3}(?:,\d{3})+\.\d{1,2}$').hasMatch(value)) {
    value = value.replaceAll(',', '');
  }
  final cents = decimalUnits(value, 2);
  return sign < 0 ? -cents : cents;
}

int statementDebitCredit(String debit, String credit) {
  final debitCents = debit.isEmpty ? 0 : statementAmount(debit).abs();
  final creditCents = credit.isEmpty ? 0 : statementAmount(credit).abs();
  if (debitCents != 0 && creditCents != 0) {
    throw const FormatException('Débito e crédito preenchidos na mesma linha.');
  }
  return creditCents - debitCents;
}

class StatementRows {
  StatementRows(this.account);

  final String account;
  final entries = <Entry>[];
  final _occurrences = <String, int>{};

  void add(
    String date,
    int cents,
    String description, {
    bool preserveSpacing = false,
  }) {
    if (cents == 0) return;
    if (entries.length >= maxImportRows) {
      throw const FormatException('O extrato excede 3.000 lançamentos.');
    }
    final detail = preserveSpacing
        ? description.trim()
        : description.trim().replaceAll(RegExp(r'\s+'), ' ');
    final signature = jsonEncode([account, date, cents, detail]);
    final number = _occurrences.update(
      signature,
      (value) => value + 1,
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
        type: cents < 0 ? Movement.expense : Movement.income,
        payment: Payment.pix,
        account: account,
        currency: Money.brl,
        center: CostCenter.personal,
        amount: cents.abs(),
        fx: 1000000,
        description: detail,
      ),
    );
  }
}

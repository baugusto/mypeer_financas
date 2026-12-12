import 'dart:math';

import 'package:intl/intl.dart';

enum Movement { income, expense, settlement }

enum Payment { pix, card, voucher }

enum Money { brl, eur, usd }

enum Account { itau, nubank, arq, picpay, wize }

enum CostCenter { personal, business }

extension Labels on Enum {
  String get label => switch (this) {
    Movement.income => 'Entrada',
    Movement.expense => 'Saída',
    Movement.settlement => 'Pagamento de fatura',
    Payment.pix => 'Pix',
    Payment.card => 'Cartão',
    Payment.voucher => 'Voucher',
    Money.brl => 'BRL',
    Money.eur => 'EUR',
    Money.usd => 'USD',
    Account.itau => 'Itaú',
    Account.nubank => 'Nubank',
    Account.arq => 'ARQ',
    Account.picpay => 'PicPay',
    Account.wize => 'Wize',
    CostCenter.personal => 'Pessoal',
    CostCenter.business => 'Empresa',
    _ => name,
  };
}

const maxAmount = 99999999999;
const maxDescription = 240;

String dayKey(DateTime date) => DateFormat('yyyy-MM-dd').format(date);
String monthKey(DateTime date) => DateFormat('yyyy-MM').format(date);
String brl(int cents) =>
    NumberFormat.currency(locale: 'pt_BR', symbol: r'R$').format(cents / 100);

DateTime exactDay(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw const FormatException('Data inválida.');
  }
  final date = DateTime.tryParse(value);
  if (date == null || date.year < 1900 || dayKey(date) != value) {
    throw const FormatException('Data inválida.');
  }
  return date;
}

int decimalUnits(String input, int scale) {
  final text = input.trim();
  if (!RegExp(
    '^[0-9]{1,9}(?:[,.][0-9]{1,$scale})?'
    r'$',
  ).hasMatch(text)) {
    throw const FormatException('Informe um valor sem separador de milhares.');
  }
  final parts = text.replaceAll(',', '.').split('.');
  final base = List.filled(scale, '0').join();
  return int.parse(
    parts.first + (parts.length == 2 ? parts.last.padRight(scale, '0') : base),
  );
}

String randomId() {
  final source = Random.secure();
  return List.generate(
    16,
    (_) => source.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class Entry {
  Entry({
    required this.id,
    required this.date,
    required this.type,
    required this.payment,
    required this.account,
    required this.currency,
    required this.center,
    required this.amount,
    required this.fx,
    required String description,
    this.invoice,
    this.installments = 1,
  }) : description = description.trim() {
    exactDay(date);
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
        amount < 1 ||
        amount > maxAmount ||
        fx < 1 ||
        fx > 1000000000 ||
        (currency == Money.brl && fx != 1000000) ||
        this.description.runes.length > maxDescription ||
        RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]')
            .hasMatch(this.description) ||
        installments < 1 ||
        installments > 48 ||
        (installments > 1 &&
            (payment != Payment.card || type != Movement.expense)) ||
        ((payment == Payment.card || type == Movement.settlement) !=
            (invoice != null)) ||
        (type == Movement.settlement &&
            (payment != Payment.pix || currency != Money.brl))) {
      throw const FormatException('Dados do lançamento inválidos.');
    }
    if (invoice != null) {
      if (invoice!.length != 7) throw const FormatException('Fatura inválida.');
      exactDay('$invoice-01');
    }
    if (amountBrl < installments) {
      throw const FormatException(
        'O valor em reais é insuficiente para as parcelas.',
      );
    }
  }

  final String id, date, description;
  final String? invoice;
  final Movement type;
  final Payment payment;
  final Money currency;
  final Account account;
  final CostCenter center;
  final int amount, fx, installments;

  int get amountBrl =>
      ((BigInt.from(amount) * BigInt.from(fx) + BigInt.from(500000)) ~/
              BigInt.from(1000000))
          .toInt();

  int get cashDelta => payment != Payment.pix
      ? 0
      : type == Movement.income
      ? amountBrl
      : -amountBrl;

  int invoiceDelta(String month) {
    if (payment != Payment.card || invoice == null) return 0;
    final first = exactDay('$invoice-01');
    final selected = exactDay('$month-01');
    final index =
        (selected.year - first.year) * 12 + selected.month - first.month;
    if (index < 0 || index >= installments) return 0;
    final part =
        amountBrl ~/ installments + (index < amountBrl % installments ? 1 : 0);
    return type == Movement.income ? -part : part;
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'date': date,
    'description': description,
    'invoice': invoice,
    'type': type.name,
    'payment': payment.name,
    'currency': currency.name,
    'account': account.name,
    'center': center.name,
    'amount': amount,
    'fx': fx,
    'installments': installments,
  };

  factory Entry.fromMap(Map<String, Object?> map) => Entry(
    id: map['id'] as String,
    date: map['date'] as String,
    type: Movement.values.byName(map['type'] as String),
    payment: Payment.values.byName(map['payment'] as String),
    currency: Money.values.byName(map['currency'] as String),
    account: Account.values.byName(map['account'] as String),
    center: CostCenter.values.byName(map['center'] as String),
    amount: map['amount'] as int,
    fx: map['fx'] as int,
    description: map['description'] as String,
    invoice: map['invoice'] as String?,
    installments: map['installments'] as int,
  );
}

class Invoice {
  const Invoice(this.charges, this.paid);
  final int charges, paid;
  int get outstanding => max(0, charges - paid);
}

class Ledger {
  const Ledger(this.entries);
  final List<Entry> entries;

  int balance(String month, {Account? account}) => entries
      .where(
        (e) =>
            (account == null || e.account == account) &&
            e.date.substring(0, 7).compareTo(month) <= 0,
      )
      .fold(0, (total, e) => total + e.cashDelta);

  Invoice invoice(Account account, String month) {
    var charges = 0;
    var paid = 0;
    for (final entry in entries.where((e) => e.account == account)) {
      charges += entry.invoiceDelta(month);
      if (entry.type == Movement.settlement && entry.invoice == month) {
        paid += entry.amountBrl;
      }
    }
    return Invoice(charges, paid);
  }

  int income(String month, {Account? account}) => entries
      .where(
        (e) =>
            (account == null || e.account == account) &&
            e.date.startsWith(month) &&
            e.type == Movement.income &&
            e.payment == Payment.pix,
      )
      .fold(0, (total, e) => total + e.amountBrl);

  int spending(String month, {Account? account}) => entries
      .where((e) => account == null || e.account == account)
      .fold(
        0,
        (total, e) =>
            total +
            e.invoiceDelta(month) +
            (e.date.startsWith(month) &&
                    e.type == Movement.expense &&
                    e.payment == Payment.pix
                ? e.amountBrl
                : 0),
      );
}

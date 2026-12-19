import 'dart:math';

import 'package:intl/intl.dart';

enum Movement { income, expense, settlement, adjustmentIn, adjustmentOut }

enum Payment { pix, card, debit, voucher, balance }

enum Money { brl, eur, usd }

enum AccountKind {
  checking,
  savings,
  cash,
  investment,
  card,
  debitCard,
  piggyBank,
  bankAndCard,
  other,
}

extension AccountCapabilities on AccountKind {
  bool get hasCash => this != AccountKind.card;
  bool get hasCard =>
      this == AccountKind.card || this == AccountKind.bankAndCard;
}

const newAccountKinds = [
  AccountKind.checking,
  AccountKind.investment,
  AccountKind.card,
  AccountKind.debitCard,
  AccountKind.piggyBank,
  AccountKind.other,
];

extension CashPayment on Payment {
  bool get isCashMovement => this == Payment.pix || this == Payment.debit;
}

extension Labels on Enum {
  String get label => switch (this) {
    Movement.income => 'Entrada',
    Movement.expense => 'Saída',
    Movement.settlement => 'Pagamento de fatura',
    Movement.adjustmentIn || Movement.adjustmentOut => 'Ajuste de saldo',
    Payment.pix => 'Pix',
    Payment.card => 'Cartão',
    Payment.debit => 'Cartão de débito',
    Payment.voucher => 'Voucher',
    Payment.balance => 'Saldo',
    Money.brl => 'BRL',
    Money.eur => 'EUR',
    Money.usd => 'USD',
    AccountKind.checking => 'Conta corrente',
    AccountKind.savings => 'Poupança',
    AccountKind.cash => 'Carteira',
    AccountKind.investment => 'Conta investimento',
    AccountKind.card => 'Cartão de crédito',
    AccountKind.debitCard => 'Cartão de débito',
    AccountKind.piggyBank => 'Cofrinho',
    AccountKind.bankAndCard => 'Conta e cartão',
    AccountKind.other => 'Outras',
    _ => name,
  };
}

const maxAmount = 99999999999;
const fxUnit = 1000000;
const maxFx = 1000000000;
const maxDescription = 240;
const maxAccountName = 45;
const legacyAccountNames = {
  'itau': 'Itaú',
  'nubank': 'Nubank',
  'arq': 'ARQ',
  'picpay': 'PicPay',
  'wize': 'Wize',
};

final _identifier = RegExp(r'^[a-f0-9]{32}$');
final _controlCharacters = RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]');

bool validAccountId(String id) =>
    _identifier.hasMatch(id) || legacyAccountNames.containsKey(id);

bool isAdjustment(Movement type) =>
    type == Movement.adjustmentIn || type == Movement.adjustmentOut;

String dayKey(DateTime date) => DateFormat('yyyy-MM-dd').format(date);
String monthKey(DateTime date) => DateFormat('yyyy-MM').format(date);
String brl(int cents) =>
    NumberFormat.currency(locale: 'pt_BR', symbol: r'R$').format(cents / 100);

int convertToBrl(int amount, int fx) =>
    ((BigInt.from(amount) * BigInt.from(fx) + BigInt.from(fxUnit ~/ 2)) ~/
            BigInt.from(fxUnit))
        .toInt();

double? monthlyVariation(int current, int previous) {
  if (previous == 0) return current == 0 ? 0 : null;
  return (current - previous) / previous.abs();
}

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

int signedCents(String input) {
  final value = input.trim();
  final negative = value.startsWith('-');
  final digits = negative || value.startsWith('+') ? value.substring(1) : value;
  final cents = decimalUnits(digits, 2);
  return negative ? -cents : cents;
}

String randomId() {
  final source = Random.secure();
  return List.generate(
    16,
    (_) => source.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

abstract interface class LedgerRecord {
  String get id;
  Map<String, Object?> toMap();
}

class CostCenter implements LedgerRecord {
  CostCenter(this.id, String name, {this.removed = false})
    : name = name.trim() {
    if ((!defaults.containsKey(id) && !_identifier.hasMatch(id)) ||
        this.name.isEmpty ||
        this.name.runes.length > maxAccountName ||
        _controlCharacters.hasMatch(this.name)) {
      throw const FormatException('Informe um nome de centro de custo válido.');
    }
  }

  static const personal = 'personal';
  static const business = 'business';
  static const defaults = {personal: 'Pessoal', business: 'Empresa'};

  @override
  final String id;
  final String name;
  final bool removed;

  @override
  Map<String, Object?> toMap() => {'record': 'center', 'id': id, 'name': name};

  factory CostCenter.fromMap(Map<String, Object?> map) =>
      CostCenter(map['id'] as String, map['name'] as String);
}

class CostCenterChange implements LedgerRecord {
  CostCenterChange(this.id, this.center, this.revision) {
    if (!_identifier.hasMatch(id) || revision < 1 || revision > 0x7fffffff) {
      throw const FormatException('Revisão de centro de custo inválida.');
    }
  }

  @override
  final String id;
  final CostCenter center;
  final int revision;

  @override
  Map<String, Object?> toMap() => {
    'record': 'center_change',
    'id': id,
    'center_id': center.id,
    'name': center.name,
    'removed': center.removed,
    'revision': revision,
  };

  factory CostCenterChange.fromMap(Map<String, Object?> map) =>
      CostCenterChange(
        map['id'] as String,
        CostCenter(
          map['center_id'] as String,
          map['name'] as String,
          removed: map['removed'] as bool,
        ),
        map['revision'] as int,
      );
}

class CenterCatalog {
  CenterCatalog({
    Iterable<CostCenter> legacy = const [],
    this.changes = const {},
  }) : registered = {
         for (final item in CostCenter.defaults.entries)
           item.key: CostCenter(item.key, item.value),
         for (final item in legacy) item.id: item,
         for (final change in changes.values) change.center.id: change.center,
       } {
    final available = registered.values.where((item) => !item.removed).toList();
    // Concurrent offline removals can leave the remote catalog empty.
    active = Map.unmodifiable(
      available.isEmpty
          ? {CostCenter.personal: registered[CostCenter.personal]!}
          : {for (final item in available) item.id: item},
    );
  }

  final Map<String, CostCenterChange> changes;
  final Map<String, CostCenter> registered;
  late final Map<String, CostCenter> active;

  String select(String preferred) =>
      active.containsKey(preferred) ? preferred : active.keys.first;

  String nameOf(String id) => registered[id]?.name ?? 'Centro de custo';

  CostCenterChange revise(CostCenter center, String? previous) {
    final latest = changes[center.id];
    if (latest?.id != previous) {
      throw const FormatException(
        'O centro de custo mudou. Abra a configuração novamente.',
      );
    }
    if (center.removed && active.length == 1 && active.containsKey(center.id)) {
      throw const FormatException(
        'Mantenha pelo menos um centro de custo ativo.',
      );
    }
    final nameTaken =
        !center.removed &&
        active.values.any(
          (item) =>
              item.id != center.id &&
              item.name.toLowerCase() == center.name.toLowerCase(),
        );
    if (nameTaken) {
      throw const FormatException(
        'Já existe um centro de custo com esse nome.',
      );
    }
    return CostCenterChange(randomId(), center, (latest?.revision ?? 0) + 1);
  }
}

const maxActiveCategories = 5;
const maxCategoryName = 28;

class EntryCategory {
  EntryCategory(this.id, String name, {this.archived = false})
    : name = name.trim() {
    if (this.name.isEmpty ||
        this.name.runes.length > maxCategoryName ||
        RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]')
            .hasMatch(this.name)) {
      throw const FormatException('Informe um nome de categoria válido.');
    }
  }

  static final initial = List<EntryCategory>.unmodifiable([
    EntryCategory('food', 'Alimentação'),
    EntryCategory('transport', 'Transporte'),
    EntryCategory('lodging', 'Hospedagem'),
    EntryCategory('activities', 'Passeios'),
    EntryCategory('other', 'Outros'),
  ]);

  final String id, name;
  final bool archived;

  EntryCategory withArchived(bool value) =>
      EntryCategory(id, name, archived: value);
}

class EntryDefaults {
  const EntryDefaults({
    this.center = CostCenter.personal,
    this.currency = Money.brl,
    this.rates = const {},
  });

  final String center;
  final Money currency;
  final Map<Money, int> rates;
}

class FinanceAccount {
  FinanceAccount({
    required this.id,
    required String name,
    required this.kind,
    this.archived = false,
    this.openingCents = 0,
    this.openingDay,
  }) : name = name.trim() {
    if (!validAccountId(id) ||
        this.name.isEmpty ||
        this.name.runes.length > maxAccountName ||
        _controlCharacters.hasMatch(this.name)) {
      throw const FormatException('Informe um nome de conta válido.');
    }
    if (openingCents.abs() > maxAmount ||
        (openingDay == null && openingCents != 0) ||
        (!hasCash && openingDay != null)) {
      throw const FormatException('Saldo inicial inválido para esta conta.');
    }
    if (openingDay != null) exactDay(openingDay!);
  }

  final String id, name;
  final AccountKind kind;
  final bool archived;
  final int openingCents;
  final String? openingDay;

  bool get hasCash => kind.hasCash;
  bool get hasCard => kind.hasCard;

  FinanceAccount setArchived(bool value) => FinanceAccount(
    id: id,
    name: name,
    kind: kind,
    archived: value,
    openingCents: openingCents,
    openingDay: openingDay,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'archived': archived,
    'opening_cents': openingCents,
    'opening_day': openingDay,
  };

  factory FinanceAccount.fromMap(Map<String, Object?> map) => FinanceAccount(
    id: map['id'] as String,
    name: map['name'] as String,
    kind: AccountKind.values.byName(map['kind'] as String),
    archived: map['archived'] as bool,
    openingCents: map['opening_cents'] as int,
    openingDay: map['opening_day'] as String?,
  );
}

class AccountChange implements LedgerRecord {
  AccountChange(this.id, this.account, this.revision) {
    if (!_identifier.hasMatch(id) || revision < 1 || revision > 0x7fffffff) {
      throw const FormatException('Revisão de conta inválida.');
    }
  }

  @override
  final String id;
  final FinanceAccount account;
  final int revision;

  @override
  Map<String, Object?> toMap() => {
    'record': 'account',
    'id': id,
    'revision': revision,
    'account': account.toMap(),
  };

  factory AccountChange.fromMap(Map<String, Object?> map) => AccountChange(
    map['id'] as String,
    FinanceAccount.fromMap(map['account'] as Map<String, Object?>),
    map['revision'] as int,
  );
}

class Entry implements LedgerRecord {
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
    this.settlementCard,
    this.installments = 1,
  }) : description = description.trim() {
    exactDay(date);
    if (!_identifier.hasMatch(id) ||
        !validAccountId(account) ||
        (!CostCenter.defaults.containsKey(center) &&
            !_identifier.hasMatch(center)) ||
        amount < 1 ||
        amount > maxAmount ||
        fx < 1 ||
        fx > maxFx ||
        (currency == Money.brl && fx != fxUnit) ||
        this.description.runes.length > maxDescription ||
        _controlCharacters.hasMatch(this.description) ||
        (isAdjustment(type) != (payment == Payment.balance)) ||
        (isAdjustment(type) && currency != Money.brl) ||
        (settlementCard != null &&
            (type != Movement.settlement ||
                !validAccountId(settlementCard!))) ||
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

  @override
  final String id;
  final String date, description, account;
  final String? invoice, settlementCard;
  final Movement type;
  final Payment payment;
  final Money currency;
  final String center;
  final int amount, fx, installments;

  int get amountBrl => convertToBrl(amount, fx);

  bool get isCredit => type == Movement.income || type == Movement.adjustmentIn;

  String get cardAccount => settlementCard ?? account;

  int get cashDelta => !payment.isCashMovement && payment != Payment.balance
      ? 0
      : isCredit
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

  @override
  Map<String, Object?> toMap() => {
    'id': id,
    'date': date,
    'description': description,
    'invoice': invoice,
    'type': type.name,
    'payment': payment.name,
    'currency': currency.name,
    'account': account,
    if (settlementCard != null) 'invoice_account': settlementCard,
    'center': center,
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
    account: map['account'] as String,
    center: map['center'] as String,
    amount: map['amount'] as int,
    fx: map['fx'] as int,
    description: map['description'] as String,
    invoice: map['invoice'] as String?,
    settlementCard: map['invoice_account'] as String?,
    installments: map['installments'] as int,
  );

  Entry withCenter(String value) =>
      value == center ? this : Entry.fromMap({...toMap(), 'center': value});
}

// A revision has its own sync ID. The movement keeps its original ID.
class EntryRevision implements LedgerRecord {
  EntryRevision(this.id, this.entry, this.revision) {
    if (!_identifier.hasMatch(id) ||
        id == entry.id ||
        revision < 1 ||
        revision > 0x7fffffff) {
      throw const FormatException('Revisão de lançamento inválida.');
    }
  }

  @override
  final String id;
  final Entry entry;
  final int revision;

  @override
  Map<String, Object?> toMap() => {
    'record': 'entry_revision',
    'id': id,
    'revision': revision,
    'entry': entry.toMap(),
  };

  factory EntryRevision.fromMap(Map<String, Object?> map) => EntryRevision(
    map['id'] as String,
    Entry.fromMap(map['entry'] as Map<String, Object?>),
    map['revision'] as int,
  );
}

class Invoice {
  const Invoice(this.charges, this.paid, [this.consolidatedOutstanding]);
  final int charges, paid;
  final int? consolidatedOutstanding;
  int get outstanding => consolidatedOutstanding ?? max(0, charges - paid);
}

class Ledger {
  Ledger(
    this.originalEntries, {
    this.entryRevisions = const {},
    this.accountChanges = const {},
    CenterCatalog? costCenters,
    List<EntryCategory>? categories,
    this.entryCategoryIds = const {},
    this.entryDefaults = const EntryDefaults(),
  }) : categories = categories ?? EntryCategory.initial,
       accounts = {
         for (final change in accountChanges.values)
           change.account.id: change.account,
       },
       costCenters = costCenters ?? CenterCatalog() {
    if (entryRevisions.isEmpty) {
      entries = originalEntries;
    } else {
      final indexed = originalEntries.indexed
          .map(
            (item) => (item.$1, entryRevisions[item.$2.id]?.entry ?? item.$2),
          )
          .toList();
      indexed.sort((a, b) {
        final byDate = b.$2.date.compareTo(a.$2.date);
        return byDate == 0 ? a.$1.compareTo(b.$1) : byDate;
      });
      entries = indexed.map((item) => item.$2).toList(growable: false);
    }
    for (final entry in entries) {
      for (final id in {entry.account, entry.cardAccount}) {
        final name = legacyAccountNames[id];
        if (name != null) {
          accounts.putIfAbsent(
            id,
            () => FinanceAccount(
              id: id,
              name: name,
              kind: AccountKind.bankAndCard,
            ),
          );
        }
      }
    }
  }

  final List<Entry> originalEntries;
  final Map<String, EntryRevision> entryRevisions;
  late final List<Entry> entries;
  final Map<String, AccountChange> accountChanges;
  final Map<String, FinanceAccount> accounts;
  final CenterCatalog costCenters;
  final List<EntryCategory> categories;
  final Map<String, String> entryCategoryIds;
  final EntryDefaults entryDefaults;

  Iterable<EntryCategory> get activeCategories =>
      categories.where((category) => !category.archived);

  EntryCategory? categoryFor(Entry entry) {
    final id = entryCategoryIds[entry.id];
    return categories.where((category) => category.id == id).firstOrNull;
  }

  int balance(String month, {String? account}) {
    final first = exactDay('$month-01');
    return _balance(dayKey(DateTime(first.year, first.month + 1, 0)), account);
  }

  int balanceOn(DateTime date, {String? account}) =>
      _balance(dayKey(date), account);

  int _balance(String date, String? account) {
    var total = 0;
    for (final item in accounts.values) {
      final opening = item.openingDay;
      if ((account == null || account == item.id) &&
          opening != null &&
          opening.compareTo(date) <= 0) {
        total += item.openingCents;
      }
    }
    for (final entry in entries) {
      final opening = accounts[entry.account]?.openingDay;
      if ((account == null || account == entry.account) &&
          entry.date.compareTo(date) <= 0 &&
          (opening == null ||
              opening.compareTo(date) > 0 ||
              entry.date.compareTo(opening) >= 0)) {
        total += entry.cashDelta;
      }
    }
    return total;
  }

  Invoice invoice(String account, String month) {
    var charges = 0;
    var paid = 0;
    for (final entry in entries.where((e) => e.cardAccount == account)) {
      charges += entry.invoiceDelta(month);
      if (entry.type == Movement.settlement && entry.invoice == month) {
        paid += entry.amountBrl;
      }
    }
    return Invoice(charges, paid);
  }

  Invoice allInvoices(Iterable<String> cards, String month) {
    var charges = 0, paid = 0, outstanding = 0;
    for (final card in cards) {
      final bill = invoice(card, month);
      charges += bill.charges;
      paid += bill.paid;
      outstanding += bill.outstanding;
    }
    return Invoice(charges, paid, outstanding);
  }

  int cardSpending(String month, {String? account}) => entries
      .where((entry) => account == null || entry.account == account)
      .fold(0, (total, entry) => total + entry.invoiceDelta(month));

  int income(String month, {String? account}) => entries
      .where(
        (e) =>
            (account == null || e.account == account) &&
            e.date.startsWith(month) &&
            e.type == Movement.income &&
            e.payment.isCashMovement,
      )
      .fold(0, (total, e) => total + e.amountBrl);

  int spending(String month, {String? account}) => entries
      .where((e) => account == null || e.account == account)
      .fold(
        0,
        (total, e) =>
            total +
            e.invoiceDelta(month) +
            (e.date.startsWith(month) &&
                    e.type == Movement.expense &&
                    e.payment.isCashMovement
                ? e.amountBrl
                : 0),
      );
}

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'account_settings.dart';
import 'import_csv.dart';
import 'import_ofx.dart';
import 'ledger.dart';
import 'storage.dart';
import 'sync_panel.dart';

const lime = Color(0xFFDDF548);

ThemeData financeTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final ink = Color(dark ? 0xFFF3F5F4 : 0xFF15191B);
  final surface = Color(dark ? 0xFF1B1F21 : 0xFFFAFBFB);
  final background = Color(dark ? 0xFF111416 : 0xFFEFF1F2);
  final border = Color(dark ? 0xFF33383A : 0xFFDCE1E3);
  final scheme = ColorScheme.fromSeed(seedColor: lime, brightness: brightness)
      .copyWith(
        primary: dark ? lime : const Color(0xFF526100),
        surface: surface,
        onSurface: ink,
        outlineVariant: border,
        onSurfaceVariant: Color(dark ? 0xFFA1AAAE : 0xFF596368),
        error: Color(dark ? 0xFFF18A7C : 0xFFB74436),
      );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: 'Geist',
    scaffoldBackgroundColor: background,
    dividerColor: border,
    appBarTheme: AppBarTheme(backgroundColor: background, foregroundColor: ink),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: lime,
        foregroundColor: const Color(0xFF15191B),
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

class FinanceApp extends StatefulWidget {
  const FinanceApp({super.key});

  @override
  State<FinanceApp> createState() => _FinanceAppState();
}

class _FinanceAppState extends State<FinanceApp> with WidgetsBindingObserver {
  final navigator = GlobalKey<NavigatorState>();
  Vault? vault;
  Future<void>? closing;
  bool opening = false, veiled = false, picking = false;
  String? error;
  ThemeMode theme = ThemeMode.system;
  int lockGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(vault?.close());
    super.dispose();
  }

  Future<void> unlock() async {
    if (opening) return;
    final generation = lockGeneration;
    setState(() {
      opening = true;
      error = null;
    });
    try {
      await closing;
      final next = await Vault.open();
      if (!mounted || generation != lockGeneration) {
        await next.close();
        return;
      }
      setState(() => vault = next);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Não foi possível abrir o cofre. Confira a proteção do aparelho e tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  void lock() {
    if (vault == null) return;
    lockGeneration++;
    final old = vault!;
    navigator.currentState?.popUntil((route) => route.isFirst);
    setState(() => vault = null);
    closing = old.close();
    unawaited(closing);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      setState(() => veiled = false);
    } else if (state == AppLifecycleState.inactive) {
      setState(() => veiled = true);
    } else if (state == AppLifecycleState.paused && !opening && !picking) {
      lock();
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    title: 'MyPeer Finanças',
    debugShowCheckedModeBanner: false,
    locale: const Locale('pt', 'BR'),
    supportedLocales: const [Locale('pt', 'BR')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: financeTheme(Brightness.light),
    darkTheme: financeTheme(Brightness.dark),
    themeMode: theme,
    builder: (context, child) => Stack(
      children: [
        child!,
        if (veiled)
          Positioned.fill(
            child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
          ),
      ],
    ),
    home: vault == null
        ? Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline, size: 44),
                      const SizedBox(height: 12),
                      Text(
                        'MyPeer Finanças',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        error ?? 'Seu cofre financeiro neste aparelho.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: opening ? null : unlock,
                        icon: const Icon(Icons.fingerprint),
                        label: Text(opening ? 'Abrindo cofre…' : 'Desbloquear'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        : LedgerScreen(
            load: vault!.readLedger,
            save: vault!.saveAll,
            saveAccount: vault!.saveAccount,
            onLock: lock,
            onTheme: () => setState(() {
              final isDark =
                  theme == ThemeMode.dark ||
                  (theme == ThemeMode.system &&
                      WidgetsBinding
                              .instance
                              .platformDispatcher
                              .platformBrightness ==
                          Brightness.dark);
              theme = isDark ? ThemeMode.light : ThemeMode.dark;
            }),
            onPick: (active) => picking = active,
            onSync: (pageContext) async {
              final opened = vault;
              if (opened == null) return false;
              return await showDialog<bool>(
                    context: pageContext,
                    barrierDismissible: false,
                    builder: (_) => SyncPanel(
                      vault: opened,
                      onSystemFlow: (active) => picking = active,
                    ),
                  ) ??
                  true;
            },
          ),
  );
}

class LedgerScreen extends StatefulWidget {
  const LedgerScreen({
    super.key,
    required this.load,
    required this.save,
    required this.saveAccount,
    required this.onLock,
    required this.onTheme,
    this.onPick,
    this.onSync,
  });

  final Future<Ledger> Function() load;
  final Future<int> Function(List<Entry>, {bool importing}) save;
  final Future<void> Function(FinanceAccount, String?) saveAccount;
  final VoidCallback onLock, onTheme;
  final ValueChanged<bool>? onPick;
  final Future<bool> Function(BuildContext)? onSync;

  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  final amount = TextEditingController();
  final fx = TextEditingController();
  final detail = TextEditingController();
  final parts = TextEditingController(text: '1');
  final search = TextEditingController();
  late DateTime month, date, invoiceMonth;
  String? filter, account, card, invoiceCard;
  Movement type = Movement.expense;
  Payment payment = Payment.pix;
  Money currency = Money.brl;
  CostCenter center = CostCenter.personal;
  Ledger ledger = Ledger([]);
  bool editing = false, saving = false, loading = true;
  int section = 0;

  List<Entry> get entries => ledger.entries;

  List<FinanceAccount> get accounts =>
      ledger.accounts.values.toList()..sort((a, b) {
        if (a.archived != b.archived) return a.archived ? 1 : -1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

  List<FinanceAccount> get cashAccounts =>
      accounts.where((item) => item.hasCash && !item.archived).toList();

  List<FinanceAccount> get creditAccounts =>
      accounts.where((item) => item.hasCard && !item.archived).toList();

  List<FinanceAccount> get entryAccounts =>
      payment == Payment.card ? creditAccounts : cashAccounts;

  List<Payment> get entryPayments => [
    if (cashAccounts.isNotEmpty) Payment.pix,
    if (creditAccounts.isNotEmpty) Payment.card,
    if (cashAccounts.isNotEmpty) Payment.voucher,
  ];

  FinanceAccount? selectedAccount(List<FinanceAccount> options, String? id) =>
      options.where((item) => item.id == id).firstOrNull ?? options.firstOrNull;

  @override
  void initState() {
    super.initState();
    date = DateTime.now();
    month = invoiceMonth = DateTime(date.year, date.month);
    unawaited(refresh());
  }

  @override
  void dispose() {
    for (final c in [amount, fx, detail, parts, search]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final latest = await widget.load();
      if (mounted) {
        setState(() {
          ledger = latest;
          if (editing && type != Movement.settlement) {
            final methods = entryPayments;
            if (methods.isNotEmpty && !methods.contains(payment)) {
              payment = methods.first;
            }
          }
        });
      }
    } catch (_) {
      if (mounted) notify('Não foi possível ler o cofre.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void notify(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<FinanceAccount?> editAccount(FinanceAccount? current) async {
    if (saving) return null;
    final existing = ledger.accountChanges[current?.id]?.id;
    final usedForCash =
        current?.openingDay != null ||
        entries.any(
          (entry) =>
              entry.account == current?.id && entry.payment != Payment.card,
        );
    final usedForCard = entries.any(
      (entry) =>
          entry.cardAccount == current?.id &&
          (entry.payment == Payment.card || entry.type == Movement.settlement),
    );
    final kinds = AccountKind.values
        .where(
          (kind) =>
              kind == current?.kind ||
              ((!usedForCash || kind.hasCash) &&
                  (!usedForCard || kind.hasCard)),
        )
        .toList();
    final result = await showDialog<FinanceAccount>(
      context: context,
      builder: (_) => AccountEditor(account: current, kinds: kinds),
    );
    if (!mounted || result == null) return null;
    return await storeAccount(result, existing) ? result : null;
  }

  Future<bool> storeAccount(FinanceAccount value, String? previous) async {
    if (saving) return false;
    setState(() => saving = true);
    try {
      await widget.saveAccount(value, previous);
      await refresh();
      if (mounted) notify('Conta salva neste aparelho.');
      return true;
    } on FormatException catch (error) {
      if (mounted) notify(error.message);
    } catch (_) {
      if (mounted) notify('Não foi possível salvar a conta.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
    return false;
  }

  Future<void> toggleArchive(FinanceAccount value) async {
    final previous = ledger.accountChanges[value.id]?.id;
    if (!value.archived) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('Arquivar ${value.name}?'),
          content: const Text(
            'O saldo, as faturas e o histórico continuam no painel.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Arquivar'),
            ),
          ],
        ),
      );
      if (!mounted || confirm != true) return;
    }
    await storeAccount(value.setArchived(!value.archived), previous);
  }

  Future<void> adjustBalance(FinanceAccount value) async {
    if (saving || value.archived || !value.hasCash) return;
    final result = await showDialog<Entry>(
      context: context,
      builder: (_) => BalanceAdjustment(account: value, ledger: ledger),
    );
    if (!mounted || result == null) return;
    setState(() => saving = true);
    try {
      await widget.save([result]);
      await refresh();
      if (mounted) notify('Ajuste registrado no histórico.');
    } catch (_) {
      if (mounted) notify('Não foi possível registrar o ajuste.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> newEntry({String? forCard}) async {
    if (saving) return;
    final forInvoice = forCard != null;
    if (cashAccounts.isEmpty && (forInvoice || creditAccounts.isEmpty)) {
      final created = await editAccount(null);
      if (!mounted || created == null) return;
      if (forInvoice && !created.hasCash) {
        notify('Cadastre uma conta de pagamento para quitar a fatura.');
        return;
      }
      account = created.id;
    }
    amount.clear();
    detail.clear();
    fx.clear();
    parts.text = '1';
    setState(() {
      editing = true;
      date = DateTime.now();
      invoiceMonth = forInvoice ? month : DateTime(date.year, date.month);
      invoiceCard = forCard;
      type = forInvoice ? Movement.settlement : Movement.expense;
      payment = cashAccounts.isNotEmpty ? Payment.pix : Payment.card;
      currency = Money.brl;
      if (forInvoice) {
        account = selectedAccount(cashAccounts, forCard)?.id;
        final due = ledger.invoice(forCard, monthKey(month)).outstanding;
        if (due > 0) {
          amount.text =
              '${due ~/ 100},${(due % 100).toString().padLeft(2, '0')}';
        }
      }
    });
  }

  Future<void> record() async {
    if (saving) return;
    try {
      final selected = selectedAccount(entryAccounts, account);
      if (selected == null) {
        throw const FormatException('Selecione uma conta ativa.');
      }
      final entry = Entry(
        id: randomId(),
        date: dayKey(date),
        type: type,
        payment: payment,
        account: selected.id,
        settlementCard: invoiceCard == selected.id ? null : invoiceCard,
        currency: currency,
        center: center,
        amount: decimalUnits(amount.text, 2),
        fx: currency == Money.brl ? 1000000 : decimalUnits(fx.text, 6),
        description: detail.text,
        invoice: payment == Payment.card || type == Movement.settlement
            ? monthKey(invoiceMonth)
            : null,
        installments: payment == Payment.card && type == Movement.expense
            ? int.tryParse(parts.text) ?? 0
            : 1,
      );
      setState(() => saving = true);
      await widget.save([entry]);
      if (!mounted) return;
      setState(() {
        editing = false;
        month = entry.type == Movement.settlement
            ? invoiceMonth
            : DateTime(date.year, date.month);
      });
      await refresh();
      if (mounted) notify('Salvo neste aparelho.');
    } on FormatException catch (problem) {
      notify(problem.message);
    } catch (_) {
      if (mounted) notify('O lançamento não pôde ser salvo.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> importStatement() async {
    if (saving) return;
    if (cashAccounts.isEmpty) {
      final created = await editAccount(null);
      if (!mounted || created == null) return;
      if (!created.hasCash) {
        notify('Escolha uma conta com saldo para importar um extrato.');
        return;
      }
    }
    final chosen = await showDialog<FinanceAccount>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Conta do extrato'),
        children: cashAccounts
            .map(
              (a) => SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, a),
                child: Text(a.name),
              ),
            )
            .toList(),
      ),
    );
    if (!mounted || chosen == null) return;
    setState(() => saving = true);
    try {
      XFile? file;
      widget.onPick?.call(true);
      try {
        file = await openFile();
      } finally {
        widget.onPick?.call(false);
      }
      if (file == null || !mounted) return;
      final suffix = file.name.toLowerCase().split('.').last;
      if (suffix != 'csv' && suffix != 'ofx') {
        throw const FormatException('Escolha um extrato CSV ou OFX.');
      }
      if (await file.length() > maxImportBytes) {
        throw const FormatException('O arquivo excede 2 MB.');
      }
      final bytes = <int>[];
      await for (final chunk in file.openRead()) {
        if (bytes.length + chunk.length > maxImportBytes) {
          throw const FormatException('O arquivo excede 2 MB.');
        }
        bytes.addAll(chunk);
      }
      final rows = suffix == 'ofx'
          ? await readOfx(bytes, chosen.id)
          : await readCsv(bytes, chosen.id);
      if (!mounted) return;
      final ids = entries.map((e) => e.id).toSet();
      final newRows = rows.where((e) => !ids.contains(e.id)).toList();
      if (newRows.isEmpty) {
        notify('Este extrato já foi importado.');
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${newRows.length} lançamentos em ${chosen.name}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${rows.length - newRows.length} registro(s) já importado(s). Confira a prévia.',
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: newRows
                        .take(20)
                        .map(
                          (e) => ListTile(
                            title: Text(
                              e.description.isEmpty
                                  ? e.type.label
                                  : e.description,
                            ),
                            subtitle: Text(e.date),
                            trailing: Text(brl(e.cashDelta)),
                          ),
                        )
                        .toList(),
                  ),
                ),
                if (newRows.length > 20)
                  const Text('A prévia mostra os primeiros 20 lançamentos.'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Importar'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final count = await widget.save(newRows, importing: true);
      await refresh();
      if (mounted) notify('$count lançamento(s) salvo(s) no aparelho.');
    } on FormatException catch (problem) {
      if (mounted) notify(problem.message);
    } catch (_) {
      if (mounted) {
        notify('Não foi possível importar. Confira o formato do extrato.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void shift(int step) =>
      setState(() => month = DateTime(month.year, month.month + step));

  Future<void> pickDate({bool invoice = false}) async {
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      initialDate: invoice ? invoiceMonth : date,
    );
    if (mounted && value != null) {
      setState(() {
        if (invoice) {
          invoiceMonth = DateTime(value.year, value.month);
        } else {
          date = value;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 690;
      final screens = [
        (Icons.grid_view_rounded, 'Resumo'),
        (Icons.receipt_long, 'Histórico'),
        (Icons.credit_card, 'Cartões'),
        (Icons.settings_outlined, 'Ajustes'),
      ];
      final page = switch (section) {
        1 => history(),
        2 => cards(),
        3 => AccountSettings(
          ledger: ledger,
          accounts: accounts,
          saving: saving,
          onEdit: editAccount,
          onArchive: toggleArchive,
          onAdjustment: adjustBalance,
        ),
        _ => summary(wide),
      };
      return Scaffold(
        appBar: AppBar(
          leading: editing && !wide
              ? BackButton(
                  onPressed: saving
                      ? null
                      : () => setState(() => editing = false),
                )
              : null,
          title: Text(editing && !wide ? 'Novo lançamento' : 'MyPeer Finanças'),
          actions: [
            if (widget.onSync != null && !editing)
              IconButton(
                tooltip: 'Sincronização',
                icon: const Icon(Icons.sync),
                onPressed: saving
                    ? null
                    : () async {
                        final changed = await widget.onSync!(context);
                        if (mounted && changed) await refresh();
                      },
              ),
            IconButton(
              tooltip: 'Alternar tema',
              onPressed: widget.onTheme,
              icon: const Icon(Icons.brightness_6_outlined),
            ),
            IconButton(
              tooltip: 'Bloquear cofre',
              onPressed: saving ? null : widget.onLock,
              icon: const Icon(Icons.lock_outline),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : wide
              ? Row(
                  children: [
                    NavigationRail(
                      selectedIndex: section,
                      onDestinationSelected: (index) =>
                          setState(() => section = index),
                      labelType: NavigationRailLabelType.all,
                      destinations: screens
                          .map(
                            (e) => NavigationRailDestination(
                              icon: Icon(e.$1),
                              label: Text(e.$2),
                            ),
                          )
                          .toList(),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          if (section != 3) toolbar(wide: true),
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: page),
                                if (editing) Expanded(child: entryForm()),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : editing
              ? entryForm()
              : Column(
                  children: [
                    if (section != 3) toolbar(wide: false),
                    Expanded(child: page),
                    if (section != 3)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: saving ? null : newEntry,
                            icon: const Icon(Icons.add),
                            label: const Text('Novo lançamento'),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        bottomNavigationBar: wide || editing
            ? null
            : NavigationBar(
                selectedIndex: section,
                onDestinationSelected: (index) =>
                    setState(() => section = index),
                destinations: screens
                    .map(
                      (p) =>
                          NavigationDestination(icon: Icon(p.$1), label: p.$2),
                    )
                    .toList(),
              ),
      );
    },
  );

  Widget toolbar({required bool wide}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    child: Wrap(
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Mês anterior',
              onPressed: () => shift(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Text(DateFormat('MMM yyyy', 'pt_BR').format(month)),
            IconButton(
              tooltip: 'Próximo mês',
              onPressed: () => shift(1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        if (section != 2 && accounts.isNotEmpty)
          SizedBox(
            width: 162,
            child: DropdownButton<String>(
              value: ledger.accounts.containsKey(filter) ? filter : '',
              isExpanded: true,
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('Todas as contas'),
                ),
                ...accounts.map(
                  (a) => DropdownMenuItem(
                    value: a.id,
                    child: Text(
                      a.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (value) =>
                  setState(() => filter = value == '' ? null : value),
            ),
          ),
        if (wide && !editing)
          FilledButton.icon(
            onPressed: saving ? null : newEntry,
            icon: const Icon(Icons.add),
            label: const Text('Novo lançamento'),
          ),
      ],
    ),
  );

  Widget summary(bool wide) {
    final key = monthKey(month);
    final flows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        metric(
          'Saldo em conta',
          ledger.balance(key, account: filter),
          highlight: true,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: metric('Entradas', ledger.income(key, account: filter)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: metric('Gastos', ledger.spending(key, account: filter)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        trend('Evolução do saldo', (m) => ledger.balance(m, account: filter)),
        const SizedBox(height: 10),
        trend(
          'Consumo por fatura',
          (m) => ledger.cardSpending(m, account: filter),
        ),
      ],
    );
    final latest = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Últimos lançamentos',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        ...rows(
          entries
              .where(
                (e) =>
                    (filter == null || e.account == filter) &&
                    e.date.startsWith(key),
              )
              .take(5),
        ),
        const SizedBox(height: 12),
        const Text('Cofre local · os dados ficam neste aparelho'),
      ],
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (wide && !editing)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 11, child: flows),
              const SizedBox(width: 12),
              Expanded(flex: 9, child: latest),
            ],
          )
        else ...[
          flows,
          const SizedBox(height: 14),
          latest,
        ],
      ],
    );
  }

  Widget metric(String label, int value, {bool highlight = false}) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              brl(value),
              style: highlight
                  ? Theme.of(context).textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w700)
                  : Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    ),
  );

  Widget trend(String title, int Function(String) value) {
    final months = List.generate(
      6,
      (i) => DateTime(month.year, month.month - 5 + i),
    );
    final values = months.map((m) => value(monthKey(m))).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            Semantics(
              label:
                  'Seis meses. Valor no mês selecionado: ${brl(values.last)}',
              child: SizedBox(
                height: 65,
                child: CustomPaint(
                  painter: TrendPainter(
                    values,
                    Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: months
                  .map(
                    (m) => Expanded(
                      child: Text(
                        DateFormat(
                          'MMM',
                          'pt_BR',
                        ).format(m).replaceAll('.', ''),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget history() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      TextField(
        controller: search,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          labelText: 'Buscar descrição',
        ),
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: saving ? null : importStatement,
          icon: const Icon(Icons.file_open),
          label: const Text('Importar extrato'),
        ),
      ),
      const SizedBox(height: 8),
      ...rows(
        entries.where(
          (e) =>
              e.date.startsWith(monthKey(month)) &&
              (filter == null || filter == e.account) &&
              e.description.toLowerCase().contains(search.text.toLowerCase()),
        ),
      ),
    ],
  );

  Widget cards() {
    final options = accounts
        .where(
          (item) =>
              item.hasCard ||
              entries.any(
                (entry) =>
                    entry.cardAccount == item.id && entry.invoice != null,
              ),
        )
        .toList();
    final chosen = selectedAccount(options, card);
    if (chosen == null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Cadastre um cartão para acompanhar faturas e parcelas.'),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: saving ? null : () => setState(() => section = 3),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Gerenciar contas'),
            ),
          ),
        ],
      );
    }
    final cardId = chosen.id;
    final current = ledger.invoice(cardId, monthKey(month));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        accountChoice(
          'Cartão',
          chosen,
          options,
          (value) => setState(() => card = value),
        ),
        const SizedBox(height: 10),
        metric('Fatura em aberto', current.outstanding, highlight: true),
        const SizedBox(height: 8),
        Text('Compras ${brl(current.charges)} · Pago ${brl(current.paid)}'),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: saving || current.outstanding == 0
                ? null
                : () => newEntry(forCard: cardId),
            child: const Text('Registrar pagamento'),
          ),
        ),
        const SizedBox(height: 16),
        Text('Próximas faturas', style: Theme.of(context).textTheme.titleLarge),
        for (var i = 1; i <= 4; i++)
          ListTile(
            title: Text(
              DateFormat(
                'MMMM yyyy',
                'pt_BR',
              ).format(DateTime(month.year, month.month + i)),
            ),
            trailing: Text(
              brl(
                ledger
                    .invoice(
                      cardId,
                      monthKey(DateTime(month.year, month.month + i)),
                    )
                    .charges,
              ),
            ),
          ),
        const Divider(),
        ...rows(
          entries.where(
            (e) =>
                e.cardAccount == cardId &&
                (e.invoiceDelta(monthKey(month)) != 0 ||
                    (e.type == Movement.settlement &&
                        e.invoice == monthKey(month))),
          ),
        ),
      ],
    );
  }

  List<Widget> rows(Iterable<Entry> data) {
    if (data.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Text('Nenhum lançamento no período.'),
        ),
      ];
    }
    return data
        .map(
          (e) => ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 5),
            leading: Icon(
              e.payment == Payment.card
                  ? Icons.credit_card
                  : isAdjustment(e.type)
                  ? Icons.balance
                  : e.isCredit
                  ? Icons.south_west
                  : Icons.north_east,
            ),
            title: Text(
              e.description.isEmpty ? e.type.label : e.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${isAdjustment(e.type) ? e.type.label : e.payment.label} · ${accountLabel(e.account)}${isAdjustment(e.type) ? '' : ' · ${e.center.label}'}',
            ),
            trailing: Text(
              '${e.isCredit ? '+' : '−'}${brl(section == 2 && e.payment == Payment.card ? e.invoiceDelta(monthKey(month)).abs() : e.amountBrl)}',
            ),
          ),
        )
        .toList();
  }

  String accountLabel(String id) =>
      ledger.accounts[id]?.name ?? 'Conta não cadastrada';

  Widget accountChoice(
    String label,
    FinanceAccount? selected,
    List<FinanceAccount> options,
    ValueChanged<String> update,
  ) => DropdownButtonFormField<String>(
    key: ValueKey((label, selected?.id)),
    initialValue: selected?.id,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: options
        .map(
          (item) => DropdownMenuItem(
            value: item.id,
            child: Text(
              item.archived ? '${item.name} (arquivada)' : item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        )
        .toList(),
    onChanged: saving || options.isEmpty
        ? null
        : (value) {
            if (value != null) update(value);
          },
  );

  Widget choice<T extends Enum>(
    String label,
    T value,
    List<T> options,
    ValueChanged<T> update,
  ) => DropdownButtonFormField<T>(
    key: ValueKey((label, value)),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: options
        .map((e) => DropdownMenuItem(value: e, child: Text(e.label)))
        .toList(),
    onChanged: saving
        ? null
        : (value) {
            if (value != null) update(value);
          },
  );

  Widget entryForm() => Column(
    children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    type == Movement.settlement
                        ? 'Pagamento de fatura'
                        : 'Novo lançamento',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton.icon(
                  onPressed: saving
                      ? null
                      : () => setState(() => editing = false),
                  icon: const Icon(Icons.close),
                  label: const Text('Fechar'),
                ),
              ],
            ),
            if (type != Movement.settlement)
              SegmentedButton<Movement>(
                segments: const [
                  ButtonSegment(value: Movement.expense, label: Text('Saída')),
                  ButtonSegment(value: Movement.income, label: Text('Entrada')),
                ],
                selected: {type},
                onSelectionChanged: saving
                    ? null
                    : (s) => setState(() => type = s.single),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: amount,
              enabled: !saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              maxLength: 13,
              style: Theme.of(context).textTheme.headlineSmall,
              decoration: InputDecoration(
                labelText: 'Valor',
                suffixText: currency.label,
                counterText: '',
              ),
            ),
            const SizedBox(height: 10),
            if (type != Movement.settlement) ...[
              if (entryPayments.isNotEmpty)
                choice(
                  'Pagamento',
                  payment,
                  entryPayments,
                  (p) => setState(() => payment = p),
                )
              else
                const Text(
                  'Cadastre ou reative uma conta para concluir o lançamento.',
                ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: accountChoice(
                    type == Movement.settlement ? 'Pagar com' : 'Conta',
                    selectedAccount(entryAccounts, account),
                    entryAccounts,
                    (a) => setState(() => account = a),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: choice(
                    'Centro de custo',
                    center,
                    CostCenter.values,
                    (v) => setState(() => center = v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (type != Movement.settlement) ...[
              choice(
                'Moeda',
                currency,
                Money.values,
                (m) => setState(() => currency = m),
              ),
              if (currency != Money.brl) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: fx,
                  enabled: !saving,
                  maxLength: 16,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Câmbio em reais por 1 ${currency.label}',
                    counterText: '',
                  ),
                ),
              ],
            ],
            if (payment == Payment.card && type == Movement.expense) ...[
              const SizedBox(height: 10),
              TextField(
                controller: parts,
                enabled: !saving,
                maxLength: 2,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Número de parcelas',
                  counterText: '',
                ),
              ),
            ],
            TextButton.icon(
              onPressed: saving ? null : () => pickDate(),
              icon: const Icon(Icons.calendar_today),
              label: Text('Data: ${DateFormat('dd/MM/yyyy').format(date)}'),
            ),
            if (payment == Payment.card || type == Movement.settlement)
              TextButton.icon(
                onPressed: saving ? null : () => pickDate(invoice: true),
                icon: const Icon(Icons.credit_card),
                label: Text(
                  'Fatura: ${DateFormat('MMM yyyy', 'pt_BR').format(invoiceMonth)}',
                ),
              ),
            TextField(
              controller: detail,
              enabled: !saving,
              maxLength: maxDescription,
              decoration: const InputDecoration(
                labelText: 'Descrição (opcional)',
                counterText: '',
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: saving || entryAccounts.isEmpty ? null : record,
            icon: const Icon(Icons.check),
            label: Text(
              saving ? 'Salvando…' : 'Registrar ${type.label.toLowerCase()}',
            ),
          ),
        ),
      ),
    ],
  );
}

class TrendPainter extends CustomPainter {
  const TrendPainter(this.values, this.color);
  final List<int> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final minimum = values.reduce((a, b) => a < b ? a : b);
    final maximum = values.reduce((a, b) => a > b ? a : b);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = 3 + (size.width - 6) * i / (values.length - 1);
      final y = maximum == minimum
          ? size.height / 2
          : 5 +
                (size.height - 10) *
                    (maximum - values[i]) /
                    (maximum - minimum);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(TrendPainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.color != color;
}

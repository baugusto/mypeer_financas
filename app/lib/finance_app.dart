import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'account_settings.dart';
import 'category_settings.dart';
import 'import_csv.dart';
import 'import_ofx.dart';
import 'import_pdf.dart';
import 'import_xlsx.dart';
import 'ledger.dart';
import 'period_report.dart';
import 'statement_rows.dart';
import 'storage.dart';
import 'sync.dart';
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
  const FinanceApp({
    super.key,
    this.authenticate,
    this.openVault,
    this.createSyncClient,
  });

  final Future<bool> Function()? authenticate;
  final Future<Vault> Function()? openVault;
  final SyncClient Function()? createSyncClient;

  @override
  State<FinanceApp> createState() => _FinanceAppState();
}

class _FinanceAppState extends State<FinanceApp> with WidgetsBindingObserver {
  final navigator = GlobalKey<NavigatorState>();
  final authentication = LocalAuthentication();
  Vault? vault;
  Future<void>? closing;
  Completer<void>? resumeSignal;
  bool opening = false, foreground = true, systemFlow = false, locked = true;
  String? error;
  ThemeMode theme = ThemeMode.system;
  int lockGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    foreground = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addPostFrameCallback((_) => requestUnlock());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(vault?.close());
    super.dispose();
  }

  void requestUnlock() {
    if (mounted && foreground && locked && !systemFlow && !opening) {
      unawaited(unlock());
    }
  }

  Future<void> unlock({bool duringSystemFlow = false}) async {
    if (opening ||
        !foreground ||
        (systemFlow && !duringSystemFlow) ||
        !locked) {
      return;
    }
    final generation = lockGeneration;
    setState(() {
      opening = true;
      error = null;
    });
    try {
      await closing;
      final verified =
          await (widget.authenticate?.call() ??
              authentication.authenticate(
                localizedReason:
                    'Confirme sua identidade para abrir o cofre financeiro.',
                persistAcrossBackgrounding: false,
              ));
      if (!await readyToShow(generation)) return;
      if (!verified) {
        setState(() => error = 'Autentique-se para acessar o cofre.');
        return;
      }
      if (vault == null) {
        final next = await (widget.openVault?.call() ?? Vault.open());
        if (!await readyToShow(generation)) {
          await next.close();
          return;
        }
        vault = next;
      }
      setState(() => locked = false);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Confirme que o aparelho tem biometria ou código de bloqueio configurado.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => opening = false);
        if (generation != lockGeneration && foreground) requestUnlock();
      }
    }
  }

  Future<bool> readyToShow(int generation) async {
    if (mounted && generation == lockGeneration && !foreground) {
      final pending = resumeSignal ??= Completer<void>();
      await pending.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () {},
      );
    }
    return mounted && generation == lockGeneration && foreground;
  }

  void lock() {
    lockGeneration++;
    final old = vault;
    navigator.currentState?.popUntil((route) => route.isFirst);
    setState(() {
      vault = null;
      locked = true;
    });
    if (old != null) {
      closing = old.close();
      unawaited(closing);
    }
  }

  void setSystemFlow(bool active, {bool unlockOnReturn = true}) {
    systemFlow = active;
    if (!active && unlockOnReturn) requestUnlock();
  }

  Future<void> requireUnlocked(Vault expectedVault, String message) async {
    final generation = lockGeneration;
    if (await readyToShow(generation) && identical(vault, expectedVault)) {
      if (locked) await unlock(duringSystemFlow: true);
      if (mounted && foreground && !locked && identical(vault, expectedVault)) {
        return;
      }
    }
    throw FormatException(message);
  }

  Future<Map<Object?, Object?>?> pickStatement(Vault expectedVault) async {
    setSystemFlow(true);
    try {
      try {
        return await const MethodChannel('br.com.mypeer.financas/vault')
            .invokeMapMethod('pickStatement');
      } finally {
        if (mounted) {
          await requireUnlocked(
            expectedVault,
            'Desbloqueie o cofre para tentar importar o extrato novamente.',
          );
        }
      }
    } finally {
      setSystemFlow(false, unlockOnReturn: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      setState(() => foreground = true);
      resumeSignal?.complete();
      resumeSignal = null;
      requestUnlock();
      return;
    }
    setState(() {
      foreground = false;
      if (!opening || state != AppLifecycleState.inactive) locked = true;
    });
    if (state != AppLifecycleState.inactive && !systemFlow) {
      if (vault != null && !opening) {
        lock();
      } else if (opening) {
        lockGeneration++;
      }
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
    builder: (context, child) {
      final showLedger = foreground && !locked && vault != null;
      return Stack(
        children: [
          ExcludeFocus(
            excluding: !showLedger,
            child: Offstage(offstage: !showLedger, child: child!),
          ),
          if (!foreground)
            Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
              ),
            )
          else if (!showLedger)
            Scaffold(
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
                          label: Text(
                            opening ? 'Abrindo cofre…' : 'Desbloquear',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
    home: vault == null
        ? const SizedBox.shrink()
        : LedgerScreen(
            load: vault!.readLedger,
            save: vault!.saveAll,
            saveEntry: vault!.saveEntry,
            reviseEntry: vault!.reviseEntry,
            saveCategory: vault!.saveCategory,
            saveAccount: vault!.saveAccount,
            saveCenter: vault!.saveCenter,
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
            pickStatement: () async {
              final opened = vault;
              return opened == null ? null : pickStatement(opened);
            },
            onSync: (pageContext) async {
              final opened = vault;
              if (opened == null) return false;
              return await showDialog<bool>(
                    context: pageContext,
                    barrierDismissible: false,
                    builder: (_) => SyncPanel(
                      vault: opened,
                      onSystemFlow: (active) =>
                          setSystemFlow(active, unlockOnReturn: false),
                      onResume: () => requireUnlocked(
                        opened,
                        'Desbloqueie o cofre para tentar sincronizar novamente.',
                      ),
                      client: widget.createSyncClient?.call(),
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
    required this.saveEntry,
    this.reviseEntry,
    required this.saveCategory,
    required this.saveAccount,
    required this.saveCenter,
    required this.onLock,
    required this.onTheme,
    this.pickStatement,
    this.onSync,
  });

  final Future<Ledger> Function() load;
  final Future<int> Function(List<Entry>, {bool importing}) save;
  final Future<void> Function(Entry, String?) saveEntry;
  final Future<void> Function(Entry, String?, String?)? reviseEntry;
  final Future<void> Function(EntryCategory) saveCategory;
  final Future<void> Function(FinanceAccount, String?) saveAccount;
  final Future<void> Function(CostCenter, String?) saveCenter;
  final VoidCallback onLock, onTheme;
  final Future<Map<Object?, Object?>?> Function()? pickStatement;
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
  String? filter, account, card, accountFilter, invoiceCard;
  String? category, historyCenter;
  DateTimeRange? historyRange;
  Entry? editingOriginal;
  String? editingRevision;
  String get formTitle => editingOriginal != null
      ? 'Editar lançamento'
      : type == Movement.settlement
      ? 'Pagamento de fatura'
      : 'Novo lançamento';
  bool editingRate = false;
  Movement type = Movement.expense;
  Payment payment = Payment.pix;
  Money currency = Money.brl;
  String center = CostCenter.personal;
  Ledger ledger = Ledger([]);
  bool editing = false, saving = false, loading = true, loadFailed = false;
  bool invoiceMonthChosen = false;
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

  List<FinanceAccount> accountsFor(Payment method) {
    final original = editingOriginal;
    final existing = ledger.accounts[original?.account];
    final active = method == Payment.card ? creditAccounts : cashAccounts;
    if (existing != null && existing.archived && original?.payment == method) {
      return [...active, existing];
    }
    return active;
  }

  List<FinanceAccount> get entryAccounts => accountsFor(payment);

  List<Payment> get entryPayments => [
    for (final method in [
      Payment.pix,
      Payment.card,
      Payment.debit,
      Payment.voucher,
    ])
      if (accountsFor(method).isNotEmpty) method,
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
          if (editingOriginal?.center != center) {
            center = latest.costCenters.select(center);
          }
          if (!latest.accounts.containsKey(filter)) filter = null;
          loadFailed = false;
          if (editing && type != Movement.settlement && !isAdjustment(type)) {
            final methods = entryPayments;
            if (methods.isNotEmpty && !methods.contains(payment)) {
              payment = methods.first;
            }
          }
        });
      }
    } catch (_) {
      if (mounted) setState(() => loadFailed = true);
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
    final kinds =
        [
              ...newAccountKinds,
              if (current != null && !newAccountKinds.contains(current.kind))
                current.kind,
            ]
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

  Future<void> manageCategories() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CategorySettings(
          categories: ledger.categories,
          save: widget.saveCategory,
        ),
      ),
    );
    if (mounted) await refresh();
  }

  Future<void> editCenter(CostCenter? current) async {
    if (saving) return;
    final previous = ledger.costCenters.changes[current?.id]?.id;
    final result = await showDialog<CostCenter>(
      context: context,
      builder: (_) => CenterEditor(center: current),
    );
    if (!mounted || result == null) return;
    await storeCenter(result, previous);
  }

  Future<void> removeCenter(CostCenter value) async {
    if (saving || ledger.costCenters.active.length == 1) return;
    final previous = ledger.costCenters.changes[value.id]?.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Remover ${value.name}?'),
        content: const Text(
          'O centro sai dos próximos lançamentos. Os anteriores continuam no histórico.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await storeCenter(
      CostCenter(value.id, value.name, removed: true),
      previous,
    );
  }

  Future<void> storeCenter(CostCenter result, String? previous) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.saveCenter(result, previous);
      await refresh();
      if (mounted) {
        notify(
          result.removed
              ? 'Centro de custo removido.'
              : 'Centro de custo salvo.',
        );
      }
    } on FormatException catch (problem) {
      if (mounted) notify(problem.message);
    } catch (_) {
      if (mounted) notify('Não foi possível salvar o centro de custo.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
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
    if (saving || editing) return;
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
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    amount.clear();
    detail.clear();
    final defaults = ledger.entryDefaults;
    final openingCurrency = forInvoice ? Money.brl : defaults.currency;
    setRate(openingCurrency);
    parts.text = '1';
    setState(() {
      editing = true;
      editingOriginal = null;
      editingRevision = null;
      date = DateTime.now();
      invoiceMonth = forInvoice ? month : DateTime(date.year, date.month);
      invoiceMonthChosen = forInvoice;
      invoiceCard = forCard;
      type = forInvoice ? Movement.settlement : Movement.expense;
      payment = cashAccounts.isNotEmpty ? Payment.pix : Payment.card;
      if (!forInvoice &&
          ledger.accounts[account]?.kind == AccountKind.debitCard) {
        payment = Payment.debit;
      }
      currency = openingCurrency;
      editingRate = currency != Money.brl && fx.text.isEmpty;
      center = ledger.costCenters.select(defaults.center);
      category = null;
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

  void dismissEntry() => setState(() {
    editing = false;
    editingOriginal = null;
    editingRevision = null;
  });

  void editEntry(Entry entry) {
    if (saving || editing || widget.reviseEntry == null) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() {
      editing = true;
      editingOriginal = entry;
      editingRevision = ledger.entryRevisions[entry.id]?.id;
      date = exactDay(entry.date);
      type = entry.type;
      payment = entry.payment;
      account = entry.account;
      center = entry.center;
      currency = entry.currency;
      category = ledger.entryCategoryIds[entry.id];
      invoiceCard = type == Movement.settlement ? entry.cardAccount : null;
      invoiceMonth = entry.invoice == null
          ? DateTime(date.year, date.month)
          : exactDay('${entry.invoice}-01');
      invoiceMonthChosen = entry.invoice != null;
      amount.text =
          '${entry.amount ~/ 100},${(entry.amount % 100).toString().padLeft(2, '0')}';
      fx.text = currency == Money.brl ? '' : formatRate(entry.fx);
      editingRate = false;
      detail.text = entry.description;
      parts.text = entry.installments.toString();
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
        id: editingOriginal?.id ?? randomId(),
        date: dayKey(date),
        type: type,
        payment: payment,
        account: selected.id,
        settlementCard: invoiceCard == selected.id ? null : invoiceCard,
        currency: currency,
        center: center,
        amount: decimalUnits(amount.text, 2),
        fx: currency == Money.brl ? fxUnit : decimalUnits(fx.text, 6),
        description: detail.text,
        invoice: payment == Payment.card || type == Movement.settlement
            ? monthKey(invoiceMonth)
            : null,
        installments: payment == Payment.card && type == Movement.expense
            ? int.tryParse(parts.text) ?? 0
            : 1,
      );
      setState(() => saving = true);
      final revising = editingOriginal != null;
      if (revising) {
        await widget.reviseEntry!(entry, category, editingRevision);
      } else {
        await widget.saveEntry(entry, category);
      }
      if (!mounted) return;
      setState(() {
        editing = false;
        editingOriginal = null;
        editingRevision = null;
        month = entry.type == Movement.settlement
            ? invoiceMonth
            : DateTime(date.year, date.month);
      });
      await refresh();
      if (mounted) {
        notify(revising ? 'Lançamento atualizado.' : 'Salvo neste aparelho.');
      }
    } on FormatException catch (problem) {
      if (mounted) notify(problem.message);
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
      final file = await widget.pickStatement?.call();
      if (file == null || !mounted) return;
      final suffix = file['extension'] as String;
      final bytes = file['bytes'] as Uint8List;
      final limit = switch (suffix) {
        'csv' || 'ofx' => maxImportBytes,
        'xlsx' => maxXlsxBytes,
        'pdf' => maxPdfBytes,
        _ => throw const FormatException(
          'Escolha um extrato CSV, OFX, XLSX ou PDF.',
        ),
      };
      if (bytes.isEmpty || bytes.length > limit) {
        throw FormatException(
          'Escolha um arquivo de até ${limit ~/ (1024 * 1024)} MB.',
        );
      }
      final existing = {
        for (final entry in ledger.originalEntries) entry.id: entry,
      };
      final csv = suffix == 'csv' ? await readCsv(bytes, chosen.id) : null;
      if (!mounted) return;
      final arq = csv?.arq;
      final List<Entry> rows;
      var duplicates = 0;
      if (arq != null) {
        final imported = arq.ids.where(existing.containsKey).toSet();
        if (imported.length == arq.ids.length) {
          notify('Este extrato já foi importado.');
          return;
        }
        final rate = await pickArqPurchaseRate(arq.currency);
        if (!mounted || rate == null) return;
        rows = arq.entriesAt(rate, alreadyImported: imported);
        duplicates = imported.length;
      } else {
        rows = await switch (suffix) {
          'ofx' => readOfx(bytes, chosen.id),
          'xlsx' => readXlsx(bytes, chosen.id),
          'pdf' => readPdf(bytes, chosen.id),
          _ => Future.value(csv!.entries),
        };
        if (!mounted) return;
      }
      final newRows = <Entry>[];
      for (final entry in rows) {
        final previous = existing[entry.id];
        if (previous == null) {
          newRows.add(entry);
        } else if (previous.date != entry.date ||
            previous.cashDelta != entry.cashDelta) {
          throw const FormatException(
            'O extrato mudou a data ou o valor de um lançamento já importado. Confira os arquivos.',
          );
        } else {
          duplicates++;
        }
      }
      if (newRows.isEmpty) {
        notify('Este extrato já foi importado.');
        return;
      }
      var credits = 0, debits = 0;
      for (final row in newRows) {
        if (row.isCredit) {
          credits += row.amountBrl;
        } else {
          debits += row.amountBrl;
        }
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
                Text('Entradas ${brl(credits)} · Saídas ${brl(debits)}'),
                if (arq != null)
                  const Text(
                    'Compras e vendas de moeda e liquidações diárias movimentam o saldo.',
                  ),
                if (arq != null && arq.balanceDifference > 0)
                  Text(
                    'A soma do CSV difere do saldo informado em ${_money(arq.balanceDifference, arq.currency)}.',
                  ),
                if (duplicates > 0)
                  Text('$duplicates registro(s) já importado(s).'),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: newRows.length,
                    itemBuilder: (context, index) {
                      final entry = newRows[index];
                      return ListTile(
                        title: Text(
                          entry.description.isEmpty
                              ? entry.type.label
                              : entry.description,
                        ),
                        subtitle: Text(
                          DateFormat('dd/MM/yyyy').format(exactDay(entry.date)),
                        ),
                        trailing: arq == null
                            ? Text(brl(entry.cashDelta))
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    _money(
                                      entry.isCredit
                                          ? entry.amount
                                          : -entry.amount,
                                      entry.currency,
                                    ),
                                  ),
                                  Text(
                                    brl(entry.cashDelta),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ],
                              ),
                      );
                    },
                  ),
                ),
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
      final defaultCenter = ledger.costCenters.select(CostCenter.personal);
      final count = await widget.save(
        newRows.map((entry) => entry.withCenter(defaultCenter)).toList(),
        importing: true,
      );
      await refresh();
      if (mounted) notify('$count lançamento(s) salvo(s) no aparelho.');
    } on PlatformException catch (problem) {
      if (mounted) {
        notify(switch (problem.code) {
          'format' => 'Escolha um extrato CSV, OFX, XLSX ou PDF.',
          'size' => 'O arquivo está vazio ou excede o limite de tamanho.',
          _ => 'Não foi possível abrir o arquivo selecionado.',
        });
      }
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

  Future<int?> pickArqPurchaseRate(Money currency) {
    final remembered = ledger.entryDefaults.rates[currency];
    var typed = remembered == null ? '' : formatRate(remembered);
    String? error;
    final unit = currency == Money.eur ? 'euro' : 'dólar';
    return showDialog<int>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, change) {
          void confirm() {
            try {
              final parsed = decimalUnits(typed, 6);
              if (parsed < 1 || parsed > maxFx) {
                throw const FormatException('Câmbio fora do limite.');
              }
              Navigator.pop(dialog, parsed);
            } on FormatException {
              change(() => error = 'Informe uma taxa válida, maior que zero.');
            }
          }

          return AlertDialog(
            title: const Text('Câmbio na compra da moeda'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Informe quanto você pagou em reais por 1 $unit. Use o custo médio se comprou em taxas diferentes.',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  autofocus: true,
                  initialValue: typed,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (value) => typed = value,
                  onFieldSubmitted: (_) => confirm(),
                  decoration: InputDecoration(
                    labelText: 'Reais por $unit',
                    errorText: error,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Cancelar'),
              ),
              FilledButton(onPressed: confirm, child: const Text('Continuar')),
            ],
          );
        },
      ),
    );
  }

  void shift(int step) =>
      setState(() => month = DateTime(month.year, month.month + step));

  Future<void> pickDate({bool invoice = false}) async {
    final current = invoice ? invoiceMonth : date;
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(max(2100, current.year), 12, 31),
      initialDate: current,
    );
    if (mounted && value != null) {
      setState(() {
        if (invoice) {
          invoiceMonth = DateTime(value.year, value.month);
          invoiceMonthChosen = true;
        } else {
          date = value;
          if (!invoiceMonthChosen) {
            invoiceMonth = DateTime(value.year, value.month);
          }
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
        (Icons.account_balance_wallet_outlined, 'Contas'),
        (Icons.settings_outlined, 'Ajustes'),
      ];
      final page = switch (section) {
        1 => history(),
        2 => cards(),
        3 => accountOverview(wide),
        4 => AccountSettings(
          ledger: ledger,
          accounts: accounts,
          saving: saving,
          onEdit: editAccount,
          onArchive: toggleArchive,
          onAdjustment: adjustBalance,
          onEditCenter: editCenter,
          onRemoveCenter: removeCenter,
          onCategories: manageCategories,
        ),
        _ => summary(wide),
      };
      return Scaffold(
        appBar: AppBar(
          leading: editing && !wide
              ? BackButton(onPressed: saving ? null : dismissEntry)
              : null,
          title: Text(editing && !wide ? formTitle : 'MyPeer Finanças'),
          actions: [
            if (widget.onSync != null && !editing && !loading && !loadFailed)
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
              : loadFailed
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Não foi possível ler o cofre.'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () async {
                            setState(() => loading = true);
                            await refresh();
                          },
                          child: const Text('Tentar novamente'),
                        ),
                      ],
                    ),
                  ),
                )
              : wide
              ? Row(
                  children: [
                    NavigationRail(
                      scrollable: true,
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
                          if (section < 3 && !(section == 1 && editing))
                            toolbar(wide: true),
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: page),
                                if (editing)
                                  Expanded(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        border: Border(
                                          left: BorderSide(
                                            color: Theme.of(context)
                                                .dividerColor,
                                          ),
                                        ),
                                      ),
                                      child: entryForm(wide: true),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : editing
              ? entryForm(wide: false)
              : Column(
                  children: [
                    if (section < 3) toolbar(wide: false),
                    Expanded(child: page),
                  ],
                ),
        ),
        bottomNavigationBar: wide || editing || loading || loadFailed
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (section != 4)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                      child: FilledButton.icon(
                        onPressed: saving ? null : newEntry,
                        icon: const Icon(Icons.add),
                        label: const Text('Novo lançamento'),
                      ),
                    ),
                  NavigationBar(
                    selectedIndex: section,
                    onDestinationSelected: (index) =>
                        setState(() => section = index),
                    destinations: screens
                        .map(
                          (p) => NavigationDestination(
                            icon: Icon(p.$1),
                            label: p.$2,
                          ),
                        )
                        .toList(),
                  ),
                ],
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
        if (section != 1 || historyRange == null)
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
    final previous = monthKey(DateTime(month.year, month.month - 1));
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
              child: metric(
                'Entradas',
                ledger.income(key, account: filter),
                previous: ledger.income(previous, account: filter),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: metric(
                'Gastos',
                ledger.spending(key, account: filter),
                previous: ledger.spending(previous, account: filter),
                spending: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        trend('Evolução do saldo', (m) => ledger.balance(m, account: filter)),
        const SizedBox(height: 10),
        trend(
          'Consumo por fatura',
          (m) => ledger.cardSpending(m, account: filter),
          spending: true,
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

  Widget variation(
    int value,
    int previous, {
    bool spending = false,
    bool compact = false,
  }) {
    final change = monthlyVariation(value, previous);
    final style = Theme.of(context).textTheme.labelSmall;
    final scheme = Theme.of(context).colorScheme;
    final positive = change != null && change > 0;
    final favorable = positive != spending;
    final color = change == null || change == 0
        ? scheme.onSurfaceVariant
        : favorable
        ? (scheme.brightness == Brightness.dark
              ? const Color(0xFF76DCA6)
              : const Color(0xFF176B42))
        : scheme.error;
    final label = change == null
        ? (compact ? '—' : 'Sem base')
        : '${change > 0
              ? '+'
              : change < 0
              ? '−'
              : ''}${NumberFormat.decimalPercentPattern(locale: 'pt_BR', decimalDigits: change == 0 ? 0 : 1).format(change.abs())}';
    return Text(
      compact ? label : '$label vs. mês anterior',
      style: style?.copyWith(color: color, fontWeight: FontWeight.w600),
      maxLines: compact ? 1 : 2,
    );
  }

  Widget metric(
    String label,
    int value, {
    bool highlight = false,
    int? previous,
    bool spending = false,
  }) => Card(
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
          if (previous != null) ...[
            const SizedBox(height: 4),
            variation(value, previous, spending: spending),
          ],
        ],
      ),
    ),
  );

  Future<void> showPeriodReport(bool cardSpending) async {
    final today = DateTime.now();
    final selected = monthKey(month) == monthKey(today)
        ? today
        : DateTime(month.year, month.month + 1, 0);
    await showDialog<void>(
      context: context,
      builder: (_) => PeriodReport(
        ledger: ledger,
        initialDay: selected,
        cardSpending: cardSpending,
        account: filter,
      ),
    );
  }

  Widget trend(
    String title,
    int Function(String) value, {
    bool spending = false,
  }) {
    final months = List.generate(
      6,
      (i) => DateTime(month.year, month.month - 5 + i),
    );
    final values = months.map((m) => value(monthKey(m))).toList();
    final firstPrevious = value(
      monthKey(DateTime(month.year, month.month - 6)),
    );
    final fullMonth = DateFormat('MMMM yyyy', 'pt_BR');
    final shortMonth = DateFormat('MMM', 'pt_BR');
    final abbreviated = NumberFormat.compact(locale: 'pt_BR');
    final styles = Theme.of(context).textTheme;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => showPeriodReport(spending),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text(title, style: styles.titleSmall)),
                  const Icon(
                    Icons.chevron_right,
                    semanticLabel: 'Ver relatório diário e semanal',
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    brl(values.last),
                    style: styles.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  variation(
                    values.last,
                    values[values.length - 2],
                    spending: spending,
                  ),
                ],
              ),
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
                children: [
                  for (var index = 0; index < months.length; index++)
                    Expanded(
                      child: Tooltip(
                        message:
                            '${fullMonth.format(months[index])} · ${brl(values[index])}',
                        child: Column(
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                shortMonth
                                    .format(months[index])
                                    .replaceAll('.', ''),
                                style: styles.labelSmall,
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                abbreviated.format(values[index] / 100),
                                style: styles.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: variation(
                                values[index],
                                index == 0 ? firstPrevious : values[index - 1],
                                spending: spending,
                                compact: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> pickHistoryRange() async {
    final previous = historyRange;
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: previous,
    );
    if (mounted && selected != null) {
      setState(() => historyRange = selected);
    }
  }

  Widget history() {
    final theme = Theme.of(context);
    final key = monthKey(month);
    final range = historyRange;
    final start = range == null ? null : dayKey(range.start);
    final end = range == null ? null : dayKey(range.end);
    final shortDate = DateFormat('dd/MM/yy', 'pt_BR');
    final query = search.text.trim().toLowerCase();
    final matches = entries
        .where((entry) {
          final withinPeriod = start == null || end == null
              ? entry.date.startsWith(key)
              : entry.date.compareTo(start) >= 0 &&
                    entry.date.compareTo(end) <= 0;
          return withinPeriod &&
              (filter == null || filter == entry.account) &&
              (historyCenter == null || historyCenter == entry.center) &&
              entry.description.toLowerCase().contains(query);
        })
        .toList(growable: false);
    final expenses = matches.where((entry) => entry.type == Movement.expense);
    final total = expenses.fold(0, (sum, entry) => sum + entry.amountBrl);
    final currencies = expenses.map((entry) => entry.currency).toSet();
    final foreignCurrency =
        currencies.length == 1 && !currencies.contains(Money.brl)
        ? currencies.single
        : null;
    final foreignTotal = foreignCurrency == null
        ? null
        : _money(
            expenses.fold(0, (sum, entry) => sum + entry.amount),
            foreignCurrency,
          );
    final centers = ledger.costCenters.registered.values.toList();
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: 1 + max(1, matches.length),
      itemBuilder: (context, index) {
        if (index != 0) {
          return matches.isEmpty ? emptyEntries : entryTile(matches[index - 1]);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Histórico de lançamentos', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey(historyCenter),
              initialValue: centers.any((item) => item.id == historyCenter)
                  ? historyCenter
                  : '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Centro de custo'),
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('Todos os centros'),
                ),
                for (final item in centers)
                  DropdownMenuItem(
                    value: item.id,
                    child: Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: saving
                  ? null
                  : (value) => setState(
                      () => historyCenter = value == '' ? null : value,
                    ),
            ),
            Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: saving ? null : pickHistoryRange,
                  icon: const Icon(Icons.date_range_outlined),
                  label: Text(
                    range == null
                        ? 'Selecionar período'
                        : '${shortDate.format(range.start)} – ${shortDate.format(range.end)}',
                  ),
                ),
                if (range != null)
                  IconButton(
                    tooltip: 'Voltar ao mês selecionado',
                    onPressed: () => setState(() => historyRange = null),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            SizedBox(
              width: double.infinity,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Gasto no período'),
                      Text(brl(total), style: theme.textTheme.headlineSmall),
                      Text(
                        [
                          ?foreignTotal,
                          expenses.length == 1
                              ? '1 despesa'
                              : '${expenses.length} despesas',
                        ].join(' · '),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'Buscar descrição',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: saving ? null : importStatement,
              icon: const Icon(Icons.file_open),
              label: const Text('Importar extrato'),
            ),
            Text(
              'CSV (inclui ARQ), OFX, XLSX ou PDF com texto',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }

  Widget accountOverview(bool wide) {
    final today = DateTime.now();
    final todayKey = dayKey(today);
    final options = accounts.where((item) => item.hasCash).toList();
    final chosen = options
        .where((item) => item.id == accountFilter)
        .firstOrNull;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        accountChoice(
          'Conta',
          chosen,
          options,
          (value) =>
              setState(() => accountFilter = value.isEmpty ? null : value),
          allLabel: 'Todas as contas',
        ),
        const SizedBox(height: 10),
        metric(
          'Saldo atual',
          ledger.balanceOn(today, account: chosen?.id),
          highlight: true,
        ),
        const SizedBox(height: 8),
        if (chosen == null)
          for (final item in options)
            ListTile(
              title: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(item.archived ? 'Arquivada' : item.kind.label),
              trailing: Text(brl(ledger.balanceOn(today, account: item.id))),
              onTap: () => setState(() => accountFilter = item.id),
            ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: saving ? null : () => setState(() => section = 4),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Gerenciar contas'),
            ),
            if (wide && !editing)
              FilledButton.icon(
                onPressed: saving ? null : newEntry,
                icon: const Icon(Icons.add),
                label: const Text('Novo lançamento'),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Últimas movimentações',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        ...rows(
          entries
              .where(
                (entry) =>
                    entry.cashDelta != 0 &&
                    entry.date.compareTo(todayKey) <= 0 &&
                    (chosen == null || entry.account == chosen.id),
              )
              .take(20),
        ),
      ],
    );
  }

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
    if (options.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Cadastre um cartão para acompanhar faturas e parcelas.'),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: saving ? null : () => setState(() => section = 4),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Gerenciar contas'),
            ),
          ),
        ],
      );
    }
    final chosen = options.length == 1
        ? options.single
        : options.where((item) => item.id == card).firstOrNull;
    final ids = chosen == null
        ? options.map((item) => item.id).toSet()
        : {chosen.id};
    final current = ledger.allInvoices(ids, monthKey(month));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        accountChoice(
          'Cartão',
          chosen,
          options,
          (value) => setState(() => card = value.isEmpty ? null : value),
          allLabel: options.length > 1 ? 'Todos os cartões' : null,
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
                : () async {
                    final selected =
                        chosen ??
                        await showDialog<FinanceAccount>(
                          context: context,
                          builder: (dialog) => SimpleDialog(
                            title: const Text('Qual fatura você vai pagar?'),
                            children: options
                                .where(
                                  (item) =>
                                      ledger
                                          .invoice(item.id, monthKey(month))
                                          .outstanding >
                                      0,
                                )
                                .map(
                                  (item) => SimpleDialogOption(
                                    onPressed: () =>
                                        Navigator.pop(dialog, item),
                                    child: Text(item.name),
                                  ),
                                )
                                .toList(),
                          ),
                        );
                    if (mounted && selected != null) {
                      await newEntry(forCard: selected.id);
                    }
                  },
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
                    .allInvoices(
                      ids,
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
                ids.contains(e.cardAccount) &&
                (e.invoiceDelta(monthKey(month)) != 0 ||
                    (e.type == Movement.settlement &&
                        e.invoice == monthKey(month))),
          ),
        ),
      ],
    );
  }

  static const emptyEntries = Padding(
    padding: EdgeInsets.symmetric(vertical: 14),
    child: Text('Nenhum lançamento no período.'),
  );

  List<Widget> rows(Iterable<Entry> data) =>
      data.isEmpty ? [emptyEntries] : data.map(entryTile).toList();

  Widget entryTile(Entry entry) {
    final cardView = section == 2;
    final value = cardView && entry.payment == Payment.card
        ? entry.invoiceDelta(monthKey(month)).abs()
        : entry.amountBrl;
    final category = ledger.categoryFor(entry);
    final showOriginal = section == 1 && entry.currency != Money.brl;
    final title = entry.description.isNotEmpty
        ? entry.description
        : category?.name ?? entry.type.label;
    final sign = entry.isCredit ? '+' : '−';
    final canEdit = widget.reviseEntry != null && !editing && !saving;
    final amountLabel = showOriginal
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$sign${_money(entry.amount, entry.currency)}'),
              Text(brl(value), style: Theme.of(context).textTheme.bodySmall),
            ],
          )
        : Text('$sign${brl(value)}');
    return ListTile(
      onTap: canEdit ? () => editEntry(entry) : null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 5),
      leading: Icon(
        category != null && section == 1
            ? categoryIcon(category.id)
            : entry.payment == Payment.card
            ? Icons.credit_card
            : isAdjustment(entry.type)
            ? Icons.balance
            : entry.isCredit
            ? Icons.south_west
            : Icons.north_east,
      ),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (section != 0)
            DateFormat('dd/MM', 'pt_BR').format(exactDay(entry.date)),
          if (category != null && entry.description.isNotEmpty) category.name,
          isAdjustment(entry.type) ? entry.type.label : entry.payment.label,
          accountLabel(cardView ? entry.cardAccount : entry.account),
          if (!isAdjustment(entry.type) && section != 3)
            ledger.costCenters.nameOf(entry.center),
        ].join(' · '),
      ),
      trailing: canEdit
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                amountLabel,
                const SizedBox(width: 7),
                const Icon(
                  Icons.edit_outlined,
                  size: 16,
                  semanticLabel: 'Editar lançamento',
                ),
              ],
            )
          : amountLabel,
    );
  }

  String accountLabel(String id) =>
      ledger.accounts[id]?.name ?? 'Conta não cadastrada';

  Widget accountChoice(
    String label,
    FinanceAccount? selected,
    List<FinanceAccount> options,
    ValueChanged<String> update, {
    String? allLabel,
  }) => DropdownButtonFormField<String>(
    key: ValueKey((label, selected?.id, allLabel)),
    initialValue: selected?.id ?? (allLabel == null ? null : ''),
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      if (allLabel != null) DropdownMenuItem(value: '', child: Text(allLabel)),
      ...options.map(
        (item) => DropdownMenuItem(
          value: item.id,
          child: Text(
            item.archived ? '${item.name} (arquivada)' : item.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    ],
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

  static String currencySymbol(Money money) => switch (money) {
    Money.brl => r'R$',
    Money.eur => '€',
    Money.usd => r'US$',
  };

  static String _money(int cents, Money money) => NumberFormat.currency(
    locale: 'pt_BR',
    symbol: currencySymbol(money),
  ).format(cents / 100);

  String formatRate(int rate) => (NumberFormat(
    '0.00####',
    'pt_BR',
  )..turnOffGrouping()).format(rate / fxUnit);

  void setRate(Money selected) {
    final remembered = ledger.entryDefaults.rates[selected];
    fx.text = remembered == null ? '' : formatRate(remembered);
  }

  void selectCurrency(Money selected) {
    if (selected == currency) return;
    setState(() {
      currency = selected;
      setRate(selected);
      editingRate = selected != Money.brl && fx.text.isEmpty;
    });
  }

  int? get equivalentInBrl {
    if (currency == Money.brl) return null;
    try {
      final cents = decimalUnits(amount.text, 2);
      final rate = decimalUnits(fx.text, 6);
      if (cents < 1 || cents > maxAmount || rate < 1 || rate > maxFx) {
        return null;
      }
      return convertToBrl(cents, rate);
    } on FormatException {
      return null;
    }
  }

  Future<void> editPayment() async {
    var method = payment;
    var selection = selectedAccount(entryAccounts, account)?.id;
    final result = await showDialog<(Payment, String)>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, change) {
          final options = accountsFor(method);
          final selected = selectedAccount(options, selection);
          return AlertDialog(
            title: const Text('Pagamento'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                choice('Forma de pagamento', method, entryPayments, (value) {
                  change(() => method = value);
                }),
                const SizedBox(height: 12),
                accountChoice(
                  'Conta',
                  selected,
                  options,
                  (value) => change(() => selection = value),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: selected == null
                    ? null
                    : () => Navigator.pop(dialog, (method, selected.id)),
                child: const Text('Confirmar'),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      payment = result.$1;
      account = result.$2;
    });
  }

  Widget paymentField() {
    final resource = selectedAccount(entryAccounts, account);
    final method = payment == Payment.debit ? 'Débito' : payment.label;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: saving || entryPayments.isEmpty ? null : editPayment,
      child: InputDecorator(
        decoration: const InputDecoration(labelText: 'Pagamento'),
        child: Row(
          children: [
            Expanded(
              child: Text(
                resource == null ? 'Escolher' : '$method · ${resource.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.expand_more, size: 20),
          ],
        ),
      ),
    );
  }

  Widget centerField() => DropdownButtonFormField<String>(
    key: ValueKey(center),
    initialValue: center,
    isExpanded: true,
    decoration: const InputDecoration(labelText: 'Centro de custo'),
    items:
        [
          ...ledger.costCenters.active.values,
          if (!ledger.costCenters.active.containsKey(center))
            CostCenter(
              center,
              ledger.costCenters.nameOf(center),
              removed: true,
            ),
        ].map((item) {
          return DropdownMenuItem(
            value: item.id,
            child: Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          );
        }).toList(),
    onChanged: saving
        ? null
        : (value) {
            if (value != null) setState(() => center = value);
          },
  );

  Widget amountCard(bool isSettlement) {
    final theme = Theme.of(context);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: amount,
                    enabled: !saving,
                    onChanged: (_) => setState(() {}),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    maxLength: 13,
                    style: theme.textTheme.headlineMedium,
                    decoration: InputDecoration(
                      labelText: 'Valor',
                      prefixText: '${currencySymbol(currency)} ',
                      hintText: '0,00',
                      counterText: '',
                      filled: false,
                      border: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
                if (!isSettlement)
                  PopupMenuButton<Money>(
                    tooltip: 'Moeda',
                    enabled: !saving,
                    initialValue: currency,
                    onSelected: selectCurrency,
                    itemBuilder: (_) => [
                      for (final item in Money.values)
                        PopupMenuItem(value: item, child: Text(item.label)),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(currency.label),
                          const Icon(Icons.expand_more, size: 18),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (currency != Money.brl) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: editingRate
                  ? TextField(
                      controller: fx,
                      enabled: !saving,
                      onChanged: (_) => setState(() {}),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      maxLength: 16,
                      decoration: InputDecoration(
                        labelText: 'Câmbio em reais por 1 ${currency.label}',
                        counterText: '',
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Último câmbio · ${currencySymbol(currency)} 1 = R\$ ${fx.text}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: saving
                              ? null
                              : () => setState(() => editingRate = true),
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text('Editar'),
                        ),
                      ],
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget categoryChoices() {
    final theme = Theme.of(context);
    final categories = ledger.categories.where(
      (item) => !item.archived || item.id == category,
    );
    if (categories.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Categoria (opcional)', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (_, constraints) {
            const spacing = 6.0;
            final width = constraints.maxWidth;
            final tileWidth = width < 278 ? width : (width - spacing) / 2;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final item in categories)
                  SizedBox(
                    width: tileWidth,
                    child: ChoiceChip(
                      label: Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      avatar: Icon(
                        category == item.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: 18,
                      ),
                      showCheckmark: false,
                      selected: category == item.id,
                      onSelected: saving
                          ? null
                          : (chosen) => setState(
                              () => category = chosen ? item.id : null,
                            ),
                      side: BorderSide(
                        color: category == item.id
                            ? theme.colorScheme.primary
                            : theme.dividerColor,
                      ),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget entryForm({required bool wide}) {
    final isSettlement = type == Movement.settlement;
    final adjustment = isAdjustment(type);
    final converted = equivalentInBrl;
    final theme = Theme.of(context);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            children: [
              if (wide || isSettlement)
                Row(
                  children: [
                    Expanded(
                      child: Text(formTitle, style: theme.textTheme.titleLarge),
                    ),
                    if (wide)
                      IconButton(
                        onPressed: saving ? null : dismissEntry,
                        tooltip: 'Fechar',
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
              if (!isSettlement) ...[
                SegmentedButton<Movement>(
                  segments: adjustment
                      ? const [
                          ButtonSegment(
                            value: Movement.adjustmentOut,
                            label: Text('Reduzir saldo'),
                          ),
                          ButtonSegment(
                            value: Movement.adjustmentIn,
                            label: Text('Aumentar saldo'),
                          ),
                        ]
                      : const [
                          ButtonSegment(
                            value: Movement.expense,
                            label: Text('Saída'),
                            icon: Icon(Icons.north_east),
                          ),
                          ButtonSegment(
                            value: Movement.income,
                            label: Text('Entrada'),
                            icon: Icon(Icons.south_west),
                          ),
                        ],
                  selected: {type},
                  showSelectedIcon: false,
                  onSelectionChanged: saving
                      ? null
                      : (values) => setState(() => type = values.single),
                ),
                const SizedBox(height: 10),
              ],
              amountCard(isSettlement || adjustment),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (_, constraints) {
                  final paymentControl = isSettlement || adjustment
                      ? accountChoice(
                          isSettlement ? 'Pagar com' : 'Conta',
                          selectedAccount(entryAccounts, account),
                          entryAccounts,
                          (a) => setState(() => account = a),
                        )
                      : paymentField();
                  if (adjustment) return paymentControl;
                  return constraints.maxWidth < 300
                      ? Column(
                          children: [
                            centerField(),
                            const SizedBox(height: 8),
                            paymentControl,
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(child: centerField()),
                            const SizedBox(width: 8),
                            Expanded(child: paymentControl),
                          ],
                        );
                },
              ),
              if (!isSettlement && !adjustment) ...[
                const SizedBox(height: 13),
                categoryChoices(),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: detail,
                enabled: !saving,
                maxLength: maxDescription,
                decoration: const InputDecoration(
                  labelText: 'Descrição (opcional)',
                  counterText: '',
                ),
              ),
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
              Wrap(
                children: [
                  TextButton.icon(
                    onPressed: saving ? null : () => pickDate(),
                    icon: const Icon(Icons.calendar_today),
                    label: Text(
                      'Data: ${DateFormat('dd/MM/yyyy').format(date)}',
                    ),
                  ),
                  if (payment == Payment.card || isSettlement)
                    TextButton.icon(
                      onPressed: saving ? null : () => pickDate(invoice: true),
                      icon: const Icon(Icons.credit_card),
                      label: Text(
                        'Fatura: ${DateFormat('MMM yyyy', 'pt_BR').format(invoiceMonth)}',
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (converted != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      const Expanded(child: Text('Equivalente em reais')),
                      Text(brl(converted), style: theme.textTheme.titleMedium),
                    ],
                  ),
                ),
              FilledButton.icon(
                onPressed: saving || entryAccounts.isEmpty ? null : record,
                icon: const Icon(Icons.check),
                label: Text(
                  saving
                      ? 'Salvando…'
                      : editingOriginal != null
                      ? 'Salvar alterações'
                      : 'Registrar ${type.label.toLowerCase()}',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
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

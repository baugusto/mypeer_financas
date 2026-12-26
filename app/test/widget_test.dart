import 'dart:convert';
import 'dart:typed_data';

import 'package:financas/finance_app.dart';
import 'package:financas/ledger.dart';
import 'package:financas/period_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  testWidgets('edita lançamento no histórico e mantém o identificador', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    final account = FinanceAccount(
      id: randomId(),
      name: 'Wise',
      kind: AccountKind.checking,
    );
    final change = AccountChange(randomId(), account, 1);
    final original = Entry(
      id: randomId(),
      date: dayKey(DateTime.now()),
      type: Movement.expense,
      payment: Payment.debit,
      account: account.id,
      currency: Money.eur,
      center: CostCenter.personal,
      amount: 1850,
      fx: 6200000,
      description: 'Café antigo',
    );
    final revisions = <String, EntryRevision>{};
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 950);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          load: () async => Ledger(
            [original],
            accountChanges: {account.id: change},
            entryRevisions: Map.of(revisions),
            entryCategoryIds: {original.id: 'food'},
          ),
          save: (_, {bool importing = false}) async => 0,
          saveEntry: (_, _) async =>
              fail('A edição deve preservar o lançamento.'),
          reviseEntry: (entry, category, previous) async {
            expect(category, 'food');
            expect(previous, isNull);
            revisions[entry.id] = EntryRevision(randomId(), entry, 1);
          },
          saveAccount: (_, _) async {},
          saveCenter: (_, _) async {},
          saveCategory: (_) async {},
          onLock: () {},
          onTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Histórico'));
    await tester.pumpAndSettle();
    final originalLabel = find.text('Café antigo');
    await tester.ensureVisible(originalLabel);
    await tester.tap(originalLabel);
    await tester.pumpAndSettle();

    expect(find.text('Editar lançamento'), findsOneWidget);
    expect(find.text('18,50'), findsOneWidget);
    expect(find.textContaining('6,20'), findsOneWidget);
    final amount = find.widgetWithText(TextField, 'Valor');
    await tester.enterText(amount, '23,75');
    final description = find.widgetWithText(TextField, 'Descrição (opcional)');
    await tester.ensureVisible(description);
    await tester.enterText(description, 'Café corrigido');
    await tester.tap(find.text('Salvar alterações'));
    await tester.pumpAndSettle();

    final updated = revisions.values.single.entry;
    expect(updated.id, original.id);
    expect(updated.amount, 2375);
    expect(updated.amountBrl, 14725);
    expect(updated.description, 'Café corrigido');
    expect(original.amount, 1850);
  });

  testWidgets('gráficos abrem relatório e navegam por dia e semana', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    final today = DateTime.now();
    final purchase = Entry(
      id: randomId(),
      date: dayKey(today),
      type: Movement.expense,
      payment: Payment.card,
      account: 'itau',
      currency: Money.brl,
      center: CostCenter.personal,
      amount: 5000,
      fx: fxUnit,
      description: 'Compra de teste',
      invoice: monthKey(today),
      installments: 2,
    );
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 950);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          load: () async => Ledger([purchase]),
          save: (_, {bool importing = false}) async => 0,
          saveEntry: (_, _) async {},
          saveAccount: (_, _) async {},
          saveCenter: (_, _) async {},
          saveCategory: (_) async {},
          onLock: () {},
          onTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Evolução do saldo'));
    expect(find.text('Movimentação do saldo'), findsOneWidget);
    expect(find.text('Saldo final'), findsOneWidget);
    await tap(find.byTooltip('Fechar relatório'));

    await tap(find.text('Consumo por fatura'));
    final modal = find.byType(PeriodReport);
    Finder reportText(String value) =>
        find.descendant(of: modal, matching: find.text(value));
    expect(reportText('Consumo no cartão'), findsOneWidget);
    expect(reportText(brl(5000)), findsWidgets);
    final format = DateFormat('dd/MM/yyyy');
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    await tap(find.byTooltip('Dia anterior'));
    expect(reportText(format.format(yesterday)), findsOneWidget);
    expect(reportText('Nenhum lançamento neste dia.'), findsOneWidget);
    await tap(find.byTooltip('Próximo dia'));
    await tap(reportText('Semana'));
    final monday = DateTime(
      today.year,
      today.month,
      today.day - today.weekday + 1,
    );
    final sunday = DateTime(monday.year, monday.month, monday.day + 6);
    expect(
      reportText('${format.format(monday)} a ${format.format(sunday)}'),
      findsOneWidget,
    );
    await tap(find.byTooltip('Próxima semana'));
    final nextMonday = DateTime(monday.year, monday.month, monday.day + 7);
    final nextSunday = DateTime(monday.year, monday.month, monday.day + 13);
    expect(
      reportText('${format.format(nextMonday)} a ${format.format(nextSunday)}'),
      findsOneWidget,
    );
    await tap(find.byTooltip('Semana anterior'));
    expect(reportText(brl(5000)), findsWidgets);
  });

  testWidgets('atalhos, câmbio e centro são recuperados no novo gasto', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 840);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);

    final account = FinanceAccount(
      id: randomId(),
      name: 'Wise de teste',
      kind: AccountKind.debitCard,
    );
    final change = AccountChange(randomId(), account, 1);
    final travel = CostCenter(randomId(), 'Viagem Europa');
    final saved = <Entry>[];
    final assigned = <String, String>{};
    var defaults = EntryDefaults(
      center: travel.id,
      currency: Money.eur,
      rates: {Money.eur: 6200000, Money.usd: 5300000},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          load: () async => Ledger(
            List.of(saved),
            accountChanges: {account.id: change},
            costCenters: CenterCatalog(legacy: [travel]),
            entryDefaults: defaults,
            entryCategoryIds: Map.of(assigned),
          ),
          save: (_, {bool importing = false}) async => 0,
          saveEntry: (entry, category) async {
            saved.add(entry);
            if (category != null) assigned[entry.id] = category;
            defaults = EntryDefaults(
              center: entry.center,
              currency: entry.currency,
              rates: {...defaults.rates, entry.currency: entry.fx},
            );
          },
          saveCategory: (_) async {},
          saveAccount: (_, _) async {},
          saveCenter: (_, _) async {},
          onLock: () {},
          onTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Novo lançamento'));
    expect(find.text('Viagem Europa'), findsOneWidget);
    expect(find.textContaining('6,20'), findsOneWidget);
    await tap(find.byTooltip('Moeda'));
    await tap(find.text('USD').last);
    expect(find.textContaining('5,30'), findsOneWidget);
    await tap(find.byTooltip('Moeda'));
    await tap(find.text('EUR').last);
    await tester.enterText(find.widgetWithText(TextField, 'Valor'), '18,50');
    await tester.pumpAndSettle();
    expect(find.text(brl(11470)), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, 'Transporte'));
    await tap(find.widgetWithText(ChoiceChip, 'Alimentação'));
    final selected = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .where((chip) => chip.selected);
    expect(selected.length, 1);

    await tap(find.text('Registrar saída'));
    expect(saved.single.center, travel.id);
    expect(saved.single.currency, Money.eur);
    expect(saved.single.amountBrl, 11470);
    expect(assigned[saved.single.id], 'food');

    await tap(find.text('Novo lançamento'));
    expect(find.text('Viagem Europa'), findsOneWidget);
    expect(find.textContaining('6,20'), findsOneWidget);
    expect(
      tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .any((chip) => chip.selected),
      isFalse,
    );

    await tap(find.byTooltip('Back'));
    await tap(find.text('Histórico'));
    expect(find.text('Gasto no período'), findsOneWidget);
    expect(find.textContaining('1 despesa'), findsOneWidget);
    expect(find.textContaining('18,50'), findsWidgets);
  });

  testWidgets('data da compra acompanha a fatura até a escolha manual', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    final now = DateTime.now();
    final purchaseDay = DateTime(now.year, now.month - 2, 11);
    final changedDay = DateTime(now.year, now.month - 1, 12);
    final chosenInvoice = DateTime(now.year, now.month + 1, 1);
    final entries = <Entry>[];
    final card = FinanceAccount(
      id: randomId(),
      name: 'Cartão de teste',
      kind: AccountKind.card,
    );
    final configured = AccountChange(randomId(), card, 1);
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(382, 820);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          load: () async =>
              Ledger(entries, accountChanges: {card.id: configured}),
          save: (batch, {bool importing = false}) async {
            entries.addAll(batch);
            return batch.length;
          },
          saveEntry: (entry, _) async {
            entries.add(entry);
          },
          saveCategory: (_) async {},
          saveAccount: (_, _) async {},
          saveCenter: (_, _) async {},
          onLock: () {},
          onTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Novo lançamento'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Valor'), '100,00');
    await tester.enterText(
      find.widgetWithText(TextField, 'Número de parcelas'),
      '3',
    );

    Future<void> select(String label, DateTime value) async {
      final action = find.text(label);
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final dialog = tester.element(find.byType(DatePickerDialog));
      Navigator.of(dialog).pop(value);
      await tester.pumpAndSettle();
    }

    final date = find.textContaining('Data: ');
    final invoice = find.textContaining('Fatura: ');
    await select(tester.widget<Text>(date).data!, purchaseDay);
    expect(
      tester.widget<Text>(invoice).data,
      'Fatura: ${DateFormat('MMM yyyy', 'pt_BR').format(purchaseDay)}',
    );
    await select(tester.widget<Text>(invoice).data!, chosenInvoice);
    final explicitLabel = tester.widget<Text>(invoice).data;
    await select(tester.widget<Text>(date).data!, changedDay);
    expect(tester.widget<Text>(invoice).data, explicitLabel);
    await tester.tap(find.text('Registrar saída'));
    await tester.pumpAndSettle();
    expect(entries.single.invoice, monthKey(chosenInvoice));
    expect(entries.single.date, dayKey(changedDay));
    expect(entries.single.installments, 3);
  });

  testWidgets(
    'leitura indisponível mostra uma tentativa segura de recarregar',
    (tester) async {
      await initializeDateFormatting('pt_BR');
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(
            load: () async {
              if (++reads == 1) throw StateError('storage unavailable');
              return Ledger([]);
            },
            save: (_, {bool importing = false}) async => 0,
            saveEntry: (_, _) async {},
            saveCategory: (_) async {},
            saveAccount: (_, _) async {},
            saveCenter: (_, _) async {},
            onLock: () {},
            onTheme: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Não foi possível ler o cofre.'), findsOneWidget);
      expect(find.text('Saldo em conta'), findsNothing);
      expect(find.text('Novo lançamento'), findsNothing);
      await tester.tap(find.text('Tentar novamente'));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('Saldo em conta'), findsOneWidget);
    },
  );

  testWidgets('mostra o extrato inteiro e só grava após confirmar', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(382, 820);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetPhysicalSize);
    final account = FinanceAccount(
      id: randomId(),
      name: 'Conta do banco',
      kind: AccountKind.checking,
    );
    final change = AccountChange(randomId(), account, 1);
    final entries = <Entry>[];
    final csv = [
      'Data;Descrição;Valor',
      for (var index = 1; index <= 24; index++)
        '21/12/2026;Linha $index;-15,00',
    ].join('\n');
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          load: () async =>
              Ledger(entries, accountChanges: {account.id: change}),
          save: (batch, {bool importing = false}) async {
            expect(importing, isTrue);
            entries.addAll(batch);
            return batch.length;
          },
          saveEntry: (entry, _) async {
            entries.add(entry);
          },
          saveCategory: (_) async {},
          saveAccount: (_, _) async {},
          saveCenter: (_, _) async {},
          pickStatement: () async => {
            'extension': 'csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          },
          onLock: () {},
          onTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Histórico'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar extrato'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(account.name).last);
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Importar');
    for (
      var attempt = 0;
      confirm.evaluate().isEmpty && attempt < 40;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }
    expect(confirm, findsOneWidget);
    expect(
      find.text('Entradas ${brl(0)} · Saídas ${brl(36000)}'),
      findsOneWidget,
    );
    expect(entries, isEmpty);
    await tester.dragUntilVisible(
      find.text('Linha 24'),
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(ListView),
      ),
      const Offset(0, -260),
    );
    expect(find.text('Linha 24'), findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(entries, hasLength(24));
    expect(entries.fold(0, (sum, entry) => sum + entry.cashDelta), -36000);
  });

  testWidgets('extrato ARQ pede o câmbio da compra e mantém o valor em euros', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    final account = FinanceAccount(
      id: randomId(),
      name: 'ARQ',
      kind: AccountKind.checking,
    );
    final change = AccountChange(randomId(), account, 1);
    final saved = <Entry>[];
    const csv =
        'EURc custom account statement\n'
        'Starting balance;0.00\n'
        'Statement balance;75.00\n\n'
        'Completed at (UTC);Created at (UTC);Type;Description;EURc amount\n'
        '21/12/2026 10:00:00;21/12/2026 10:00:00;EURc purchase;;100.00\n'
        '22/12/2026;;Credit settlement;Daily credit card payments;-25.00';
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          load: () async => Ledger(saved, accountChanges: {account.id: change}),
          save: (entries, {bool importing = false}) async {
            expect(importing, isTrue);
            saved.addAll(entries);
            return entries.length;
          },
          saveEntry: (_, _) async {},
          saveCategory: (_) async {},
          saveAccount: (_, _) async {},
          saveCenter: (_, _) async {},
          onLock: () {},
          onTheme: () {},
          pickStatement: () async => {
            'extension': 'csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Histórico'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Importar extrato'));
    await tester.tap(find.text('Importar extrato'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(account.name).last);
    await tester.pumpAndSettle();

    final rate = find.widgetWithText(TextFormField, 'Reais por euro');
    for (var attempt = 0; rate.evaluate().isEmpty && attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }
    expect(rate, findsOneWidget);
    await tester.enterText(rate, '6,25');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(find.text('Liquidação diária do cartão'), findsOneWidget);
    expect(saved, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Importar'));
    await tester.pumpAndSettle();
    expect(saved.map((entry) => entry.currency), [Money.eur, Money.eur]);
    expect(saved.map((entry) => entry.cashDelta), [62500, -15625]);
  });

  testWidgets(
    'Modo compacto e aberto preservam o lançamento e gravam uma vez',
    (tester) async {
      await initializeDateFormatting('pt_BR');
      final entries = <Entry>[];
      final account = FinanceAccount(
        id: randomId(),
        name: 'Conta de teste',
        kind: AccountKind.checking,
      );
      final configured = AccountChange(randomId(), account, 1);
      final view = tester.view;
      addTearDown(view.resetPhysicalSize);
      addTearDown(view.resetDevicePixelRatio);
      view.devicePixelRatio = 1;
      view.physicalSize = const Size(382, 820);
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(
            load: () async => Ledger(
              List.of(entries),
              accountChanges: {account.id: configured},
            ),
            save: (batch, {bool importing = false}) async {
              entries.addAll(batch);
              return batch.length;
            },
            saveEntry: (entry, _) async {
              entries.add(entry);
            },
            saveCategory: (_) async {},
            saveAccount: (_, _) async {},
            saveCenter: (_, _) async {},
            onLock: () {},
            onTheme: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Novo lançamento').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Valor'), '128,90');
      view.physicalSize = const Size(790, 810);
      await tester.pumpAndSettle();
      expect(find.text('128,90'), findsOneWidget);
      expect(find.byType(NavigationRail), findsOneWidget);
      await tester.tap(find.text('Registrar saída'));
      await tester.pumpAndSettle();
      expect(entries.single.amount, 12890);
      expect(entries.single.cashDelta, -12890);
      expect(find.text('Salvo neste aparelho.'), findsOneWidget);
    },
  );

  testWidgets('Configura, ajusta e arquiva uma conta em instalação nova', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    PackageInfo.setMockInitialValues(
      appName: 'MyPeer Finanças',
      packageName: 'br.com.mypeer.financas.preview',
      version: '2.4.1',
      buildNumber: '35',
      buildSignature: '',
    );
    final changes = <String, AccountChange>{};
    final entries = <Entry>[];
    final centerChanges = <String, CostCenterChange>{};
    final view = tester.view;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(382, 820);
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          load: () async => Ledger(
            List.of(entries),
            accountChanges: Map.of(changes),
            costCenters: CenterCatalog(changes: Map.of(centerChanges)),
          ),
          save: (batch, {bool importing = false}) async {
            entries.addAll(batch);
            return batch.length;
          },
          saveEntry: (entry, _) async {
            entries.add(entry);
          },
          saveCategory: (_) async {},
          saveAccount: (account, previous) async {
            final current = changes[account.id];
            expect(previous, current?.id);
            changes[account.id] = AccountChange(
              randomId(),
              account,
              (current?.revision ?? 0) + 1,
            );
          },
          saveCenter: (value, previous) async {
            centerChanges[value.id] = CenterCatalog(changes: centerChanges)
                .revise(value, previous);
          },
          onLock: () {},
          onTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajustes'));
    await tester.pumpAndSettle();
    expect(find.text('Versão 2.4.1 (35)'), findsOneWidget);
    expect(
      find.text('Cadastre a primeira conta para registrar entradas e saídas.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Nova conta'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nome da conta'),
      'Conta da família',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Saldo inicial (opcional)'),
      '500,00',
    );
    await tester.tap(find.text('Salvar conta'));
    await tester.pumpAndSettle();
    expect(changes.values.single.account.openingCents, 50000);

    await tester.tap(find.byTooltip('Opções de Conta da família'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajustar saldo'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Diferença a ajustar'),
      '-25,50',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Motivo (opcional)'),
      'Conferência',
    );
    await tester.tap(find.text('Salvar ajuste'));
    await tester.pumpAndSettle();
    expect(entries.single.cashDelta, -2550);
    expect(entries.single.description, 'Conferência');
    expect(find.textContaining(brl(47450)), findsOneWidget);

    await tester.tap(find.byTooltip('Opções de Conta da família'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arquivar conta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arquivar'));
    await tester.pumpAndSettle();
    expect(changes.values.single.account.archived, isTrue);
    expect(find.textContaining(brl(47450)), findsOneWidget);
    expect(find.textContaining('Arquivada'), findsOneWidget);

    view.physicalSize = const Size(790, 810);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Opções de Conta da família'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reativar conta'));
    await tester.pumpAndSettle();
    expect(changes.values.single.account.archived, isFalse);
    await tester.tap(find.text('Conta da família'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nome da conta'),
      'Minha carteira',
    );
    await tester.tap(find.text('Salvar conta'));
    await tester.pumpAndSettle();
    expect(changes.values.single.account.id, entries.single.account);
    expect(changes.values.single.account.name, 'Minha carteira');

    await tester.tap(find.text('Novo centro de custo'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nome do centro de custo'),
      'Casa',
    );
    await tester.tap(find.text('Salvar centro'));
    await tester.pumpAndSettle();
    expect(centerChanges.values.single.center.name, 'Casa');

    for (final (start, name) in [
      ('Pessoal', 'Família'),
      ('Empresa', 'Trabalho'),
    ]) {
      await tester.tap(find.byTooltip('Opções de $start'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Renomear'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome do centro de custo'),
        name,
      );
      await tester.tap(find.text('Salvar centro'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Opções de $name'), findsOneWidget);
    }
    for (final name in ['Família', 'Casa']) {
      await tester.tap(find.byTooltip('Opções de $name'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remover centro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remover'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Opções de $name'), findsNothing);
    }
    expect(
      CenterCatalog(changes: centerChanges).active.values.single.name,
      'Trabalho',
    );
    await tester.tap(find.byTooltip('Opções de Trabalho'));
    await tester.pumpAndSettle();
    final remove = tester.widget<PopupMenuItem<String>>(
      find.ancestor(
        of: find.text('Remover centro'),
        matching: find.byType(PopupMenuItem<String>),
      ),
    );
    expect(remove.enabled, isFalse);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Contas'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Todas as contas'), findsOneWidget);
    expect(find.text('Saldo atual'), findsOneWidget);
    expect(find.text('Conferência'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Novo lançamento'));
    await tester.pumpAndSettle();
    expect(find.text('Trabalho'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Valor'), '15,00');
    await tester.tap(find.text('Registrar saída'));
    await tester.pumpAndSettle();
    expect(entries, hasLength(2));
    expect(entries.last.center, CostCenter.business);
  });
}

import 'package:financas/finance_app.dart';
import 'package:financas/ledger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

void main() {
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
            saveAccount: (_, _) async {},
            saveCenter: (_) async {},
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
    final changes = <String, AccountChange>{};
    final entries = <Entry>[];
    final customCenters = <CostCenter>[];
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
            customCenters: List.of(customCenters),
          ),
          save: (batch, {bool importing = false}) async {
            entries.addAll(batch);
            return batch.length;
          },
          saveAccount: (account, previous) async {
            final current = changes[account.id];
            expect(previous, current?.id);
            changes[account.id] = AccountChange(
              randomId(),
              account,
              (current?.revision ?? 0) + 1,
            );
          },
          saveCenter: (value) async => customCenters.add(value),
          onLock: () {},
          onTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajustes'));
    await tester.pumpAndSettle();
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
    expect(customCenters.single.name, 'Casa');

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
  });
}

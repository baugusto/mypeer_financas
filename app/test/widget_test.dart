import 'package:financas/finance_app.dart';
import 'package:financas/ledger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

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

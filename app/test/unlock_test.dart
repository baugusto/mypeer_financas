import 'dart:async';

import 'package:financas/finance_app.dart';
import 'package:financas/ledger.dart';
import 'package:financas/storage.dart';
import 'package:financas/sync.dart';
import 'package:financas/wire.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _TestVault implements Vault {
  _TestVault({this.accounts = const {}});

  final Map<String, AccountChange> accounts;
  int remaining = 1, closes = 0;
  String? recoveredKey;

  @override
  Future<Ledger> readLedger() async => Ledger([], accountChanges: accounts);

  @override
  Future<void> close() async {
    closes++;
  }

  @override
  Future<String?> recoveryKey() async => recoveredKey;

  @override
  Future<int> pending() async => remaining;

  @override
  Future<int> saveAll(List<Entry> entries, {bool importing = false}) async => 0;

  @override
  Future<void> saveAccount(FinanceAccount account, String? previous) async {}

  @override
  Future<void> saveCenter(CostCenter center, String? previous) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestSyncClient implements SyncClient {
  final provider = Completer<String>();
  String? enrollToken;
  int passkeyCalls = 0, syncCalls = 0;

  @override
  Future<String> passkey({String? enrollToken}) {
    passkeyCalls++;
    this.enrollToken = enrollToken;
    return provider.future;
  }

  @override
  Future<int> sync(Vault vault, String session, String recoveryCode) async {
    expect(session, 'test-session');
    final local = vault as _TestVault;
    local.recoveredKey = recoveryCode;
    local.remaining = 0;
    syncCalls++;
    return 0;
  }

  @override
  void close() {}
}

void main() {
  testWidgets('seletor de extrato aguarda o desbloqueio no retorno', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    final bank = FinanceAccount(
      id: randomId(),
      name: 'Conta para extrato',
      kind: AccountKind.checking,
    );
    final vault = _TestVault(
      accounts: {bank.id: AccountChange(randomId(), bank, 1)},
    );
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final attempts = <Completer<bool>>[];
    final picker = Completer<Object?>();
    var pickerOpened = false;
    const platform = MethodChannel('br.com.mypeer.financas/vault');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(platform, (call) {
      expect(call.method, 'pickStatement');
      pickerOpened = true;
      return picker.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));

    await tester.pumpWidget(
      FinanceApp(
        authenticate: () {
          final pending = Completer<bool>();
          attempts.add(pending);
          return pending.future;
        },
        openVault: () async => vault,
      ),
    );
    await tester.pump();
    attempts.single.complete(true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Histórico'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar extrato'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(bank.name).last);
    await tester.pumpAndSettle();
    expect(pickerOpened, isTrue);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    picker.complete(null);
    await tester.pump();
    expect(attempts, hasLength(1));
    expect(find.text('Importar extrato'), findsNothing);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(attempts, hasLength(2));
    expect(find.text('Importar extrato'), findsNothing);
    attempts.last.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Importar extrato'), findsOneWidget);
    expect(vault.closes, 0);
  });

  testWidgets(
    'abertura, retorno rápido e reabertura exigem autenticação nova',
    (tester) async {
      await initializeDateFormatting('pt_BR');
      final attempts = <Completer<bool>>[];
      var vaultOpens = 0;
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        FinanceApp(
          authenticate: () {
            final pending = Completer<bool>();
            attempts.add(pending);
            return pending.future;
          },
          openVault: () async {
            vaultOpens++;
            return _TestVault();
          },
        ),
      );
      await tester.pump();
      expect(attempts.length, 1);
      expect(find.text('Resumo'), findsNothing);
      attempts.last.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('Resumo'), findsOneWidget);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.text('Resumo'), findsNothing);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(attempts.length, 2);
      attempts.last.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('Resumo'), findsNothing);
      expect(find.text('Desbloquear'), findsOneWidget);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(attempts.length, 3);
      attempts.last.complete(true);
      await tester.pumpAndSettle();
      expect(vaultOpens, 2);
      expect(find.text('Resumo'), findsOneWidget);
    },
  );

  testWidgets(
    'assistente espera o desbloqueio e o próximo toque sincroniza diretamente',
    (tester) async {
      await initializeDateFormatting('pt_BR');
      final attempts = <Completer<bool>>[];
      final vault = _TestVault();
      final client = _TestSyncClient();
      final binding = tester.binding;
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.physicalSize = const Size(360, 780);
      addTearDown(view.resetPhysicalSize);
      addTearDown(view.resetDevicePixelRatio);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        FinanceApp(
          authenticate: () {
            final pending = Completer<bool>();
            attempts.add(pending);
            return pending.future;
          },
          openVault: () async => vault,
          createSyncClient: () => client,
        ),
      );
      await tester.pump();
      attempts.single.complete(true);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sincronização'));
      await tester.pumpAndSettle();
      final enrollment = generateRecoveryKey();
      expect(find.text('Etapa 1 de 3'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Avançar'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Criar chave de recuperação'));
      await tester.pumpAndSettle();
      final recovery = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .data;
      expect(recovery, hasLength(43));
      await tester.tap(find.text('Guardei a chave fora deste aparelho'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Avançar'));
      await tester.pumpAndSettle();
      expect(find.text('Etapa 2 de 3'), findsOneWidget);
      expect(find.text(recovery!), findsNothing);
      await tester.tap(find.text('Avançar'));
      await tester.pumpAndSettle();
      expect(
        find.text('Informe o código de ativação do servidor.'),
        findsOneWidget,
      );
      expect(client.passkeyCalls, 0);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Código de ativação do servidor'),
        enrollment,
      );
      await tester.tap(find.text('Avançar'));
      await tester.pumpAndSettle();
      expect(find.text('Etapa 3 de 3'), findsOneWidget);
      expect(client.passkeyCalls, 0);
      await tester.tap(find.text('Criar passkey'));
      await tester.pump();
      expect(client.enrollToken, enrollment);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      client.provider.complete('test-session');
      await tester.pump();
      expect(client.syncCalls, 0);
      expect(vault.closes, 0);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(attempts, hasLength(2));
      expect(client.syncCalls, 0);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      attempts.last.complete(true);
      await tester.pump();
      expect(client.syncCalls, 0);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(attempts, hasLength(2));
      expect(client.syncCalls, 1);
      expect(vault.closes, 0);
      expect(vault.recoveredKey, recovery);
      expect(find.text('Sincronizado.'), findsOneWidget);
      expect(find.text('0 registro(s) na fila local.'), findsOneWidget);
      await tester.tap(find.text('Concluir'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sincronização'));
      await tester.pumpAndSettle();
      expect(client.passkeyCalls, 2);
      expect(client.syncCalls, 2);
      expect(client.enrollToken, isNull);
      expect(find.text('Etapa 1 de 3'), findsNothing);
      expect(find.text('Sincronizado.'), findsOneWidget);
    },
  );

  testWidgets('vincula outro aparelho com a chave e a passkey já guardadas', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    final vault = _TestVault();
    final client = _TestSyncClient()..provider.complete('test-session');
    await tester.pumpWidget(
      FinanceApp(
        authenticate: () async => true,
        openVault: () async => vault,
        createSyncClient: () => client,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Sincronização'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Já tenho uma chave'));
    await tester.pumpAndSettle();
    final key = generateRecoveryKey();
    await tester.enterText(
      find.widgetWithText(TextField, 'Chave de recuperação'),
      key,
    );
    await tester.tap(find.text('Avançar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usar passkey existente'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sincronizar'));
    await tester.pumpAndSettle();
    expect(client.passkeyCalls, 1);
    expect(client.enrollToken, isNull);
    expect(vault.recoveredKey, key);
    expect(find.text('Sincronizado.'), findsOneWidget);
  });
}

import 'dart:async';

import 'package:financas/finance_app.dart';
import 'package:financas/ledger.dart';
import 'package:financas/storage.dart';
import 'package:financas/sync.dart';
import 'package:financas/wire.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _TestVault implements Vault {
  int remaining = 1, closes = 0;
  String? recoveredKey;

  @override
  Future<Ledger> readLedger() async => Ledger([]);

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
  int syncCalls = 0;

  @override
  Future<String> passkey({String? enrollToken}) {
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
    'retorno da passkey preserva a tela e espera o desbloqueio para sincronizar',
    (tester) async {
      await initializeDateFormatting('pt_BR');
      final attempts = <Completer<bool>>[];
      final vault = _TestVault();
      final client = _TestSyncClient();
      final binding = tester.binding;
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
      final recovery = generateRecoveryKey();
      final enrollment = generateRecoveryKey();
      await tester.enterText(
        find.widgetWithText(TextField, 'Chave de recuperação'),
        recovery,
      );
      await tester.tap(find.text('Cadastrar primeira passkey'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Código inicial do servidor'),
        enrollment,
      );
      await tester.tap(find.text('Sincronizar com passkey'));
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
    },
  );
}

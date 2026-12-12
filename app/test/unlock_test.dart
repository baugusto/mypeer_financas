import 'dart:async';

import 'package:financas/finance_app.dart';
import 'package:financas/ledger.dart';
import 'package:financas/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _TestVault implements Vault {
  @override
  Future<Ledger> readLedger() async => Ledger([]);

  @override
  Future<void> close() async {}

  @override
  Future<int> saveAll(List<Entry> entries, {bool importing = false}) async => 0;

  @override
  Future<void> saveAccount(FinanceAccount account, String? previous) async {}

  @override
  Future<void> saveCenter(CostCenter center, String? previous) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
}

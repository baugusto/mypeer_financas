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
      final view = tester.view;
      addTearDown(view.resetPhysicalSize);
      addTearDown(view.resetDevicePixelRatio);
      view.devicePixelRatio = 1;
      view.physicalSize = const Size(382, 820);
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(
            load: () async => List.of(entries),
            save: (batch, {bool importing = false}) async {
              entries.addAll(batch);
              return batch.length;
            },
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
}

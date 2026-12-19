import 'package:financas/ledger.dart';
import 'package:financas/period_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const centerKey = ValueKey('report-center-filter');
  const categoryKey = ValueKey('report-category-filter');

  final day = DateTime(2026, 12, 18);
  final travel = CostCenter(randomId(), 'Viagem Europa');
  final work = CostCenter(randomId(), 'Trabalho', removed: true);
  final archive = EntryCategory('archived', 'Restaurantes', archived: true);

  Entry expense(
    String description,
    int amount,
    CostCenter center, {
    String account = 'itau',
    Payment payment = Payment.debit,
    int date = 18,
  }) => Entry(
    id: randomId(),
    date: dayKey(DateTime(2026, 12, date)),
    type: Movement.expense,
    payment: payment,
    account: account,
    currency: Money.brl,
    center: center.id,
    amount: amount,
    fx: fxUnit,
    description: description,
    invoice: payment == Payment.card ? '2027-01' : null,
  );

  final lunch = expense('Almoço da viagem', 1200, travel);
  final bus = expense('Ônibus da viagem', 3400, travel);
  final office = expense('Almoço no escritório', 900, work);
  final unlabeled = expense('Compra sem classificação', 1400, travel);
  final otherAccount = expense(
    'Restaurante outra conta',
    800,
    travel,
    account: 'nubank',
  );
  final tomorrow = expense('Jantar do sábado', 1800, travel, date: 19);
  final museum = expense('Visita arquivada', 600, travel);
  final cardLunch = expense(
    'Almoço no cartão',
    2000,
    travel,
    payment: Payment.card,
  );
  final cardTransport = expense(
    'Transporte no cartão',
    1800,
    travel,
    payment: Payment.card,
  );
  final ledger = Ledger(
    [
      lunch,
      bus,
      office,
      unlabeled,
      otherAccount,
      tomorrow,
      museum,
      cardLunch,
      cardTransport,
    ],
    costCenters: CenterCatalog(legacy: [travel, work]),
    categories: [...EntryCategory.initial, archive],
    entryCategoryIds: {
      lunch.id: 'food',
      bus.id: 'transport',
      office.id: 'food',
      otherAccount.id: 'food',
      tomorrow.id: 'food',
      museum.id: archive.id,
      cardLunch.id: 'food',
      cardTransport.id: 'transport',
    },
  );

  Future<void> openReport(WidgetTester tester, {required bool card}) async {
    await initializeDateFormatting('pt_BR');
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 860);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => PeriodReport(
                    ledger: ledger,
                    initialDay: day,
                    cardSpending: card,
                    account: 'itau',
                  ),
                ),
                child: const Text('Abrir'),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, Key key, String option) async {
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
    final item = find.text(option).last;
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  testWidgets('combina filtros do saldo e os mantém na visão semanal', (
    tester,
  ) async {
    await openReport(tester, card: false);
    await choose(tester, centerKey, 'Viagem Europa');
    await choose(tester, categoryKey, 'Alimentação');
    expect(find.text('Almoço da viagem'), findsOneWidget);
    expect(find.text('Ônibus da viagem'), findsNothing);
    expect(find.text('Almoço no escritório'), findsNothing);
    expect(find.text('Restaurante outra conta'), findsNothing);
    expect(find.text('Saídas filtradas'), findsOneWidget);
    expect(find.text(brl(1200)), findsOneWidget);
    expect(
      find.text(brl(ledger.balanceOn(day, account: 'itau'))),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Próximo dia'));
    await tester.pumpAndSettle();
    expect(find.text('Jantar do sábado'), findsOneWidget);

    await tester.tap(find.text('Semana'));
    await tester.pumpAndSettle();
    expect(find.text('Saídas por dia'), findsOneWidget);
    expect(find.text(brl(3000)), findsOneWidget);
    tester.view.physicalSize = const Size(874, 810);
    await tester.pumpAndSettle();
    expect(find.text('Viagem Europa'), findsOneWidget);
    expect(find.text('Alimentação'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Próxima semana'));
    await tester.pumpAndSettle();
    expect(find.text('Nenhum lançamento com estes filtros.'), findsOneWidget);
    await tester.tap(find.byTooltip('Semana anterior'));
    await tester.pumpAndSettle();
    final friday = find.textContaining('18/12').last;
    await tester.ensureVisible(friday);
    await tester.tap(friday);
    await tester.pumpAndSettle();
    expect(find.text('Almoço da viagem'), findsOneWidget);
  });

  testWidgets('lista categorias antigas e limpa os dois filtros', (
    tester,
  ) async {
    await openReport(tester, card: false);
    await choose(tester, centerKey, 'Viagem Europa');
    await choose(tester, categoryKey, 'Sem categoria');
    expect(find.text('Compra sem classificação'), findsOneWidget);
    expect(find.text('Almoço da viagem'), findsNothing);
    await choose(tester, categoryKey, 'Restaurantes (arquivada)');
    expect(find.text('Visita arquivada'), findsOneWidget);
    expect(find.text('Compra sem classificação'), findsNothing);

    await tester.tap(find.text('Limpar'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<DropdownButton<String>>(find.byKey(centerKey)).value,
      isEmpty,
    );
    expect(
      tester.widget<DropdownButton<String>>(find.byKey(categoryKey)).value,
      isEmpty,
    );
    expect(find.text('Almoço da viagem'), findsOneWidget);
    expect(find.text('Almoço no escritório'), findsOneWidget);
    await choose(tester, centerKey, 'Trabalho (removido)');
    expect(find.text('Almoço no escritório'), findsOneWidget);
    expect(find.text('Almoço da viagem'), findsNothing);
  });

  testWidgets('filtra o consumo no cartão pela data da compra', (tester) async {
    await openReport(tester, card: true);
    await choose(tester, centerKey, 'Viagem Europa');
    await choose(tester, categoryKey, 'Alimentação');
    expect(find.text('Almoço no cartão'), findsOneWidget);
    expect(find.text('Transporte no cartão'), findsNothing);
    expect(find.text('Almoço da viagem'), findsNothing);
    expect(find.text(brl(2000)), findsWidgets);
    expect(find.text(brl(3800)), findsNothing);
  });
}

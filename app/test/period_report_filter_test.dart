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

  Future<void> openReport(
    WidgetTester tester, {
    required bool card,
    Ledger? data,
  }) async {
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
                    ledger: data ?? ledger,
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

  testWidgets(
    'saldo consolida mês, ano e histórico com filtros e anos bissextos',
    (tester) async {
      Entry dated(
        String date,
        int amount, {
        CostCenter? center,
        String account = 'itau',
        Movement type = Movement.expense,
      }) => Entry.fromMap({
        ...expense(
          'Movimento $date',
          amount,
          center ?? travel,
          account: account,
        ).toMap(),
        'date': date,
        'type': type.name,
      });

      final items = [
        dated('2026-12-18', 1200),
        dated('2026-12-31', 22600, type: Movement.income),
        dated('2026-11-30', 700),
        dated('2025-12-31', 4200),
        dated('2027-01-01', 800),
        dated('2024-02-29', 1700),
        dated('2026-12-31', 95000, center: work),
        dated('2026-12-31', 44400, account: 'nubank'),
      ];
      final history = Ledger(
        items,
        costCenters: CenterCatalog(legacy: [travel, work]),
        entryCategoryIds: {for (final entry in items) entry.id: 'food'},
      );
      await openReport(tester, card: false, data: history);
      await choose(tester, centerKey, 'Viagem Europa');
      await choose(tester, categoryKey, 'Alimentação');

      final outCard = find.widgetWithText(Card, 'Saídas filtradas');
      Finder totalInCard(int cents) =>
          find.descendant(of: outCard, matching: find.text(brl(cents)));
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Mês'));
      expect(find.text('dezembro de 2026'), findsOneWidget);
      expect(totalInCard(1200), findsOneWidget);
      expect(totalInCard(22600), findsOneWidget);

      await tap(find.byTooltip('Próximo mês'));
      expect(find.text('janeiro de 2027'), findsOneWidget);
      expect(totalInCard(800), findsOneWidget);
      await tap(find.byTooltip('Mês anterior'));
      await tap(find.text('Ano'));
      expect(totalInCard(1900), findsOneWidget);
      expect(totalInCard(22600), findsOneWidget);

      await tap(find.byTooltip('Ano anterior'));
      expect(totalInCard(4200), findsOneWidget);
      await tap(find.byTooltip('Próximo ano'));
      await tap(find.text('Total'));
      expect(find.text('Todo o histórico'), findsOneWidget);
      expect(find.byTooltip('Ano anterior'), findsNothing);
      expect(find.byTooltip('Próximo ano'), findsNothing);
      expect(totalInCard(8600), findsOneWidget);
      expect(totalInCard(22600), findsOneWidget);
      expect(find.text('Viagem Europa'), findsOneWidget);
      expect(find.text('Alimentação'), findsOneWidget);

      await tap(find.widgetWithText(ListTile, '2024'));
      await tap(find.widgetWithText(ListTile, 'fevereiro'));
      expect(find.text('fevereiro de 2024'), findsOneWidget);
      await tap(find.textContaining('29/02').last);
      expect(find.text('29/02/2024'), findsOneWidget);
      expect(find.text('Movimento 2024-02-29'), findsOneWidget);
    },
  );

  testWidgets(
    'consumo conserva compras e estornos no histórico em tela estreita',
    (tester) async {
      final refund = Entry.fromMap({
        ...cardLunch.toMap(),
        'id': randomId(),
        'date': '2025-12-31',
        'type': Movement.income.name,
        'amount': 400,
      });
      final history = Ledger(
        [cardLunch, cardTransport, refund],
        costCenters: CenterCatalog(legacy: [travel]),
        entryCategoryIds: {
          cardLunch.id: 'food',
          cardTransport.id: 'transport',
          refund.id: 'food',
        },
      );
      await openReport(tester, card: true, data: history);
      tester.view.physicalSize = const Size(320, 820);
      await tester.pumpAndSettle();
      await choose(tester, categoryKey, 'Alimentação');

      await tester.tap(find.text('Total'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final card = find.widgetWithText(Card, 'Consumo líquido');
      Finder amount(int cents) =>
          find.descendant(of: card, matching: find.text(brl(cents)));
      expect(amount(1600), findsOneWidget);
      expect(amount(2000), findsOneWidget);
      expect(amount(400), findsOneWidget);
      expect(find.text('Alimentação'), findsOneWidget);
    },
  );
}

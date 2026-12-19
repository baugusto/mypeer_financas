import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'ledger.dart';

class PeriodReport extends StatefulWidget {
  const PeriodReport({
    super.key,
    required this.ledger,
    required this.initialDay,
    required this.cardSpending,
    this.account,
  });

  final Ledger ledger;
  final DateTime initialDay;
  final bool cardSpending;
  final String? account;

  @override
  State<PeriodReport> createState() => _PeriodReportState();
}

class _PeriodReportState extends State<PeriodReport> {
  static const _all = '';
  static const _uncategorized = '/sem-categoria';

  late DateTime selectedDay = widget.initialDay;
  bool weekly = false;
  String centerFilter = _all;
  String categoryFilter = _all;

  bool get filtered => centerFilter != _all || categoryFilter != _all;

  DateTime shift(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  void navigate(int direction) => setState(() {
    selectedDay = shift(selectedDay, direction * (weekly ? 7 : 1));
  });

  bool matches(Entry entry) {
    final categoryId =
        widget.ledger.entryCategoryIds[entry.id] ?? _uncategorized;
    return (widget.account == null || entry.account == widget.account) &&
        (centerFilter == _all || entry.center == centerFilter) &&
        (categoryFilter == _all || categoryId == categoryFilter) &&
        (widget.cardSpending
            ? entry.payment == Payment.card
            : entry.cashDelta != 0);
  }

  int value(Entry entry) => widget.cardSpending
      ? (entry.isCredit ? -entry.amountBrl : entry.amountBrl)
      : entry.cashDelta;

  String entryName(Entry entry) => entry.description.isNotEmpty
      ? entry.description
      : widget.ledger.categoryFor(entry)?.name ?? entry.type.label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = weekly
        ? shift(selectedDay, 1 - selectedDay.weekday)
        : selectedDay;
    final days = List.generate(weekly ? 7 : 1, (index) => shift(start, index));
    final records = {for (final date in days) dayKey(date): <Entry>[]};

    var incoming = 0;
    var outgoing = 0;
    for (final entry in widget.ledger.entries) {
      final bucket = records[entry.date];
      if (bucket == null || !matches(entry)) continue;
      bucket.add(entry);
      final amount = value(entry);
      if (amount >= 0) {
        incoming += amount;
      } else {
        outgoing -= amount;
      }
    }

    final dateFormat = DateFormat('dd/MM/yyyy', 'pt_BR');
    final period = weekly
        ? '${dateFormat.format(start)} a ${dateFormat.format(days.last)}'
        : dateFormat.format(start);
    final summary = _summary(start, days.last, incoming, outgoing);
    final details = _details(days, records);

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 690),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 620;
            final selector = SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Dia')),
                ButtonSegment(value: true, label: Text('Semana')),
              ],
              selected: {weekly},
              onSelectionChanged: (choice) =>
                  setState(() => weekly = choice.single),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.cardSpending
                              ? 'Consumo no cartão'
                              : 'Movimentação do saldo',
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fechar relatório',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: wide
                      ? Row(
                          children: [
                            Expanded(flex: 2, child: selector),
                            const SizedBox(width: 16),
                            Expanded(flex: 3, child: _periodControl(period)),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [selector, _periodControl(period)],
                        ),
                ),
                _filters(),
                const Divider(height: 1),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 4, child: summary),
                            const SizedBox(width: 16),
                            Expanded(flex: 6, child: details),
                          ],
                        )
                      else ...[
                        summary,
                        const SizedBox(height: 14),
                        details,
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _periodControl(String period) => Row(
    children: [
      IconButton(
        tooltip: weekly ? 'Semana anterior' : 'Dia anterior',
        onPressed: () => navigate(-1),
        icon: const Icon(Icons.chevron_left),
      ),
      Expanded(
        child: Text(
          period,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
      IconButton(
        tooltip: weekly ? 'Próxima semana' : 'Próximo dia',
        onPressed: () => navigate(1),
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );

  Widget _filters() {
    final centers = widget.ledger.costCenters.registered.values;
    final categories = widget.ledger.categories;
    final center = _filterField(
      key: const ValueKey('report-center-filter'),
      label: 'Centro de custo',
      selected: centerFilter,
      options: {
        _all: 'Todos os centros',
        for (final item in centers)
          item.id: item.removed ? '${item.name} (removido)' : item.name,
      },
      onChange: (value) => setState(() => centerFilter = value),
    );
    final category = _filterField(
      key: const ValueKey('report-category-filter'),
      label: 'Categoria',
      selected: categoryFilter,
      options: {
        _all: 'Todas as categorias',
        _uncategorized: 'Sem categoria',
        for (final item in categories)
          item.id: item.archived ? '${item.name} (arquivada)' : item.name,
      },
      onChange: (value) => setState(() => categoryFilter = value),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Filtros',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              TextButton(
                onPressed: filtered
                    ? () => setState(() {
                        centerFilter = _all;
                        categoryFilter = _all;
                      })
                    : null,
                child: const Text('Limpar'),
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 270) {
                return Column(
                  children: [center, const SizedBox(height: 8), category],
                );
              }
              return Row(
                children: [
                  Expanded(child: center),
                  const SizedBox(width: 8),
                  Expanded(child: category),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _filterField({
    required Key key,
    required String label,
    required String selected,
    required Map<String, String> options,
    required ValueChanged<String> onChange,
  }) {
    final theme = Theme.of(context);
    final active = selected != _all;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
        color: active ? theme.colorScheme.primary : theme.dividerColor,
      ),
    );
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        enabledBorder: border,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        fillColor: active
            ? theme.colorScheme.primary.withValues(alpha: .06)
            : theme.colorScheme.surface,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: key,
          isExpanded: true,
          value: selected,
          items: [
            for (final option in options.entries)
              DropdownMenuItem(
                value: option.key,
                child: Text(
                  option.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) {
            if (value != null) onChange(value);
          },
        ),
      ),
    );
  }

  Widget _summary(DateTime start, DateTime end, int incoming, int outgoing) {
    if (widget.cardSpending) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _summaryCard('Consumo líquido', incoming - outgoing, [
            total('Compras', incoming),
            total('Estornos', outgoing),
          ]),
          const SizedBox(height: 8),
          const Text(
            'Por data da compra ou do estorno. Parcelamentos aparecem pelo valor total.',
          ),
        ],
      );
    }

    final ledger = widget.ledger;
    final account = widget.account;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _summaryCard(filtered ? 'Saídas filtradas' : 'Saídas', outgoing, [
          total(filtered ? 'Entradas filtradas' : 'Entradas', incoming),
        ]),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  account == null
                      ? 'Saldo em contas'
                      : ledger.accounts[account]?.name ?? 'Saldo da conta',
                ),
                total(
                  'Saldo inicial',
                  ledger.balanceOn(shift(start, -1), account: account),
                ),
                total('Saldo final', ledger.balanceOn(end, account: account)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _summaryCard(String label, int amount, List<Widget> metrics) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label),
          Text(brl(amount), style: Theme.of(context).textTheme.headlineSmall),
          const Divider(),
          ...metrics,
        ],
      ),
    ),
  );

  Widget _details(List<DateTime> days, Map<String, List<Entry>> records) {
    final count = records.values.fold(
      0,
      (sum, entries) => sum + entries.length,
    );
    final title = weekly
        ? (widget.cardSpending ? 'Consumo por dia' : 'Saídas por dia')
        : count == 1
        ? '1 lançamento'
        : '$count lançamentos';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        if (count == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              filtered
                  ? 'Nenhum lançamento com estes filtros.'
                  : weekly
                  ? 'Nenhum lançamento nesta semana.'
                  : 'Nenhum lançamento neste dia.',
            ),
          ),
        if (weekly)
          for (final date in days) _dailySummary(date, records[dayKey(date)]!)
        else
          for (final entry in records.values.single)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(entryName(entry)),
              subtitle: Text(
                widget.ledger.accounts[entry.account]?.name ??
                    entry.payment.label,
              ),
              trailing: Text(brl(value(entry))),
            ),
      ],
    );
  }

  Widget _dailySummary(DateTime date, List<Entry> entries) {
    final amount = entries.fold<int>(0, (sum, entry) {
      final cents = value(entry);
      return sum + (widget.cardSpending ? cents : (cents < 0 ? -cents : 0));
    });
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(DateFormat('EEE, dd/MM', 'pt_BR').format(date)),
      subtitle: Text(
        entries.length == 1 ? '1 lançamento' : '${entries.length} lançamentos',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(brl(amount)),
          const Icon(Icons.chevron_right, size: 18),
        ],
      ),
      onTap: () => setState(() {
        selectedDay = date;
        weekly = false;
      }),
    );
  }

  Widget total(String label, int cents) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(brl(cents), style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    ),
  );
}

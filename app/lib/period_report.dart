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

enum _ReportPeriod {
  day('Dia', 'Dia anterior', 'Próximo dia'),
  week('Semana', 'Semana anterior', 'Próxima semana'),
  month('Mês', 'Mês anterior', 'Próximo mês'),
  year('Ano', 'Ano anterior', 'Próximo ano'),
  total('Total', null, null);

  const _ReportPeriod(this.label, this.previous, this.next);

  final String label;
  final String? previous, next;

  String groupKey(String date) => switch (this) {
    year => date.substring(0, 7),
    total => date.substring(0, 4),
    _ => date,
  };
}

class _ReportTotals {
  int incoming = 0;
  int outgoing = 0;
  int count = 0;

  void add(int amount) {
    count++;
    if (amount >= 0) {
      incoming += amount;
    } else {
      outgoing -= amount;
    }
  }
}

class _PeriodReportState extends State<PeriodReport> {
  static const _all = '';
  static const _uncategorized = '/sem-categoria';

  late DateTime selectedDay = widget.initialDay;
  _ReportPeriod period = _ReportPeriod.day;
  String centerFilter = _all;
  String categoryFilter = _all;

  bool get filtered => centerFilter != _all || categoryFilter != _all;

  DateTime shift(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  void navigate(int direction) => setState(() {
    selectedDay = switch (period) {
      _ReportPeriod.day => shift(selectedDay, direction),
      _ReportPeriod.week => shift(selectedDay, direction * 7),
      _ReportPeriod.month => DateTime(
        selectedDay.year,
        selectedDay.month + direction,
      ),
      _ReportPeriod.year => DateTime(selectedDay.year + direction),
      _ReportPeriod.total => selectedDay,
    };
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

  DateTimeRange? get dateRange {
    final month = DateTime(selectedDay.year, selectedDay.month);
    final monday = shift(selectedDay, 1 - selectedDay.weekday);
    return switch (period) {
      _ReportPeriod.day => DateTimeRange(start: selectedDay, end: selectedDay),
      _ReportPeriod.week => DateTimeRange(start: monday, end: shift(monday, 6)),
      _ReportPeriod.month => DateTimeRange(
        start: month,
        end: DateTime(month.year, month.month + 1, 0),
      ),
      _ReportPeriod.year => DateTimeRange(
        start: DateTime(selectedDay.year),
        end: DateTime(selectedDay.year, 12, 31),
      ),
      _ReportPeriod.total => null,
    };
  }

  DateTimeRange get balanceHistory {
    var first = dayKey(selectedDay);
    var last = first;
    void include(String date) {
      if (date.compareTo(first) < 0) first = date;
      if (date.compareTo(last) > 0) last = date;
    }

    final account = widget.account;
    for (final entry in widget.ledger.entries) {
      if (account == null || entry.account == account) include(entry.date);
    }
    for (final item in widget.ledger.accounts.values) {
      final opening = item.openingDay;
      if (opening != null && (account == null || item.id == account)) {
        include(opening);
      }
    }
    return DateTimeRange(start: exactDay(first), end: exactDay(last));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final range = dateRange;
    final first = range == null ? null : dayKey(range.start);
    final last = range == null ? null : dayKey(range.end);
    final totals = _ReportTotals();
    final buckets = <String, _ReportTotals>{};
    final entries = <Entry>[];
    for (final entry in widget.ledger.entries) {
      if ((first != null && entry.date.compareTo(first) < 0) ||
          (last != null && entry.date.compareTo(last) > 0) ||
          !matches(entry)) {
        continue;
      }
      final amount = value(entry);
      totals.add(amount);
      if (period == _ReportPeriod.day) {
        entries.add(entry);
      } else {
        buckets
            .putIfAbsent(period.groupKey(entry.date), _ReportTotals.new)
            .add(amount);
      }
    }

    final date = DateFormat('dd/MM/yyyy', 'pt_BR');
    final periodLabel = switch (period) {
      _ReportPeriod.day => date.format(selectedDay),
      _ReportPeriod.week =>
        '${date.format(range!.start)} a ${date.format(range.end)}',
      _ReportPeriod.month => DateFormat(
        "MMMM 'de' y",
        'pt_BR',
      ).format(selectedDay),
      _ReportPeriod.year => selectedDay.year.toString(),
      _ReportPeriod.total => 'Todo o histórico',
    };
    final summary = _summary(range, totals.incoming, totals.outgoing);
    final details = _details(range, totals.count, entries, buckets);

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 690),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 620;
            final selector = Wrap(
              spacing: 5,
              runSpacing: 2,
              alignment: WrapAlignment.center,
              children: [
                for (final option in _ReportPeriod.values)
                  ChoiceChip(
                    label: Text(option.label),
                    showCheckmark: false,
                    selected: period == option,
                    onSelected: (_) => setState(() => period = option),
                  ),
              ],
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
                            Expanded(flex: 3, child: selector),
                            const SizedBox(width: 16),
                            Expanded(
                              flex: 2,
                              child: _periodControl(periodLabel),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [selector, _periodControl(periodLabel)],
                        ),
                ),
                _filters(),
                const Divider(height: 1),
                Flexible(
                  child: ListView(
                    key: ValueKey((period, first)),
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

  Widget _periodControl(String label) {
    final title = Text(
      label,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleSmall,
    );
    if (period == _ReportPeriod.total) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: title,
      );
    }
    return Row(
      children: [
        IconButton(
          tooltip: period.previous,
          onPressed: () => navigate(-1),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(child: title),
        IconButton(
          tooltip: period.next,
          onPressed: () => navigate(1),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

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

  Widget _summary(DateTimeRange? range, int incoming, int outgoing) {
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
    final balanceDates = range ?? balanceHistory;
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
                  ledger.balanceOn(
                    shift(balanceDates.start, -1),
                    account: account,
                  ),
                ),
                total(
                  'Saldo final',
                  ledger.balanceOn(balanceDates.end, account: account),
                ),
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

  Widget _details(
    DateTimeRange? range,
    int count,
    List<Entry> entries,
    Map<String, _ReportTotals> buckets,
  ) {
    final group = switch (period) {
      _ReportPeriod.day => null,
      _ReportPeriod.week || _ReportPeriod.month => 'dia',
      _ReportPeriod.year => 'mês',
      _ReportPeriod.total => 'ano',
    };
    final metric = widget.cardSpending ? 'Consumo' : 'Saídas';
    final title = group == null
        ? (count == 1 ? '1 lançamento' : '$count lançamentos')
        : '$metric por $group';
    final dates = switch (period) {
      _ReportPeriod.day => <DateTime>[],
      _ReportPeriod.week => List.generate(
        7,
        (index) => shift(range!.start, index),
      ),
      _ReportPeriod.month => List.generate(
        range!.end.day,
        (index) => shift(range.start, index),
      ),
      _ReportPeriod.year => List.generate(
        12,
        (index) => DateTime(selectedDay.year, index + 1),
      ),
      _ReportPeriod.total =>
        (buckets.keys.toList()..sort((a, b) => b.compareTo(a)))
            .map((year) => DateTime(int.parse(year)))
            .toList(),
    };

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
                  : switch (period) {
                      _ReportPeriod.day => 'Nenhum lançamento neste dia.',
                      _ReportPeriod.week => 'Nenhum lançamento nesta semana.',
                      _ReportPeriod.month => 'Nenhum lançamento neste mês.',
                      _ReportPeriod.year => 'Nenhum lançamento neste ano.',
                      _ReportPeriod.total => 'Nenhum lançamento no histórico.',
                    },
            ),
          ),
        for (final date in dates)
          _groupSummary(date, buckets[period.groupKey(dayKey(date))]),
        for (final entry in entries)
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

  Widget _groupSummary(DateTime date, _ReportTotals? totals) {
    final incoming = totals?.incoming ?? 0;
    final outgoing = totals?.outgoing ?? 0;
    final count = totals?.count ?? 0;
    final label = switch (period) {
      _ReportPeriod.year => DateFormat('MMMM', 'pt_BR').format(date),
      _ReportPeriod.total => date.year.toString(),
      _ => DateFormat('EEE, dd/MM', 'pt_BR').format(date),
    };
    final detailPeriod = switch (period) {
      _ReportPeriod.year => _ReportPeriod.month,
      _ReportPeriod.total => _ReportPeriod.year,
      _ => _ReportPeriod.day,
    };
    final subtitle = [
      count == 1 ? '1 lançamento' : '$count lançamentos',
      if (!widget.cardSpending && incoming != 0) 'Entradas ${brl(incoming)}',
    ].join(' · ');

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(brl(widget.cardSpending ? incoming - outgoing : outgoing)),
          const Icon(Icons.chevron_right, size: 18),
        ],
      ),
      onTap: () => setState(() {
        selectedDay = date;
        period = detailPeriod;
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

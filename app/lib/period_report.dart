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
  late DateTime selectedDay = widget.initialDay;
  bool weekly = false;

  DateTime shift(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  void navigate(int direction) => setState(() {
    selectedDay = shift(selectedDay, direction * (weekly ? 7 : 1));
  });

  List<Entry> get relevant => widget.ledger.entries
      .where((entry) {
        if (widget.account != null && entry.account != widget.account) {
          return false;
        }
        return widget.cardSpending
            ? entry.payment == Payment.card
            : entry.cashDelta != 0;
      })
      .toList(growable: false);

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
    final end = days.last;
    final records = {for (final date in days) dayKey(date): <Entry>[]};

    var incoming = 0;
    var outgoing = 0;
    for (final entry in relevant) {
      final bucket = records[entry.date];
      if (bucket == null) continue;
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
        ? '${dateFormat.format(start)} a ${dateFormat.format(end)}'
        : dateFormat.format(start);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 550, maxHeight: 650),
        child: Column(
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
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Dia')),
                  ButtonSegment(value: true, label: Text('Semana')),
                ],
                selected: {weekly},
                onSelectionChanged: (choice) =>
                    setState(() => weekly = choice.single),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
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
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: weekly ? 'Próxima semana' : 'Próximo dia',
                    onPressed: () => navigate(1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(16),
                children: [
                  if (widget.cardSpending) ...[
                    total('Compras', incoming),
                    total('Estornos', outgoing),
                    total('Consumo líquido', incoming - outgoing),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'Por data da compra ou do estorno. Parcelamentos aparecem pelo valor total.',
                      ),
                    ),
                  ] else ...[
                    total(
                      'Saldo inicial',
                      widget.ledger.balanceOn(
                        shift(start, -1),
                        account: widget.account,
                      ),
                    ),
                    total('Entradas', incoming),
                    total('Saídas', outgoing),
                    total(
                      'Saldo final',
                      widget.ledger.balanceOn(end, account: widget.account),
                    ),
                  ],
                  const Divider(),
                  if (weekly)
                    for (final date in days)
                      _dailySummary(date, records[dayKey(date)]!)
                  else if (records.values.single.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('Nenhum lançamento neste dia.'),
                    )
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
              ),
            ),
          ],
        ),
      ),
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
      trailing: Text(brl(amount)),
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

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'ledger.dart';

class AccountSettings extends StatelessWidget {
  const AccountSettings({
    super.key,
    required this.ledger,
    required this.accounts,
    required this.saving,
    required this.onEdit,
    required this.onArchive,
    required this.onAdjustment,
    required this.onEditCenter,
    required this.onRemoveCenter,
    required this.onCategories,
  });

  final Ledger ledger;
  final List<FinanceAccount> accounts;
  final bool saving;
  final ValueChanged<FinanceAccount?> onEdit;
  final ValueChanged<FinanceAccount> onArchive, onAdjustment;
  final ValueChanged<CostCenter?> onEditCenter;
  final ValueChanged<CostCenter> onRemoveCenter;
  final VoidCallback onCategories;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = DateTime.now();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Configurações', style: theme.textTheme.headlineSmall),
        const _AppVersion(),
        const SizedBox(height: 14),
        Card(
          child: ListTile(
            leading: const Icon(Icons.label_outline),
            title: const Text('Categorias'),
            subtitle: Text(
              '${ledger.activeCategories.length} de $maxActiveCategories ativas',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: saving ? null : onCategories,
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: Text('Contas', style: theme.textTheme.titleLarge)),
            FilledButton.icon(
              onPressed: saving ? null : () => onEdit(null),
              icon: const Icon(Icons.add),
              label: const Text('Nova conta'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (accounts.isEmpty)
          const Text(
            'Cadastre a primeira conta para registrar entradas e saídas.',
          ),
        for (final account in accounts)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: ListTile(
                onTap: saving ? null : () => onEdit(account),
                leading: Icon(
                  account.hasCard
                      ? Icons.credit_card
                      : Icons.account_balance_wallet_outlined,
                ),
                title: Text(
                  account.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    account.kind.label,
                    if (account.archived) 'Arquivada',
                    if (account.hasCash)
                      'Saldo hoje ${brl(ledger.balanceOn(today, account: account.id))}',
                  ].join(' · '),
                ),
                trailing: PopupMenuButton<String>(
                  enabled: !saving,
                  tooltip: 'Opções de ${account.name}',
                  onSelected: (action) {
                    switch (action) {
                      case 'edit':
                        onEdit(account);
                      case 'adjust':
                        onAdjustment(account);
                      case 'archive':
                        onArchive(account);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('Editar conta'),
                    ),
                    if (account.hasCash && !account.archived)
                      const PopupMenuItem(
                        value: 'adjust',
                        child: Text('Ajustar saldo'),
                      ),
                    PopupMenuItem(
                      value: 'archive',
                      child: Text(
                        account.archived ? 'Reativar conta' : 'Arquivar conta',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: 18),
        Text('Centros de custo', style: theme.textTheme.titleLarge),
        for (final center in ledger.costCenters.active.values)
          ListTile(
            onTap: saving ? null : () => onEditCenter(center),
            leading: const Icon(Icons.label_outline),
            title: Text(
              center.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: PopupMenuButton<String>(
              enabled: !saving,
              tooltip: 'Opções de ${center.name}',
              onSelected: (action) {
                if (action == 'rename') {
                  onEditCenter(center);
                } else {
                  onRemoveCenter(center);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('Renomear')),
                PopupMenuItem(
                  value: 'remove',
                  enabled: ledger.costCenters.active.length > 1,
                  child: const Text('Remover centro'),
                ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: saving ? null : () => onEditCenter(null),
            icon: const Icon(Icons.add),
            label: const Text('Novo centro de custo'),
          ),
        ),
      ],
    );
  }
}

class _AppVersion extends StatefulWidget {
  const _AppVersion();

  @override
  State<_AppVersion> createState() => _AppVersionState();
}

class _AppVersionState extends State<_AppVersion> {
  late final package = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) => FutureBuilder<PackageInfo>(
    future: package,
    builder: (context, snapshot) {
      final info = snapshot.data;
      if (info == null) return const SizedBox.shrink();
      final build = info.buildNumber.isEmpty ? '' : ' (${info.buildNumber})';
      return Text(
        'Versão ${info.version}$build',
        style: Theme.of(context).textTheme.bodySmall,
      );
    },
  );
}

class CenterEditor extends StatefulWidget {
  const CenterEditor({super.key, this.center});

  final CostCenter? center;

  @override
  State<CenterEditor> createState() => _CenterEditorState();
}

class _CenterEditorState extends State<CenterEditor> {
  late final name = TextEditingController(text: widget.center?.name);
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void submit() {
    try {
      Navigator.pop(
        context,
        CostCenter(widget.center?.id ?? randomId(), name.text),
      );
    } on FormatException catch (problem) {
      setState(() => error = problem.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.center == null
          ? 'Novo centro de custo'
          : 'Renomear centro de custo',
    ),
    content: TextField(
      controller: name,
      autofocus: true,
      maxLength: maxAccountName,
      textCapitalization: TextCapitalization.words,
      onSubmitted: (_) => submit(),
      decoration: InputDecoration(
        labelText: 'Nome do centro de custo',
        errorText: error,
        counterText: '',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: submit, child: const Text('Salvar centro')),
    ],
  );
}

String _dateLabel(DateTime date) => DateFormat('dd/MM/yyyy').format(date);

Future<DateTime?> _pickDay(BuildContext context, DateTime date) =>
    showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(1900),
      lastDate: DateTime(2199, 12, 31),
    );

class AccountEditor extends StatefulWidget {
  const AccountEditor({super.key, this.account, required this.kinds});

  final FinanceAccount? account;
  final List<AccountKind> kinds;

  @override
  State<AccountEditor> createState() => _AccountEditorState();
}

class _AccountEditorState extends State<AccountEditor> {
  late final TextEditingController name, opening;
  late DateTime date;
  late AccountKind kind;
  String? error;

  @override
  void initState() {
    super.initState();
    final account = widget.account;
    name = TextEditingController(text: account?.name);
    final openingDay = account?.openingDay;
    opening = TextEditingController(
      text: openingDay == null
          ? ''
          : (account!.openingCents / 100)
                .toStringAsFixed(2)
                .replaceAll('.', ','),
    );
    date = openingDay == null ? DateTime.now() : exactDay(openingDay);
    kind = account?.kind ?? AccountKind.checking;
  }

  @override
  void dispose() {
    name.dispose();
    opening.dispose();
    super.dispose();
  }

  void submit() {
    try {
      final existing = widget.account;
      final hasOpening = kind.hasCash && opening.text.trim().isNotEmpty;
      final account = FinanceAccount(
        id: existing?.id ?? randomId(),
        name: name.text,
        kind: kind,
        archived: existing?.archived ?? false,
        openingCents: hasOpening ? signedCents(opening.text) : 0,
        openingDay: hasOpening ? dayKey(date) : null,
      );
      Navigator.pop(context, account);
    } on FormatException catch (problem) {
      setState(() => error = problem.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.account == null ? 'Nova conta' : 'Editar conta'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            autofocus: widget.account == null,
            controller: name,
            maxLength: maxAccountName,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Nome da conta',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<AccountKind>(
            initialValue: kind,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Tipo de conta'),
            items: widget.kinds
                .map(
                  (item) =>
                      DropdownMenuItem(value: item, child: Text(item.label)),
                )
                .toList(),
            onChanged: (value) {
              if (value != null) setState(() => kind = value);
            },
          ),
          if (kind.hasCash) ...[
            const SizedBox(height: 12),
            TextField(
              controller: opening,
              maxLength: 13,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Saldo inicial (opcional)',
                prefixText: r'R$ ',
                counterText: '',
              ),
            ),
            TextButton.icon(
              onPressed: () async {
                final selected = await _pickDay(context, date);
                if (mounted && selected != null) {
                  setState(() => date = selected);
                }
              },
              icon: const Icon(Icons.calendar_today),
              label: Text('Data-base ${_dateLabel(date)}'),
            ),
            const Text(
              'Informe o saldo no início desse dia. Lançamentos anteriores continuam no histórico.',
            ),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: submit, child: const Text('Salvar conta')),
    ],
  );
}

class BalanceAdjustment extends StatefulWidget {
  const BalanceAdjustment({
    super.key,
    required this.account,
    required this.ledger,
  });

  final FinanceAccount account;
  final Ledger ledger;

  @override
  State<BalanceAdjustment> createState() => _BalanceAdjustmentState();
}

class _BalanceAdjustmentState extends State<BalanceAdjustment> {
  final amount = TextEditingController();
  final note = TextEditingController();
  DateTime date = DateTime.now();
  String? error;

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  void submit() {
    try {
      final day = dayKey(date);
      if (widget.account.openingDay case final opening?
          when day.compareTo(opening) < 0) {
        throw const FormatException('Use uma data a partir do saldo inicial.');
      }
      final cents = signedCents(amount.text);
      final entry = Entry(
        id: randomId(),
        date: day,
        type: cents < 0 ? Movement.adjustmentOut : Movement.adjustmentIn,
        payment: Payment.balance,
        account: widget.account.id,
        currency: Money.brl,
        center: widget.ledger.costCenters.select(CostCenter.personal),
        amount: cents.abs(),
        fx: 1000000,
        description: note.text,
      );
      Navigator.pop(context, entry);
    } on FormatException catch (problem) {
      setState(() => error = problem.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Ajustar saldo'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.account.name),
          Text(
            'Saldo na data ${brl(widget.ledger.balanceOn(date, account: widget.account.id))}',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: amount,
            maxLength: 13,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: const InputDecoration(
              labelText: 'Diferença a ajustar',
              hintText: 'Ex. -25,00 para reduzir',
              prefixText: r'R$ ',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: note,
            maxLength: maxDescription,
            decoration: const InputDecoration(
              labelText: 'Motivo (opcional)',
              counterText: '',
            ),
          ),
          TextButton.icon(
            onPressed: () async {
              final selected = await _pickDay(context, date);
              if (mounted && selected != null) setState(() => date = selected);
            },
            icon: const Icon(Icons.calendar_today),
            label: Text(_dateLabel(date)),
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: submit, child: const Text('Salvar ajuste')),
    ],
  );
}

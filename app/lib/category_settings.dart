import 'package:material_ui/material_ui.dart';

import 'ledger.dart';

class CategorySettings extends StatefulWidget {
  const CategorySettings({
    super.key,
    required this.categories,
    required this.save,
  });

  final List<EntryCategory> categories;
  final Future<void> Function(EntryCategory) save;

  @override
  State<CategorySettings> createState() => _CategorySettingsState();
}

class _CategorySettingsState extends State<CategorySettings> {
  late final List<EntryCategory> categories = List.of(widget.categories);
  bool saving = false;

  Future<void> edit([EntryCategory? category]) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _CategoryNameDialog(name: category?.name),
    );
    if (!mounted || name == null) return;
    await store(EntryCategory(category?.id ?? randomId(), name));
  }

  Future<void> store(EntryCategory category) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.save(category);
      if (!mounted) return;
      setState(() {
        final index = categories.indexWhere((item) => item.id == category.id);
        if (index == -1) {
          categories.add(category);
        } else {
          categories[index] = category;
        }
      });
    } on FormatException catch (problem) {
      if (mounted) notify(problem.message);
    } catch (_) {
      if (mounted) notify('Não foi possível salvar a categoria.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void notify(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = categories.where((item) => !item.archived).toList();
    final archived = categories.where((item) => item.archived);
    final full = active.length >= maxActiveCategories;
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Categorias')),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'Atalhos no lançamento',
                    style: theme.textTheme.titleLarge,
                  ),
                  Text(
                    '${active.length} de $maxActiveCategories categorias ativas',
                  ),
                  const SizedBox(height: 12),
                  if (active.isNotEmpty)
                    Card(
                      child: Column(
                        children: [
                          for (final item in active)
                            ListTile(
                              leading: Icon(categoryIcon(item.id)),
                              title: Text(item.name),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Renomear ${item.name}',
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: saving ? null : () => edit(item),
                                  ),
                                  IconButton(
                                    tooltip: 'Arquivar ${item.name}',
                                    icon: const Icon(Icons.archive_outlined),
                                    onPressed: saving
                                        ? null
                                        : () => store(item.withArchived(true)),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: saving || full ? null : () => edit(),
                    icon: const Icon(Icons.add),
                    label: const Text('Nova categoria'),
                  ),
                  if (full)
                    const Text('Arquive uma categoria para liberar espaço.'),
                  if (archived.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text('Arquivadas', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    for (final item in archived)
                      Card(
                        child: ListTile(
                          leading: Icon(categoryIcon(item.id)),
                          title: Text(item.name),
                          trailing: TextButton(
                            onPressed: saving || full
                                ? null
                                : () => store(item.withArchived(false)),
                            child: const Text('Reativar'),
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    const Text('O histórico mantém as categorias arquivadas.'),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryNameDialog extends StatefulWidget {
  const _CategoryNameDialog({this.name});
  final String? name;

  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  late final name = TextEditingController(text: widget.name);
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void submit() {
    try {
      final validated = EntryCategory('draft', name.text);
      Navigator.pop(context, validated.name);
    } on FormatException catch (problem) {
      setState(() => error = problem.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.name == null ? 'Nova categoria' : 'Renomear categoria'),
    content: TextField(
      controller: name,
      autofocus: true,
      maxLength: maxCategoryName,
      onSubmitted: (_) => submit(),
      decoration: InputDecoration(labelText: 'Nome', errorText: error),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: submit, child: const Text('Salvar')),
    ],
  );
}

IconData categoryIcon(String id) => switch (id) {
  'food' => Icons.restaurant_outlined,
  'transport' => Icons.train_outlined,
  'lodging' => Icons.bed_outlined,
  'activities' => Icons.place_outlined,
  'other' => Icons.more_horiz,
  _ => Icons.label_outline,
};

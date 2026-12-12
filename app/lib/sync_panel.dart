import 'package:material_ui/material_ui.dart';

import 'storage.dart';
import 'sync.dart';
import 'wire.dart';

class SyncPanel extends StatefulWidget {
  const SyncPanel({super.key, required this.vault, required this.onSystemFlow});
  final Vault vault;
  final ValueChanged<bool> onSystemFlow;

  @override
  State<SyncPanel> createState() => _SyncPanelState();
}

class _SyncPanelState extends State<SyncPanel> {
  final code = TextEditingController();
  final activation = TextEditingController();
  final client = SyncClient();
  bool loading = true,
      working = false,
      linked = false,
      show = false,
      enrolling = false,
      generated = false,
      documented = false,
      changed = false;
  String? status;
  int pending = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final key = await widget.vault.recoveryKey();
      final count = await widget.vault.pending();
      if (mounted) {
        setState(() {
          if (key != null) code.text = key;
          linked = key != null;
          pending = count;
        });
      }
    } catch (_) {
      if (mounted) setState(() => status = 'Cofre local indisponível.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    client.close();
    code.dispose();
    activation.dispose();
    super.dispose();
  }

  Future<void> run() async {
    if (working || (generated && !documented)) return;
    final value = code.text.trim();
    try {
      parseRecoveryKey(value).destroy();
    } on FormatException catch (error) {
      setState(() => status = error.message);
      return;
    }
    final token = enrolling ? activation.text.trim() : null;
    if (token != null && !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token)) {
      setState(
        () => status = 'Informe o código inicial de ativação do servidor.',
      );
      return;
    }
    setState(() {
      working = true;
      status = null;
    });
    try {
      String session;
      widget.onSystemFlow(true);
      try {
        session = await client.passkey(enrollToken: token);
      } finally {
        widget.onSystemFlow(false);
      }
      if (!mounted) return;
      activation.clear();
      setState(() => enrolling = false);
      changed = true;
      await client.sync(widget.vault, session, value);
      if (mounted) setState(() => status = 'Sincronizado.');
    } on FormatException catch (error) {
      if (mounted) setState(() => status = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => status = 'A sincronização não foi concluída. Confira a conexão e a passkey.',
        );
      }
    } finally {
      if (mounted) {
        await load();
        if (mounted) setState(() => working = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !working,
    child: AlertDialog(
      title: const Text('Sincronização'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(syncHost),
              const SizedBox(height: 8),
              if (loading)
                const LinearProgressIndicator()
              else
                Text('$pending registro(s) na fila local.'),
              const SizedBox(height: 12),
              if (!linked) ...[
                const Text(
                  'Gere e guarde uma chave de recuperação. Use essa chave e sua passkey apenas para acessar seu próprio cofre em outro aparelho.',
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: working
                        ? null
                        : () => setState(() {
                            code.text = generateRecoveryKey();
                            show = true;
                            generated = true;
                            documented = false;
                          }),
                    child: const Text('Gerar chave de recuperação'),
                  ),
                ),
                TextField(
                  controller: code,
                  enabled: !working,
                  obscureText: !show,
                  autocorrect: false,
                  enableSuggestions: false,
                  maxLength: 43,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Chave de recuperação',
                    counterText: '',
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => show = !show),
                      icon: Icon(
                        show ? Icons.visibility_off : Icons.visibility,
                      ),
                    ),
                  ),
                ),
                if (generated)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Guardei a chave fora deste aparelho'),
                    value: documented,
                    onChanged: working
                        ? null
                        : (value) =>
                              setState(() => documented = value ?? false),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Cadastrar primeira passkey'),
                  value: enrolling,
                  onChanged: working
                      ? null
                      : (value) => setState(() => enrolling = value),
                ),
                if (enrolling)
                  TextField(
                    controller: activation,
                    enabled: !working,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    maxLength: 43,
                    decoration: const InputDecoration(
                      labelText: 'Código inicial do servidor',
                      counterText: '',
                    ),
                  ),
              ],
              if (status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(status!),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: working ? null : () => Navigator.pop(context, changed),
          child: const Text('Fechar'),
        ),
        FilledButton(
          onPressed: working || loading || (generated && !documented)
              ? null
              : run,
          child: Text(working ? 'Sincronizando…' : 'Sincronizar com passkey'),
        ),
      ],
    ),
  );
}

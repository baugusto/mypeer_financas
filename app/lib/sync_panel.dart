import 'package:material_ui/material_ui.dart';
import 'package:passkeys/exceptions.dart' as passkeys;

import 'storage.dart';
import 'sync.dart';
import 'wire.dart';

class SyncPanel extends StatefulWidget {
  const SyncPanel({
    super.key,
    required this.vault,
    required this.onSystemFlow,
    required this.onResume,
    this.client,
  });
  final Vault vault;
  final ValueChanged<bool> onSystemFlow;
  final Future<void> Function() onResume;
  final SyncClient? client;

  @override
  State<SyncPanel> createState() => _SyncPanelState();
}

enum _SyncStep {
  recovery('Chave de recuperação'),
  activation('Ativação'),
  confirm('Passkey');

  const _SyncStep(this.title);
  final String title;
}

class _SyncPanelState extends State<SyncPanel> {
  final recovery = TextEditingController();
  final activation = TextEditingController();
  late final client = widget.client ?? SyncClient();
  _SyncStep? step;
  bool loading = true,
      loadFailed = false,
      working = false,
      useSavedKey = false,
      keySaved = false,
      createPasskey = true,
      enrolled = false,
      synced = false,
      changed = false;
  String? status;
  int pending = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final vault = widget.vault;
    final String? savedKey;
    try {
      savedKey = await vault.recoveryKey();
      final count = await vault.pending();
      if (!mounted) return;
      setState(() {
        pending = count;
        loading = false;
        loadFailed = false;
        if (savedKey == null) step = _SyncStep.recovery;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          status = 'Cofre local indisponível.';
          loading = false;
          loadFailed = true;
        });
      }
      return;
    }
    if (savedKey != null) {
      recovery.text = savedKey;
      await run();
    }
  }

  @override
  void dispose() {
    client.close();
    recovery.dispose();
    activation.dispose();
    super.dispose();
  }

  void goTo(_SyncStep next) {
    FocusScope.of(context).unfocus();
    setState(() {
      step = next;
      status = null;
    });
  }

  void next({bool useExistingPasskey = false}) {
    switch (step) {
      case _SyncStep.recovery:
        try {
          parseRecoveryKey(recovery.text.trim()).destroy();
          goTo(_SyncStep.activation);
        } on FormatException catch (error) {
          setState(() => status = error.message);
        }
      case _SyncStep.activation:
        if (useExistingPasskey && !useSavedKey) {
          recovery.clear();
          useSavedKey = true;
          keySaved = false;
          goTo(_SyncStep.recovery);
          return;
        }
        final token = activation.text.trim();
        if (!useExistingPasskey &&
            !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token)) {
          setState(() => status = 'Informe o código de ativação do servidor.');
          return;
        }
        createPasskey = !useExistingPasskey;
        goTo(_SyncStep.confirm);
      case _SyncStep.confirm:
      case null:
        break;
    }
  }

  Future<void> run() async {
    if (working || synced) return;
    final vault = widget.vault;
    final setSystemFlow = widget.onSystemFlow;
    final resume = widget.onResume;
    final value = recovery.text.trim();
    try {
      parseRecoveryKey(value).destroy();
    } on FormatException catch (error) {
      setState(() => status = error.message);
      return;
    }
    final token = step == _SyncStep.confirm && createPasskey && !enrolled
        ? activation.text.trim()
        : null;
    setState(() {
      working = true;
      status = 'Confirme a passkey no seu gerenciador.';
    });
    try {
      String session;
      setSystemFlow(true);
      try {
        session = await client.passkey(enrollToken: token);
        if (!mounted) return;
        if (token != null) {
          activation.clear();
          enrolled = true;
        }
        setState(() {
          status = 'Passkey confirmada. Desbloqueie o cofre para continuar.';
        });
      } finally {
        try {
          if (mounted) await resume();
        } finally {
          setSystemFlow(false);
        }
      }
      if (!mounted) return;
      setState(() => status = 'Sincronizando registros…');
      changed = true;
      try {
        await client.sync(vault, session, value);
        if (mounted) {
          setState(() {
            synced = true;
            status = 'Sincronizado.';
          });
        }
      } finally {
        await refreshPending(vault);
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => status = error.message);
    } on passkeys.AuthenticatorException catch (error) {
      if (mounted) {
        setState(() {
          status = switch (error) {
            passkeys.PasskeyAuthCancelledException() =>
              'A autenticação foi interrompida. Tente novamente.',
            passkeys.DomainNotAssociatedException() =>
              'O gerenciador recusou a associação entre o app e o domínio.',
            passkeys.NoCredentialsAvailableException() =>
              'Nenhuma passkey deste servidor está disponível no gerenciador.',
            passkeys.NoCreateOptionException() =>
              'Nenhum gerenciador disponível para criar a passkey.',
            passkeys.MissingGoogleSignInException() ||
            passkeys.SyncAccountNotAvailableException() =>
              'O gerenciador do Google não conseguiu usar a conta selecionada.',
            passkeys.TimeoutException() =>
              'O tempo para confirmar a passkey terminou. Tente novamente.',
            _ => 'O gerenciador não concluiu a operação com a passkey.',
          };
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => status = 'Confira a conexão e tente sincronizar novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> refreshPending(Vault vault) async {
    if (!mounted) return;
    try {
      final count = await vault.pending();
      if (mounted) setState(() => pending = count);
    } catch (_) {
      // The vault can close while the app is in the background.
    }
  }

  Widget secretField(TextEditingController controller, String label) =>
      TextField(
        controller: controller,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        maxLength: 43,
        decoration: InputDecoration(labelText: label, counterText: ''),
      );

  Widget recoveryStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (useSavedKey) ...[
        const Text('Use a chave que você guardou para este cofre.'),
        const SizedBox(height: 12),
        secretField(recovery, 'Chave de recuperação'),
      ] else if (recovery.text.isEmpty) ...[
        const Text(
          'Crie uma chave para recuperar seus dados em outro aparelho.',
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () => setState(() {
            recovery.text = generateRecoveryKey();
            status = null;
          }),
          child: const Text('Criar chave de recuperação'),
        ),
      ] else ...[
        const Text('Guarde esta chave em um local seguro.'),
        const SizedBox(height: 12),
        SelectableText(
          recovery.text,
          style: const TextStyle(fontFamily: 'monospace'),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: keySaved,
          onChanged: (value) => setState(() => keySaved = value ?? false),
          title: const Text('Guardei a chave fora deste aparelho'),
        ),
      ],
      TextButton(
        onPressed: () => setState(() {
          recovery.clear();
          useSavedKey = !useSavedKey;
          keySaved = false;
          status = null;
        }),
        child: Text(
          useSavedKey ? 'Criar uma chave nova' : 'Já tenho uma chave',
        ),
      ),
    ],
  );

  Widget activationStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Informe o código de ativação para cadastrar a primeira passkey.',
      ),
      const SizedBox(height: 12),
      secretField(activation, 'Código de ativação do servidor'),
      TextButton(
        onPressed: () => next(useExistingPasskey: true),
        child: const Text('Usar passkey existente'),
      ),
    ],
  );

  Widget content(BuildContext context) {
    final current = step;
    final queue = '$pending registro(s) na fila local.';
    if (loading || loadFailed || current == null || synced) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!loading && !loadFailed) Text(queue),
          if (loading || working) const LinearProgressIndicator(),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Etapa ${current.index + 1} de ${_SyncStep.values.length}',
          style: Theme.of(context).textTheme.labelMedium,
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: (current.index + 1) / _SyncStep.values.length,
        ),
        const SizedBox(height: 16),
        Text(current.title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        switch (current) {
          _SyncStep.recovery => recoveryStep(),
          _SyncStep.activation => activationStep(),
          _SyncStep.confirm => Text(
            createPasskey && !enrolled
                ? 'Escolha onde salvar a passkey e confirme para iniciar a sincronização.'
                : 'Confirme a passkey para sincronizar este aparelho.',
          ),
        },
      ],
    );
  }

  List<Widget> actions() {
    void close() => Navigator.pop(context, changed);
    if (working) return const [];
    if (synced) {
      return [FilledButton(onPressed: close, child: const Text('Concluir'))];
    }
    final current = step;
    final canGoBack =
        current != null && current != _SyncStep.recovery && !enrolled;
    return [
      TextButton(
        onPressed: canGoBack
            ? () => goTo(_SyncStep.values[current.index - 1])
            : close,
        child: Text(canGoBack ? 'Voltar' : 'Fechar'),
      ),
      if (loadFailed)
        FilledButton(
          onPressed: () {
            setState(() {
              loading = true;
              loadFailed = false;
              status = null;
            });
            load();
          },
          child: const Text('Tentar novamente'),
        )
      else if (!loading && (current == _SyncStep.confirm || current == null))
        FilledButton(
          onPressed: run,
          child: Text(
            current == null || enrolled
                ? 'Tentar novamente'
                : createPasskey
                ? 'Criar passkey'
                : 'Sincronizar',
          ),
        )
      else if (!loading)
        FilledButton(
          onPressed: current == _SyncStep.recovery && !useSavedKey && !keySaved
              ? null
              : next,
          child: const Text('Avançar'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !working,
    child: AlertDialog(
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(step == null ? 'Sincronização' : 'Configurar sincronização'),
          if (status != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  status!,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(child: content(context)),
      ),
      actions: actions(),
    ),
  );
}

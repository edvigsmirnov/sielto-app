import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/crypto/envelope.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/plate.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/features/backup/drive.dart';
import 'package:sielto/features/security/key_manager.dart';

const int secretMinLength = 8;

/// A new Recovery Key or start password, typed twice.
class NewSecret {
  final TextEditingController first = TextEditingController();
  final TextEditingController repeat = TextEditingController();

  Listenable get listenable => Listenable.merge(<Listenable>[first, repeat]);

  bool get valid =>
      first.text.length >= secretMinLength && first.text == repeat.text;

  void dispose() {
    first.dispose();
    repeat.dispose();
  }
}

class NewSecretFields extends StatelessWidget {
  const NewSecretFields({required this.draft, this.onDone, super.key});

  final NewSecret draft;

  /// Enter in the second field, once both match.
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft.listenable,
    builder: (BuildContext context, Widget? _) {
      final String first = draft.first.text;
      final String repeat = draft.repeat.text;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          LabelledField(
            label: tr('recovery.fieldKey'),
            child: SecretField(
              controller: draft.first,
              errorText: first.isNotEmpty && first.length < secretMinLength
                  ? plural('recovery.tooShort', secretMinLength)
                  : null,
            ),
          ),
          const SizedBox(height: SageSpace.lg),
          LabelledField(
            label: tr('recovery.fieldRepeat'),
            child: SecretField(
              controller: draft.repeat,
              errorText: repeat.isNotEmpty && repeat != first
                  ? tr('recovery.mismatch')
                  : null,
              onSubmitted: (_) {
                if (draft.valid) onDone?.call();
              },
            ),
          ),
        ],
      );
    },
  );
}

/// Sets the Recovery Key, or changes it when one is set.
class RecoveryKeyPage extends ConsumerStatefulWidget {
  const RecoveryKeyPage({this.onForgotten, super.key});

  /// Whether the user may set a new key without the current one. Null offers
  /// no such way.
  final Future<bool> Function(BuildContext context)? onForgotten;

  @override
  ConsumerState<RecoveryKeyPage> createState() => _RecoveryKeyPageState();
}

class _RecoveryKeyPageState extends ConsumerState<RecoveryKeyPage> {
  final TextEditingController _current = TextEditingController();
  final NewSecret _next = NewSecret();
  late final bool _changing = ref.read(recoveryKeySetProvider);

  /// The key exists on another device. This one cannot check it, so it is
  /// typed twice like a new one.
  late final bool _existing =
      !_changing && ref.read(localSettingsProvider).joinedAccount;
  bool _busy = false;
  bool _wrongCurrent = false;
  bool _isForgotten = false;

  bool get _asksForCurrent => _changing && !_isForgotten;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _forget() async {
    if (await widget.onForgotten!(context) && mounted) {
      setState(() => _isForgotten = true);
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _wrongCurrent = false;
    });
    final RecoveryKeyController controller = ref.read(
      recoveryKeySetProvider.notifier,
    );
    try {
      if (_asksForCurrent) {
        await controller.change(_current.text, _next.first.text);
      } else {
        await controller.set(_next.first.text);
      }
    } on EnvelopeException {
      if (mounted) {
        setState(() {
          _busy = false;
          _wrongCurrent = true;
        });
      }
      return;
    } on Exception catch (e) {
      logFailure('change the recovery key', e);
      // The key store or the envelope file failed; the page stays usable.
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).say(tr('recovery.saveFailed'));
      }
      return;
    }
    // A fresh snapshot under the new key.
    if (_changing) {
      unawaited(ref.read(driveProvider.notifier).backUp(interactive: false));
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .say(tr(_changing ? 'recovery.changed' : 'recovery.saved'));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: context.sage.surface,
      appBar: sageAppBar(
        context,
        title: Text(tr(_changing ? 'recovery.changeTitle' : 'recovery.title')),
      ),
      body: ListView(
        padding: scrollPadding(
          context,
          const EdgeInsets.all(SageSpace.formGutter),
        ),
        children: <Widget>[
          Text(
            tr(_existing ? 'recovery.existingWhy' : 'recovery.why'),
            style: text.bodySmall,
          ),
          const SizedBox(height: SageSpace.lg),
          if (_asksForCurrent) ...<Widget>[
            LabelledField(
              label: tr('recovery.fieldCurrent'),
              child: SecretField(
                controller: _current,
                autofocus: true,
                errorText: _wrongCurrent ? tr('recovery.wrongKey') : null,
                selectOnError: true,
              ),
            ),
            if (widget.onForgotten != null)
              Center(
                child: TextButton(
                  onPressed: _busy ? null : _forget,
                  child: Text(tr('recovery.forgot')),
                ),
              ),
            const SizedBox(height: SageSpace.lg),
          ],
          NewSecretFields(draft: _next, onDone: _busy ? null : _save),
          if (_changing) ...<Widget>[
            const SizedBox(height: SageSpace.md),
            Text(tr('recovery.oldBackups'), style: text.bodySmall),
          ],
        ],
      ),
      bottomNavigationBar: FormActionBar(
        child: ListenableBuilder(
          listenable: _next.listenable,
          builder: (BuildContext context, Widget? _) => FilledButton(
            onPressed: _busy || !_next.valid ? null : _save,
            child: Text(tr(_busy ? 'recovery.working' : 'common.save')),
          ),
        ),
      ),
    );
  }
}

/// Asks for the Recovery Key. [onSubmit] returns false for a wrong key.
Future<void> showRecoveryKeyPrompt(
  BuildContext context, {
  required Future<bool> Function(String recoveryKey) onSubmit,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (BuildContext context) => _RecoveryKeyPrompt(onSubmit: onSubmit),
);

class _RecoveryKeyPrompt extends StatefulWidget {
  const _RecoveryKeyPrompt({required this.onSubmit});

  final Future<bool> Function(String recoveryKey) onSubmit;

  @override
  State<_RecoveryKeyPrompt> createState() => _RecoveryKeyPromptState();
}

class _RecoveryKeyPromptState extends State<_RecoveryKeyPrompt> {
  final TextEditingController _key = TextEditingController();
  bool _busy = false;
  bool _wrong = false;
  bool _failed = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _key.text.isEmpty) return;
    setState(() {
      _busy = true;
      _wrong = false;
      _failed = false;
    });
    final bool opened;
    try {
      opened = await widget.onSubmit(_key.text);
    } on Exception catch (e) {
      logFailure('use the recovery key', e);
      // The key store or a file failed; the prompt stays usable.
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
      return;
    }
    if (!mounted) return;
    if (opened) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _wrong = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => SageDialog(
    title: tr('decryption.enterRecoveryKey'),
    content: SecretField(
      controller: _key,
      autofocus: true,
      errorText: _failed
          ? tr('common.saveFailed')
          : _wrong
          ? tr('recovery.wrongKey')
          : null,
      selectOnError: true,
      onSubmitted: (_) => _submit(),
    ),
    actions: ChoiceGrid(
      choices: <(String, VoidCallback?)>[
        (tr('common.cancel'), _busy ? null : () => Navigator.of(context).pop()),
        (
          tr(_busy ? 'recovery.working' : 'common.continue'),
          _busy ? null : _submit,
        ),
      ],
      primaryLast: true,
    ),
  );
}

/// On the Dashboard while no Recovery Key is set.
class RecoveryKeyPlate extends ConsumerWidget {
  const RecoveryKeyPlate({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(recoveryKeySetProvider) ||
        ref.watch(backupPlateClosedProvider)) {
      return const SizedBox.shrink();
    }
    return Plate(
      icon: Icons.shield_outlined,
      warning: true,
      text: tr(
        ref.watch(localSettingsProvider).joinedAccount
            ? 'recovery.plateExisting'
            : 'recovery.plate',
      ),
      onTap: onTap,
      onClose: ref.read(backupPlateClosedProvider.notifier).close,
    );
  }
}

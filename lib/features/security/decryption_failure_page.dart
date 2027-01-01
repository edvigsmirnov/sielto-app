import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/setup_scaffold.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/error_log/error_log_page.dart';
import 'package:sielto/features/security/recovery_key.dart';

/// Shown when the database exists but its key is lost or cannot be read.
class DecryptionFailurePage extends StatefulWidget {
  const DecryptionFailurePage({
    required this.onRetry,
    required this.canRecover,
    required this.onRecover,
    required this.onRestore,
    required this.onStartOver,
    this.damaged = false,
    super.key,
  });

  /// The data itself is damaged, so no key opens it.
  final bool damaged;

  /// Null when the key is lost, so another try cannot help.
  final Future<void> Function()? onRetry;

  /// Envelope B exists.
  final bool canRecover;

  /// False for a wrong key.
  final Future<bool> Function(String recoveryKey) onRecover;

  /// Replaces the unreadable database with the backup. Null without a
  /// keyring: a fresh database first needs a password.
  final Future<void> Function(BackupContents backup, String recoveryKey)?
  onRestore;
  final Future<void> Function() onStartOver;

  @override
  State<DecryptionFailurePage> createState() => _DecryptionFailurePageState();
}

class _DecryptionFailurePageState extends State<DecryptionFailurePage> {
  bool _busy = false;

  Future<void> _whileBusy(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retry() async {
    try {
      await widget.onRetry!();
    } on Exception catch (e) {
      logFailure('open the database again', e);
      if (mounted) ScaffoldMessenger.of(context).say(tr('common.loadFailed'));
    }
  }

  Future<void> _restore() async {
    final Uint8List? bytes = await pickBackup(context);
    if (bytes == null || !mounted) return;
    await pushPage<void>(
      context,
      fullWindow: true,
      RestorePage(
        inSetup: true,
        bytes: bytes,
        conflictsOf: (_) async => <String, List<RestoreChoice>>{},
        onRestore: (BackupContents backup, String recoveryKey, _) =>
            widget.onRestore!(backup, recoveryKey),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SageColors c = context.sage;
    final TextTheme text = Theme.of(context).textTheme;

    final Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: SageSpace.md,
      children: <Widget>[
        Icon(Icons.lock_outline, size: 44, color: c.inkSecondary),
        const SizedBox(height: SageSpace.xs),
        Text(
          'decryption.title'.tr(),
          style: text.titleLarge,
          textAlign: TextAlign.center,
        ),
        Text(
          tr(
            widget.damaged
                ? 'decryption.damaged'
                : widget.onRetry == null
                ? 'decryption.body'
                : 'decryption.readFailed',
          ),
          style: text.bodyMedium?.copyWith(color: c.inkSecondary),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: SageSpace.md),
        if (widget.onRetry != null)
          FilledButton(
            onPressed: _busy ? null : () => _whileBusy(_retry),
            child: Text(tr(_busy ? 'recovery.working' : 'devices.tryAgain')),
          ),

        if (widget.damaged)
          const SizedBox.shrink()
        else if (widget.canRecover)
          FilledButton(
            onPressed: _busy
                ? null
                : () => showRecoveryKeyPrompt(
                    context,
                    onSubmit: widget.onRecover,
                  ),
            child: Text('decryption.enterRecoveryKey'.tr()),
          )
        else
          _Unavailable(
            label: 'decryption.enterRecoveryKey'.tr(),
            reason: 'decryption.noRecoveryKey'.tr(),
          ),
        if (widget.onRestore != null)
          FilledButton.tonal(
            onPressed: _busy ? null : _restore,
            child: Text('decryption.restoreFromBackup'.tr()),
          ),

        const SizedBox(height: SageSpace.sm),
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _whileBusy(
                  () => confirmStartOver(context, widget.onStartOver),
                ),
          style: OutlinedButton.styleFrom(foregroundColor: c.danger),
          child: Text('decryption.startOver'.tr()),
        ),
        const ErrorLogButton(),
      ],
    );

    return Scaffold(
      body: SafeArea(child: SetupFrame(child: content)),
    );
  }
}

/// Asks before [onStartOver] deletes the unreadable data, and says when it
/// failed.
Future<void> confirmStartOver(
  BuildContext context,
  Future<void> Function() onStartOver,
) async {
  if (await confirmDialog(
    context,
    title: tr('decryption.confirmTitle'),
    body: tr('decryption.confirmBody'),
    confirmLabel: tr('decryption.confirmAction'),
    isDestructive: true,
  )) {
    try {
      await onStartOver();
    } on Exception catch (e) {
      logFailure('start over', e);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).say(tr('decryption.startOverFailed'));
    }
  }
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.label, required this.reason});

  final String label;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final SageColors c = context.sage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FilledButton(onPressed: null, child: Text(label)),
        Padding(
          padding: const EdgeInsets.only(top: SageSpace.xs),
          child: Text(
            reason,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: c.inkLabel),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}

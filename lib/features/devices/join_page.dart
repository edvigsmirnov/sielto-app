import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/setup_scaffold.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/devices/device_actions.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/sync/codes.dart';
import 'package:sielto/features/sync/sync_controller.dart';

/// A fresh install or an unlinked device joins an account with a code from
/// another device.
class JoinPage extends ConsumerStatefulWidget {
  const JoinPage({this.inSetup = false, super.key});

  /// Opened from the welcome screen, where a backup is another way in.
  final bool inSetup;

  @override
  ConsumerState<JoinPage> createState() => _JoinPageState();
}

class _JoinPageState extends ConsumerState<JoinPage> {
  bool _busy = false;
  bool _waiting = false;
  String? _problem;
  List<String>? _done;

  Future<void> _join(String code) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final ({JoinResult result, String? recoveryKey}) joined = await ref
        .read(deviceActionsProvider.notifier)
        .join(
          code,
          keepGoing: () => mounted,
          onClaimed: () {
            if (mounted) setState(() => _waiting = true);
          },
        );
    if (!mounted) return;
    setState(() => _waiting = false);
    if (joined.result != JoinResult.joined) {
      setState(() {
        _busy = false;
        _problem = codeProblem(joined.result, wrongCode: 'devices.wrongCode');
      });
      return;
    }

    // A key already set here stays: this device's backups open with it.
    final String? recoveryKey = joined.recoveryKey;
    if (recoveryKey != null && !ref.read(recoveryKeySetProvider)) {
      try {
        await ref.read(recoveryKeySetProvider.notifier).set(recoveryKey);
      } on Exception catch (e) {
        logFailure('store the recovery key', e);
      }
    }
    if (!mounted) return;
    final String? keyProblem = ref.read(recoveryKeySetProvider)
        ? null
        : tr(recoveryKey == null ? 'devices.keyLater' : 'devices.keyRefused');
    await ref.read(syncProvider.notifier).syncNow();
    if (!mounted) return;
    // The main screens are already underneath once a Space has arrived.
    final bool hasSpaces =
        (await ref.read(repositoriesProvider).spaces.watchAll().first)
            .isNotEmpty;
    if (!mounted) return;
    if (hasSpaces) {
      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      if (keyProblem != null) messenger.say(keyProblem);
      return;
    }
    setState(() {
      _busy = false;
      _done = <String>[tr('devices.noSpaces'), ?keyProblem];
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<String>? done = _done;
    final bool wide = isWide(context);
    return SetupPage(
      title: tr('devices.joinTitle'),
      card: wide,
      children: <Widget>[
        if (done == null) ...<Widget>[
          CodeEntry(
            body: tr('devices.joinBody'),
            bodyAlign: wide ? TextAlign.center : TextAlign.start,
            action: tr('devices.join'),
            busyAction: tr('devices.joining'),
            busy: _busy,
            problem: _waiting ? tr('devices.waitingApproval') : _problem,
            onSubmit: _join,
          ),
          if (widget.inSetup) SetupRestore(enabled: !_busy),
        ] else ...<Widget>[
          for (final String line in done) ...<Widget>[
            Text(line, style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: SageSpace.md),
          ],
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('devices.continue')),
          ),
        ],
      ],
    );
  }
}

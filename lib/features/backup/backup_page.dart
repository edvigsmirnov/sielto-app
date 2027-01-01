import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/backup/backup_file.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/character_limit.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/core/ui/setup_scaffold.dart';
import 'package:sielto/features/backup/backup_controller.dart';
import 'package:sielto/features/backup/drive.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/security/recovery_key.dart';
import 'package:sielto/features/security/security_page.dart';

/// The Recovery Key and backups.
class BackupPage extends ConsumerWidget {
  const BackupPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool keySet = ref.watch(recoveryKeySetProvider);
    return Scaffold(
      backgroundColor: context.sage.surface,
      appBar: sageAppBar(context, title: Text(tr('backup.title'))),
      body: ListView(
        padding: scrollPadding(
          context,
          const EdgeInsets.symmetric(vertical: SageSpace.md),
        ),
        children: <Widget>[
          LinkTile(
            icon: Icons.key_outlined,
            title: tr('recovery.title'),
            subtitle: tr(keySet ? 'recovery.isSet' : 'recovery.notSet'),
            onTap: () => _openRecoveryKeyPage(context, ref),
          ),
          if (!keySet)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: SageSpace.gutter,
                vertical: SageSpace.sm,
              ),
              child: Text(
                tr('recovery.notSetWarning'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (driveSupported) const _DriveSection(),
          SectionLabel(tr('backup.manual')),
          LinkTile(
            icon: Icons.ios_share_outlined,
            title: tr('backup.export'),
            onTap: () => _export(context, ref),
          ),
          const _RestoreRow(),
        ],
      ),
    );
  }
}

/// The page asks for the current key before a change. The first key opens the
/// data past the PIN, so it needs the PIN itself.
Future<void> _openRecoveryKeyPage(BuildContext context, WidgetRef ref) async {
  if (!ref.read(recoveryKeySetProvider) &&
      !await confirmIdentity(context, ref)) {
    return;
  }
  if (!context.mounted) return;
  await pushPage<void>(
    context,
    RecoveryKeyPage(
      // App lock needs the keyring, so the start password leaves no way to
      // tell the owner.
      onForgotten: ref.read(keyManagerProvider).usesPassphrase
          ? null
          : (BuildContext context) => _confirmForgottenKey(context, ref),
    ),
  );
}

/// A new key opens the data past the PIN, so setting one without the current
/// key needs App lock on and the PIN or biometrics.
Future<bool> _confirmForgottenKey(BuildContext context, WidgetRef ref) async {
  if (ref.read(appLockEnabledProvider)) return confirmIdentity(context, ref);
  ScaffoldMessenger.of(context).say(tr('recovery.forgotNeedsLock'));
  return false;
}

/// Where a backup can come from: icon, label, from Drive.
const List<(IconData, String, bool)> _sources = <(IconData, String, bool)>[
  (Icons.folder_open_outlined, 'backup.fromFile', false),
  (Icons.cloud_download_outlined, 'drive.fromDrive', true),
];

/// The Recovery Key that seals a backup: sets one first when there is none, and
/// asks for it when it is not stored, as after a start without a keyring. Null
/// when the user leaves without it.
Future<String?> _keyForBackup(BuildContext context, WidgetRef ref) async {
  if (!ref.read(recoveryKeySetProvider)) {
    await _openRecoveryKeyPage(context, ref);
    if (!context.mounted || !ref.read(recoveryKeySetProvider)) return null;
  }
  final DatabaseKeyManager manager = ref.read(keyManagerProvider);
  String? recoveryKey = await manager.storedRecoveryKey();
  if (recoveryKey == null && context.mounted) {
    await showRecoveryKeyPrompt(
      context,
      onSubmit: (String typed) async {
        if (!await manager.checkRecoveryKey(typed)) return false;
        await manager.storeRecoveryKey(typed);
        recoveryKey = typed;
        return true;
      },
    );
  }
  return recoveryKey;
}

Future<void> _export(BuildContext context, WidgetRef ref) async {
  final String? key = await _keyForBackup(context, ref);
  if (key == null || !context.mounted) return;

  final int spaces = await ref.read(backupControllerProvider).spaceCount();
  if (!context.mounted) return;
  final Space? current = ref.read(currentSpaceProvider);
  Space? only;
  if (spaces > 1 && current != null) {
    final bool? all = await choiceDialog<bool>(
      context,
      title: tr('backup.exportWhat'),
      columns: 1,
      choices: <(String, bool)>[
        (plural('backup.exportAll', spaces), true),
        (tr('backup.exportOne', args: <String>[current.title]), false),
      ],
    );
    if (all == null || !context.mounted) return;
    if (!all) only = current;
  }

  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  try {
    await _sealAndSave(context, ref, messenger, key, spaceId: only?.id);
  } on Exception catch (e) {
    logFailure('save a backup', e);
    messenger.say(tr('backup.saveFailed'));
  }
}

/// Seals the backup and saves it where the user picks; throws when sealing
/// or writing fails.
Future<void> _sealAndSave(
  BuildContext context,
  WidgetRef ref,
  ScaffoldMessengerState messenger,
  String recoveryKey, {
  String? spaceId,
}) async {
  messenger.say(tr('recovery.working'));
  final BackupController backups = ref.read(backupControllerProvider);
  final Uint8List bytes = await backups.sealed(recoveryKey, spaceId: spaceId);
  final String date = DateFormat('yyyy-MM-dd').format(DateTime.now());
  final String name = 'sielto_$date.${BackupFile.extension}';
  messenger.hideCurrentSnackBar();

  if (Platform.isAndroid) {
    if (!context.mounted) return;
    final bool? toDevice = await choiceDialog<bool>(
      context,
      title: tr('backup.whereTo'),
      columns: 1,
      choices: <(String, bool)>[
        (tr('backup.toDevice'), true),
        (tr('backup.share'), false),
      ],
    );
    if (toDevice == null) return;
    if (toDevice) {
      if (await backups.saveOnAndroid(name, bytes)) {
        messenger.say(tr('backup.saved'));
      }
      return;
    }
    final String path = p.join((await getTemporaryDirectory()).path, name);
    backups.writeFile(path, bytes);
    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[XFile(path)],
        fileNameOverrides: <String>[name],
      ),
    );
    return;
  }
  final FileSaveLocation? target = await getSaveLocation(suggestedName: name);
  if (target == null) return;
  backups.writeFile(target.path, bytes);
  messenger.say(tr('backup.saved'));
}

/// Picks a backup and walks through the restore.
/// [fromDrive] skips asking where the backup is.
Future<void> restoreBackup(
  BuildContext context,
  WidgetRef ref, {
  bool? fromDrive,
  bool inSetup = false,
}) async {
  final Uint8List? bytes = await pickBackup(context, fromDrive: fromDrive);
  if (bytes == null || !context.mounted) return;
  final BackupController backups = ref.read(backupControllerProvider);
  await pushPage<void>(
    context,
    fullWindow: inSetup,
    RestorePage(
      inSetup: inSetup,
      bytes: bytes,
      conflictsOf: backups.conflicts,
      onRestore:
          (
            BackupContents backup,
            String recoveryKey,
            Map<String, RestoreChoice> choices,
          ) {
            final String date = DateFormat.MMMd(context.locale.toString())
                .format(backup.createdAt.toLocal());
            return backups.restore(
              backup,
              recoveryKey,
              choices,
              copyTitle: (String title) => titleOfCopy(title, date),
            );
          },
    ),
  );
}

/// [title] marked as a copy from [date], cut so that the whole fits the limit.
String titleOfCopy(String title, String date) {
  String marked(String title) =>
      tr('backup.copyTitle', args: <String>[title, date]);
  final int room = TextLimits.title - characterCount(marked(''));
  return marked(cutToCharacters(title, room).trimRight());
}

/// A file, or a Drive snapshot where Drive is available. Null when cancelled.
Future<Uint8List?> pickBackup(BuildContext context, {bool? fromDrive}) async {
  if (!driveSupported) return pickBackupFile(context);
  fromDrive ??= await showAdaptiveSheet<bool>(
    context,
    builder: (BuildContext context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final (IconData icon, String label, bool drive) in _sources)
            ListTile(
              leading: Icon(icon),
              title: Text(tr(label)),
              onTap: () => Navigator.of(context).pop(drive),
            ),
        ],
      ),
    ),
  );
  if (fromDrive == null || !context.mounted) return null;
  if (!fromDrive) return pickBackupFile(context);
  if (ProviderScope.containerOf(context).read(offlineModeProvider)) {
    ScaffoldMessenger.of(context).say(tr('storage.offlineMode'));
    return null;
  }
  return pushPage<Uint8List>(context, const DriveSnapshotsPage());
}

/// Null when cancelled or when the file is not a backup, which says so.
Future<Uint8List?> pickBackupFile(BuildContext context) async {
  String problem = 'notABackup';
  try {
    final Uint8List? bytes = Platform.isAndroid
        ? await BackupController.openOnAndroid()
        : await _openOnDesktop();
    if (bytes == null || BackupFile.looksLikeBackup(bytes)) return bytes;
  } on PlatformException {
    problem = 'failed';
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).say(tr('backup.problem.$problem'));
  }
  return null;
}

Future<Uint8List?> _openOnDesktop() async {
  final XFile? file = await openFile(
    acceptedTypeGroups: <XTypeGroup>[
      XTypeGroup(
        label: 'Sielto',
        extensions: const <String>[BackupFile.extension],
      ),
    ],
  );
  return file?.readAsBytes();
}

/// Throws [RecoveryKeyNotStoredException] when the Spaces are back and only the
/// key is not kept.
typedef RestoreAction = Future<void> Function(
  BackupContents backup,
  String recoveryKey,
  Map<String, RestoreChoice> choices,
);

/// Recovery Key first, then a choice for every Space that exists here.
class RestorePage extends StatefulWidget {
  const RestorePage({
    required this.bytes,
    required this.conflictsOf,
    required this.onRestore,
    this.inSetup = false,
    super.key,
  });

  /// Opened from onboarding: wide, the setup card.
  final bool inSetup;

  final Uint8List bytes;
  final Future<Map<String, List<RestoreChoice>>> Function(BackupContents backup)
  conflictsOf;
  final RestoreAction onRestore;

  @override
  State<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<RestorePage> {
  final TextEditingController _key = TextEditingController();
  BackupContents? _backup;
  Map<String, List<RestoreChoice>> _conflicts = <String, List<RestoreChoice>>{};
  final Map<String, RestoreChoice> _choices = <String, RestoreChoice>{};
  BackupFileProblem? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_key.text.isEmpty) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final BackupContents backup = BackupContents(
        await BackupFile.open(widget.bytes, _key.text),
      );
      final Map<String, List<RestoreChoice>> conflicts = await widget
          .conflictsOf(backup);
      if (!mounted) return;
      setState(() {
        _backup = backup;
        _conflicts = conflicts;
        for (final String id in conflicts.keys) {
          _choices[id] = RestoreChoice.skip;
        }
      });
    } on BackupFileException catch (e) {
      logFailure('open a backup', e, detail: e.problem.name);
      if (mounted) setState(() => _problem = e.problem);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore(BackupContents backup) async {
    setState(() => _busy = true);
    bool keyStored = true;
    try {
      await widget.onRestore(backup, _key.text, _choices);
    } on RecoveryKeyNotStoredException {
      keyStored = false;
    } on Exception catch (e) {
      logFailure('restore a backup', e);
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).say(tr('backup.problem.failed'));
      return;
    }
    if (!mounted) return;
    final int count = backup.spaces
        .where(
          (({String id, String title}) s) =>
              _choices[s.id] != RestoreChoice.skip,
        )
        .length;
    ScaffoldMessenger.of(context).say(
      <String>[
        plural('backup.restored', count),
        if (!keyStored) tr('backup.keyNotStored'),
      ].join(' '),
    );
    final NavigatorState navigator = Navigator.of(context);
    if (widget.inSetup) {
      // The main screens are already underneath.
      navigator.popUntil((Route<void> r) => r.isFirst);
    } else {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final BackupContents? backup = _backup;
    final Widget action = backup == null
        ? ListenableBuilder(
            listenable: _key,
            builder: (BuildContext context, Widget? _) => FilledButton(
              onPressed: _busy || _key.text.isEmpty ? null : _open,
              child: Text(tr(_busy ? 'recovery.working' : 'common.continue')),
            ),
          )
        : FilledButton(
            onPressed: _busy ? null : () => _restore(backup),
            child: Text(
              tr(_busy ? 'recovery.working' : 'backup.restoreAction'),
            ),
          );
    final List<Widget> content = <Widget>[
      if (backup == null) ...<Widget>[
        Text(tr('backup.keyWhy'), style: text.bodyMedium),
        const SizedBox(height: SageSpace.lg),
        LabelledField(
          label: tr('recovery.title'),
          child: SecretField(
            controller: _key,
            autofocus: true,
            errorText: _problem == null
                ? null
                : tr('backup.problem.${_problem!.name}'),
            selectOnError: true,
            onSubmitted: (_) => _open(),
          ),
        ),
      ] else ...<Widget>[
        Text(
          tr(
            'backup.madeOn',
            args: <String>[
              DateFormat.yMMMd(context.locale.toString())
                  .add_Hm()
                  .format(backup.createdAt.toLocal()),
            ],
          ),
          style: text.bodySmall,
        ),
        const SizedBox(height: SageSpace.md),
        for (final ({String id, String title}) space in backup.spaces)
          Padding(
            padding: const EdgeInsets.only(bottom: SageSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(space.title, style: text.titleSmall),
                const SizedBox(height: 2),
                Text(
                  tr(
                    _conflicts.containsKey(space.id)
                        ? 'backup.alreadyHere'
                        : 'backup.willAdd',
                  ),
                  style: text.bodySmall,
                ),
                if (_conflicts[space.id]
                    case final List<RestoreChoice> allowed) ...<Widget>[
                  const SizedBox(height: SageSpace.sm),
                  SegmentedChoice<RestoreChoice>(
                    values: allowed,
                    selected: _choices[space.id]!,
                    labelOf: (RestoreChoice c) => tr('backup.choice.${c.name}'),
                    onChanged: (RestoreChoice c) =>
                        setState(() => _choices[space.id] = c),
                  ),
                ],
                if (backup.wasCloud(space.id) &&
                    _choices[space.id] != RestoreChoice.skip) ...<Widget>[
                  const SizedBox(height: SageSpace.sm),
                  Text(tr('backup.toArchive'), style: text.bodySmall),
                ],
              ],
            ),
          ),
      ],
    ];
    return SetupPage(
      title: tr('backup.restore'),
      card: widget.inSetup && isWide(context),
      action: action,
      children: content,
    );
  }
}

class _DriveSection extends ConsumerWidget {
  const _DriveSection();

  Future<void> _connect(BuildContext context, WidgetRef ref) async {
    if (await _keyForBackup(context, ref) == null) return;
    final DriveOutcome outcome = await ref
        .read(driveProvider.notifier)
        .connect();
    if (outcome == DriveOutcome.failed && context.mounted) {
      ScaffoldMessenger.of(context).say(tr('drive.failed'));
    }
  }

  Future<void> _backUpNow(BuildContext context, WidgetRef ref) async {
    if (await _keyForBackup(context, ref) == null) return;
    final DriveOutcome outcome = await ref
        .read(driveProvider.notifier)
        .backUp(interactive: true);
    if (outcome == DriveOutcome.cancelled || !context.mounted) return;
    ScaffoldMessenger.of(context).say(tr('drive.${outcome.name}'));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DriveState drive = ref.watch(driveProvider);
    final String? email = drive.email;
    final DateTime? last = drive.lastBackup;
    final bool offline = ref.watch(offlineModeProvider);
    final Widget? cancel = drive.awaitsBrowser
        ? TextButton(
            onPressed: DriveAuth.cancelConsent,
            child: Text(tr('common.cancel')),
          )
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionLabel(tr('drive.section')),
        if (email == null)
          ListTile(
            leading: const Icon(Icons.add_to_drive_outlined),
            title: Text(tr(drive.busy ? 'recovery.working' : 'drive.connect')),
            subtitle: Text(
              tr(offline ? 'common.blockedByOffline' : 'drive.connectHint'),
            ),
            trailing: cancel,
            enabled: !drive.busy && !offline,
            onTap: () => _connect(context, ref),
          )
        else ...<Widget>[
          ListTile(
            leading: const Icon(Icons.cloud_done_outlined),
            title: const Text('Google Drive'),
            subtitle: Text(email),
            trailing: TextButton(
              onPressed: drive.busy || offline
                  ? null
                  : () => ref.read(driveProvider.notifier).disconnect(),
              child: Text(tr('drive.disconnect')),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.history),
            title: Text(tr('drive.lastBackup')),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  last == null
                      ? tr('drive.never')
                      : DateFormat.yMMMd(context.locale.toString())
                            .add_Hm()
                            .format(last.toLocal()),
                ),
                if (drive.failed && !drive.busy)
                  Text(
                    tr('drive.lastTryFailed'),
                    style: TextStyle(color: context.sage.danger),
                  ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.backup_outlined),
            title: Text(tr(drive.busy ? 'recovery.working' : 'drive.now')),
            subtitle: offline ? Text(tr('common.blockedByOffline')) : null,
            trailing: cancel,
            enabled: !drive.busy && !offline,
            onTap: () => _backUpNow(context, ref),
          ),
        ],
      ],
    );
  }
}

/// Wide, the row opens the two sources under itself; a second click closes
/// them.
class _RestoreRow extends ConsumerStatefulWidget {
  const _RestoreRow();

  @override
  ConsumerState<_RestoreRow> createState() => _RestoreRowState();
}

class _RestoreRowState extends ConsumerState<_RestoreRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final bool inline = isWide(context) && driveSupported;
    return Column(
      children: <Widget>[
        ListTile(
          leading: const Icon(Icons.settings_backup_restore_outlined),
          title: Text(tr('backup.restore')),
          trailing: Icon(
            inline && _open ? Icons.expand_less : Icons.chevron_right,
          ),
          onTap: inline
              ? () => setState(() => _open = !_open)
              : () => restoreBackup(context, ref),
        ),
        if (inline) RestoreOptions(open: _open, indent: true),
      ],
    );
  }
}

/// The way to a backup from the pages of the first setup. Wide, the two
/// sources slide open under the button; a second click closes them.
class SetupRestore extends ConsumerStatefulWidget {
  const SetupRestore({this.enabled = true, super.key});

  final bool enabled;

  @override
  ConsumerState<SetupRestore> createState() => _SetupRestoreState();
}

class _SetupRestoreState extends ConsumerState<SetupRestore> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final bool inline = isWide(context) && driveSupported;
    return Column(
      children: <Widget>[
        const SizedBox(height: SageSpace.sm),
        TextButton(
          onPressed: !widget.enabled
              ? null
              : inline
              ? () => setState(() => _open = !_open)
              : () => restoreBackup(context, ref, inSetup: true),
          style: TextButton.styleFrom(foregroundColor: context.sage.inkLabel),
          child: Text(tr('backup.restoreInstead')),
        ),
        if (inline)
          RestoreOptions(open: _open && widget.enabled, inSetup: true),
      ],
    );
  }
}

/// The two places a backup can come from, sliding open under their button.
class RestoreOptions extends ConsumerWidget {
  const RestoreOptions({
    required this.open,
    this.indent = false,
    this.inSetup = false,
    super.key,
  });

  final bool open;
  final bool inSetup;

  /// As list rows in line with a row's title; otherwise two buttons.
  final bool indent;

  Future<void> _restoreFrom(BuildContext context, WidgetRef ref, bool drive) =>
      restoreBackup(context, ref, fromDrive: drive, inSetup: inSetup);

  @override
  Widget build(BuildContext context, WidgetRef ref) => AnimatedSize(
    duration: MediaQuery.disableAnimationsOf(context)
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 150),
    alignment: Alignment.topCenter,
    child: !open
        ? const SizedBox(width: double.infinity)
        : indent
        ? Padding(
            padding: const EdgeInsets.only(left: SageSpace.xl),
            child: Column(
              children: <Widget>[
                for (final (IconData icon, String label, bool drive)
                    in _sources)
                  ListTile(
                    leading: Icon(icon),
                    title: Text(tr(label)),
                    onTap: () => _restoreFrom(context, ref, drive),
                  ),
              ],
            ),
          )
        // Two equal buttons, under a centred one.
        : Padding(
            padding: const EdgeInsets.only(top: SageSpace.sm),
            child: Row(
              spacing: SageSpace.sm,
              children: <Widget>[
                for (final (IconData icon, String label, bool drive)
                    in _sources)
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: Icon(icon),
                      label: Text(tr(label)),
                      onPressed: () => _restoreFrom(context, ref, drive),
                    ),
                  ),
              ],
            ),
          ),
  );
}

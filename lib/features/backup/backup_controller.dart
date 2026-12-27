import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/backup/backup_file.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/features/security/key_manager.dart';

/// The Spaces were restored, but the device refused to store the Recovery Key.
class RecoveryKeyNotStoredException implements Exception {
  const RecoveryKeyNotStoredException();
}

/// Saves and restores backups for the backup screens.
class BackupController {
  const BackupController(this._ref);

  static const MethodChannel _window = MethodChannel('sielto/window');

  final Ref _ref;

  BackupService get _service => _ref.read(repositoriesProvider).backup;

  /// Every Space that a backup of everything holds, the archived ones too.
  Future<int> spaceCount() async {
    final SpaceRepository spaces = _ref.read(repositoriesProvider).spaces;
    return (await spaces.watchAll().first).length +
        (await spaces.watchArchived().first).length;
  }

  /// Every Space when [spaceId] is null.
  Future<Uint8List> sealed(String recoveryKey, {String? spaceId}) =>
      _service.sealed(recoveryKey, spaceId: spaceId);

  /// A file already at [path] stays whole until the new one is complete.
  void writeFile(String path, Uint8List bytes) {
    final File part = File('$path.part');
    try {
      part
        ..writeAsBytesSync(bytes, flush: true)
        ..renameSync(path);
    } on FileSystemException {
      if (part.existsSync()) part.deleteSync();
      rethrow;
    }
  }

  /// Android's own dialog for a new file. False when cancelled.
  Future<bool> saveOnAndroid(String name, Uint8List bytes) async =>
      await _window.invokeMethod<bool>('saveFile', <String, Object>{
        'name': name,
        'bytes': bytes,
      }) ??
      false;

  /// Android's own dialog for an existing file. Null when cancelled, empty when
  /// the file does not start like a backup: it can be any file of any size.
  static Future<Uint8List?> openOnAndroid() => _window.invokeMethod<Uint8List>(
    'openFile',
    Uint8List.fromList(BackupFile.signature),
  );

  Future<Map<String, List<RestoreChoice>>> conflicts(BackupContents backup) =>
      _service.conflicts(backup);

  /// Also keeps [recoveryKey] when none is set here. Throws
  /// [RecoveryKeyNotStoredException] when only that failed.
  Future<void> restore(
    BackupContents backup,
    String recoveryKey,
    Map<String, RestoreChoice> choices, {
    required String Function(String title) copyTitle,
  }) async {
    await _service.restore(backup, choices, copyTitle: copyTitle);
    if (_ref.read(recoveryKeySetProvider)) return;
    try {
      await _ref.read(recoveryKeySetProvider.notifier).set(recoveryKey);
    } on Exception {
      throw const RecoveryKeyNotStoredException();
    }
  }
}

final Provider<BackupController> backupControllerProvider =
    Provider<BackupController>(BackupController.new);

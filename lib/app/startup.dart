import 'dart:io';

import 'package:drift/native.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sielto/core/crypto/database_key.dart';
import 'package:sielto/core/crypto/envelope.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/log/database_errors.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sqlite3/common.dart' show SqlError, SqliteException;

sealed class Startup {
  const Startup();
}

class StartupReady extends Startup {
  const StartupReady(this.database, this.manager);

  final AppDatabase database;
  final DatabaseKeyManager manager;
}

/// The database exists but its key is unavailable.
class StartupLocked extends Startup {
  const StartupLocked(this.reason, this.manager);

  final DatabaseKeyFailure reason;
  final DatabaseKeyManager manager;
}

/// Linux without a working keyring: the database opens with a password.
class StartupNeedsPassphrase extends Startup {
  const StartupNeedsPassphrase(this.directory);

  final Directory directory;

  /// No password was set: the key is in the keyring, which does not open.
  bool get keyInKeyring =>
      DatabaseKeyManager(directory: directory).envelopeAFile.existsSync() &&
      !PassphraseKeyStore.isSetUp(directory);

  bool get firstRun =>
      !DatabaseKeyManager(directory: directory).envelopeAFile.existsSync() &&
      !File(p.join(directory.path, databaseFileName)).existsSync();

  bool get canRecover =>
      DatabaseKeyManager(directory: directory).hasRecoveryKey;
}

/// [directory] holds the database; null means the app's own folder. A wrong
/// [passphrase] comes back as [StartupLocked] with
/// [DatabaseKeyFailure.envelopeUnreadable].
Future<Startup> openDatabase({Directory? directory, String? passphrase}) async {
  SpaceClock.initialize();

  final Directory dir = directory ?? await getApplicationSupportDirectory();
  _putFilesBack(dir);
  return _open(dir, passphrase);
}

Future<Startup> _open(Directory dir, String? passphrase) async {
  if (passphrase == null &&
      Platform.isLinux &&
      (PassphraseKeyStore.isSetUp(dir) ||
          !await SecureStorageKeyStore.works())) {
    return StartupNeedsPassphrase(dir);
  }
  final DatabaseKeyManager manager = DatabaseKeyManager(
    directory: dir,
    keyStore: passphrase == null
        ? null
        : PassphraseKeyStore(directory: dir, passphrase: passphrase),
  );

  final DatabaseKey key;
  try {
    key = await manager.resolve(
      firstRun: !File(p.join(dir.path, databaseFileName)).existsSync(),
    );
  } on DatabaseKeyUnavailable catch (e) {
    logFailure('find the key of the database', e, detail: e.reason.name);
    return StartupLocked(e.reason, manager);
  }

  return _ready(manager, key);
}

Future<Startup> _ready(DatabaseKeyManager manager, DatabaseKey key) async {
  final AppDatabase database = AppDatabase(
    openEncryptedDatabase(directory: manager.directory, key: key),
  );
  try {
    await database.select(database.spaces).get();
  } on Exception catch (e) {
    logFailure('open the database', e);
    if (_isDamage(e)) {
      await database.close();
      return StartupLocked(DatabaseKeyFailure.databaseDamaged, manager);
    }
    // The pages that read the data report the rest.
  }
  return StartupReady(database, manager);
}

bool _isDamage(Object error) => switch (databaseCause(error)) {
  SqliteException(:final int resultCode) =>
    resultCode == SqlError.SQLITE_CORRUPT ||
        resultCode == SqlError.SQLITE_NOTADB,
  _ => false,
};

/// Throws [EnvelopeException] when [recoveryKey] is wrong.
Future<Startup> recover(DatabaseKeyManager manager, String recoveryKey) async =>
    _ready(manager, await manager.recover(recoveryKey));

/// Deletes the database and its key material, then opens a fresh one.
Future<Startup> startOver(DatabaseKeyManager manager) async {
  await manager.destroy();
  _deleteFiles(manager.directory);
  return openDatabase(directory: manager.directory);
}

/// Opens a fresh database in place of the one that does not open, and lets
/// [fill] write to it. When either fails, the old data and its keys come back
/// and the error goes on.
Future<StartupReady> replaceData(
  DatabaseKeyManager manager,
  Future<void> Function(StartupReady fresh) fill,
) async {
  final Directory dir = manager.directory;
  final StoredKeys keys = await manager.storedKeys();
  final Directory aside = _aside(dir)..createSync(recursive: true);
  for (final File f in _dataFiles(dir)) {
    f.renameSync(p.join(aside.path, p.basename(f.path)));
  }
  AppDatabase? database;
  try {
    final Startup fresh = await _open(dir, null);
    if (fresh is! StartupReady) {
      throw const DatabaseKeyUnavailable(DatabaseKeyFailure.keyStoreFailed);
    }
    database = fresh.database;
    await fill(fresh);
    // From here on the fresh data counts, even if the app stops now.
    aside.renameSync('${aside.path}.old').deleteSync(recursive: true);
    return fresh;
  } on Object {
    await database?.close();
    _putFilesBack(dir);
    await manager.putBack(keys);
    rethrow;
  }
}

/// The old files while [replaceData] works. Still there at a start, it was
/// interrupted.
Directory _aside(Directory dir) => Directory(p.join(dir.path, 'replaced'));

void _putFilesBack(Directory dir) {
  final Directory aside = _aside(dir);
  if (!aside.existsSync()) return;
  _deleteFiles(dir);
  for (final File f in _dataFiles(aside)) {
    f.renameSync(p.join(dir.path, p.basename(f.path)));
  }
  aside.deleteSync(recursive: true);
}

/// The database and the envelopes of its key in [dir].
Iterable<File> _dataFiles(Directory dir) => <String>[
  for (final String suffix in <String>['', '-wal', '-shm'])
    '$databaseFileName$suffix',
  'envelope_a.bin',
  'envelope_b.bin',
].map((String name) => File(p.join(dir.path, name))).where(_exists);

bool _exists(File file) => file.existsSync();

void _deleteFiles(Directory dir) {
  for (final File f in _dataFiles(dir)) {
    f.deleteSync();
  }
}

/// Opens envelope B and seals envelope A under a new [passphrase].
Future<Startup> recoverWithPassphrase(
  Directory directory,
  String recoveryKey,
  String passphrase,
) => recover(
  DatabaseKeyManager(
    directory: directory,
    keyStore: PassphraseKeyStore(directory: directory, passphrase: passphrase),
  ),
  recoveryKey,
);

/// In-memory database with the full schema. Tests only.
@visibleForTesting
AppDatabase inMemoryDatabase() =>
    AppDatabase(NativeDatabase.memory(setup: registerSqlFunctions));

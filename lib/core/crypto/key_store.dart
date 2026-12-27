import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:sielto/core/crypto/database_key.dart';
import 'package:sielto/core/crypto/envelope.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/log/error_log.dart';

/// Keystore on Android, an encrypted file on Windows, libsecret on Linux.
/// Android's default would delete entries after a failed read, even when the
/// next read would succeed.
const FlutterSecureStorage secureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
);

/// Storage for the envelope A wrapping key and the Recovery Key.
abstract class WrappingKeyStore {
  const WrappingKeyStore();

  /// Null when this device has none. Throws [PlatformException] when the store
  /// fails.
  Future<Uint8List?> read();

  /// A broken store may lose its other entries.
  Future<void> write(Uint8List key);

  /// A fresh wrapping key for a new envelope A.
  Future<Uint8List> newKey() async => DatabaseKey.generate().bytes;

  Future<String?> readRecoveryKey();

  Future<void> writeRecoveryKey(String recoveryKey);

  /// Clears both entries.
  Future<void> delete();
}

class SecureStorageKeyStore extends WrappingKeyStore {
  const SecureStorageKeyStore({this.storage = secureStorage, this.file});

  /// For writes that replace a lost key: a store that no longer opens would
  /// refuse them too, and lock the user out for good.
  static const AndroidOptions _resetIfBroken = AndroidOptions();

  static const String _probe = 'keyring_probe';

  /// False where Linux has no running keyring.
  static Future<bool> works({
    FlutterSecureStorage storage = secureStorage,
  }) async {
    if (const bool.fromEnvironment('SIELTO_NO_KEYRING')) return false;
    try {
      await storage.write(key: _probe, value: '1');
      final bool ok = await storage.read(key: _probe) == '1';
      await storage.delete(key: _probe);
      return ok;
    } on Exception catch (e) {
      logFailure('try the key store', e);
      return false;
    }
  }

  static const String _key = 'envelope_a_wrapping_key';
  static const String _recoveryKey = 'recovery_key';

  final FlutterSecureStorage storage;

  /// Where the Windows plugin keeps every entry. It rewrites this file in place
  /// and deletes it when it cannot read it, so a copy is kept beside it. Null
  /// on other systems.
  final File? file;

  File? get _copy => switch (file) {
    final File file => File('${file.path}.copy'),
    null => null,
  };

  @override
  Future<Uint8List?> read() async {
    final File? copy = _copy;
    final bool hasCopy = copy?.existsSync() ?? false;
    String? encoded;
    try {
      encoded = await storage.read(key: _key);
    } on Exception {
      if (!hasCopy) rethrow;
    }
    if (encoded == null && hasCopy) {
      copy!.copySync(file!.path);
      encoded = await storage.read(key: _key);
    }
    if (encoded == null) return null;
    _keepCopy();
    return base64Decode(encoded);
  }

  void _keepCopy() {
    final File? file = this.file;
    if (file == null) return;
    try {
      file.copySync('${file.path}.tmp').renameSync(_copy!.path);
    } on FileSystemException {
      // The earlier copy stays; the entries themselves are stored.
    }
  }

  @override
  Future<void> write(Uint8List key) async {
    await storage.write(
      key: _key,
      value: base64Encode(key),
      aOptions: _resetIfBroken,
    );
    _keepCopy();
  }

  @override
  Future<String?> readRecoveryKey() => storage.read(key: _recoveryKey);

  @override
  Future<void> writeRecoveryKey(String recoveryKey) async {
    await storage.write(key: _recoveryKey, value: recoveryKey);
    _keepCopy();
  }

  @override
  Future<void> delete() async {
    if (_copy case final File copy when copy.existsSync()) copy.deleteSync();
    await storage.delete(key: _key, aOptions: _resetIfBroken);
    await storage.delete(key: _recoveryKey, aOptions: _resetIfBroken);
  }
}

/// No keyring: the wrapping key comes from a password, with its salt beside
/// the envelope. The Recovery Key is kept for this run only.
class PassphraseKeyStore extends WrappingKeyStore {
  PassphraseKeyStore({required this.directory, required this.passphrase});

  final Directory directory;
  final String passphrase;
  String? _recoveryKey;

  /// Of the key [newKey] made last, until [write] stores it.
  Uint8List? _nextSalt;

  File get _salt => _saltIn(directory);

  static File _saltIn(Directory directory) =>
      File(p.join(directory.path, 'envelope_a.salt'));

  /// True once a password was set for the data in [directory].
  static bool isSetUp(Directory directory) => _saltIn(directory).existsSync();

  @override
  Future<Uint8List?> read() async => _salt.existsSync()
      ? Kdf.passphrase(passphrase, _salt.readAsBytesSync())
      : null;

  @override
  Future<Uint8List> newKey() =>
      Kdf.passphrase(passphrase, _nextSalt = Kdf.salt());

  @override
  Future<void> write(Uint8List key) async {
    directory.createSync(recursive: true);
    _prepare(_salt, _nextSalt!).renameSync(_salt.path);
  }

  @override
  Future<String?> readRecoveryKey() async => _recoveryKey;

  @override
  Future<void> writeRecoveryKey(String recoveryKey) async =>
      _recoveryKey = recoveryKey;

  @override
  Future<void> delete() async {
    if (_salt.existsSync()) _salt.deleteSync();
  }
}

typedef StoredKeys = ({Uint8List? wrappingKey, String? recoveryKey});

/// Resolves the database key at startup. Throws [DatabaseKeyUnavailable] when
/// the envelope does not open.
class DatabaseKeyManager {
  DatabaseKeyManager({required this.directory, WrappingKeyStore? keyStore})
    : _keyStore =
          keyStore ??
          SecureStorageKeyStore(
            file: Platform.isWindows
                ? File(p.join(directory.path, 'flutter_secure_storage.dat'))
                : null,
          );

  /// Holds the database and its envelopes.
  final Directory directory;
  final WrappingKeyStore _keyStore;

  File get envelopeAFile => File(p.join(directory.path, 'envelope_a.bin'));

  /// Salt, then the envelope.
  File get envelopeBFile => File(p.join(directory.path, 'envelope_b.bin'));

  bool get hasRecoveryKey => envelopeBFile.existsSync();

  bool get usesPassphrase => _keyStore is PassphraseKeyStore;

  Future<String?> storedRecoveryKey() => _keyStore.readRecoveryKey();

  /// Creates the key when [firstRun]; without it, missing key material means
  /// the database is locked.
  Future<DatabaseKey> resolve({bool firstRun = true}) async {
    if (!envelopeAFile.existsSync()) {
      // Without a database, a key left in the keyring by an earlier install
      // or a salt left by an interrupted first run protects nothing.
      if (firstRun) return _createFirstRun();
      throw const DatabaseKeyUnavailable(DatabaseKeyFailure.envelopeMissing);
    }

    final Uint8List? wrappingKey;
    try {
      wrappingKey = await _keyStore.read();
    } on Exception catch (e) {
      logFailure('read the key store', e);
      throw const DatabaseKeyUnavailable(DatabaseKeyFailure.keyStoreFailed);
    }
    if (wrappingKey == null) {
      throw const DatabaseKeyUnavailable(DatabaseKeyFailure.wrappingKeyMissing);
    }

    try {
      return await Envelope(envelopeAFile.readAsBytesSync()).open(wrappingKey);
    } on EnvelopeException catch (e) {
      logFailure('open the key of the database', e, detail: e.message);
      throw const DatabaseKeyUnavailable(DatabaseKeyFailure.envelopeUnreadable);
    }
  }

  Future<DatabaseKey> _createFirstRun() async {
    final DatabaseKey dek = DatabaseKey.generate();
    directory.createSync(recursive: true);
    await _writeEnvelopeA(dek);
    return dek;
  }

  /// A fresh wrapping key. The key is stored first: on a first run a key
  /// without an envelope starts over by itself, the reverse locks the app.
  /// The envelope is on the disk by then, so a full disk leaves the old pair.
  Future<void> _writeEnvelopeA(DatabaseKey dek) async {
    final Uint8List wrappingKey = await _keyStore.newKey();
    final Envelope envelope = await Envelope.seal(
      dek,
      wrappingKey: wrappingKey,
    );
    final File next = _prepare(envelopeAFile, envelope.bytes);
    await _keyStore.write(wrappingKey);
    next.renameSync(envelopeAFile.path);
  }

  /// Seals the database key under [recoveryKey], replacing any earlier one.
  Future<void> setRecoveryKey(String recoveryKey) async =>
      _writeEnvelopeB(await resolve(firstRun: false), recoveryKey);

  /// Throws [EnvelopeException] when [current] is wrong.
  Future<void> changeRecoveryKey(String current, String next) async =>
      _writeEnvelopeB(await _openEnvelopeB(current), next);

  Future<bool> checkRecoveryKey(String recoveryKey) async {
    try {
      await _openEnvelopeB(recoveryKey);
      return true;
    } on EnvelopeException {
      return false;
    }
  }

  /// What the key store holds, for [putBack]; null for what it cannot read.
  Future<StoredKeys> storedKeys() async {
    Future<T?> orNull<T>(Future<T?> entry) =>
        entry.then<T?>((T? v) => v, onError: (Object _) => null);
    return (
      wrappingKey: await orNull(_keyStore.read()),
      recoveryKey: await orNull(_keyStore.readRecoveryKey()),
    );
  }

  Future<void> putBack(StoredKeys keys) async {
    if (keys.wrappingKey case final Uint8List key) await _keyStore.write(key);
    if (keys.recoveryKey case final String key) {
      await _keyStore.writeRecoveryKey(key);
    }
  }

  /// Keeps [recoveryKey] for later backups. It must have passed
  /// [checkRecoveryKey].
  Future<void> storeRecoveryKey(String recoveryKey) =>
      _keyStore.writeRecoveryKey(recoveryKey);

  /// Opens envelope B and issues a new envelope A. Throws [EnvelopeException]
  /// when [recoveryKey] is wrong.
  Future<DatabaseKey> recover(String recoveryKey) async {
    final DatabaseKey dek = await _openEnvelopeB(recoveryKey);
    await _writeEnvelopeA(dek);
    await _keyStore.writeRecoveryKey(recoveryKey);
    return dek;
  }

  Future<void> _writeEnvelopeB(DatabaseKey dek, String recoveryKey) async {
    final Uint8List salt = Kdf.salt();
    final Envelope envelope = await Envelope.seal(
      dek,
      wrappingKey: await Kdf.passphrase(recoveryKey, salt),
    );
    // Backups are sealed with the stored key, so a refused write at any point
    // must leave the earlier key valid everywhere.
    final File next = _prepare(envelopeBFile, <int>[
      ...salt,
      ...envelope.bytes,
    ]);
    final String? earlier = await _keyStore.readRecoveryKey();
    await _keyStore.writeRecoveryKey(recoveryKey);
    try {
      next.renameSync(envelopeBFile.path);
    } on FileSystemException {
      if (earlier != null) await _keyStore.writeRecoveryKey(earlier);
      rethrow;
    }
  }

  Future<DatabaseKey> _openEnvelopeB(String recoveryKey) async {
    if (!hasRecoveryKey) {
      throw const EnvelopeException('no envelope B on this device');
    }
    final Uint8List bytes = envelopeBFile.readAsBytesSync();
    if (bytes.length <= Kdf.saltLength) {
      throw const EnvelopeException('envelope is truncated');
    }
    final Uint8List salt = bytes.sublist(0, Kdf.saltLength);
    return Envelope(bytes.sublist(Kdf.saltLength))
        .open(await Kdf.passphrase(recoveryKey, salt));
  }

  /// Discards the key and the envelope. Delete the database file in the same
  /// step.
  Future<void> destroy() async {
    await _keyStore.delete();
    for (final File f in <File>[envelopeAFile, envelopeBFile]) {
      if (f.existsSync()) f.deleteSync();
    }
  }
}

/// [bytes] on the disk beside [file], to be renamed over it.
File _prepare(File file, List<int> bytes) =>
    File('${file.path}.tmp')..writeAsBytesSync(bytes, flush: true);

enum DatabaseKeyFailure {
  /// The keystore could not be read; the next try may succeed.
  keyStoreFailed,

  /// Envelope present, keystore entry gone.
  wrappingKeyMissing,

  /// The envelope is gone; the keystore is not asked.
  envelopeMissing,

  /// Both present; the envelope does not open.
  envelopeUnreadable,

  /// The key opens; the database behind it is damaged.
  databaseDamaged,
}

class DatabaseKeyUnavailable implements Exception {
  const DatabaseKeyUnavailable(this.reason);

  final DatabaseKeyFailure reason;

  @override
  String toString() => 'DatabaseKeyUnavailable: ${reason.name}';
}

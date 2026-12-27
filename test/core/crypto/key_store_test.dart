import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/crypto/database_key.dart';
import 'package:sielto/core/crypto/envelope.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';

/// In-memory keystore.
class _MemoryKeyStore extends WrappingKeyStore {
  Uint8List? _key;
  String? _recoveryKey;

  /// Runs once, after the next Recovery Key is stored.
  void Function()? afterRecoveryKey;

  @override
  Future<Uint8List?> read() async => _key;

  @override
  Future<void> write(Uint8List key) async => _key = key;

  @override
  Future<String?> readRecoveryKey() async => _recoveryKey;

  @override
  Future<void> writeRecoveryKey(String recoveryKey) async {
    _recoveryKey = recoveryKey;
    afterRecoveryKey?.call();
    afterRecoveryKey = null;
  }

  @override
  Future<void> delete() async {
    _key = null;
    _recoveryKey = null;
  }
}

/// The Windows plugin: all entries in [file], which it deletes when it cannot
/// read it.
class _FileStorage extends Fake implements FlutterSecureStorage {
  _FileStorage(this.file);

  final File file;

  Map<String, Object?> _entries() {
    if (!file.existsSync()) return <String, Object?>{};
    try {
      return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    } on FormatException {
      file.deleteSync();
      rethrow;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _entries()[key] as String?;

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => file.writeAsStringSync(
    jsonEncode(<String, Object?>{..._entries(), key: value}),
  );
}

void main() {
  late Directory dir;
  late _MemoryKeyStore keyStore;

  DatabaseKeyManager manager() =>
      DatabaseKeyManager(directory: dir, keyStore: keyStore);

  setUpAll(() => Kdf.cheap = true);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('budget_keystore_');
    keyStore = _MemoryKeyStore();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('first run mints a key and writes envelope A', () async {
    final DatabaseKey key = await manager().resolve();

    expect(key.bytes, hasLength(32));
    expect(manager().envelopeAFile.existsSync(), isTrue);
    expect(await keyStore.read(), isNotNull);
  });

  test('a later run returns the same key', () async {
    final DatabaseKey first = await manager().resolve();
    final DatabaseKey second = await manager().resolve();
    expect(second, first);
  });

  test('a lost keystore entry reports the recoverable failure', () async {
    await manager().resolve();
    // Keystore entry lost, envelope kept.
    await keyStore.delete();

    expect(
      manager().resolve(),
      throwsA(
        isA<DatabaseKeyUnavailable>().having(
          (DatabaseKeyUnavailable e) => e.reason,
          'reason',
          DatabaseKeyFailure.wrappingKeyMissing,
        ),
      ),
    );
  });

  test('a missing envelope beside a database is reported separately', () async {
    await manager().resolve();
    manager().envelopeAFile.deleteSync();

    expect(
      manager().resolve(firstRun: false),
      throwsA(
        isA<DatabaseKeyUnavailable>().having(
          (DatabaseKeyUnavailable e) => e.reason,
          'reason',
          DatabaseKeyFailure.envelopeMissing,
        ),
      ),
    );
  });

  test(
    'without a database, a key left by an earlier install is replaced',
    () async {
      await manager().resolve();
      final List<int> earlier = (await keyStore.read())!.toList();
      manager().envelopeAFile.deleteSync();

      final DatabaseKey key = await manager().resolve();

      expect(await manager().resolve(), key);
      expect((await keyStore.read())!.toList(), isNot(earlier));
    },
  );

  test('a corrupted envelope is reported as unreadable', () async {
    await manager().resolve();
    final File file = manager().envelopeAFile;
    final Uint8List bytes = file.readAsBytesSync();
    bytes[bytes.length - 1] ^= 0xFF;
    file.writeAsBytesSync(bytes);

    expect(
      manager().resolve(),
      throwsA(
        isA<DatabaseKeyUnavailable>().having(
          (DatabaseKeyUnavailable e) => e.reason,
          'reason',
          DatabaseKeyFailure.envelopeUnreadable,
        ),
      ),
    );
  });

  test('destroy clears both halves, and the next run starts fresh', () async {
    final DatabaseKey first = await manager().resolve();
    await manager().destroy();

    expect(manager().envelopeAFile.existsSync(), isFalse);
    expect(await keyStore.read(), isNull);
    expect(await manager().resolve(), isNot(first));
  });

  test('the envelope file does not contain the key', () async {
    final DatabaseKey key = await manager().resolve();
    final String onDisk = manager().envelopeAFile.readAsBytesSync().join(',');
    expect(onDisk, isNot(contains(key.bytes.join(','))));
  });

  test(
    'the Recovery Key reopens a lost keystore and reissues envelope A',
    () async {
      final DatabaseKey key = await manager().resolve();
      expect(manager().hasRecoveryKey, isFalse);
      await manager().setRecoveryKey('correct horse');
      expect(manager().hasRecoveryKey, isTrue);
      expect(await keyStore.readRecoveryKey(), 'correct horse');

      await keyStore.delete();
      await expectLater(
        manager().resolve(),
        throwsA(isA<DatabaseKeyUnavailable>()),
      );

      await expectLater(
        manager().recover('wrong horse'),
        throwsA(isA<EnvelopeException>()),
      );
      expect(await manager().recover('correct horse'), key);
      expect(await manager().resolve(), key);
      expect(await keyStore.readRecoveryKey(), 'correct horse');
    },
  );

  test('changing the Recovery Key needs the current one', () async {
    final DatabaseKey key = await manager().resolve();
    await manager().setRecoveryKey('first key');

    await expectLater(
      manager().changeRecoveryKey('not it', 'second key'),
      throwsA(isA<EnvelopeException>()),
    );
    await manager().changeRecoveryKey('first key', 'second key');

    expect(await manager().checkRecoveryKey('first key'), isFalse);
    expect(await manager().checkRecoveryKey('second key'), isTrue);
    await keyStore.delete();
    expect(await manager().recover('second key'), key);
  });

  group('a new Recovery Key that cannot be saved leaves the earlier one', () {
    Future<void> expectEarlierKey() async {
      await expectLater(
        manager().changeRecoveryKey('first key', 'second key'),
        throwsA(isA<FileSystemException>()),
      );
      expect(await manager().storedRecoveryKey(), 'first key');
      expect(await manager().checkRecoveryKey('first key'), isTrue);
    }

    setUp(() async {
      await manager().resolve();
      await manager().setRecoveryKey('first key');
    });

    test('when its envelope cannot be written', () async {
      Directory('${manager().envelopeBFile.path}.tmp').createSync();

      await expectEarlierKey();
    });

    test('when its envelope cannot replace the earlier one', () async {
      keyStore.afterRecoveryKey = () =>
          File('${manager().envelopeBFile.path}.tmp').deleteSync();

      await expectEarlierKey();
    });
  });

  test('destroy removes envelope B as well', () async {
    await manager().resolve();
    await manager().setRecoveryKey('correct horse');
    await manager().destroy();
    expect(manager().hasRecoveryKey, isFalse);
  });

  test('a password stands in for the keyring', () async {
    DatabaseKeyManager withPassword(String password) => DatabaseKeyManager(
      directory: dir,
      keyStore: PassphraseKeyStore(directory: dir, passphrase: password),
    );

    final DatabaseKey key = await withPassword('hunter22').resolve();
    await withPassword('hunter22').setRecoveryKey('correct horse');
    expect(await withPassword('hunter22').resolve(), key);
    await expectLater(
      withPassword('hunter23').resolve(),
      throwsA(
        isA<DatabaseKeyUnavailable>().having(
          (DatabaseKeyUnavailable e) => e.reason,
          'reason',
          DatabaseKeyFailure.envelopeUnreadable,
        ),
      ),
    );

    expect(await withPassword('new pass').recover('correct horse'), key);
    expect(await withPassword('new pass').resolve(), key);
  });

  test('a password reset that fails leaves the old password', () async {
    DatabaseKeyManager withPassword(String password) => DatabaseKeyManager(
      directory: dir,
      keyStore: PassphraseKeyStore(directory: dir, passphrase: password),
    );
    final DatabaseKey key = await withPassword('hunter22').resolve();
    await withPassword('hunter22').setRecoveryKey('correct horse');
    // Nothing more can be written, as on a full disk.
    Directory('${manager().envelopeAFile.path}.tmp').createSync();

    await expectLater(
      withPassword('new pass').recover('correct horse'),
      throwsA(isA<FileSystemException>()),
    );

    expect(await withPassword('hunter22').resolve(), key);
  });

  group('the one file with all keys on Windows', () {
    late File file;
    DatabaseKeyManager onWindows() => DatabaseKeyManager(
      directory: dir,
      keyStore: SecureStorageKeyStore(storage: _FileStorage(file), file: file),
    );

    setUp(() => file = File('${dir.path}/keys.dat'));

    for (final (String damage, void Function() act)
        in <(String, void Function())>[
          ('cut', () => file.writeAsStringSync('{"envel')),
          ('gone', () => file.deleteSync()),
        ]) {
      test('comes back from its copy when it is $damage', () async {
        final DatabaseKey key = await onWindows().resolve();
        await onWindows().setRecoveryKey('correct horse');
        act();

        expect(await onWindows().resolve(), key);
        expect(await onWindows().storedRecoveryKey(), 'correct horse');
      });
    }

    test('without a copy reports the recoverable failure', () async {
      await onWindows().resolve();
      File('${file.path}.copy').deleteSync();
      file.writeAsStringSync('{"envel');

      await expectLater(
        onWindows().resolve(),
        throwsA(
          isA<DatabaseKeyUnavailable>().having(
            (DatabaseKeyUnavailable e) => e.reason,
            'reason',
            DatabaseKeyFailure.keyStoreFailed,
          ),
        ),
      );
    });
  });

  test('without key material an existing database is locked, not reset', () {
    expect(
      manager().resolve(firstRun: false),
      throwsA(
        isA<DatabaseKeyUnavailable>().having(
          (DatabaseKeyUnavailable e) => e.reason,
          'reason',
          DatabaseKeyFailure.envelopeMissing,
        ),
      ),
    );
    expect(manager().envelopeAFile.existsSync(), isFalse);
  });
}

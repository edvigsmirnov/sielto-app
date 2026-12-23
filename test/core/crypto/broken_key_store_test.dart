import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/crypto/database_key.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/features/security/pin_store.dart';

const MethodChannel _channel = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);

/// The plugin's Android side. While [failing], every call is refused, unless
/// it may reset the store: then all entries go and the store works again.
class _AndroidStore {
  final Map<String, String> entries = <String, String>{};
  bool failing = false;

  Future<Object?> answer(MethodCall call) async {
    final Map<Object?, Object?> arguments =
        call.arguments as Map<Object?, Object?>;
    final Map<Object?, Object?> options =
        arguments['options']! as Map<Object?, Object?>;
    if (failing) {
      if (options['resetOnError'] != 'true') {
        throw PlatformException(code: 'Exception encountered');
      }
      entries.clear();
      failing = false;
    }
    final String key = arguments['key']! as String;
    switch (call.method) {
      case 'read':
        return entries[key];
      case 'write':
        entries[key] = arguments['value']! as String;
        return null;
      case 'delete':
        entries.remove(key);
        return null;
      default:
        throw MissingPluginException(call.method);
    }
  }
}

void main() {
  late Directory directory;
  late _AndroidStore store;

  DatabaseKeyManager manager() => DatabaseKeyManager(directory: directory);

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    Kdf.cheap = true;
  });

  setUp(() {
    directory = Directory.systemTemp.createTempSync('sielto_broken_store_');
    store = _AndroidStore();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, store.answer);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    directory.deleteSync(recursive: true);
  });

  test('a store that fails once keeps the key for the next try', () async {
    final DatabaseKey key = await manager().resolve();
    store.failing = true;

    await expectLater(
      manager().resolve(firstRun: false),
      throwsA(
        isA<DatabaseKeyUnavailable>().having(
          (DatabaseKeyUnavailable e) => e.reason,
          'reason',
          DatabaseKeyFailure.keyStoreFailed,
        ),
      ),
    );

    store.failing = false;
    expect(await manager().resolve(firstRun: false), key);
  });

  test('a store that fails once keeps the PIN', () async {
    await const PinStore().set('1234');
    store.failing = true;

    await expectLater(
      const PinStore().isSet(),
      throwsA(isA<PlatformException>()),
    );

    store.failing = false;
    expect(await const PinStore().isSet(), isTrue);
  });

  test('the Recovery Key opens the data when the store stays broken', () async {
    final DatabaseKey key = await manager().resolve();
    await manager().setRecoveryKey('ABCD-EFGH');
    store.failing = true;

    expect(await manager().recover('ABCD-EFGH'), key);

    expect(await manager().resolve(firstRun: false), key);
  });

  test('starting over works when the store stays broken', () async {
    final DatabaseKey key = await manager().resolve();
    store.failing = true;

    await manager().destroy();

    expect(await manager().resolve(), isNot(key));
  });
}

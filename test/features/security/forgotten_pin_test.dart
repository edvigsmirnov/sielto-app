import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/pin_store.dart';
import 'package:sielto/features/security/recovery_key.dart';

import '../../support/test_app.dart';

const String _oldPin = '1234';
const String _newPin = '9876';
const String _recoveryKey = 'correct horse';

/// The way past the lock screen without the PIN.
void main() {
  late LocalSettings settings;
  late Directory directory;
  late DatabaseKeyManager keys;

  setUpAll(() async {
    await initializeTestApp();
    Kdf.cheap = true;
  });

  tearDownAll(() => Kdf.cheap = false);

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    settings = await freshSettings();
    await settings.setAppLockEnabled(value: true);
    await const PinStore().set(_oldPin);
    directory = Directory.systemTemp.createTempSync('sielto_forgotten_pin_');
    keys = DatabaseKeyManager(directory: directory);
    await keys.resolve();
  });

  tearDown(() => directory.deleteSync(recursive: true));

  Future<bool> opens(String pin) async =>
      await const PinStore().check(pin, DateTime(2030)) == null;

  /// Call inside `runAsync`, like the helpers below.
  Future<void> showLock(
    WidgetTester tester, {
    PinStore pinStore = const PinStore(),
    Duration grace = const Duration(seconds: 45),
  }) async {
    tester.view
      ..physicalSize = const Size(400, 860)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        disableAnimations: true,
        overrides: [
          localSettingsProvider.overrideWithValue(settings),
          keyManagerProvider.overrideWithValue(keys),
          pinStoreProvider.overrideWithValue(pinStore),
          lockGraceProvider.overrideWithValue(grace),
        ],
        above: (Widget navigator) => AppLockGate(child: navigator),
        home: const Scaffold(body: Text('Behind the lock')),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('Enter your PIN').evaluate().isNotEmpty,
      awaited: 'the lock screen',
    );
    await pumpUntilIdle(tester);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await pumpUntilIdle(tester);
  }

  Future<void> enterRecoveryKey(
    WidgetTester tester,
    String recoveryKey, {
    required String awaited,
  }) async {
    await tapText(tester, 'Forgot PIN?');
    await tester.enterText(find.byType(TextField), recoveryKey);
    await tester.tap(find.text('Continue'));
    await pumpUntil(
      tester,
      () => find.text(awaited).evaluate().isNotEmpty,
      awaited: '"$awaited"',
    );
    await pumpUntilIdle(tester);
  }

  Future<void> typePin(WidgetTester tester, String pin) async {
    for (final String digit in pin.split('')) {
      await tester.tap(find.text(digit));
      await tester.pump();
    }
    await tester.tap(find.byIcon(Icons.check));
    await pumpUntilIdle(tester);
  }

  Future<void> chooseNewPin(WidgetTester tester) async {
    await enterRecoveryKey(
      tester,
      _recoveryKey,
      awaited: 'Choose a PIN, 4 to 6 digits',
    );
    await typePin(tester, _newPin);
    expect(find.text('Repeat the PIN'), findsOneWidget);
    await typePin(tester, _newPin);
  }

  testWidgets('without a Recovery Key there is no way past the PIN', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() => showLock(tester));

    expect(find.text('Forgot PIN?'), findsNothing);

    await unmount(tester);
  });

  testWidgets('Enter on the focused button asks for the Recovery Key', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await keys.setRecoveryKey(_recoveryKey);
      await showLock(tester);
      Focus.of(tester.element(find.text('Forgot PIN?'))).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpUntilIdle(tester);

      expect(find.text('Enter Recovery Key'), findsOneWidget);
    });

    await unmount(tester);
  });

  testWidgets('Enter confirms a typed PIN also after a key had the focus', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await showLock(tester);
      Focus.of(tester.element(find.text('2'))).requestFocus();
      await tester.pump();
      for (final LogicalKeyboardKey digit in <LogicalKeyboardKey>[
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
      ]) {
        await tester.sendKeyEvent(digit);
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpUntil(
        tester,
        () => find.text('Enter your PIN').evaluate().isEmpty,
        awaited: 'the app to open',
      );
    });

    await unmount(tester);
  });

  testWidgets('the Recovery Key and a new PIN open the app', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await keys.setRecoveryKey(_recoveryKey);
      await showLock(tester);

      await chooseNewPin(tester);
      await pumpUntil(
        tester,
        () => find.text('Enter your PIN').evaluate().isEmpty,
        awaited: 'the app to open',
      );

      expect(find.text('PIN changed'), findsOneWidget);
      expect(settings.appLockEnabled, isTrue);
      expect(await opens(_oldPin), isFalse);
      expect(await opens(_newPin), isTrue);
    });

    await unmount(tester);
  });

  testWidgets('a wrong Recovery Key keeps the lock and the PIN', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await keys.setRecoveryKey(_recoveryKey);
      await showLock(tester);

      await enterRecoveryKey(
        tester,
        'wrong horse',
        awaited: 'This is not the Recovery Key',
      );

      expect(find.text('Choose a PIN, 4 to 6 digits'), findsNothing);
      expect(find.text('Enter your PIN'), findsOneWidget);
      expect(await opens(_oldPin), isTrue);
    });

    await unmount(tester);
  });

  testWidgets('cancelling after a wrong Recovery Key offers no new PIN', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await keys.setRecoveryKey(_recoveryKey);
      await showLock(tester);
      await enterRecoveryKey(
        tester,
        'wrong horse',
        awaited: 'This is not the Recovery Key',
      );

      await tapText(tester, 'Cancel');

      expect(find.text('Enter Recovery Key'), findsNothing);
      expect(find.text('Choose a PIN, 4 to 6 digits'), findsNothing);
      expect(find.text('Enter your PIN'), findsOneWidget);
    });

    await unmount(tester);
  });

  testWidgets('back from the new PIN returns to the lock screen', (
    WidgetTester tester,
  ) async {
    final List<String> platformCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        platformCalls.add(call.method);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.runAsync(() async {
      await keys.setRecoveryKey(_recoveryKey);
      await showLock(tester);
      await enterRecoveryKey(
        tester,
        _recoveryKey,
        awaited: 'Choose a PIN, 4 to 6 digits',
      );

      await tester.binding.handlePopRoute();
      await pumpUntilIdle(tester);

      expect(find.text('Choose a PIN, 4 to 6 digits'), findsNothing);
      expect(find.text('Enter your PIN'), findsOneWidget);
      expect(platformCalls, isNot(contains('SystemNavigator.pop')));
      expect(await opens(_oldPin), isTrue);
    });

    await unmount(tester);
  });

  /// Sends the app to the background and back.
  void leaveAndReturn(WidgetTester tester) {
    for (final AppLifecycleState state in <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  for (final (String time, Duration grace, bool isStillOpen)
      in const <(String, Duration, bool)>[
        ('longer than the grace', Duration.zero, false),
        ('within the grace', Duration(hours: 1), true),
      ]) {
    testWidgets('the new PIN page is ${isStillOpen ? 'still open' : 'closed'} '
        'after a time away $time', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await keys.setRecoveryKey(_recoveryKey);
        await showLock(tester, grace: grace);
        await enterRecoveryKey(
          tester,
          _recoveryKey,
          awaited: 'Choose a PIN, 4 to 6 digits',
        );

        leaveAndReturn(tester);
        await pumpUntilIdle(tester);
      });

      expect(
        find.text('Choose a PIN, 4 to 6 digits'),
        isStillOpen ? findsOneWidget : findsNothing,
      );
      await unmount(tester);
    });
  }

  testWidgets('the Recovery Key prompt stays open after a time away', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await keys.setRecoveryKey(_recoveryKey);
      await showLock(tester, grace: Duration.zero);
      await tapText(tester, 'Forgot PIN?');

      leaveAndReturn(tester);
      await pumpUntilIdle(tester);
    });

    expect(find.text('Enter Recovery Key'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Back still closes a page of the app after a second unlock', (
    WidgetTester tester,
  ) async {
    bool? handlesBack;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
          handlesBack = call.arguments as bool;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    late bool? whileLocked;
    await tester.runAsync(() async {
      await showLock(tester, grace: Duration.zero);
      await typePin(tester, _oldPin);
      await pumpUntilIdle(tester);
      unawaited(
        Navigator.of(tester.element(find.text('Behind the lock'))).push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('A page of the app')),
          ),
        ),
      );
      await pumpUntilIdle(tester);
      leaveAndReturn(tester);
      await pumpUntilIdle(tester);
      whileLocked = handlesBack;

      await typePin(tester, _oldPin);
      await pumpUntil(
        tester,
        () => find.text('Enter your PIN').evaluate().isEmpty,
        awaited: 'the app to open',
      );
    });

    expect(find.text('A page of the app'), findsOneWidget);
    expect(
      (locked: whileLocked, open: handlesBack),
      (locked: false, open: true),
    );
    await unmount(tester);
  });

  testWidgets('a new PIN that cannot be saved keeps the lock and says so', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await keys.setRecoveryKey(_recoveryKey);
      await showLock(tester, pinStore: const _FullPinStore());

      await chooseNewPin(tester);
      await pumpUntil(
        tester,
        () => find.textContaining('Not saved.').evaluate().isNotEmpty,
        awaited: 'the message',
      );

      expect(find.text('Enter your PIN'), findsOneWidget);
      expect(await opens(_oldPin), isTrue);
    });

    await unmount(tester);
  });
}

/// A key store that can be read but refuses new entries.
class _FullPinStore extends PinStore {
  const _FullPinStore();

  @override
  Future<void> set(String pin) =>
      throw PlatformException(code: 'Exception encountered');
}

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/security/pin_store.dart';
import 'package:sielto/features/security/security_page.dart';

import '../../support/test_app.dart';

class _RefusingPinStore extends PinStore {
  const _RefusingPinStore();

  @override
  Future<void> set(String pin) async => throw PlatformException(code: 'full');
}

void main() {
  late LocalSettings settings;

  setUpAll(() async {
    await initializeTestApp();
    Kdf.cheap = true;
  });

  tearDownAll(() => Kdf.cheap = false);

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    settings = await freshSettings();
  });

  Future<void> typePin(WidgetTester tester, String pin) async {
    for (final String digit in pin.split('')) {
      await tester.tap(find.text(digit));
      await tester.pump();
    }
    await tester.tap(find.byIcon(Icons.check));
    await pumpUntilIdle(tester);
  }

  /// Call inside `runAsync`.
  Future<void> showPage(
    WidgetTester tester, {
    PinStore pinStore = const PinStore(),
    bool biometrics = false,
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
          keyManagerProvider.overrideWithValue(
            DatabaseKeyManager(directory: Directory.systemTemp),
          ),
          pinStoreProvider.overrideWithValue(pinStore),
          biometricAvailableProvider.overrideWith((_) async => biometrics),
        ],
        home: const SecurityPage(),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('App lock').evaluate().isNotEmpty,
      awaited: 'the page',
    );
    await pumpUntilIdle(tester);
  }

  testWidgets('a PIN that cannot be saved says so and leaves the lock off', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await showPage(tester, pinStore: const _RefusingPinStore());
      await tester.tap(find.text('App lock'));
      await pumpUntilIdle(tester);
      await typePin(tester, '2468');
      await typePin(tester, '2468');
    });

    expect(find.textContaining('Couldn’t save.'), findsOneWidget);
    expect(settings.appLockEnabled, isFalse);
    await unmount(tester);
  });

  testWidgets('biometrics turn on only after the PIN', (
    WidgetTester tester,
  ) async {
    late bool beforePin;
    await tester.runAsync(() async {
      await const PinStore().set('2468');
      await settings.setAppLockEnabled(value: true);
      await showPage(tester, biometrics: true);
      await tester.tap(find.text('Unlock with biometrics'));
      await pumpUntilIdle(tester);
      beforePin = settings.appLockBiometric;
      await typePin(tester, '2468');
      await pumpUntil(
        tester,
        () => settings.appLockBiometric,
        awaited: 'biometrics to turn on',
      );
    });

    expect(beforePin, isFalse);
    await unmount(tester);
  });

  group('the question before a deletion', () {
    const MethodChannel channel = MethodChannel(
      'plugins.flutter.io/local_auth',
    );

    /// Asks with biometrics that fail; the reasons the prompts showed. Call
    /// inside `runAsync`.
    Future<List<Object?>> ask(WidgetTester tester) async {
      final List<Object?> reasons = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall call,
      ) async {
        reasons.add(
          (call.arguments as Map<Object?, Object?>)['localizedReason'],
        );
        return false;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await settings.setAppLockEnabled(value: true);
      await settings.setAppLockBiometric(value: true);
      await tester.pumpWidget(
        testApp(
          disableAnimations: true,
          overrides: [
            localSettingsProvider.overrideWithValue(settings),
            keyManagerProvider.overrideWithValue(
              DatabaseKeyManager(directory: Directory.systemTemp),
            ),
          ],
          home: Consumer(
            builder: (BuildContext context, WidgetRef ref, Widget? _) =>
                TextButton(
                  onPressed: () => confirmIdentity(context, ref),
                  child: const Text('Delete all'),
                ),
          ),
        ),
      );
      await pumpUntilIdle(tester);
      await tester.tap(find.text('Delete all'));
      await pumpUntilIdle(tester);
      return reasons;
    }

    testWidgets('says that biometrics confirm an action', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        expect(await ask(tester), <String>['Confirm this action']);
      });
      await unmount(tester);
    });

    testWidgets('keeps every PIN key clear of a bar at the side', (
      WidgetTester tester,
    ) async {
      tester.view
        ..physicalSize = const Size(640, 360)
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(right: 48)
        ..viewPadding = const FakeViewPadding(right: 48);
      addTearDown(tester.view.reset);
      await tester.runAsync(() => ask(tester));
      expect(
        tester
            .getRect(
              find.ancestor(
                of: find.byIcon(Icons.check),
                matching: find.byType(InkWell),
              ),
            )
            .right,
        lessThanOrEqualTo(640 - 48),
      );
      await unmount(tester);
    });
  });

  testWidgets('App lock turns on with the PIN typed twice', (
    WidgetTester tester,
  ) async {
    late ({bool typed, bool other}) opens;
    await tester.runAsync(() async {
      await showPage(tester);
      await tester.tap(find.text('App lock'));
      await pumpUntilIdle(tester);
      await typePin(tester, '2468');
      await typePin(tester, '2468');
      await pumpUntil(
        tester,
        () => find.text('Change PIN').evaluate().isNotEmpty,
        awaited: 'the lock to turn on',
      );
      const PinStore store = PinStore();
      final DateTime now = DateTime(2030);
      opens = (
        other: await store.check('1357', now) == null,
        typed: await store.check('2468', now) == null,
      );
    });

    expect(settings.appLockEnabled, isTrue);
    expect(opens, (typed: true, other: false));
    await unmount(tester);
  });
}

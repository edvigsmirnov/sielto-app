import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/pin_store.dart';
import 'package:sielto/features/security/recovery_key.dart';
import 'package:sielto/features/security/security_page.dart';

import '../../support/test_app.dart';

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

  testWidgets('App lock turns on with the PIN typed twice', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 860)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late ({bool typed, bool other}) opens;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        testApp(
          disableAnimations: true,
          overrides: [
            localSettingsProvider.overrideWithValue(settings),
            keyManagerProvider.overrideWithValue(
              DatabaseKeyManager(directory: Directory.systemTemp),
            ),
            biometricAvailableProvider.overrideWith((_) async => false),
          ],
          home: const SecurityPage(),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('App lock').evaluate().isNotEmpty,
        awaited: 'the page',
      );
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

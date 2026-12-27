import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/key_manager.dart';

import '../../support/test_app.dart';

/// When the lock returns after a time away.
void main() {
  const Duration grace = Duration(seconds: 45);
  final DateTime left = DateTime(2026, 12, 24, 18);
  late LocalSettings settings;
  late DateTime now;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    await settings.setAppLockEnabled(value: true);
    now = left;
  });

  /// Unlocks the app, takes it through [away] and, [passed] later, through
  /// [back]. Returns whether it is locked then.
  bool lockedAfter({
    required List<AppLifecycleState> away,
    required Duration passed,
    required List<AppLifecycleState> back,
  }) {
    final ProviderContainer container = ProviderContainer(
      overrides: [
        localSettingsProvider.overrideWithValue(settings),
        keyManagerProvider.overrideWithValue(
          DatabaseKeyManager(directory: Directory.systemTemp),
        ),
        lockGraceProvider.overrideWithValue(grace),
        lockNowProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    final AppLockController lock = container.read(appLockProvider.notifier)
      ..unlock();
    away.forEach(lock.didChangeAppLifecycleState);
    now = left.add(passed);
    back.forEach(lock.didChangeAppLifecycleState);
    return container.read(appLockProvider);
  }

  const List<AppLifecycleState> hidden = <AppLifecycleState>[
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
  ];
  const List<AppLifecycleState> focused = <AppLifecycleState>[
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  for (final (String time, Duration passed, bool locked)
      in const <(String, Duration, bool)>[
        ('just under the grace', Duration(seconds: 44), false),
        ('exactly the grace', grace, true),
        ('with the clock set back', Duration(hours: -3), true),
      ]) {
    test(
      'after a time away $time the app is ${locked ? 'locked' : 'open'}',
      () {
        expect(
          lockedAfter(away: hidden, passed: passed, back: focused),
          locked,
        );
      },
    );
  }

  test('a window that is visible again without the focus is locked', () {
    expect(
      lockedAfter(
        away: hidden,
        passed: grace,
        back: <AppLifecycleState>[AppLifecycleState.inactive],
      ),
      isTrue,
    );
  });

  test('a time without the focus counts on Linux', () {
    expect(
      lockedAfter(
        away: <AppLifecycleState>[AppLifecycleState.inactive],
        passed: grace,
        back: <AppLifecycleState>[AppLifecycleState.resumed],
      ),
      isTrue,
    );
  }, skip: Platform.isLinux ? null : 'Only Wayland hides windows this way');
}

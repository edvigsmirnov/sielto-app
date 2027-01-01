import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/devices/join_page.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/decryption_failure_page.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/security/pin_store.dart';

import '../support/test_app.dart';

/// The pages that let a person back in: backup, device code, unreadable data.
void main() {
  late AppDatabase db;
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
  });

  tearDown(() => db.close());

  /// Call inside `runAsync`.
  Future<void> show(
    WidgetTester tester,
    Widget page, {
    bool recoveryKeySet = false,
    FlutterSecureStorage pinStorage = secureStorage,
  }) async {
    await tester.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          recoveryKeySetProvider.overrideWithBuild((_, _) => recoveryKeySet),
          pinStoreProvider.overrideWithValue(PinStore(storage: pinStorage)),
          keyManagerProvider.overrideWithValue(
            DatabaseKeyManager(directory: Directory.systemTemp),
          ),
        ],
        home: page,
      ),
    );
    await pumpUntil(
      tester,
      () => find.byWidget(page).evaluate().isNotEmpty,
      awaited: 'the page',
    );
    await pumpUntilIdle(tester);
  }

  for (final (bool isSet, String status) in <(bool, String)>[
    (true, 'Set'),
    (false, 'Not set'),
  ]) {
    testWidgets('the backup page says "$status" for the Recovery Key', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(
        () => show(tester, const BackupPage(), recoveryKeySet: isSet),
      );

      expect(find.text(status), findsOneWidget);

      await unmount(tester);
    });
  }

  for (final (String code, bool isReady) in <(String, bool)>[
    ('ABCD234', false),
    ('ABCD2345', true),
  ]) {
    testWidgets('a code of ${code.length} letters can be sent: $isReady', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await show(tester, const JoinPage());
        await tester.enterText(find.byType(TextField), code);
        await pumpUntilIdle(tester);
      });

      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Link'))
            .enabled,
        isReady,
      );

      await unmount(tester);
    });
  }

  for (final (bool canRestore, Matcher shown) in <(bool, Matcher)>[
    (true, findsOneWidget),
    (false, findsNothing),
  ]) {
    testWidgets('unreadable data offers a backup if it can: $canRestore', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(
        () => show(
          tester,
          DecryptionFailurePage(
            onRetry: null,
            canRecover: true,
            onRecover: (_) async => true,
            onRestore: canRestore ? (_, _) async {} : null,
            onStartOver: () async {},
          ),
        ),
      );

      expect(find.text('Restore from a backup'), shown);
      expect(find.text('Enter recovery key'), findsOneWidget);

      await unmount(tester);
    });
  }

  Widget failurePage({
    Future<void> Function()? onRetry,
    Future<void> Function()? onStartOver,
  }) => DecryptionFailurePage(
    onRetry: onRetry,
    canRecover: true,
    onRecover: (_) async => true,
    onRestore: null,
    onStartOver: onStartOver ?? () async {},
  );

  testWidgets('damaged data offers no recovery key, which could not help', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => show(
        tester,
        DecryptionFailurePage(
          damaged: true,
          onRetry: null,
          canRecover: true,
          onRecover: (_) async => true,
          onRestore: (_, _) async {},
          onStartOver: () async {},
        ),
      ),
    );

    expect(find.textContaining('Your data is damaged'), findsOneWidget);
    expect(find.text('Restore from a backup'), findsOneWidget);
    expect(find.text('Enter recovery key'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a second tap on Try again waits for the first', (
    WidgetTester tester,
  ) async {
    int tries = 0;
    final Completer<void> opened = Completer<void>();
    await tester.runAsync(
      () => show(
        tester,
        failurePage(
          onRetry: () {
            tries++;
            return opened.future;
          },
        ),
      ),
    );

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.tap(find.byType(FilledButton).first);
    await tester.pump();

    expect(tries, 1);
    opened.complete();
    await unmount(tester);
  });

  testWidgets('data that cannot be deleted says so', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => show(
        tester,
        failurePage(
          onStartOver: () async => throw const FileSystemException('in use'),
        ),
      ),
    );

    await tester.tap(find.text('Start over'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Delete and start over'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('Couldn’t delete the data.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a key that could not be read can be tried again', (
    WidgetTester tester,
  ) async {
    int tries = 0;
    await tester.runAsync(
      () => show(
        tester,
        DecryptionFailurePage(
          onRetry: () async => tries++,
          canRecover: true,
          onRecover: (_) async => true,
          onRestore: null,
          onStartOver: () async {},
        ),
      ),
    );

    await tester.tap(find.text('Try again'));

    expect(tries, 1);

    await unmount(tester);
  });

  for (final (String name, FlutterSecureStorage storage, Matcher lock)
      in <(String, FlutterSecureStorage, Matcher)>[
        (
          'stays when the PIN cannot be read',
          _FailingStorage(),
          findsOneWidget,
        ),
        ('opens when the PIN is lost', _EmptyStorage(), findsNothing),
      ]) {
    testWidgets('the lock screen $name', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await settings.setAppLockEnabled(value: true);
        await show(
          tester,
          const AppLockGate(child: SizedBox.expand()),
          pinStorage: storage,
        );
      });

      expect(find.text('Enter your PIN'), lock);

      await unmount(tester);
    });
  }
}

class _FailingStorage extends Fake implements FlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => throw PlatformException(code: 'Exception encountered');
}

class _EmptyStorage extends Fake implements FlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => null;

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {}
}

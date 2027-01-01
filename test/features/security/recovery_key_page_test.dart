import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/backup/drive.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/security/pin_store.dart';
import 'package:sielto/features/security/recovery_key.dart';

import '../../support/test_app.dart';

/// Reports each backup it is asked for and makes none.
class _ReportingDrive extends DriveController {
  _ReportingDrive(this._onBackUp);

  final void Function() _onBackUp;

  @override
  Future<DriveOutcome> backUp({required bool interactive}) async {
    _onBackUp();
    return DriveOutcome.done;
  }
}

void main() {
  late Directory dir;

  setUpAll(() async {
    await initializeTestApp();
    Kdf.cheap = true;
  });
  tearDownAll(() => Kdf.cheap = false);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('recovery_key_page_');
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Types [current] and a new key, saves and returns the backups asked for.
  Future<int> changeKey(WidgetTester tester, {required String current}) async {
    final DatabaseKeyManager manager = DatabaseKeyManager(directory: dir);
    await manager.resolve();
    await manager.setRecoveryKey('garden77');
    final LocalSettings settings = await freshSettings();
    int backups = 0;
    await tester.pumpWidget(
      testApp(
        overrides: [
          keyManagerProvider.overrideWithValue(manager),
          localSettingsProvider.overrideWithValue(settings),
          driveProvider.overrideWith(() => _ReportingDrive(() => backups++)),
        ],
        home: const RecoveryKeyPage(),
      ),
    );
    await pumpUntilIdle(tester);
    for (final (int i, String text) in <String>[
      current,
      'river88stone',
      'river88stone',
    ].indexed) {
      await tester.enterText(find.byType(TextField).at(i), text);
    }
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pump();
    await pumpUntil(
      tester,
      () => find.text('Working…').evaluate().isEmpty,
      awaited: 'the answer',
    );
    return backups;
  }

  testWidgets('a changed recovery key makes a Drive backup with the new key', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      expect(await changeKey(tester, current: 'garden77'), 1);
    });
    await unmount(tester);
  });

  testWidgets('a wrong recovery key changes nothing', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      expect(await changeKey(tester, current: 'garden78'), 0);
    });
    expect(find.text('Wrong recovery key'), findsOneWidget);
    await unmount(tester);
  });

  group('a forgotten recovery key', () {
    /// Opens the key page from the backup page. Call inside `runAsync`.
    Future<DatabaseKeyManager> openKeyPage(
      WidgetTester tester, {
      required bool appLock,
      WrappingKeyStore? keyStore,
    }) async {
      final DatabaseKeyManager manager = DatabaseKeyManager(
        directory: dir,
        keyStore: keyStore,
      );
      await manager.resolve();
      await manager.setRecoveryKey('garden77');
      final LocalSettings settings = await freshSettings();
      if (appLock) {
        await const PinStore().set('2468');
        await settings.setAppLockEnabled(value: true);
      }
      tester.view
        ..physicalSize = const Size(420, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        testApp(
          disableAnimations: true,
          overrides: [
            keyManagerProvider.overrideWithValue(manager),
            localSettingsProvider.overrideWithValue(settings),
            driveProvider.overrideWith(() => _ReportingDrive(() {})),
          ],
          home: const BackupPage(),
        ),
      );
      await pumpUntilIdle(tester);
      await tester.tap(find.text('Recovery key'));
      await pumpUntilIdle(tester);
      return manager;
    }

    Finder currentKeyField() => find.byWidgetPredicate(
      (Widget w) => w is LabelledField && w.label == 'Current recovery key',
    );

    Future<void> typePin(WidgetTester tester, String pin) async {
      for (final String digit in pin.split('')) {
        await tester.tap(find.text(digit));
        await tester.pump();
      }
      await tester.tap(find.byIcon(Icons.check));
      await pumpUntilIdle(tester);
    }

    testWidgets('is replaced after the PIN', (WidgetTester tester) async {
      late (bool, bool) opensWithOldAndNew;
      await tester.runAsync(() async {
        final DatabaseKeyManager manager = await openKeyPage(
          tester,
          appLock: true,
        );
        await tester.tap(find.text('Forgot the recovery key?'));
        await pumpUntilIdle(tester);
        await typePin(tester, '2468');
        await tester.enterText(find.byType(TextField).at(0), 'river88stone');
        await tester.enterText(find.byType(TextField).at(1), 'river88stone');
        await tester.pump();
        await tester.tap(find.text('Save'));
        await pumpUntil(
          tester,
          () => find.byType(RecoveryKeyPage).evaluate().isEmpty,
          awaited: 'the page to close',
        );
        opensWithOldAndNew = (
          await manager.checkRecoveryKey('garden77'),
          await manager.checkRecoveryKey('river88stone'),
        );
      });

      expect(opensWithOldAndNew, (false, true));
      await unmount(tester);
    });

    testWidgets('stays required after a wrong PIN', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await openKeyPage(tester, appLock: true);
        await tester.tap(find.text('Forgot the recovery key?'));
        await pumpUntilIdle(tester);
        await typePin(tester, '1357');
        await tester.tap(find.byType(BackButton).last);
        await pumpUntilIdle(tester);
      });

      expect(currentKeyField(), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('stays required without App lock, and the page says why', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await openKeyPage(tester, appLock: false);
        await tester.tap(find.text('Forgot the recovery key?'));
        await pumpUntilIdle(tester);
      });

      expect(find.textContaining('first turn on App lock'), findsOneWidget);
      expect(currentKeyField(), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('has no way around it under a start password', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(
        () => openKeyPage(
          tester,
          appLock: false,
          keyStore: PassphraseKeyStore(directory: dir, passphrase: 'hunter22'),
        ),
      );

      expect(currentKeyField(), findsOneWidget);
      expect(find.text('Forgot the recovery key?'), findsNothing);
      await unmount(tester);
    });
  });
}

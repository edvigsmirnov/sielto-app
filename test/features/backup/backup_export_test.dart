import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/security/recovery_key.dart';

/// A key store that already holds the Recovery Key.
class _KeyStore extends WrappingKeyStore {
  @override
  Future<Uint8List?> read() async => null;
  @override
  Future<void> write(Uint8List key) async {}
  @override
  Future<String?> readRecoveryKey() async => 'correct horse';
  @override
  Future<void> writeRecoveryKey(String recoveryKey) async {}
  @override
  Future<void> delete() async {}
}

/// The save dialog answers with [path].
class _Selector extends FileSelectorPlatform {
  _Selector(this.path);

  final String path;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => FileSaveLocation(path);
}

void main() {
  setUpAll(() => Kdf.cheap = true);

  /// The Backup page over one Space, with a Recovery Key set.
  Future<AppDatabase> pumpBackupPage(
    WidgetTester tester,
    DatabaseKeyManager keys,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SpaceClock.initialize();
    final LocalSettings settings = await LocalSettings.load();
    final AppDatabase db = inMemoryDatabase();
    await tester.runAsync(
      () =>
          Repositories(
            db: db,
            clock: SpaceClock(timezone: 'UTC'),
            userId: 'user-1',
          ).spaces.create(
            title: 'Household',
            spaceType: SpaceType.family,
            budgetMode: BudgetMode.flow,
            ownerId: 'user-1',
            timezone: 'UTC',
            currencyCode: 'EUR',
          ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          recoveryKeySetProvider.overrideWithBuild((_, _) => true),
          keyManagerProvider.overrideWithValue(keys),
        ],
        child: MaterialApp(theme: SageTheme.light, home: const BackupPage()),
      ),
    );
    return db;
  }

  testWidgets('saving a backup where it cannot be written says it failed', (
    WidgetTester tester,
  ) async {
    final Directory gone = Directory.systemTemp.createTempSync('sielto_')
      ..deleteSync();
    final String target = '${gone.path}/backup.finbackup';
    final FileSelectorPlatform selector = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _Selector(target);
    addTearDown(() => FileSelectorPlatform.instance = selector);
    final AppDatabase db = await pumpBackupPage(
      tester,
      DatabaseKeyManager(
        directory: Directory.systemTemp,
        keyStore: _KeyStore(),
      ),
    );
    final Finder failed = find.text(tr('backup.saveFailed'));

    await tester.runAsync(() async {
      await tester.tap(find.text(tr('backup.export')));
      for (int i = 0; i < 200 && failed.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });

    expect(tester.takeException(), isNull);
    expect(failed, findsOneWidget);
    expect(File(target).existsSync(), isFalse);
    // Disposing the scope posts drift's cancellation timers; they must fire
    // before the end-of-test timer check.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(db.close);
  });

  testWidgets('a key asked for after a start without a keyring is kept', (
    WidgetTester tester,
  ) async {
    final Directory directory = Directory.systemTemp.createTempSync('sielto_');
    addTearDown(() => directory.deleteSync(recursive: true));
    DatabaseKeyManager started() => DatabaseKeyManager(
      directory: directory,
      keyStore: PassphraseKeyStore(directory: directory, passphrase: 'pass'),
    );
    await tester.runAsync(() async {
      final DatabaseKeyManager first = started();
      await first.resolve();
      await first.setRecoveryKey('correct horse');
    });
    final String target = '${directory.path}/backup.finbackup';
    final FileSelectorPlatform selector = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _Selector(target);
    addTearDown(() => FileSelectorPlatform.instance = selector);
    final DatabaseKeyManager restarted = started();
    final AppDatabase db = await pumpBackupPage(tester, restarted);
    final Finder prompt = find.text(tr('decryption.enterRecoveryKey'));

    await tester.runAsync(() async {
      Future<void> pumpUntil(bool Function() done) async {
        for (int i = 0; i < 200 && !done(); i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      await tester.tap(find.text(tr('backup.export')));
      await pumpUntil(() => prompt.evaluate().isNotEmpty);
      await tester.enterText(find.byType(TextField), 'correct horse');
      await tester.tap(find.text(tr('common.continue')));
      await pumpUntil(() => File(target).existsSync());
    });

    expect(File(target).existsSync(), isTrue);
    expect(await restarted.storedRecoveryKey(), 'correct horse');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(db.close);
  });
}

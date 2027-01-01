import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/backup/backup_file.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/backup/backup_controller.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/security/key_manager.dart';

import '../../support/test_app.dart';

const String _recoveryKey = 'correct horse';

/// A key store that refuses the Recovery Key.
class _RefusingKeyStore extends WrappingKeyStore {
  @override
  Future<Uint8List?> read() async => Uint8List(32);
  @override
  Future<void> write(Uint8List key) async {}
  @override
  Future<String?> readRecoveryKey() async => null;
  @override
  Future<void> writeRecoveryKey(String recoveryKey) async =>
      throw PlatformException(code: 'locked');
  @override
  Future<void> delete() async {}
}

void main() {
  setUpAll(() async {
    await initializeTestApp();
    Kdf.cheap = true;
  });
  tearDownAll(() => Kdf.cheap = false);

  /// A backup of one Space of another device.
  Future<Uint8List> backupOf(StorageMode mode) async {
    final AppDatabase db = inMemoryDatabase();
    final Repositories repositories = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC'),
      userId: 'old-user',
    );
    await repositories.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'old-user',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    await db.customStatement('UPDATE spaces SET storage_mode = ?', <Object>[
      mode.name,
    ]);
    final Uint8List file = await repositories.backup.sealed(_recoveryKey);
    await db.close();
    return file;
  }

  test('a refused Recovery Key is told apart from a failed restore', () async {
    final Directory directory = Directory.systemTemp.createTempSync('sielto_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final DatabaseKeyManager manager = DatabaseKeyManager(
      directory: directory,
      keyStore: _RefusingKeyStore(),
    );
    await manager.resolve();
    final AppDatabase db = inMemoryDatabase();
    addTearDown(db.close);
    final ProviderContainer container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localSettingsProvider.overrideWithValue(await freshSettings()),
        keyManagerProvider.overrideWithValue(manager),
      ],
    );
    addTearDown(container.dispose);
    final BackupContents backup = BackupContents(
      await BackupFile.open(await backupOf(StorageMode.local), _recoveryKey),
    );

    await expectLater(
      container
          .read(backupControllerProvider)
          .restore(
            backup,
            _recoveryKey,
            const <String, RestoreChoice>{},
            copyTitle: (String title) => title,
          ),
      throwsA(isA<RecoveryKeyNotStoredException>()),
    );

    final List<Space> spaces = await db.select(db.spaces).get();
    expect(spaces.map((Space s) => s.title), <String>['Household']);
  });

  /// The restore page past the Recovery Key, over a device without Spaces.
  Future<void> pumpRestorePage(
    WidgetTester tester,
    StorageMode mode, {
    RestoreAction? onRestore,
  }) async {
    final Uint8List file = (await tester.runAsync(() => backupOf(mode)))!;
    await tester.pumpWidget(
      testApp(
        home: RestorePage(
          bytes: file,
          conflictsOf: (_) async => <String, List<RestoreChoice>>{},
          onRestore: onRestore ?? (_, _, _) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), _recoveryKey);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text(tr('common.continue')));
      await pumpUntil(
        tester,
        () => find.text(tr('backup.restoreAction')).evaluate().isNotEmpty,
        awaited: 'the opened backup',
      );
    });
  }

  testWidgets('a refused Recovery Key does not hide that the Spaces are back', (
    WidgetTester tester,
  ) async {
    await pumpRestorePage(
      tester,
      StorageMode.local,
      onRestore: (_, _, _) async => throw const RecoveryKeyNotStoredException(),
    );

    await tester.tap(find.text(tr('backup.restoreAction')));
    await tester.pump();

    expect(
      find.text('${plural('backup.restored', 1)} ${tr('backup.keyNotStored')}'),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
  });

  for (final (StorageMode mode, Matcher shown) in <(StorageMode, Matcher)>[
    (StorageMode.cloud, findsOneWidget),
    (StorageMode.local, findsNothing),
  ]) {
    testWidgets('where a ${mode.name} Space comes back stands on the page', (
      WidgetTester tester,
    ) async {
      await pumpRestorePage(tester, mode);

      expect(find.text(tr('backup.toArchive')), shown);
    });
  }
}

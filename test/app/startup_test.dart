import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';

void main() {
  late Directory dir;
  setUpAll(() => Kdf.cheap = true);
  tearDownAll(() => Kdf.cheap = false);
  setUp(() {
    dir = Directory.systemTemp.createTempSync('startup_test');
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a database without its envelope is not a first run', () {
    expect(StartupNeedsPassphrase(dir).firstRun, isTrue);
    File(p.join(dir.path, databaseFileName)).writeAsBytesSync(<int>[0]);
    expect(StartupNeedsPassphrase(dir).firstRun, isFalse);
  });

  File database() => File(p.join(dir.path, databaseFileName));

  /// Opens the data and closes it when the test ends.
  Future<StartupReady> open() async {
    final StartupReady ready =
        await openDatabase(directory: dir) as StartupReady;
    addTearDown(ready.database.close);
    return ready;
  }

  Future<void> addSpace(StartupReady ready, String title) =>
      SpaceRepository(
        db: ready.database,
        clock: SpaceClock(timezone: 'UTC'),
      ).create(
        title: title,
        spaceType: SpaceType.personal,
        budgetMode: BudgetMode.flow,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );

  Future<List<String>> titles(StartupReady ready) async => <String>[
    for (final Space s
        in await ready.database.select(ready.database.spaces).get())
      s.title,
  ];

  test('damaged data is reported as damaged and recorded', () async {
    await openErrorLog(directory: dir);
    final StartupReady ready = await open();
    await addSpace(ready, 'Home');
    await ready.database.close();
    final List<int> bytes = database().readAsBytesSync();
    database().writeAsBytesSync(<int>[
      for (final (int i, int b) in bytes.indexed) i > 100 ? b ^ 0xff : b,
    ]);

    final Startup next = await openDatabase(directory: dir);

    expect(
      next,
      isA<StartupLocked>().having(
        (StartupLocked s) => s.reason,
        'reason',
        DatabaseKeyFailure.databaseDamaged,
      ),
    );
    expect(failures().single, contains('open the database: SqliteException'));
  });

  test('starting over opens an empty database', () async {
    final StartupReady old = await open();
    await addSpace(old, 'Old');
    await old.database.close();

    final StartupReady fresh = await startOver(old.manager) as StartupReady;
    addTearDown(fresh.database.close);

    expect(await titles(fresh), isEmpty);
  });

  group('replacing data', () {
    late DatabaseKeyManager manager;

    setUp(() async {
      final StartupReady old = await open();
      manager = old.manager;
      await manager.setRecoveryKey('correct horse');
      await addSpace(old, 'Old');
      await old.database.close();
    });

    test('keeps only what was written', () async {
      final StartupReady fresh = await replaceData(
        manager,
        (StartupReady fresh) => addSpace(fresh, 'New'),
      );
      addTearDown(fresh.database.close);

      expect(await titles(fresh), <String>['New']);
      await fresh.database.close();
      expect(await titles(await open()), <String>['New']);
    });

    test('that fails brings the old data and its keys back', () async {
      await expectLater(
        replaceData(manager, (StartupReady fresh) async {
          await addSpace(fresh, 'New');
          await fresh.manager.setRecoveryKey('another key');
          throw const FileSystemException('full');
        }),
        throwsA(isA<FileSystemException>()),
      );

      final StartupReady after = await open();
      expect(await titles(after), <String>['Old']);
      expect(await after.manager.checkRecoveryKey('correct horse'), isTrue);
      expect(await after.manager.storedRecoveryKey(), 'correct horse');
    });

    test('that was interrupted brings the old data back at the next start, '
        'and the recovery key opens it', () async {
      final Directory aside = Directory(p.join(dir.path, 'replaced'))
        ..createSync();
      for (final File f in dir.listSync().whereType<File>()) {
        f.renameSync(p.join(aside.path, p.basename(f.path)));
      }
      FlutterSecureStorage.setMockInitialValues(<String, String>{});

      final StartupLocked locked =
          await openDatabase(directory: dir) as StartupLocked;
      final StartupReady after =
          await recover(locked.manager, 'correct horse') as StartupReady;
      addTearDown(after.database.close);

      expect(await titles(after), <String>['Old']);
    });
  });
}

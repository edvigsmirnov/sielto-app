import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:supabase/supabase.dart';

/// An entry without its time.
String withoutTime(String entry) => entry.substring(entry.indexOf(' ') + 1);

void main() {
  late Directory folder;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('sielto_log');
    await openErrorLog(directory: folder);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  test('an entry holds the time, the action and the kind of the error', () {
    logFailure('open a backup', const SocketException('x'), detail: 'wrongKey');

    expect(
      failures().single,
      matches(
        RegExp(
          r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d '
          r'open a backup: SocketException wrongKey$',
        ),
      ),
    );
  });

  test('the text of an error stays out, since it can quote an entry', () {
    logFailure('sync', const FormatException('Rent 400', 'Rent 400'));
    logFailure(
      'sync',
      const PostgrestException(message: 'invalid: Rent 400', code: '22P02'),
    );

    expect(failures().map(withoutTime), <String>[
      'sync: FormatException',
      'sync: PostgrestException 22P02',
    ]);
  });

  test('an error the server raises on purpose keeps its name', () {
    logFailure(
      'sync',
      const PostgrestException(message: 'period_frozen', code: 'P0001'),
    );

    expect(
      withoutTime(failures().single),
      'sync: PostgrestException period_frozen',
    );
  });

  test(
    'a database error names its cause, not the wrapper of the isolate',
    () async {
      final AppDatabase db = AppDatabase(
        NativeDatabase.createInBackground(
          File('${folder.path}/test.sqlite'),
          setup: registerSqlFunctions,
        ),
      );
      addTearDown(db.close);
      try {
        await db.customStatement('INSERT INTO missing VALUES (1)');
        fail('the statement went through');
      } on Exception catch (error) {
        logFailure('save', error);
      }

      expect(withoutTime(failures().single), 'save: SqliteException 1');
    },
  );

  test('the same failure in a row counts once', () {
    logFailure('sync', const SocketException('first'));
    logFailure('sync', const SocketException('second'));
    logFailure('save', const SocketException('third'));
    logFailure('sync', const SocketException('fourth'));

    expect(failures().map(withoutTime), <String>[
      'sync: SocketException',
      'save: SocketException',
      'sync: SocketException',
    ]);
  });

  test('a stack adds the first three places in the code of the app', () {
    logFailure(
      'not handled',
      StateError('x'),
      stack: StackTrace.fromString(
        '#0 a (package:drift/src/a.dart:1:2)\n'
        '#1 b (package:sielto/main.dart:10:3)\n'
        '#2 c (package:sielto/features/feed/feed_page.dart:20:3)\n'
        '#3 d (package:sielto/app/startup.dart:30:3)\n'
        '#4 e (package:sielto/app/providers.dart:40:3)',
      ),
    );

    expect(
      withoutTime(failures().single),
      'not handled: StateError main.dart:10 feed_page.dart:20 startup.dart:30',
    );
  });

  test('only the last 500 failures stay', () {
    for (int i = 1; i <= 501; i++) {
      logFailure('sync', const SocketException(''), detail: '$i');
    }

    expect(failures(), hasLength(500));
    expect(withoutTime(failures().first), 'sync: SocketException 2');
    expect(withoutTime(failures().last), 'sync: SocketException 501');
  });

  test('a log that cannot be written stops nothing', () {
    Directory('${folder.path}/errors.log').createSync();

    logFailure('save', const SocketException('x'));

    expect(failures(), isEmpty);
  });
}

import 'dart:io';

import 'package:drift/drift.dart' show QueryRow;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/save_errors.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/launch/launch_curtain.dart';
import 'package:sielto/main.dart';

import '../support/test_app.dart';

/// What a real database in its own isolate, as in the app, answers to a write
/// that [refusal] makes impossible.
Future<Object> refusedWrite(Future<void> Function(AppDatabase) refusal) async {
  final Directory folder = Directory.systemTemp.createTempSync('sielto_full');
  final AppDatabase db = AppDatabase(
    NativeDatabase.createInBackground(
      File('${folder.path}/test.sqlite'),
      setup: registerSqlFunctions,
    ),
  );
  try {
    await db.customStatement('CREATE TABLE filler (content BLOB)');
    await refusal(db);
    await db.customStatement('INSERT INTO filler VALUES (zeroblob(1000000))');
  } on Object catch (error) {
    return error;
  } finally {
    await db.close();
    folder.deleteSync(recursive: true);
  }
  throw StateError('the write went through');
}

void main() {
  setUpAll(initializeTestApp);

  Future<void> pumpApp(WidgetTester tester) async {
    final LocalSettings settings = await LocalSettings.load();
    await tester.pumpWidget(
      withTranslations(
        child: ProviderScope(
          overrides: [localSettingsProvider.overrideWithValue(settings)],
          observers: const <ProviderObserver>[LoadErrorObserver()],
          child: const BudgetApp(
            lockable: false,
            home: Scaffold(body: Text('Form')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<Object> errorOf(
    WidgetTester tester,
    Future<void> Function(AppDatabase) refusal,
  ) async => (await tester.runAsync(() => refusedWrite(refusal)))!;

  testWidgets('a save on a full device says that space is missing', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    final Object error = await errorOf(tester, (AppDatabase db) async {
      final QueryRow pages = await db
          .customSelect('PRAGMA page_count')
          .getSingle();
      await db.customStatement(
        'PRAGMA max_page_count = ${pages.data.values.single}',
      );
    });

    final bool handled = reportUncaughtError(error, StackTrace.empty);
    await tester.pump();

    expect(find.textContaining('this device is out of space'), findsOne);
    expect(handled, isFalse, reason: 'the error still reaches the log');
  });

  testWidgets('any other refused save says that nothing was saved', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    final Object error = await errorOf(
      tester,
      (AppDatabase db) => db.customStatement('PRAGMA query_only = 1'),
    );

    reportUncaughtError(error, StackTrace.empty);
    await tester.pump();

    expect(find.textContaining('Couldn’t save. Try again'), findsOne);
  });

  testWidgets('a page shown before the database opens records no failure', (
    WidgetTester tester,
  ) async {
    final Directory folder = Directory.systemTemp.createTempSync('sielto_log');
    addTearDown(() => folder.deleteSync(recursive: true));
    await tester.runAsync(() => openErrorLog(directory: folder));
    LaunchCurtain.armed = true;
    addTearDown(() => LaunchCurtain.armed = false);

    await pumpApp(tester);
    await tester.pumpAndSettle();

    expect(find.text('Form'), findsOne);
    expect(LaunchCurtain.covering.value, isFalse);
    expect(failures(), isEmpty);
  });

  testWidgets('an error outside the database shows no message', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    reportUncaughtError(StateError('unrelated'), StackTrace.empty);
    await tester.pump();

    expect(find.byType(SnackBar), findsNothing);
  });
}

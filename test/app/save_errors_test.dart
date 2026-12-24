import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show QueryRow;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/save_errors.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/main.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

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
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    final LocalSettings settings = await LocalSettings.load();
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        startLocale: AppLocales.en,
        saveLocale: false,
        ignorePluralRules: false,
        assetLoader: const _FileAssetLoader(),
        child: ProviderScope(
          overrides: [localSettingsProvider.overrideWithValue(settings)],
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

  testWidgets('an error outside the database shows no message', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    reportUncaughtError(StateError('unrelated'), StackTrace.empty);
    await tester.pump();

    expect(find.byType(SnackBar), findsNothing);
  });
}

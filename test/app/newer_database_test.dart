import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/main.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/test_app.dart';

void main() {
  testWidgets('data saved by a newer app asks for the latest version', (
    WidgetTester t,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'fully_offline': true,
      'update_checks': false,
    });
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SpaceClock.initialize();
    final AppDatabase db = AppDatabase(
      NativeDatabase.memory(
        setup: (Database raw) =>
            raw.userVersion = AppDatabase.currentSchemaVersion + 1,
      ),
    );
    late final LocalSettings settings;
    await t.runAsync(() async {
      await EasyLocalization.ensureInitialized();
      settings = await LocalSettings.load();
    });

    await t.pumpWidget(
      BudgetAppRoot(
        startup: StartupReady(
          db,
          DatabaseKeyManager(directory: Directory.systemTemp),
        ),
        settings: settings,
      ),
    );
    final Finder message = find.textContaining(
      'saved by a newer version of the app',
    );
    await t.runAsync(
      () => pumpUntil(
        t,
        () => message.evaluate().isNotEmpty,
        awaited: 'the message about the newer data',
      ),
    );

    expect(message, findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
    await t.runAsync(db.close);
  });
}

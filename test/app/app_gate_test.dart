import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/onboarding/onboarding_page.dart';
import 'package:sielto/features/spaces/space_switcher_sheet.dart';
import 'package:sielto/main.dart';

import '../support/test_app.dart';

void main() {
  testWidgets('with archived Spaces only, the app opens the Space list', (
    WidgetTester t,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'fully_offline': true,
      'update_checks': false,
    });
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SpaceClock.initialize();
    final AppDatabase db = inMemoryDatabase();
    late final LocalSettings settings;
    await t.runAsync(() async {
      await EasyLocalization.ensureInitialized();
      settings = await LocalSettings.load();
      final Repositories repos = Repositories(
        db: db,
        clock: SpaceClock(timezone: 'UTC'),
        userId: settings.userId,
      );
      final Space space = await repos.spaces.create(
        title: 'Household',
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.flow,
        ownerId: settings.userId,
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      await repos.spaces.setArchived(space.id, isArchived: true);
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
    await t.runAsync(
      () => pumpUntil(
        t,
        () => find.text('Household').evaluate().isNotEmpty,
        awaited: 'the Space list',
      ),
    );

    expect(find.byType(OnboardingPage), findsNothing);
    expect(find.byType(ChooseSpacePage), findsOneWidget);
    expect(find.text('Household'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
    await t.runAsync(db.close);
  });
}

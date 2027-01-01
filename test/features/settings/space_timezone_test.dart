import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/settings/space_settings_page.dart';

import '../../support/test_app.dart';

void main() {
  const MethodChannel timezoneChannel = MethodChannel('flutter_timezone');
  late AppDatabase db;
  late LocalSettings settings;
  late Space space;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
    SpaceClock.initialize();
    settings = await LocalSettings.load();
    db = inMemoryDatabase();
    space =
        await Repositories(
          db: db,
          clock: SpaceClock(timezone: 'UTC'),
          userId: settings.userId,
        ).spaces.create(
          title: 'Household',
          spaceType: SpaceType.personal,
          budgetMode: BudgetMode.flow,
          ownerId: settings.userId,
          timezone: 'Europe/Berlin',
          currencyCode: 'EUR',
        );
  });

  tearDown(() => db.close());

  Future<void> openSettings(
    WidgetTester t, {
    required String deviceTimezone,
  }) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      timezoneChannel,
      (MethodCall _) async => deviceTimezone,
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        timezoneChannel,
        null,
      ),
    );
    await t.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
        ],
        home: SpaceSettingsPage(space: space),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> closePage(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('after a move the Space takes the timezone of the device', (
    WidgetTester t,
  ) async {
    await openSettings(t, deviceTimezone: 'Asia/Tokyo');

    await t.tap(find.text('Moved? Change to Asia/Tokyo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Change'));
    await t.pumpAndSettle();

    expect(find.text('Asia/Tokyo'), findsOneWidget);
    expect(find.text('Moved? Change to Asia/Tokyo'), findsNothing);
    await closePage(t);
  });

  testWidgets('no change is offered in the timezone of the Space', (
    WidgetTester t,
  ) async {
    await openSettings(t, deviceTimezone: 'Europe/Berlin');

    expect(find.text('Europe/Berlin'), findsOneWidget);
    expect(find.textContaining('Moved?'), findsNothing);
    await closePage(t);
  });
}

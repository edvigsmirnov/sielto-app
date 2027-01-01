import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/settings/holidays_page.dart';

import '../../support/test_app.dart';

void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;

  SpaceClock clockIn(int year) =>
      SpaceClock(timezone: 'UTC', now: () => DateTime.utc(year, 3, 15, 12));

  setUpAll(initializeTestApp);

  setUp(() async {
    // Lists cached by another test never finish loading in this one.
    rootBundle.clear();
    settings = await freshSettings();
    await settings.setDefaultCountryCode('DE');
    db = inMemoryDatabase();
    repos = Repositories(db: db, clock: clockIn(2026), userId: 'user-1');
    final Space space = await repos.spaces.create(
      title: 'Home',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    await settings.setCurrentSpaceId(space.id);
  });

  tearDown(() => db.close());

  Widget harness(SpaceClock clock, Locale locale) => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
      spaceClockProvider.overrideWithValue(clock),
    ],
    locale: locale,
    home: const HolidaysPage(),
  );

  /// Lets the database and the bundled lists answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

  /// The page in its first frames, before anything has loaded.
  Future<void> start(
    WidgetTester tester, {
    int year = 2026,
    Locale locale = AppLocales.en,
  }) async {
    tester.view
      ..physicalSize = const Size(420, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    // The page starts loading in real time too, else its lists never arrive.
    await tester.runAsync(() async {
      await tester.pumpWidget(harness(clockIn(year), locale));
      await tester.pump();
    });
  }

  Future<void> openCountries(WidgetTester tester) async {
    await start(tester);
    await settle(tester);
    await tester.tap(find.text('Germany (DE)'));
    await settle(tester);
  }

  testWidgets('Undo brings a deleted non-working day back', (
    WidgetTester tester,
  ) async {
    const CalendarDate date = CalendarDate(2026, 3, 18);
    await tester.runAsync(
      () => repos.customDays.add(
        date: date,
        title: 'Company day',
        countryCode: 'DE',
      ),
    );
    await start(tester);
    await settle(tester);

    await tester.tap(find.byTooltip('Delete'));
    await settle(tester);
    expect(find.text('Company day'), findsNothing);
    expect(find.text('Deleted “Company day”'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(find.text('Company day'), findsOneWidget);
    final CustomNonWorkingDay restored = (await tester.runAsync(
      repos.customDays.all,
    ))!.single;
    expect((restored.date, restored.countryCode), (date, 'DE'));
    await unmount(tester);
  });

  testWidgets('the country list marks the chosen country', (
    WidgetTester tester,
  ) async {
    await openCountries(tester);
    await tester.enterText(find.byType(TextField), 'germ');
    await settle(tester);

    expect(
      tester.getSemantics(find.text('Germany')),
      isSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(find.text('No country')),
      isSemantics(isSelected: false),
    );
    expect(find.byIcon(Icons.check), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('on a computer the search for a country has the cursor at once', (
    WidgetTester tester,
  ) async {
    await openCountries(tester);

    expect(tester.testTextInput.hasAnyClients, isTrue);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a search for an unknown country says that none matches', (
    WidgetTester tester,
  ) async {
    await openCountries(tester);
    await tester.enterText(find.byType(TextField), 'zzz');
    await settle(tester);

    expect(find.text('No country by that name.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('holidays show the loader until they are there', (
    WidgetTester tester,
  ) async {
    await start(tester);
    expect(find.byType(LeafLoader), findsOneWidget);

    await settle(tester);
    expect(find.byType(LeafLoader), findsNothing);
    expect(find.text('Christmas Day'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a German reader sees only the German names of the holidays', (
    WidgetTester tester,
  ) async {
    await start(tester, locale: AppLocales.de);
    await settle(tester);

    expect(find.text('Neujahr'), findsOneWidget);
    expect(find.text("New Year's Day"), findsNothing);
    await unmount(tester);
  });

  testWidgets('a year after the built-in list asks for the download', (
    WidgetTester tester,
  ) async {
    await start(tester, year: 2040);
    await settle(tester);

    expect(
      find.text('Turn on the download above to get this year’s holidays.'),
      findsOneWidget,
    );
    await unmount(tester);
  });
}

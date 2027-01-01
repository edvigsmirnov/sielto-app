import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/holiday_service.dart';
import 'package:sielto/features/periods/period_providers.dart';

void main() {
  // A Monday that is a public holiday nowhere in Germany.
  const CalendarDate ownDayOff = CalendarDate(2026, 3, 16);
  const CalendarDate labourDay2030 = CalendarDate(2030, 5, 1);
  const CalendarDate epiphany = CalendarDate(2027, 1, 6);

  late AppDatabase db;
  late SpaceClock clock;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SpaceClock.initialize();
  });

  setUp(() {
    db = inMemoryDatabase();
    clock = SpaceClock(
      timezone: 'UTC',
      now: () => DateTime.utc(2026, 3, 15, 12),
    );
  });

  tearDown(() => db.close());

  Future<Space> createSpace(StorageMode storage, {String? country}) async {
    final SpaceRepository spaces = Repositories(
      db: db,
      clock: clock,
      userId: 'owner',
    ).spaces;
    final Space space = await spaces.create(
      title: 'Home',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: 'owner',
      timezone: 'UTC',
      currencyCode: 'EUR',
      storageMode: storage,
    );
    if (country == null) return space;
    await spaces.setHolidayPlace(space.id, (
      country: country.split('-').first,
      region: country.contains('-') ? country : null,
    ));
    return (await spaces.byId(space.id))!;
  }

  /// The app of [userId], with [country] and [region] chosen on the device.
  Future<ProviderContainer> openApp(
    Space space, {
    required String userId,
    String? country,
    String? region,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalSettings settings = await LocalSettings.load();
    await settings.setDefaultCountryCode(country);
    await settings.setHolidayRegion(region);
    await settings.setCurrentSpaceId(space.id);
    final ProviderContainer container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localSettingsProvider.overrideWithValue(settings),
        spaceClockProvider.overrideWithValue(clock),
        userIdProvider.overrideWithValue(userId),
      ],
    );
    addTearDown(container.dispose);
    container
      ..listen(currentSpaceProvider, (_, _) {})
      ..listen(resolvedCalendarProvider, (_, _) {});
    await container.read(spaceListProvider.future);
    return container;
  }

  Future<bool> isWorkingDay(ProviderContainer app, CalendarDate day) async =>
      !(await app.read(resolvedCalendarProvider.future)).calendar.isDayOff(day);

  Future<Space> stored(String id) => (db.select(
    db.spaces,
  )..where(($SpacesTable t) => t.id.equals(id))).getSingle();

  test('members of a cloud Space get its holidays, not their own', () async {
    final Space space = await createSpace(StorageMode.cloud, country: 'DE-BY');
    final ProviderContainer member = await openApp(
      space,
      userId: 'member',
      country: 'US',
    );

    expect(member.read(holidayPlaceProvider), (country: 'DE', region: 'DE-BY'));
    expect(await isWorkingDay(member, epiphany), isFalse);
  });

  test(
    'a cloud Space without a country takes the choice of its owner',
    () async {
      final Space space = await createSpace(StorageMode.cloud);

      final ProviderContainer owner = await openApp(
        space,
        userId: 'owner',
        country: 'DE',
        region: 'DE-BY',
      );
      owner.listen(periodRefreshProvider, (_, _) {});
      await owner.read(periodRefreshProvider.future);

      expect((await stored(space.id)).countryCode, 'DE-BY');
    },
  );

  test('a member leaves a cloud Space without a country as it is', () async {
    final Space space = await createSpace(StorageMode.cloud);

    final ProviderContainer member = await openApp(
      space,
      userId: 'member',
      country: 'US',
    );
    await member.read(periodRefreshProvider.future);

    expect((await stored(space.id)).countryCode, isNull);
  });

  test('"no country" in a cloud Space counts for all members', () async {
    final Space space = await createSpace(StorageMode.cloud, country: 'DE');
    final ProviderContainer app = await openApp(
      space,
      userId: 'member',
      country: 'US',
    );

    await app.read(holidayPlaceProvider.notifier).set((
      country: null,
      region: null,
    ));
    await pumpEventQueue();

    expect(app.read(holidayPlaceProvider), (country: null, region: null));
    expect(app.read(defaultCountryProvider), 'US');
  });

  test('a local Space keeps its country on the device', () async {
    final Space space = await createSpace(StorageMode.local);
    final ProviderContainer app = await openApp(space, userId: 'owner');

    await app.read(holidayPlaceProvider.notifier).set((
      country: 'DE',
      region: 'DE-BY',
    ));

    expect(app.read(holidayPlaceProvider), (country: 'DE', region: 'DE-BY'));
    expect((await stored(space.id)).countryCode, isNull);
  });

  for (final (StorageMode storage, bool working) in <(StorageMode, bool)>[
    (StorageMode.local, false),
    (StorageMode.cloud, true),
  ]) {
    test('an own day off is a working day for paydays in a ${storage.name} '
        'Space: $working', () async {
      final Space space = await createSpace(storage, country: 'DE');
      final ProviderContainer app = await openApp(space, userId: 'owner');
      await app.read(repositoriesProvider).customDays.add(date: ownDayOff);

      expect(await isWorkingDay(app, ownDayOff), working);
      final ResolvedCalendar shown = await app.read(
        calendarForYearProvider(ownDayOff.year).future,
      );
      expect(shown.calendar.isDayOff(ownDayOff), isTrue);
    });
  }

  test('holidays reach as far as the periods asked for', () async {
    final Space space = await createSpace(StorageMode.local);
    final ProviderContainer app = await openApp(
      space,
      userId: 'owner',
      country: 'DE',
    );
    expect(await isWorkingDay(app, labourDay2030), isTrue);

    app.read(periodReachProvider.notifier).reach(labourDay2030);

    expect(await isWorkingDay(app, labourDay2030), isFalse);
  });
}

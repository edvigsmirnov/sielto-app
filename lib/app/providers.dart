import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/analytics_repository.dart';
import 'package:sielto/core/db/repositories/budget_period_repository.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/db/repositories/category_repository.dart';
import 'package:sielto/core/db/repositories/holiday_repository.dart';
import 'package:sielto/core/db/repositories/income_repository.dart';
import 'package:sielto/core/db/repositories/payment_repository.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/holiday_service.dart';
import 'package:sielto/features/periods/period_service.dart';
import 'package:sielto/features/periods/released_pins.dart';

/// Overridden at startup once the database is open.
final Provider<AppDatabase> databaseProvider = Provider<AppDatabase>(
  (Ref ref) => throw StateError('databaseProvider was not overridden'),
);

/// Every repository. The clock is UTC: repositories only stamp writes. "Today"
/// comes from [spaceClockProvider].
class Repositories {
  Repositories({
    required this.db,
    required SpaceClock clock,
    required String userId,
  }) : spaces = SpaceRepository(db: db, clock: clock),
       payments = PaymentRepository(db: db, clock: clock, userId: userId),
       incomes = IncomeRepository(db: db, clock: clock, userId: userId),
       incomeRules = IncomeRuleRepository(db: db, clock: clock, userId: userId),
       periods = BudgetPeriodRepository(db: db, clock: clock, userId: userId),
       holidays = HolidayRepository(db: db, clock: clock),
       customDays = CustomNonWorkingDayRepository(db: db, clock: clock),
       calendar = CalendarRepository(db: db),
       analytics = AnalyticsRepository(db: db),
       backup = BackupService(db: db, clock: clock, userId: userId) {
    categories = CategoryRepository(
      db: db,
      clock: clock,
      userId: userId,
      payments: payments,
    );
  }

  final AppDatabase db;
  final SpaceRepository spaces;
  final PaymentRepository payments;
  final IncomeRepository incomes;
  final IncomeRuleRepository incomeRules;
  final BudgetPeriodRepository periods;

  final HolidayRepository holidays;
  final CustomNonWorkingDayRepository customDays;

  final CalendarRepository calendar;
  final AnalyticsRepository analytics;
  final BackupService backup;

  late final CategoryRepository categories;

  /// A Space with its starter categories and, outside income-driven mode,
  /// its one continuous period.
  Future<Space> createSpace({
    required String title,
    required BudgetMode budgetMode,
    required String ownerId,
    required String timezone,
    required String currencyCode,
    required List<StarterCategory> starters,
  }) => db.transaction(() async {
    final Space space = await spaces.create(
      title: title,
      spaceType: SpaceType.personal,
      budgetMode: budgetMode,
      ownerId: ownerId,
      timezone: timezone,
      currencyCode: currencyCode,
    );
    await categories.createStarterSet(space.id, starters);
    if (budgetMode != BudgetMode.incomeDriven) {
      await periods.ensureContinuous(
        spaceId: space.id,
        startDate: spaces.clockFor(space).today(),
      );
    }
    return space;
  });
}

final Provider<Repositories> repositoriesProvider = Provider<Repositories>(
  (Ref ref) => Repositories(
    db: ref.watch(databaseProvider),
    clock: SpaceClock(timezone: 'UTC'),
    userId: ref.watch(userIdProvider),
  ),
);

final StreamProvider<List<Space>> spaceListProvider =
    StreamProvider<List<Space>>(
      (Ref ref) => ref.watch(repositoriesProvider).spaces.watchAll(),
    );

final StreamProvider<List<Space>> archivedSpacesProvider =
    StreamProvider<List<Space>>(
      (Ref ref) => ref.watch(repositoriesProvider).spaces.watchArchived(),
    );

/// Persisted across launches.
class CurrentSpaceIdController extends Notifier<String?> {
  @override
  String? build() => ref.watch(localSettingsProvider).currentSpaceId;

  Future<void> select(String? spaceId) async {
    await ref.read(localSettingsProvider).setCurrentSpaceId(spaceId);
    state = spaceId;
  }
}

final NotifierProvider<CurrentSpaceIdController, String?>
currentSpaceIdProvider = NotifierProvider<CurrentSpaceIdController, String?>(
  CurrentSpaceIdController.new,
);

/// An unarchived Space by id, or null.
final spaceByIdProvider = Provider.family<Space?, String>(
  (Ref ref, String id) => ref
      .watch(spaceListProvider)
      .value
      ?.where((Space s) => s.id == id)
      .firstOrNull,
);

/// The stored selection, else the only Space, else null: onboarding without
/// Spaces, the chooser with several.
final Provider<AsyncValue<Space?>> resolvedSpaceProvider =
    Provider<AsyncValue<Space?>>((Ref ref) {
      final String? selected = ref.watch(currentSpaceIdProvider);
      return ref.watch(spaceListProvider).whenData((List<Space> spaces) {
        for (final Space space in spaces) {
          if (space.id == selected) return space;
        }
        return spaces.length == 1 ? spaces.single : null;
      });
    });

/// The open Space, or null. Root-level: never scope it with an override.
final Provider<Space?> currentSpaceProvider = Provider<Space?>(
  (Ref ref) => ref.watch(resolvedSpaceProvider).value,
);

/// UTC before a Space exists. Rebuilds when the Space's day turns, so every
/// "today" read through a watch follows it.
final Provider<SpaceClock> spaceClockProvider = Provider<SpaceClock>((Ref ref) {
  final String? timezone = ref.watch(
    currentSpaceProvider.select((Space? s) => s?.timezone),
  );
  final SpaceClock clock = SpaceClock(timezone: timezone ?? 'UTC');
  final CalendarDate today = clock.today();

  final Timer midnight = Timer(
    clock.endOfDayUtc(today).difference(clock.nowUtc()),
    ref.invalidateSelf,
  );
  // The timer does not run while the device sleeps.
  final AppLifecycleListener resume = AppLifecycleListener(
    onResume: () {
      if (clock.today() != today) ref.invalidateSelf();
    },
  );
  ref.onDispose(() {
    midnight.cancel();
    resume.dispose();
  });
  return clock;
});

/// Today in the open Space's timezone.
final Provider<CalendarDate> todayProvider = Provider<CalendarDate>(
  (Ref ref) => ref.watch(spaceClockProvider).today(),
);

final Provider<HolidayService> holidayServiceProvider =
    Provider<HolidayService>((Ref ref) {
      final Repositories repos = ref.watch(repositoriesProvider);
      return HolidayService(
        holidays: repos.holidays,
        customDays: repos.customDays,
      );
    });

final StreamProvider<List<CustomNonWorkingDay>> customNonWorkingDaysProvider =
    StreamProvider<List<CustomNonWorkingDay>>(
      (Ref ref) => ref.watch(repositoriesProvider).customDays.watchAll(),
    );

/// Whose public holidays count in the open Space.
class HolidayPlaceController extends Notifier<HolidayPlace> {
  @override
  HolidayPlace build() {
    final HolidayPlace? stored = ref.watch(
      currentSpaceProvider.select((Space? s) => s?.holidayPlace),
    );
    if (stored != null) return stored;
    return (
      country: ref.watch(defaultCountryProvider),
      region: ref.watch(holidayRegionProvider),
    );
  }

  /// Kept in a cloud Space for all its members, else on this device.
  Future<void> set(HolidayPlace place) async {
    final Space? space = ref.read(currentSpaceProvider);
    if (space != null && space.storageMode == StorageMode.cloud) {
      await ref
          .read(repositoriesProvider)
          .spaces
          .setHolidayPlace(space.id, place);
      return;
    }
    await ref.read(defaultCountryProvider.notifier).set(place.country);
    await ref.read(holidayRegionProvider.notifier).set(place.region);
  }
}

final NotifierProvider<HolidayPlaceController, HolidayPlace>
holidayPlaceProvider = NotifierProvider<HolidayPlaceController, HolidayPlace>(
  HolidayPlaceController.new,
);

/// Working days for income dates, for every year periods reach. The user's own
/// days stay on the device, so a cloud Space leaves them out: its members have
/// to arrive at the same periods.
final FutureProvider<ResolvedCalendar> resolvedCalendarProvider =
    FutureProvider<ResolvedCalendar>((Ref ref) {
      final CalendarDate today = ref.watch(spaceClockProvider).today();
      final CalendarDate horizon = today.addMonths(PeriodService.horizonMonths);
      final CalendarDate? asked = ref.watch(periodReachProvider);
      final int lastYear =
          (asked != null && asked.isAfter(horizon) ? asked : horizon).year;
      final StorageMode? storage = ref.watch(
        currentSpaceProvider.select((Space? s) => s?.storageMode),
      );
      return _resolveCalendar(ref, <int>{
        for (int y = today.year; y <= lastYear; y++) y,
      }, withCustomDays: storage != StorageMode.cloud);
    });

/// The calendar for one year, for browsing outside the materialization years.
/// Type inferred: `flutter_riverpod` does not export `FutureProviderFamily`.
final calendarForYearProvider = FutureProvider.family<ResolvedCalendar, int>(
  (Ref ref, int year) =>
      _resolveCalendar(ref, <int>{year}, withCustomDays: true),
);

Future<ResolvedCalendar> _resolveCalendar(
  Ref ref,
  Set<int> years, {
  required bool withCustomDays,
}) {
  // Watched through the controllers, which notify on change.
  final HolidayPlace place = ref.watch(holidayPlaceProvider);
  final bool consented = ref.watch(holidayConsentProvider) ?? false;
  final bool offline = ref.watch(offlineModeProvider);

  if (withCustomDays) ref.watch(customNonWorkingDaysProvider);

  return ref
      .watch(holidayServiceProvider)
      .resolve(
        countryCode: place.country,
        region: place.region,
        years: years,
        mayFetch: !offline && consented,
        withCustomDays: withCustomDays,
      );
}

/// How far ahead periods and income dates must reach. Null until asked; only
/// moves forward.
class PeriodReachController extends Notifier<CalendarDate?> {
  @override
  CalendarDate? build() {
    ref.watch(currentSpaceIdProvider);
    return null;
  }

  void reach(CalendarDate date) {
    final CalendarDate? current = state;
    if (current == null || date.isAfter(current)) state = date;
  }
}

final NotifierProvider<PeriodReachController, CalendarDate?>
periodReachProvider = NotifierProvider<PeriodReachController, CalendarDate?>(
  PeriodReachController.new,
);

/// Asks for [PeriodService.reachStepMonths] more past [from] when that goes
/// beyond the standing horizon.
void reachPast(WidgetRef ref, CalendarDate from) {
  final CalendarDate wanted = from.addMonths(PeriodService.reachStepMonths);
  final CalendarDate horizon = ref
      .read(todayProvider)
      .addMonths(PeriodService.horizonMonths);
  if (wanted.isAfter(horizon)) {
    ref.read(periodReachProvider.notifier).reach(wanted);
  }
}

/// Periods and income dates on the open Space's working-day calendar.
final FutureProvider<PeriodService> periodServiceProvider =
    FutureProvider<PeriodService>((Ref ref) async {
      final ResolvedCalendar resolved = await ref.watch(
        resolvedCalendarProvider.future,
      );
      return PeriodService(
        repos: ref.watch(repositoriesProvider),
        calendar: resolved.calendar,
        missingHolidayYears: resolved.missingYears,
        onPinsReleased: ref.read(releasedPinsProvider.notifier).post,
      );
    });

/// The calendar of the last recompute of each Space.
final Provider<Map<String, WorkingDayCalendar>> _lastCalendarsProvider =
    Provider<Map<String, WorkingDayCalendar>>(
      (Ref ref) => <String, WorkingDayCalendar>{},
    );

/// Recomputes periods and future occurrences for the open Space.
final FutureProvider<PeriodRefresh> periodRefreshProvider =
    FutureProvider<PeriodRefresh>((Ref ref) async {
      final Space? space = ref.watch(currentSpaceProvider);
      if (space == null) return const PeriodRefresh();
      // The owner's choice becomes the one of all members.
      if (space.storageMode == StorageMode.cloud &&
          space.countryCode == null &&
          space.ownerId == ref.read(userIdProvider)) {
        await ref
            .read(holidayPlaceProvider.notifier)
            .set(ref.read(holidayPlaceProvider));
      }
      final PeriodService service = await ref.watch(
        periodServiceProvider.future,
      );
      final Map<String, WorkingDayCalendar> lastCalendars = ref.read(
        _lastCalendarsProvider,
      );
      final PeriodRefresh result = await service.refresh(
        space,
        ref.watch(spaceClockProvider).today(),
        until: ref.watch(periodReachProvider),
        calendarBefore: lastCalendars[space.id],
      );
      lastCalendars[space.id] = service.calendar;
      return result;
    });

/// Live rows of the open Space. Loading after a switch: one stream per Space
/// keeps the rows of the Space left behind out of the new one's figures.
Provider<AsyncValue<T>> openSpaceRows<T>(
  Stream<T> Function(Repositories repos, String spaceId) watchRows,
) {
  final rowsBySpaceId = StreamProvider.autoDispose.family<T, String>(
    (Ref ref, String spaceId) =>
        watchRows(ref.watch(repositoriesProvider), spaceId),
  );
  return Provider<AsyncValue<T>>((Ref ref) {
    final String? spaceId = ref.watch(
      currentSpaceProvider.select((Space? s) => s?.id),
    );
    if (spaceId == null) return AsyncValue<T>.loading();
    return ref.watch(rowsBySpaceId(spaceId));
  });
}

final Provider<AsyncValue<List<BudgetPeriod>>> spacePeriodsProvider =
    openSpaceRows(
      (Repositories repos, String spaceId) =>
          repos.periods.watchInSpace(spaceId),
    );

/// The open Space. Throws when none is open.
extension CurrentSpaceX on WidgetRef {
  Space get space =>
      watch(currentSpaceProvider) ?? (throw StateError('no Space is open'));
}

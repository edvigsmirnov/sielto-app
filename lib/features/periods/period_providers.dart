import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/holiday_service.dart';
import 'package:sielto/features/periods/period_service.dart';
import 'package:sielto/features/periods/released_pins.dart';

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

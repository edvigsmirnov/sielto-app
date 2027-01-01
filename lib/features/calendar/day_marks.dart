import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/holidays/holiday_source.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/calendar/calendar_data.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/periods/holiday_service.dart';
import 'package:sielto/features/periods/period_providers.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// 1.5x the median of spending days. Null below [minimumSample] spending days.
Decimal? highLoadThreshold(Iterable<Decimal> dailyExpenses) {
  final List<Decimal> spent = <Decimal>[
    for (final Decimal d in dailyExpenses)
      if (d > Decimal.zero) d,
  ]..sort();
  if (spent.length < minimumSample) return null;

  final Decimal median = spent.length.isOdd
      ? spent[spent.length ~/ 2]
      : ((spent[spent.length ~/ 2 - 1] + spent[spent.length ~/ 2]) /
                Decimal.fromInt(2))
            .toDecimal(scaleOnInfinitePrecision: 2);
  return (median * Decimal.parse('1.5')).round(scale: 2);
}

const int minimumSample = 6;

const int loadSampleMonths = 3;

/// Cell decorations beyond the figures.
@immutable
class DayMark {
  const DayMark({
    this.isNonWorking = false,
    this.isHoliday = false,
    this.isUncertainIncome = false,
    this.deadline,
    this.isHighLoad = false,
  });

  static const DayMark none = DayMark();

  /// Weekend, public holiday or user-marked day.
  final bool isNonWorking;

  /// Public holiday or user-marked day, not a plain weekend.
  final bool isHoliday;

  /// Inside an anchor income's `[windowStart, windowEnd]`.
  final bool isUncertainIncome;

  final DeadlineKind? deadline;

  /// See [highLoadThreshold].
  final bool isHighLoad;

  DayMark copyWith({
    bool? isUncertainIncome,
    DeadlineKind? deadline,
    bool? isHighLoad,
  }) => DayMark(
    isNonWorking: isNonWorking,
    isHoliday: isHoliday,
    isUncertainIncome: isUncertainIncome ?? this.isUncertainIncome,
    deadline: deadline ?? this.deadline,
    isHighLoad: isHighLoad ?? this.isHighLoad,
  );
}

enum DeadlineKind { soft, hard }

extension PeriodDeadline on BudgetPeriod {
  DeadlineKind? get deadlineKind => deadlineDate == null
      ? null
      : deadlineIsHard
      ? DeadlineKind.hard
      : DeadlineKind.soft;
}

/// Only days with a decoration are present.
@immutable
class DayMarks {
  const DayMarks(this._marks, {required this.threshold});

  static const DayMarks empty = DayMarks(
    <CalendarDate, DayMark>{},
    threshold: null,
  );

  final Map<CalendarDate, DayMark> _marks;

  /// Null without enough history.
  final Decimal? threshold;

  DayMark operator [](CalendarDate date) => _marks[date] ?? DayMark.none;
}

/// Decorations for [view] around the selected date. Type inferred:
/// `flutter_riverpod` does not export `FutureProviderFamily`.
final dayMarksProvider = FutureProvider.family<DayMarks, CalendarView>((
  Ref ref,
  CalendarView view,
) async {
  final Space? space = ref.watch(currentSpaceProvider);
  // The Year view draws none.
  if (space == null || view == CalendarView.year) return DayMarks.empty;

  final CalendarDate around = ref.watch(selectedDateProvider);
  final ({CalendarDate from, CalendarDate to}) range = rangeOf(view, around);

  // The browsed years, which can be outside the materialization years. A
  // grid at the turn of the year shows days of two.
  final Map<int, WorkingDayCalendar> calendars = <int, WorkingDayCalendar>{
    for (int y = range.from.year; y <= range.to.year; y++)
      y: (await ref.watch(calendarForYearProvider(y).future)).calendar,
  };

  final Map<CalendarDate, DayMark> marks = <CalendarDate, DayMark>{};
  DayMark at(CalendarDate date) => marks[date] ?? DayMark.none;

  for (CalendarDate d = range.from; !d.isAfter(range.to); d = d.addDays(1)) {
    final WorkingDayCalendar calendar = calendars[d.year]!;
    if (!calendar.isNonWorkingDay(d)) continue;
    marks[d] = DayMark(isNonWorking: true, isHoliday: calendar.isDayOff(d));
  }

  final List<BudgetPeriod> periods =
      ref.watch(spacePeriodsProvider).value ?? const <BudgetPeriod>[];
  for (final BudgetPeriod p in periods) {
    final CalendarDate? start = p.windowStart;
    final CalendarDate? end = p.windowEnd;
    // A one-day window is certain.
    if (start != null && end != null && start != end) {
      for (CalendarDate d = start; !d.isAfter(end); d = d.addDays(1)) {
        if (d.isBefore(range.from) || d.isAfter(range.to)) continue;
        marks[d] = at(d).copyWith(isUncertainIncome: true);
      }
    }

    final CalendarDate? deadline = p.deadlineDate;
    if (deadline != null) {
      marks[deadline] = at(deadline).copyWith(deadline: p.deadlineKind);
    }
  }

  final Decimal? threshold = await ref.watch(highLoadThresholdProvider.future);

  if (threshold != null) {
    final Map<CalendarDate, DayTotals> totals = await ref.watch(
      dailyTotalsProvider(view).future,
    );
    for (final MapEntry<CalendarDate, DayTotals> e in totals.entries) {
      if (e.value.expenses < threshold) continue;
      marks[e.key] = at(e.key).copyWith(isHighLoad: true);
    }
  }

  return DayMarks(marks, threshold: threshold);
});

/// From recent history, not from the range on screen.
final FutureProvider<Decimal?> highLoadThresholdProvider =
    FutureProvider<Decimal?>((Ref ref) async {
      final Space? space = ref.watch(currentSpaceProvider);
      ref.watch(spacePaymentsProvider);
      final CalendarDate today = ref.watch(spaceClockProvider).today();
      if (space == null) return null;
      final Map<CalendarDate, DayTotals> history = await ref
          .watch(repositoriesProvider)
          .calendar
          .dailyTotals(space.id, today.addMonths(-loadSampleMonths), today);
      return highLoadThreshold(history.values.map((DayTotals t) => t.expenses));
    });

/// By the reader's language.
final holidayNamesProvider =
    FutureProvider.family<Map<CalendarDate, List<String>>, String>((
      Ref ref,
      String language,
    ) {
      final String? code = ref.watch(holidayPlaceProvider).country;
      if (code == null) return const <CalendarDate, List<String>>{};
      return const HolidayBundle().namesFor(code, language: language);
    });

/// Null on a working day or plain weekend; else the custom day's title, the
/// holiday names, or the text for a custom day without a title. Empty when
/// unknown.
final dayOffNamesProvider =
    Provider.family<List<String>?, ({CalendarDate day, String language})>((
      Ref ref,
      ({CalendarDate day, String language}) key,
    ) {
      final CalendarDate day = key.day;
      final ResolvedCalendar? resolved = ref
          .watch(calendarForYearProvider(day.year))
          .value;
      if (resolved == null || !resolved.calendar.isDayOff(day)) return null;
      bool isCustom = false;
      for (final CustomNonWorkingDay c
          in ref.watch(customNonWorkingDaysProvider).value ??
              const <CustomNonWorkingDay>[]) {
        if (c.date != day) continue;
        isCustom = true;
        final String? title = c.title?.trim();
        if (title != null && title.isNotEmpty) return <String>[title];
      }
      return ref.watch(holidayNamesProvider(key.language)).value?[day] ??
          <String>[if (isCustom) tr('holidays.ownDay')];
    });

/// The deadline that falls on [day], if any.
final dayDeadlineProvider = Provider.family<DeadlineKind?, CalendarDate>((
  Ref ref,
  CalendarDate day,
) {
  for (final BudgetPeriod p
      in ref.watch(spacePeriodsProvider).value ?? const <BudgetPeriod>[]) {
    if (p.deadlineDate == day) return p.deadlineKind;
  }
  return null;
});

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:meta/meta.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/freeze_guard.dart';
import 'package:sielto/core/db/repositories/deadline_guard.dart';
import 'package:sielto/core/db/synced_repository.dart';
import 'package:sielto/domain/period/freeze.dart';
import 'package:sielto/domain/period/period_materializer.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/period_choice.dart';
import 'package:sielto/features/periods/schedule_mapping.dart';

@immutable
class PeriodRefresh {
  const PeriodRefresh({
    this.periodsCreated = 0,
    this.periodsUpdated = 0,
    this.incomesMaterialized = 0,
    this.reboundToAuto = 0,
  });

  final int periodsCreated;
  final int periodsUpdated;
  final int incomesMaterialized;

  /// Pinned payments whose period merged away and fell back to `auto`.
  final int reboundToAuto;

  bool get isEmpty =>
      periodsCreated == 0 &&
      periodsUpdated == 0 &&
      incomesMaterialized == 0 &&
      reboundToAuto == 0;
}

/// Periods whose last day has passed are never recomputed; the others update in
/// place; received incomes never move.
class PeriodService {
  PeriodService({
    required this.repos,
    required this.calendar,
    this.missingHolidayYears = const <int>{},
    this.onPinsReleased,
  });

  final Repositories repos;

  /// Weekends, holidays and custom days, already merged.
  final WorkingDayCalendar calendar;

  /// Periods anchored in these years get `holiday_data_incomplete`.
  final Set<int> missingHolidayYears;

  /// Gets the titles of pinned payments whose period is gone.
  final void Function(List<String> titles)? onPinsReleased;

  /// How far ahead periods and regular income dates always reach, in months.
  static const int horizonMonths = 24;

  /// Furthest [refresh] may be asked to reach, in months from today.
  static const int maxReachMonths = 120;

  /// Months added per request.
  static const int reachStepMonths = 12;

  /// Reaches [horizonMonths] ahead, or to [until] within [maxReachMonths],
  /// never less far than existing periods. With [calendarBefore], the calendar
  /// of the last refresh, income dates still on their day in it move along.
  Future<PeriodRefresh> refresh(
    Space space,
    CalendarDate today, {
    CalendarDate? until,
    WorkingDayCalendar? calendarBefore,
  }) async {
    CalendarDate reach = today.addMonths(horizonMonths);
    if (until != null && until.isAfter(reach)) reach = until;
    final CalendarDate cap = today.addMonths(maxReachMonths);
    if (reach.isAfter(cap)) reach = cap;

    final List<IncomeRecurrenceRule> rules = await repos.incomeRules.inSpace(
      space.id,
    );
    // No periods: regular incomes only get their dates.
    if (space.budgetMode != BudgetMode.incomeDriven) {
      if (rules.isEmpty) return const PeriodRefresh();
      return PeriodRefresh(
        incomesMaterialized: await repos.db.transaction(
          () => _materializeIncomes(
            space: space,
            rules: rules,
            from: today,
            horizonEnd: reach,
            calendarBefore: calendarBefore,
          ),
        ),
      );
    }

    final List<AnchorSchedule> anchors = <AnchorSchedule>[
      for (final IncomeRecurrenceRule rule in rules)
        if (rule.isAnchor)
          if (scheduleOf(rule) case final IncomeSchedule schedule)
            AnchorSchedule(ruleId: rule.id, schedule: schedule),
    ];
    if (anchors.isEmpty) return const PeriodRefresh();

    for (final BudgetPeriod p in await repos.periods.incomeDrivenIn(space.id)) {
      if (p.startDate.isAfter(reach)) reach = p.startDate;
    }
    int count = PeriodMaterializer.horizonPeriods;
    List<MaterializedPeriod> computed;
    while (true) {
      computed = PeriodMaterializer.materialize(
        anchors: anchors,
        from: today,
        calendar: calendar,
        count: count,
      );
      if (computed.length < count || !computed.last.startDate.isBefore(reach)) {
        break;
      }
      count += PeriodMaterializer.horizonPeriods;
    }
    while (computed.length > 1 && computed.last.startDate.isAfter(reach)) {
      computed.removeLast();
    }

    // One transaction, so dependent streams emit once.
    final ({
      ({int created, int removed, int updated}) periods,
      int materialized,
      List<String> released,
    })
    result = await repos.db.transaction(() async {
      final Map<String, CalendarDate> startsBefore = <String, CalendarDate>{
        for (final BudgetPeriod p in await repos.periods.incomeDrivenIn(
          space.id,
        ))
          p.id: p.startDate,
      };
      final ({int created, int removed, int updated}) periods =
          await _syncPeriods(
            space: space,
            computed: computed,
            today: today,
            settled: await _settledAnchors(space, computed),
          );
      final ({CalendarDate from, CalendarDate? horizonEnd}) window =
          await _occurrenceWindow(space, today);
      final int materialized = await _materializeIncomes(
        space: space,
        rules: rules,
        from: window.from,
        horizonEnd: window.horizonEnd,
        calendarBefore: calendarBefore,
      );
      final List<String> released = await _bindRecords(space, startsBefore);
      return (periods: periods, materialized: materialized, released: released);
    });
    if (result.released.isNotEmpty) onPinsReleased?.call(result.released);
    return PeriodRefresh(
      periodsCreated: result.periods.created,
      periodsUpdated: result.periods.updated,
      incomesMaterialized: result.materialized,
      reboundToAuto: result.released.length,
    );
  }

  /// Receipt date of each period's anchor, where confirmed, by period id. An
  /// early one becomes that period's start; later periods keep their scheduled
  /// dates. The schedule month ties an income to its period: the period that
  /// holds its date changes with the starts decided here.
  Future<Map<String, CalendarDate>> _settledAnchors(
    Space space,
    List<MaterializedPeriod> computed,
  ) async {
    final Map<String, CalendarDate> received = <String, CalendarDate>{
      for (final Income income in await repos.incomes.inSpace(space.id))
        if (income.isPaid) income.id: income.actualDate ?? income.expectedDate,
    };

    final Map<String, CalendarDate> byPeriod = <String, CalendarDate>{};
    for (final MaterializedPeriod period in computed) {
      final String periodId = periodSlotId(space.id, period);
      for (final ({String ruleId, String month}) anchor in period.anchors) {
        final CalendarDate? actual =
            received[SyncedRepository.incomeSlotId(
              anchor.ruleId,
              anchor.month,
            )];
        if (actual == null) continue;
        // Merged anchors: the earliest arrival wins.
        final CalendarDate? held = byPeriod[periodId];
        if (held == null || actual.isBefore(held)) byPeriod[periodId] = actual;
      }
    }
    return byPeriod;
  }

  Future<({int created, int updated, int removed})> _syncPeriods({
    required Space space,
    required List<MaterializedPeriod> computed,
    required CalendarDate today,
    Map<String, CalendarDate> settled = const <String, CalendarDate>{},
  }) async {
    final List<BudgetPeriod> existing = await repos.periods.incomeDrivenIn(
      space.id,
    );
    bool hasEnded(BudgetPeriod p) =>
        p.endDate != null && p.endDate!.isBefore(today);

    final CalendarDate? endedThrough = existing
        .where(hasEnded)
        .map((BudgetPeriod p) => p.endDate!)
        .fold<CalendarDate?>(
          null,
          (CalendarDate? a, CalendarDate b) =>
              a == null || a.isBefore(b) ? b : a,
        );

    final Map<String, BudgetPeriod> alive = <String, BudgetPeriod>{
      for (final BudgetPeriod p in existing) p.id: p,
    };
    // Up to the last ended one, the slots are history. One of them without a
    // row stays without: a new schedule put it there.
    final int history = computed.lastIndexWhere((MaterializedPeriod p) {
      final BudgetPeriod? row = alive[periodSlotId(space.id, p)];
      return row != null && hasEnded(row);
    });
    final List<MaterializedPeriod> open = computed.sublist(history + 1);
    if (open.isEmpty) return (created: 0, updated: 0, removed: 0);
    final List<String> ids = <String>[
      for (final MaterializedPeriod p in open) periodSlotId(space.id, p),
    ];

    final List<CalendarDate> starts = <CalendarDate>[];
    for (int i = 0; i < open.length; i++) {
      final BudgetPeriod? row = alive[ids[i]];
      CalendarDate start = _startOf(
        open[i],
        received: settled[ids[i]],
        after: _later(starts.lastOrNull, endedThrough),
      );
      // A running period keeps following the ended one when its salary moves.
      if (i == 0 &&
          row != null &&
          !row.startDate.isAfter(today) &&
          endedThrough != null &&
          !start.isAfter(today)) {
        start = endedThrough.addDays(1);
      }
      starts.add(start);
    }
    // An early receipt can end the first slot before today. Without a period
    // to follow, it would invent a past one.
    while (endedThrough == null &&
        alive[ids.first] == null &&
        open.length > 1 &&
        !starts[1].isAfter(today)) {
      open.removeAt(0);
      ids.removeAt(0);
      starts.removeAt(0);
    }

    int created = 0;
    int updated = 0;

    for (int i = 0; i < open.length; i++) {
      final MaterializedPeriod period = open[i];
      final CalendarDate start = starts[i];
      final CalendarDate? end = i + 1 < open.length
          ? starts[i + 1].addDays(-1)
          : period.endDate;
      final bool moved = start != period.anchorDate;
      // A confirmed receipt collapses the window onto its day.
      final CalendarDate windowStart = moved ? start : period.windowStart;
      final CalendarDate windowEnd = moved ? start : period.windowEnd;
      final bool incomplete = !moved && _incomplete(period);

      final BudgetPeriod? row = await repos.periods.anyById(ids[i]);
      if (row == null) {
        await repos.periods.createIncomeDriven(
          id: ids[i],
          generated: true,
          spaceId: space.id,
          startDate: start,
          // The last period has no successor yet.
          endDate: end ?? start,
          anchorDate: start,
          windowStart: windowStart,
          windowEnd: windowEnd,
          holidayDataIncomplete: incomplete,
        );
        created++;
        continue;
      }
      if (row.isDeleted) await repos.periods.restore(row.id);
      if (row.isDeleted ||
          row.startDate != start ||
          row.endDate != end ||
          row.anchorDate != start ||
          row.windowStart != windowStart ||
          row.windowEnd != windowEnd ||
          row.holidayDataIncomplete != incomplete) {
        await repos.periods.updateBoundaries(
          row.id,
          startDate: start,
          endDate: end,
          anchorDate: start,
          windowStart: windowStart,
          windowEnd: windowEnd,
          holidayDataIncomplete: incomplete,
        );
        updated++;
      }
    }

    final BudgetPeriod? running = await _reachUpTo(
      starts.first,
      space: space,
      before: existing
          .where((BudgetPeriod p) => p.startDate.isBefore(starts.first))
          .where((BudgetPeriod p) => !p.startDate.isAfter(today))
          .where((BudgetPeriod p) => !ids.contains(p.id))
          .lastOrNull,
      today: today,
    );
    if (running != null) {
      final BudgetPeriod? old = alive[running.id];
      if (old == null) {
        created++;
      } else if (old.endDate != running.endDate) {
        updated++;
      }
    }

    // Open rows no slot asked for: anchors merged or a rule was removed.
    int removed = 0;
    for (final BudgetPeriod p in existing) {
      if (hasEnded(p) || ids.contains(p.id) || p.id == running?.id) continue;
      await repos.periods.softDelete(p.id);
      removed++;
    }

    return (created: created, updated: updated, removed: removed);
  }

  /// The scheduled date, or the day an early income was [received], but always
  /// later than [after]: no period may end before it starts.
  static CalendarDate _startOf(
    MaterializedPeriod period, {
    required CalendarDate? received,
    required CalendarDate? after,
  }) {
    final CalendarDate scheduled = period.anchorDate;
    final CalendarDate start = received != null && received.isBefore(scheduled)
        ? received
        : scheduled;
    return after != null && !start.isAfter(after) ? after.addDays(1) : start;
  }

  static CalendarDate? _later(CalendarDate? a, CalendarDate? b) {
    if (a == null || b == null) return a ?? b;
    return a.isAfter(b) ? a : b;
  }

  /// Leaves no gap between [before], the last period no slot covers, and
  /// [firstStart]: a changed schedule renumbers or moves the slots. A running
  /// [before] ends there. An ended one keeps its dates, and the days left get a
  /// period of their own. Returns the period that ends at [firstStart].
  Future<BudgetPeriod?> _reachUpTo(
    CalendarDate firstStart, {
    required Space space,
    required BudgetPeriod? before,
    required CalendarDate today,
  }) async {
    final CalendarDate? oldEnd = before?.endDate;
    if (before == null || oldEnd == null) return null;
    final CalendarDate end = firstStart.addDays(-1);

    if (!oldEnd.isBefore(today)) {
      if (oldEnd != end) {
        await repos.periods.updateBoundaries(
          before.id,
          startDate: before.startDate,
          endDate: end,
          anchorDate: before.anchorDate ?? before.startDate,
          windowStart: before.windowStart ?? before.startDate,
          windowEnd: before.windowEnd ?? before.startDate,
          holidayDataIncomplete: before.holidayDataIncomplete,
        );
      }
      return repos.periods.anyById(before.id);
    }

    if (!firstStart.isAfter(today)) return null;
    final CalendarDate start = oldEnd.addDays(1);
    final String id = SyncedRepository.slotId(
      'period:${space.id}:after:${before.id}',
    );
    if (await repos.periods.anyById(id) == null) {
      return repos.periods.createIncomeDriven(
        id: id,
        generated: true,
        spaceId: space.id,
        startDate: start,
        endDate: end,
        anchorDate: start,
      );
    }
    await repos.periods.restore(id);
    await repos.periods.updateBoundaries(
      id,
      startDate: start,
      endDate: end,
      anchorDate: start,
      windowStart: start,
      windowEnd: start,
      holidayDataIncomplete: false,
    );
    return repos.periods.anyById(id);
  }

  /// Whether the window was computed without that year's holidays.
  bool _incomplete(MaterializedPeriod period) =>
      missingHolidayYears.contains(period.anchorDate.year);

  /// From the current cycle's start to the last boundary.
  Future<({CalendarDate from, CalendarDate? horizonEnd})> _occurrenceWindow(
    Space space,
    CalendarDate today,
  ) async {
    final List<BudgetPeriod> boundaries = await repos.periods.incomeDrivenIn(
      space.id,
    );
    return (
      from: periodsAround(boundaries, today).current?.startDate ?? today,
      horizonEnd: boundaries.isEmpty ? null : boundaries.last.endDate,
    );
  }

  /// The scheduled date of every month that [dates] can belong to, by the id of
  /// its income. A date can be moved by hand up to a year away from its month.
  Map<String, CalendarDate> _datesOfMonths(
    IncomeRecurrenceRule rule,
    IncomeSchedule schedule,
    Iterable<CalendarDate> dates,
  ) {
    if (dates.isEmpty) return const <String, CalendarDate>{};
    final CalendarDate first = dates.reduce(
      (CalendarDate a, CalendarDate b) => a.isBefore(b) ? a : b,
    );
    final CalendarDate last = dates.reduce(
      (CalendarDate a, CalendarDate b) => a.isAfter(b) ? a : b,
    );
    final CalendarDate end = last.addMonths(12);
    return <String, CalendarDate>{
      for (
        CalendarDate month = first.addMonths(-12);
        !month.isAfter(end);
        month = month.addMonths(1)
      )
        incomeSlotId(rule.id, month.year, month.month): schedule
            .resolveFor(month.year, month.month, calendar: calendar)
            .anchorDate,
    };
  }

  /// Scheduled dates within the window, never before the rule was created
  /// nor after a hard [deadline].
  List<({String id, CalendarDate date})> _scheduledDates(
    Space space,
    IncomeRecurrenceRule rule,
    IncomeSchedule schedule, {
    required CalendarDate from,
    required CalendarDate? horizonEnd,
    required CalendarDate? deadline,
    WorkingDayCalendar? calendar,
  }) {
    final CalendarDate ruleStart = repos.spaces
        .clockFor(space)
        .dateOf(rule.createdAt);
    final CalendarDate floor = ruleStart.isAfter(from) ? ruleStart : from;

    final List<({String id, CalendarDate date})> dates =
        <({String id, CalendarDate date})>[];
    int year = floor.year;
    int month = floor.month;
    final int months = horizonEnd == null
        ? horizonMonths
        : (horizonEnd.year - year) * 12 + horizonEnd.month - month + 1;
    for (int i = 0; i < months; i++) {
      final CalendarDate date = schedule
          .resolveFor(year, month, calendar: calendar ?? this.calendar)
          .anchorDate;
      if ((horizonEnd == null || !date.isAfter(horizonEnd)) &&
          (deadline == null || !date.isAfter(deadline)) &&
          !date.isBefore(floor)) {
        dates.add((id: incomeSlotId(rule.id, year, month), date: date));
      }
      month++;
      if (month == 13) {
        month = 1;
        year++;
      }
    }
    return dates;
  }

  /// Fills missing occurrences; existing ones keep their edits. An expected
  /// one that nobody moved by hand follows the calendar.
  Future<int> _materializeIncomes({
    required Space space,
    required List<IncomeRecurrenceRule> rules,
    required CalendarDate from,
    required CalendarDate? horizonEnd,
    required WorkingDayCalendar? calendarBefore,
  }) async {
    final CalendarDate? deadline = await _hardDeadline(space);
    int written = 0;
    for (final IncomeRecurrenceRule rule in rules) {
      final IncomeSchedule? schedule = scheduleOf(rule);
      if (schedule == null) continue;

      List<({String id, CalendarDate date})> datesOn(
        WorkingDayCalendar? calendar,
      ) => _scheduledDates(
        space,
        rule,
        schedule,
        from: from,
        horizonEnd: horizonEnd,
        deadline: deadline,
        calendar: calendar,
      );
      final Map<String, CalendarDate> datesBefore = <String, CalendarDate>{
        if (calendarBefore != null)
          for (final ({String id, CalendarDate date}) slot in datesOn(
            calendarBefore,
          ))
            slot.id: slot.date,
      };
      // A moved or deleted date still holds its month.
      final Map<String, Income> filled = <String, Income>{
        for (final Income i in await repos.incomes.occurrencesWithDeleted(
          rule.id,
        ))
          i.id: i,
      };
      for (final ({String id, CalendarDate date}) slot in datesOn(calendar)) {
        final Income? row = filled[slot.id];
        if (row != null) {
          final bool isOnSchedule =
              row.clientEditedAt == SyncedRepository.generated ||
              row.expectedDate == datesBefore[slot.id];
          if (isOnSchedule &&
              row.expectedDate != slot.date &&
              !row.isPaid &&
              !row.isDeleted &&
              await repos.incomes.freezeStateOf(row) != FreezeState.frozen) {
            await repos.incomes.followCalendar(row.id, slot.date);
          }
          continue;
        }
        await repos.incomes.create(
          id: slot.id,
          generated: true,
          spaceId: space.id,
          title: rule.title,
          expectedDate: slot.date,
          amount: rule.amount,
          recurrenceRuleId: rule.id,
        );
        written++;
      }
    }
    return written;
  }

  Future<CalendarDate?> _hardDeadline(Space space) =>
      DeadlineGuard(periods: repos.periods).hardDeadline(space.id);

  /// The latest date of [schedule] on or before [today].
  CalendarDate lastDateOf(IncomeSchedule schedule, CalendarDate today) {
    final CalendarDate here = schedule
        .resolveFor(today.year, today.month, calendar: calendar)
        .anchorDate;
    if (!here.isAfter(today)) return here;
    final CalendarDate before = today.addMonths(-1);
    return schedule
        .resolveFor(before.year, before.month, calendar: calendar)
        .anchorDate;
  }

  /// Saves a regular income, all or nothing. The first one of an
  /// income-driven Space is an anchor whatever [isAnchor] says. [pastFrom]
  /// also adds its dates from there on, as [backfill] does.
  Future<void> addRegularIncome(
    Space space, {
    required String title,
    required Decimal? amount,
    required IncomeSchedule schedule,
    required bool isAnchor,
    required CalendarDate today,
    CalendarDate? pastFrom,
    bool currentReceived = false,
  }) => repos.db.transaction(() async {
    IncomeRecurrenceRule rule = await repos.incomeRules.createFirstAsAnchor(
      spaceId: space.id,
      mode: space.budgetMode,
      title: title,
      amount: amount,
      schedule: schedule,
    );
    if (isAnchor && !rule.isAnchor) {
      await repos.incomeRules.setAnchor(
        rule.id,
        isAnchor: true,
        mode: space.budgetMode,
      );
      rule = rule.copyWith(isAnchor: true);
    }
    if (pastFrom == null) return;
    await backfill(
      space,
      rule,
      from: pastFrom,
      today: today,
      currentReceived: currentReceived,
    );
  });

  /// Saves a regular income's form over [before], all or nothing. A new title
  /// or amount reaches the dates from [today] on; [isRescheduled] moves them to
  /// the new schedule.
  Future<void> editRegularIncome(
    Space space,
    IncomeRecurrenceRule before, {
    required String title,
    required Decimal? amount,
    required IncomeSchedule schedule,
    required bool isRescheduled,
    required CalendarDate today,
  }) => repos.db.transaction(() async {
    await repos.incomeRules.updateRule(
      before.id,
      title: title,
      amount: amount,
      schedule: schedule,
    );
    if (title != before.title) {
      await repos.incomes.renameFuture(before, title, from: today);
    }
    if (amount != before.amount) {
      await repos.incomes.updateFutureAmounts(before.id, amount, from: today);
    }
    if (isRescheduled) await regenerate(space, before.id, today);
  });

  /// Adds [rule]'s dates from [from] through [today], received before the
  /// current period; an anchor also gets the periods they started. A period
  /// already closed takes none.
  Future<void> backfill(
    Space space,
    IncomeRecurrenceRule rule, {
    required CalendarDate from,
    required CalendarDate today,
    required bool currentReceived,
  }) async {
    final IncomeSchedule? schedule = scheduleOf(rule);
    if (schedule == null || space.budgetMode != BudgetMode.incomeDriven) {
      return;
    }
    await refresh(space, today);
    final CalendarDate currentStart = (await _occurrenceWindow(
      space,
      today,
    )).from;

    await repos.db.transaction(() async {
      // Before the periods below: those are closed from the start, and a
      // closed period takes no new entry.
      await _backfillIncomes(
        space,
        rule,
        schedule,
        from: from,
        today: today,
        currentStart: currentStart,
        currentReceived: currentReceived,
      );
      if (rule.isAnchor && from.isBefore(currentStart)) {
        final List<BudgetPeriod> existing = await repos.periods.incomeDrivenIn(
          space.id,
        );
        final List<MaterializedPeriod> past = PeriodMaterializer.materialize(
          anchors: <AnchorSchedule>[
            AnchorSchedule(ruleId: rule.id, schedule: schedule),
          ],
          from: from,
          calendar: calendar,
          count:
              (currentStart.year - from.year) * 12 +
              currentStart.month -
              from.month +
              2,
        );
        for (int i = 0; i < past.length; i++) {
          final MaterializedPeriod period = past[i];
          if (!period.startDate.isBefore(currentStart)) break;
          if (period.startDate.isBefore(from)) continue;
          final CalendarDate next = i + 1 < past.length
              ? past[i + 1].startDate
              : currentStart;
          final CalendarDate end =
              (next.isBefore(currentStart) ? next : currentStart).addDays(-1);
          final bool taken = existing.any(
            (BudgetPeriod p) =>
                !p.startDate.isAfter(end) &&
                (p.endDate == null || !p.endDate!.isBefore(period.startDate)),
          );
          final String id = periodSlotId(space.id, period);
          if (taken || await repos.periods.anyById(id) != null) continue;
          await repos.periods.createIncomeDriven(
            id: id,
            generated: true,
            spaceId: space.id,
            startDate: period.startDate,
            endDate: end,
            anchorDate: period.anchorDate,
            windowStart: period.windowStart,
            windowEnd: period.windowEnd,
            holidayDataIncomplete: _incomplete(period),
          );
        }
      }
    });
    await refresh(space, today);
  }

  /// The dates of [backfill], without those in a period already closed.
  Future<void> _backfillIncomes(
    Space space,
    IncomeRecurrenceRule rule,
    IncomeSchedule schedule, {
    required CalendarDate from,
    required CalendarDate today,
    required CalendarDate currentStart,
    required bool currentReceived,
  }) async {
    final Map<String, Income> filled = <String, Income>{
      for (final Income i in await repos.incomes.occurrencesWithDeleted(
        rule.id,
      ))
        i.id: i,
    };
    CalendarDate month = CalendarDate(from.year, from.month, 1);
    while (!month.isAfter(today)) {
      final String id = incomeSlotId(rule.id, month.year, month.month);
      final CalendarDate date = schedule
          .resolveFor(month.year, month.month, calendar: calendar)
          .anchorDate;
      month = month.addMonths(1);
      if (date.isBefore(from) || date.isAfter(today)) continue;
      final Income? row = filled[id];
      if (row != null) {
        if (!date.isBefore(currentStart) &&
            currentReceived &&
            !row.isDeleted &&
            !row.isPaid &&
            row.amount != null) {
          await repos.incomes.markReceived(row.id);
        }
        continue;
      }
      try {
        await repos.incomes.create(
          id: id,
          spaceId: space.id,
          title: rule.title,
          expectedDate: date,
          amount: rule.amount,
          recurrenceRuleId: rule.id,
          isPaid:
              rule.amount != null &&
              (date.isBefore(currentStart) || currentReceived),
        );
      } on PeriodFrozen {
        continue;
      }
    }
  }

  /// Resets the unreceived occurrences from the running period on to the
  /// schedule. Returns the number of rows changed.
  Future<int> regenerate(Space space, String ruleId, CalendarDate today) async {
    final IncomeRecurrenceRule? rule = await repos.incomeRules.byId(ruleId);
    final IncomeSchedule? schedule = rule == null ? null : scheduleOf(rule);
    if (rule == null || schedule == null) return 0;

    await refresh(space, today);

    final int changed = await repos.db.transaction(() async {
      final CalendarDate from = (await _occurrenceWindow(space, today)).from;
      final CalendarDate? deadline = await _hardDeadline(space);
      final List<Income> rows = await repos.incomes.occurrencesWithDeleted(
        ruleId,
      );
      final Map<String, CalendarDate> scheduled = _datesOfMonths(
        rule,
        schedule,
        rows.map((Income row) => row.expectedDate),
      );

      int changed = 0;
      for (final Income row in rows) {
        if (row.isPaid || row.expectedDate.isBefore(from)) continue;
        if (await repos.incomes.freezeStateOf(row) == FreezeState.frozen) {
          continue;
        }
        CalendarDate? date = scheduled[row.id];
        if (date != null && date.isBefore(from)) {
          // Its new day passed before the running period began. The income is
          // still expected, so it stays in that period.
          if (row.isDeleted) continue;
          date = from;
        }
        if (date == null || (deadline != null && date.isAfter(deadline))) {
          if (!row.isDeleted) {
            await repos.incomes.softDelete(row.id);
            changed++;
          }
          continue;
        }
        if (!row.isDeleted &&
            row.expectedDate == date &&
            row.title == rule.title &&
            row.amount == rule.amount) {
          continue;
        }
        if (row.isDeleted) await repos.incomes.restore(row.id);
        await repos.incomes.update(
          row.id,
          title: Value<String>(rule.title),
          amount: Value<Decimal?>(rule.amount),
          expectedDate: Value<CalendarDate>(date),
        );
        changed++;
      }
      return changed;
    });

    // Fills the remaining dates and binds the rows.
    final PeriodRefresh after = await refresh(space, today);
    return changed + after.incomesMaterialized;
  }

  /// Binds records to periods by date. A pin follows its period to the slot
  /// that has its start in [startsBefore]: a new or removed anchor renumbers
  /// the slots. A pin whose slot went to another salary's period is released.
  /// Returns the titles of the pinned payments that fell back to `auto`.
  Future<List<String>> _bindRecords(
    Space space,
    Map<String, CalendarDate> startsBefore,
  ) async {
    final List<BudgetPeriod> periods = await repos.periods.incomeDrivenIn(
      space.id,
    );
    if (periods.isEmpty) return const <String>[];

    String? periodFor(CalendarDate date) =>
        periodsAround(periods, date).current?.id;

    for (final Payment payment in await repos.payments.autoAssignedIn(
      space.id,
    )) {
      final String? target = periodFor(payment.dueDate);
      if (target != payment.budgetPeriodId) {
        await repos.payments.rebind(payment.id, target);
      }
    }

    // A pin breaks only when its period is gone.
    final Set<String> live = <String>{
      for (final BudgetPeriod p in periods) p.id,
    };
    final Map<String, String> idByStart = <String, String>{
      for (final BudgetPeriod p in periods) p.startDate.toIso(): p.id,
    };
    final Map<String, String> idByStartBefore = <String, String>{
      for (final MapEntry<String, CalendarDate> e in startsBefore.entries)
        e.value.toIso(): e.key,
    };
    final Set<String> takenOver = <String>{
      for (final BudgetPeriod p in periods)
        if ((idByStartBefore[p.startDate.toIso()] ?? p.id) != p.id) p.id,
    };
    final List<String> released = <String>[];
    for (final Payment payment in await repos.payments.manuallyAssignedIn(
      space.id,
    )) {
      final String? pinned = payment.budgetPeriodId;
      final String? sameStart = idByStart[startsBefore[pinned]?.toIso()];
      if (sameStart != null && sameStart != pinned) {
        await repos.payments.rebind(
          payment.id,
          sameStart,
          assignment: PeriodAssignment.manual,
        );
        continue;
      }
      if (live.contains(pinned) && !takenOver.contains(pinned)) continue;
      await repos.payments.rebind(payment.id, periodFor(payment.dueDate));
      released.add(payment.title);
    }

    for (final Income income in await repos.incomes.inSpace(space.id)) {
      final String? target = periodFor(income.expectedDate);
      if (target != income.budgetPeriodId) {
        await repos.incomes.rebind(income.id, target);
      }
    }

    return released;
  }
}

/// One income-driven period, the same on every device.
String periodSlotId(String spaceId, MaterializedPeriod period) =>
    SyncedRepository.periodSlotId(spaceId, period.slot);

/// One schedule month of one regular income, the same on every device.
String incomeSlotId(String ruleId, int year, int month) =>
    SyncedRepository.incomeSlotId(ruleId, scheduleMonth(year, month));

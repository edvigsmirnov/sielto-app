import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/income_repository.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/period_service.dart';
import 'package:sielto/features/periods/schedule_mapping.dart';

CalendarDate d(String iso) => CalendarDate.parse(iso);
Decimal m(String v) => Decimal.parse(v);

/// Closed periods stay; open ones move in place; received incomes never move.
void main() {
  late AppDatabase db;
  late Repositories repos;
  late PeriodService service;
  late Space space;

  SpaceClock.initialize();
  final SpaceClock clock = SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.utc(2026, 3, 10, 12),
  );
  final CalendarDate today = d('2026-03-10');

  setUp(() async {
    db = inMemoryDatabase();
    repos = Repositories(db: db, clock: clock, userId: 'tester');
    service = PeriodService(
      repos: repos,
      calendar: WorkingDayCalendar.weekendsOnly(),
    );
    space = await repos.spaces.create(
      title: 'Family',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: 'tester',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
  });

  tearDown(() => db.close());

  Future<IncomeRecurrenceRule> anchorOn(
    int day, {
    String title = 'Salary',
    String? amount = '3000',
  }) => repos.incomeRules.create(
    spaceId: space.id,
    title: title,
    schedule: FixedDateSchedule(day),
    amount: amount == null ? null : m(amount),
    isAnchor: true,
  );

  Future<List<BudgetPeriod>> periods() =>
      repos.periods.incomeDrivenIn(space.id);

  group('with no anchor', () {
    test('a Space with no income at all is a valid state', () async {
      final PeriodRefresh result = await service.refresh(space, today);
      expect(result.isEmpty, isTrue);
      expect(await periods(), isEmpty);
    });

    test('a non-anchor rule alone still produces no periods', () async {
      await repos.incomeRules.create(
        spaceId: space.id,
        title: 'Rent from tenants',
        schedule: FixedDateSchedule(5),
        amount: m('400'),
      );
      await service.refresh(space, today);
      expect(await periods(), isEmpty);
    });
  });

  group('materialization', () {
    test('one anchor reaches 24 months ahead', () async {
      await anchorOn(26);
      await service.refresh(space, today);

      final List<BudgetPeriod> rows = await periods();
      expect(rows, hasLength(25));
      expect(rows.first.startDate, d('2026-02-26'));
      expect(rows.first.endDate, d('2026-03-25'));
      expect(rows.last.startDate, d('2028-02-28'));
    });

    test('no request reaches further ahead than ten years', () async {
      await anchorOn(26);
      await service.refresh(space, today, until: d('2050-01-01'));

      expect((await periods()).last.startDate, d('2036-02-26'));
    });

    test('boundaries abut without gaps or overlaps', () async {
      await anchorOn(15);
      await service.refresh(space, today);

      final List<BudgetPeriod> rows = await periods();
      for (int i = 0; i < rows.length - 1; i++) {
        expect(rows[i].endDate!.addDays(1), rows[i + 1].startDate);
      }
    });

    test('two anchors split the month between them', () async {
      await anchorOn(10, title: 'Mine');
      await anchorOn(25, title: 'Partner');
      await service.refresh(space, today);

      final List<String> anchors = (await periods())
          .take(3)
          .map((BudgetPeriod p) => p.anchorDate!.toIso())
          .toList();
      expect(anchors, <String>['2026-03-10', '2026-03-25', '2026-04-10']);
    });

    test('coincident anchors merge into one period', () async {
      await anchorOn(15, title: 'Mine');
      await anchorOn(15, title: 'Partner');
      await service.refresh(space, today);

      final List<BudgetPeriod> rows = await periods();
      for (final BudgetPeriod p in rows) {
        expect(p.startDate.daysUntil(p.endDate!) + 1, greaterThanOrEqualTo(1));
      }
      expect(
        rows.map((BudgetPeriod p) => p.anchorDate!.toIso()).toSet(),
        hasLength(rows.length),
      );
    });

    test('a second refresh is idempotent', () async {
      await anchorOn(26);
      await service.refresh(space, today);
      final List<String> firstIds = (await periods())
          .map((BudgetPeriod p) => p.id)
          .toList();

      await service.refresh(space, today);
      final List<String> secondIds = (await periods())
          .map((BudgetPeriod p) => p.id)
          .toList();

      expect(secondIds, firstIds);
    });
  });

  group('future incomes', () {
    test(
      'each rule materializes its occurrences up to the last boundary',
      () async {
        // Occurrences stop at the last period.
        await anchorOn(26);
        await service.refresh(space, today);

        final List<Income> rows = await repos.incomes.inSpace(space.id);
        final CalendarDate lastBoundary = (await periods()).last.endDate!;
        expect(rows, isNotEmpty);
        // The rule was created today.
        expect(rows.first.expectedDate, d('2026-03-26'));
        expect(
          rows.every((Income i) => !i.expectedDate.isAfter(lastBoundary)),
          isTrue,
        );
        expect(rows.every((Income i) => i.amount == m('3000')), isTrue);
      },
    );

    test('history before the current cycle is not invented', () async {
      // The 1 March occurrence opens the current cycle; earlier ones are not
      // written.
      await anchorOn(1);
      await service.refresh(space, today);

      final List<Income> rows = await repos.incomes.inSpace(space.id);
      expect(
        rows.every((Income i) => !i.expectedDate.isBefore(d('2026-03-01'))),
        isTrue,
      );
    });

    test('a rule written today invents nothing behind it', () async {
      // Rule created on the 10th; the cycle opened on the 2nd, before the rule.
      await anchorOn(1);
      await service.refresh(space, today);

      final List<Income> rows = await repos.incomes.inSpace(space.id);
      expect(
        rows.every((Income i) => !i.expectedDate.isBefore(today)),
        isTrue,
        reason: 'materialized ${rows.map((Income i) => i.expectedDate)}',
      );
    });

    test('a rule that predates its cycle fills that cycle', () async {
      // A rule created before the cycle opened gets its anchor occurrence.
      final IncomeRuleRepository older = IncomeRuleRepository(
        db: db,
        clock: SpaceClock(
          timezone: 'UTC',
          now: () => DateTime.utc(2026, 1, 5, 12),
        ),
        userId: 'tester',
      );
      await older.create(
        spaceId: space.id,
        title: 'Salary',
        schedule: FixedDateSchedule(1),
        amount: m('3000'),
        isAnchor: true,
      );
      await service.refresh(space, today);

      final BudgetPeriod current = (await periods()).firstWhere(
        (BudgetPeriod p) =>
            !p.startDate.isAfter(today) &&
            (p.endDate == null || !p.endDate!.isBefore(today)),
      );
      final List<Income> rows = await repos.incomes.inSpace(space.id);
      expect(
        rows.any((Income i) => i.expectedDate == current.anchorDate),
        isTrue,
        reason:
            'the cycle opened on ${current.anchorDate} with no income row '
            'to say what arrived',
      );
    });

    test('a second refresh adds nothing', () async {
      await anchorOn(26);
      await service.refresh(space, today);
      final int first = (await repos.incomes.inSpace(space.id)).length;

      final PeriodRefresh again = await service.refresh(space, today);
      expect(again.incomesMaterialized, 0);
      expect(await repos.incomes.inSpace(space.id), hasLength(first));
    });

    test('a deleted occurrence stays deleted', () async {
      // Deleted rows count as materialized.
      await anchorOn(26);
      await service.refresh(space, today);
      final List<Income> rows = await repos.incomes.inSpace(space.id);
      final Income dropped = rows.last;

      await repos.incomes.softDelete(dropped.id);
      await service.refresh(space, today);

      final List<Income> after = await repos.incomes.inSpace(space.id);
      expect(
        after.any((Income i) => i.expectedDate == dropped.expectedDate),
        isFalse,
      );
      expect(after, hasLength(rows.length - 1));
    });

    test('an occurrence edited by hand survives a refresh', () async {
      await anchorOn(26);
      await service.refresh(space, today);

      final Income first = (await repos.incomes.inSpace(space.id)).first;
      await repos.incomes.update(first.id, amount: Value<Decimal?>(m('3500')));

      await service.refresh(space, today);
      final Income after = (await repos.incomes.inSpace(space.id))
          .firstWhere((Income i) => i.id == first.id);
      expect(after.amount, m('3500'));
    });

    test('a floating salary materializes with no amount', () async {
      // Unknown, not zero.
      await anchorOn(26, amount: null);
      await service.refresh(space, today);

      final List<Income> rows = await repos.incomes.inSpace(space.id);
      expect(rows, isNotEmpty);
      expect(rows.every((Income i) => i.amount == null), isTrue);
    });

    test('non-anchor rules materialize too', () async {
      await anchorOn(26);
      await repos.incomeRules.create(
        spaceId: space.id,
        title: 'Rent from tenants',
        schedule: FixedDateSchedule(15),
        amount: m('400'),
      );
      await service.refresh(space, today);

      final List<Income> rows = await repos.incomes.inSpace(space.id);
      expect(
        rows.where((Income i) => i.title == 'Rent from tenants'),
        isNotEmpty,
      );
    });

    test('a Flow Space gets the dates from today, with no periods', () async {
      final Space flow = await repos.spaces.create(
        title: 'Freelance',
        spaceType: SpaceType.personal,
        budgetMode: BudgetMode.flow,
        ownerId: 'tester',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      await repos.incomeRules.create(
        spaceId: flow.id,
        title: 'Salary',
        schedule: FixedDateSchedule(15),
        amount: m('3200'),
      );
      await service.refresh(flow, today);

      final List<Income> rows = await repos.incomes.inSpace(flow.id);
      expect(rows.first.expectedDate, d('2026-03-16'));
      expect(rows.every((Income i) => !i.expectedDate.isBefore(today)), isTrue);
      expect(await repos.periods.incomeDrivenIn(flow.id), isEmpty);
    });

    test('a Budget Space skips dates past its hard deadline', () async {
      final Space budget = await repos.spaces.create(
        title: 'Trip',
        spaceType: SpaceType.personal,
        budgetMode: BudgetMode.budget,
        ownerId: 'tester',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      final BudgetPeriod period = await repos.periods.ensureContinuous(
        spaceId: budget.id,
        startDate: today,
      );
      await repos.periods.setDeadline(
        period.id,
        date: d('2026-05-31'),
        isHard: true,
      );
      await repos.incomeRules.create(
        spaceId: budget.id,
        title: 'Allowance',
        schedule: FixedDateSchedule(15),
        amount: m('200'),
      );
      await service.refresh(budget, today);

      final List<Income> rows = await repos.incomes.inSpace(budget.id);
      expect(rows.map((Income i) => i.expectedDate), <CalendarDate>[
        d('2026-03-16'),
        d('2026-04-15'),
        d('2026-05-15'),
      ]);
    });
  });

  group('regenerate', () {
    Future<List<Income>> live() async =>
        (await repos.incomes.inSpace(space.id)).toList()..sort(
          (Income a, Income b) => a.expectedDate.compareTo(b.expectedDate),
        );

    test('lays deleted, edited and moved occurrences out again', () async {
      final IncomeRecurrenceRule rule = await anchorOn(26);
      await service.refresh(space, today);
      final List<Income> before = await live();
      expect(before.length, greaterThanOrEqualTo(4));

      await repos.incomes.softDelete(before[0].id);
      await repos.incomes.update(
        before[1].id,
        amount: Value<Decimal?>(m('3500')),
      );
      await repos.incomes.update(
        before[2].id,
        expectedDate: Value<CalendarDate>(before[2].expectedDate.addDays(1)),
      );
      await repos.incomes.update(
        before[3].id,
        amount: Value<Decimal?>(m('2900')),
        isPaid: const Value<bool>(true),
      );

      final int changed = await service.regenerate(space, rule.id, today);
      expect(changed, greaterThanOrEqualTo(3));

      final List<Income> after = await live();
      expect(
        after.map((Income i) => i.expectedDate).toList(),
        before.map((Income i) => i.expectedDate).toList(),
      );
      expect(after[1].amount, m('3000'));
      expect(after[3].isPaid, isTrue);
      expect(after[3].amount, m('2900'));

      expect(await service.regenerate(space, rule.id, today), 0);
    });

    test('a schedule edited back and forth leaves no gaps', () async {
      final IncomeRecurrenceRule rule = await anchorOn(26);
      await service.refresh(space, today);
      final List<CalendarDate> original = <CalendarDate>[
        for (final Income i in await live()) i.expectedDate,
      ];

      Future<void> moveTo(int day) async {
        await repos.incomeRules.updateRule(
          rule.id,
          title: 'Salary',
          schedule: FixedDateSchedule(day),
          amount: m('3000'),
        );
        await service.regenerate(space, rule.id, today);
      }

      await moveTo(20);
      await moveTo(26);
      expect(<CalendarDate>[
        for (final Income i in await live()) i.expectedDate,
      ], original);
    });

    test(
      'dates past the planned time move along and keep their months',
      () async {
        final IncomeRecurrenceRule rule = await anchorOn(5);
        await service.refresh(space, today, until: d('2030-03-10'));
        List<String> monthsOf(List<Income> rows) => <String>[
          for (final Income i in rows) i.expectedDate.toIso().substring(0, 7),
        ];
        final List<String> months = monthsOf(await live());
        expect(months.last.compareTo('2030-01'), greaterThanOrEqualTo(0));

        await service.editRegularIncome(
          space,
          rule,
          title: rule.title,
          amount: rule.amount,
          schedule: const FixedDateSchedule(8),
          isRescheduled: true,
          today: today,
        );

        final List<Income> after = await live();
        expect(monthsOf(after), months);
        expect(after.first.expectedDate, d('2026-04-08'));
      },
    );

    for (final (String name, int from, String date, int to, String moved)
        in <(String, int, String, int, String)>[
          (
            'an income expected before it was entered',
            3,
            '2026-03-03',
            30,
            '2026-03-30',
          ),
          (
            'an income whose new day lies before the running period',
            20,
            '2026-02-20',
            10,
            '2026-02-16',
          ),
        ]) {
      test('moves $name', () async {
        await anchorOn(15);
        await service.refresh(space, today);
        final IncomeRecurrenceRule rule = await repos.incomeRules.create(
          spaceId: space.id,
          title: 'Bonus',
          schedule: FixedDateSchedule(from),
          amount: m('100'),
          isAnchor: false,
        );
        final CalendarDate expected = d(date);
        final Income income = await repos.incomes.create(
          id: incomeSlotId(rule.id, expected.year, expected.month),
          spaceId: space.id,
          title: rule.title,
          expectedDate: expected,
          amount: rule.amount,
          recurrenceRuleId: rule.id,
        );

        await service.editRegularIncome(
          space,
          rule,
          title: rule.title,
          amount: rule.amount,
          schedule: FixedDateSchedule(to),
          isRescheduled: true,
          today: today,
        );

        expect((await repos.incomes.byId(income.id))?.expectedDate, d(moved));
      });
    }
  });

  test('a new name reaches the dates that were not renamed by hand', () async {
    final IncomeRecurrenceRule rule = await anchorOn(26);
    await service.refresh(space, today);
    final List<Income> before = await repos.incomes.inSpace(space.id);
    await repos.incomes.update(
      before[1].id,
      title: const Value<String>('With a bonus'),
    );

    await service.editRegularIncome(
      space,
      rule,
      title: 'Pension',
      amount: rule.amount,
      schedule: const FixedDateSchedule(26),
      isRescheduled: false,
      today: today,
    );

    expect(
      (await repos.incomes.inSpace(space.id))
          .take(3)
          .map((Income i) => i.title),
      <String>['Pension', 'With a bonus', 'Pension'],
    );
  });

  group('closed periods are history', () {
    test('a period whose end has passed is never rewritten', () async {
      await anchorOn(26);
      await service.refresh(space, today);
      final BudgetPeriod closed = (await periods()).first;

      final CalendarDate later = d('2026-05-10');
      await service.refresh(space, later);

      final BudgetPeriod after = (await repos.periods.inSpace(space.id))
          .firstWhere((BudgetPeriod p) => p.id == closed.id);
      expect(after.startDate, closed.startDate);
      expect(after.endDate, closed.endDate);
    });

    test('open periods move in place, keeping their id', () async {
      await anchorOn(26);
      await service.refresh(space, today);
      final BudgetPeriod current = (await periods()).first;

      await repos.incomeRules.softDelete(
        (await repos.incomeRules.inSpace(space.id)).first.id,
      );
      await anchorOn(20);
      await service.refresh(space, today);

      final BudgetPeriod after = (await periods()).first;
      expect(after.id, current.id, reason: 'the row moved, not replaced');
      expect(after.anchorDate, isNot(current.anchorDate));
    });
  });

  group('the running cycle survives a changed schedule', () {
    Future<List<String>> firstPeriods() async => <String>[
      for (final BudgetPeriod p in (await periods()).take(3))
        '${p.startDate}..${p.endDate}',
    ];

    for (final ({int from, int to, List<String> expected}) c
        in <({int from, int to, List<String> expected})>[
          (
            from: 20,
            to: 4,
            expected: <String>[
              '2026-01-20..2026-02-19',
              '2026-02-20..2026-03-03',
              '2026-03-04..2026-04-05',
            ],
          ),
          (
            from: 9,
            to: 20,
            expected: <String>[
              '2026-02-09..2026-03-08',
              '2026-03-09..2026-03-19',
              '2026-03-20..2026-04-19',
            ],
          ),
        ]) {
      test('a salary moved from day ${c.from} to ${c.to}', () async {
        final IncomeRecurrenceRule rule = await anchorOn(c.from);
        await service.refresh(space, d('2026-02-10'));
        await service.refresh(space, today);
        await repos.incomeRules.updateRule(
          rule.id,
          title: rule.title,
          schedule: FixedDateSchedule(c.to),
          amount: rule.amount,
        );

        await service.refresh(space, today);
        expect(await firstPeriods(), c.expected);
        await service.refresh(space, today);
        expect(await firstPeriods(), c.expected);
      });
    }

    test('a received salary moved later keeps its cycle whole', () async {
      final IncomeRecurrenceRule rule = await anchorOn(9);
      await service.refresh(space, d('2026-02-10'));
      await repos.incomes.create(
        id: incomeSlotId(rule.id, 2026, 3),
        spaceId: space.id,
        title: rule.title,
        expectedDate: d('2026-03-09'),
        amount: rule.amount,
        recurrenceRuleId: rule.id,
        isPaid: true,
      );
      await service.refresh(space, today);
      await repos.incomeRules.updateRule(
        rule.id,
        title: rule.title,
        schedule: const FixedDateSchedule(20),
        amount: rule.amount,
      );

      await service.refresh(space, today);

      expect(await firstPeriods(), <String>[
        '2026-02-09..2026-03-08',
        '2026-03-09..2026-04-19',
        '2026-04-20..2026-05-19',
      ]);
    });

    test('a second salary cuts it short and keeps its payments', () async {
      await anchorOn(20, title: 'Mine');
      final Payment food = await repos.payments.create(
        spaceId: space.id,
        title: 'Food',
        amount: m('10'),
        dueDate: d('2026-02-25'),
        expenseType: ExpenseType.variable,
      );
      await service.refresh(space, today);
      final String running = (await periods()).first.id;
      await anchorOn(4, title: 'Partner');

      await service.refresh(space, today);

      expect(await firstPeriods(), <String>[
        '2026-02-20..2026-03-03',
        '2026-03-04..2026-03-19',
        '2026-03-20..2026-04-05',
      ]);
      expect((await repos.payments.byId(food.id))!.budgetPeriodId, running);
    });
  });

  group('salaries that were deleted leave no hole and no overlap', () {
    Future<void> delete(IncomeRecurrenceRule rule, CalendarDate day) async {
      await repos.incomeRules.deleteRule(
        rule.id,
        mode: space.budgetMode,
        today: day,
      );
      await service.refresh(space, day);
    }

    Future<void> expectWhole(CalendarDate day) async {
      final List<BudgetPeriod> all = await periods();
      for (int i = 1; i < all.length; i++) {
        expect(all[i].startDate, all[i - 1].endDate!.addDays(1));
      }
      expect(all.first.startDate.isAfter(day), isFalse);
    }

    test('when the one left moves to a later day', () async {
      final CalendarDate day = d('2026-04-23');
      final IncomeRecurrenceRule first = await anchorOn(16);
      await service.refresh(space, d('2026-03-20'));
      final IncomeRecurrenceRule second = await repos.incomeRules.create(
        spaceId: space.id,
        title: 'Second',
        schedule: const BoundaryDaysSchedule(BoundaryAnchor.start, 1),
        amount: m('1000'),
        isAnchor: true,
      );
      await service.refresh(space, d('2026-03-20'));
      await service.refresh(space, day);
      await delete(first, day);

      await service.editRegularIncome(
        space,
        second,
        title: second.title,
        amount: second.amount,
        schedule: const FixedDateSchedule(24),
        isRescheduled: true,
        today: day,
      );

      await expectWhole(day);
    });

    test('when one of them had come early', () async {
      final CalendarDate day = d('2026-07-13');
      await anchorOn(21);
      await service.refresh(space, day);
      final IncomeRecurrenceRule early = await repos.incomeRules.create(
        spaceId: space.id,
        title: 'Early',
        schedule: const WeekdayRuleSchedule(
          WeekdayOrdinal.third,
          Weekday.saturday,
        ),
        amount: m('1000'),
        isAnchor: true,
      );
      await service.refresh(space, day);
      final IncomeRecurrenceRule other = await anchorOn(9, title: 'Other');
      await service.refresh(space, day);
      final Income received = (await repos.incomes.occurrencesWithDeleted(
        early.id,
      )).firstWhere((Income i) => i.expectedDate.month == 7);
      await repos.incomes.markReceived(received.id, actualDate: day);
      await service.refresh(space, day);

      await delete(other, day);
      await expectWhole(day);
      await delete(early, day);
      await expectWhole(day);
    });
  });

  group('binding records to periods', () {
    test('an auto payment binds to the period holding its date', () async {
      await anchorOn(26);
      final Payment payment = await repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: m('600'),
        dueDate: d('2026-03-15'),
        expenseType: ExpenseType.mandatory,
      );
      await service.refresh(space, today);

      final Payment after = (await repos.payments.byId(payment.id))!;
      final BudgetPeriod containing = (await periods()).firstWhere(
        (BudgetPeriod p) => p.startDate == d('2026-02-26'),
      );
      expect(after.budgetPeriodId, containing.id);
    });

    test(
      'a payment due on the next anchor belongs to the next period',
      () async {
        // A payment on the anchor date belongs to the new cycle.
        await anchorOn(26);
        final Payment payment = await repos.payments.create(
          spaceId: space.id,
          title: 'Card',
          amount: m('100'),
          dueDate: d('2026-03-26'),
          expenseType: ExpenseType.mandatory,
        );
        await service.refresh(space, today);

        final Payment after = (await repos.payments.byId(payment.id))!;
        final BudgetPeriod next = (await periods()).firstWhere(
          (BudgetPeriod p) => p.startDate == d('2026-03-26'),
        );
        expect(after.budgetPeriodId, next.id);
      },
    );

    test('a manual pin survives a recompute', () async {
      await anchorOn(26);
      await service.refresh(space, today);
      final BudgetPeriod chosen = (await periods()).last;

      final Payment payment = await repos.payments.create(
        spaceId: space.id,
        title: 'Deliberate',
        amount: m('100'),
        dueDate: d('2026-03-15'),
        expenseType: ExpenseType.variable,
      );
      await repos.payments.setPeriod(
        payment.id,
        chosen.id,
        assignment: PeriodAssignment.manual,
      );

      await service.refresh(space, today);
      final Payment after = (await repos.payments.byId(payment.id))!;
      expect(after.budgetPeriodId, chosen.id);
      expect(after.periodAssignment, PeriodAssignment.manual);
    });

    test('filing a record by date is no edit of the user', () async {
      final Payment food = await repos.payments.create(
        spaceId: space.id,
        title: 'Food',
        amount: m('10'),
        dueDate: d('2026-03-12'),
        expenseType: ExpenseType.variable,
      );
      await anchorOn(5);
      final PeriodService later = PeriodService(
        repos: Repositories(
          db: db,
          clock: SpaceClock(
            timezone: 'UTC',
            now: () => DateTime.utc(2026, 3, 11),
          ),
          userId: 'partner',
        ),
        calendar: WorkingDayCalendar.weekendsOnly(),
      );

      await later.refresh(space, d('2026-03-11'));

      final Payment filed = (await repos.payments.byId(food.id))!;
      expect(filed.budgetPeriodId, isNotNull);
      expect(
        (filed.clientEditedAt, filed.lastModifiedBy, filed.syncStatus),
        (food.clientEditedAt, 'tester', SyncStatus.pending),
      );
    });

    test('a pin follows its salary when another one is added', () async {
      await anchorOn(20, title: 'Mine');
      await service.refresh(space, today);
      final BudgetPeriod chosen = (await periods())[1];
      final Payment payment = await repos.payments.create(
        spaceId: space.id,
        title: 'Deliberate',
        amount: m('100'),
        dueDate: d('2026-03-15'),
        expenseType: ExpenseType.variable,
      );
      await repos.payments.setPeriod(
        payment.id,
        chosen.id,
        assignment: PeriodAssignment.manual,
      );
      await anchorOn(4, title: 'Partner');

      await service.refresh(space, today);

      final Payment after = (await repos.payments.byId(payment.id))!;
      final BudgetPeriod? held = await repos.periods.anyById(
        after.budgetPeriodId!,
      );
      expect(held?.startDate, chosen.startDate);
      expect(after.periodAssignment, PeriodAssignment.manual);
    });

    test('a pin to a removed salary is released, not handed over', () async {
      final IncomeRecurrenceRule first = await anchorOn(4, title: 'Partner');
      await anchorOn(20, title: 'Mine');
      await service.refresh(space, today);
      final BudgetPeriod chosen = (await periods()).firstWhere(
        (BudgetPeriod p) => p.startDate == d('2026-05-04'),
      );
      final Payment payment = await repos.payments.create(
        spaceId: space.id,
        title: 'Deliberate',
        amount: m('100'),
        dueDate: d('2026-03-15'),
        expenseType: ExpenseType.variable,
      );
      await repos.payments.setPeriod(
        payment.id,
        chosen.id,
        assignment: PeriodAssignment.manual,
      );
      await repos.incomeRules.setAnchor(
        first.id,
        isAnchor: false,
        mode: space.budgetMode,
      );

      final PeriodRefresh result = await service.refresh(space, today);

      final Payment after = (await repos.payments.byId(payment.id))!;
      expect(after.periodAssignment, PeriodAssignment.auto);
      expect(result.reboundToAuto, 1);
    });

    test('a pin to a vanished period falls back to auto', () async {
      await anchorOn(26);
      await service.refresh(space, today);
      // An open period no schedule month asks for, as after a merge.
      final BudgetPeriod doomed = await repos.periods.createIncomeDriven(
        spaceId: space.id,
        startDate: d('2026-03-10'),
        endDate: d('2026-03-20'),
        anchorDate: d('2026-03-10'),
      );

      final Payment payment = await repos.payments.create(
        spaceId: space.id,
        title: 'Orphan',
        amount: m('100'),
        dueDate: d('2026-03-15'),
        expenseType: ExpenseType.variable,
      );
      await repos.payments.setPeriod(
        payment.id,
        doomed.id,
        assignment: PeriodAssignment.manual,
      );

      final List<String> released = <String>[];
      final PeriodRefresh result = await PeriodService(
        repos: repos,
        calendar: WorkingDayCalendar.weekendsOnly(),
        onPinsReleased: released.addAll,
      ).refresh(space, today);
      final Payment after = (await repos.payments.byId(payment.id))!;
      expect(after.periodAssignment, PeriodAssignment.auto);
      expect(after.budgetPeriodId, isNotNull);
      expect(released, <String>['Orphan']);
      expect(result.reboundToAuto, 1);
    });

    test('incomes bind to their period as well', () async {
      await anchorOn(26);
      await service.refresh(space, today);

      final List<Income> rows = await repos.incomes.inSpace(space.id);
      expect(rows.every((Income i) => i.budgetPeriodId != null), isTrue);
    });
  });

  group('incomplete holiday data', () {
    // Flagged per period, by its anchor's year.
    PeriodService serviceMissing(Set<int> years) => PeriodService(
      repos: repos,
      calendar: WorkingDayCalendar.weekendsOnly(),
      missingHolidayYears: years,
    );

    test('a period anchored in a missing year is flagged', () async {
      await anchorOn(5);
      await serviceMissing(<int>{today.year, today.year + 1, today.year + 2})
          .refresh(space, today);
      expect(
        (await periods()).every((BudgetPeriod p) => p.holidayDataIncomplete),
        isTrue,
      );
    });

    test('a period anchored in a known year is not', () async {
      await anchorOn(5);
      await service.refresh(space, today);
      expect(
        (await periods()).any((BudgetPeriod p) => p.holidayDataIncomplete),
        isFalse,
      );
    });

    test('the flag clears when the data arrives', () async {
      await anchorOn(5);
      await serviceMissing(<int>{today.year, today.year + 1, today.year + 2})
          .refresh(space, today);
      // Same rows, flag cleared.
      await service.refresh(space, today);
      expect(
        (await periods()).any((BudgetPeriod p) => p.holidayDataIncomplete),
        isFalse,
      );
    });
  });

  group('a settled anchor moves the cycle it opens', () {
    Future<Income> anchorIncomeOf(BudgetPeriod period) async {
      final List<Income> rows = await repos.incomes.inSpace(space.id);
      return rows.firstWhere((Income i) => i.budgetPeriodId == period.id);
    }

    Future<BudgetPeriod> periodAt(int index) async => (await periods())[index];

    test('the cycle starts on the day the money arrived', () async {
      await anchorOn(15);
      await service.refresh(space, today);

      // The next cycle: it and its predecessor are both open.
      final BudgetPeriod second = await periodAt(1);
      final Income salary = await anchorIncomeOf(second);
      await repos.incomes.update(
        salary.id,
        isPaid: const Value<bool>(true),
        actualDate: Value<CalendarDate>(salary.expectedDate.addDays(-2)),
      );
      await service.refresh(space, today);

      final BudgetPeriod moved = await periodAt(1);
      expect(moved.startDate, salary.expectedDate.addDays(-2));
      expect(moved.anchorDate, salary.expectedDate.addDays(-2));
    });

    test('the previous cycle ends the day before', () async {
      await anchorOn(15);
      await service.refresh(space, today);

      final BudgetPeriod second = await periodAt(1);
      final Income salary = await anchorIncomeOf(second);
      final CalendarDate actual = salary.expectedDate.addDays(-2);
      await repos.incomes.update(
        salary.id,
        isPaid: const Value<bool>(true),
        actualDate: Value<CalendarDate>(actual),
      );
      await service.refresh(space, today);

      expect((await periodAt(0)).endDate, actual.addDays(-1));
    });

    test('later cycles keep the dates the schedule computed', () async {
      await anchorOn(15);
      await service.refresh(space, today);
      final CalendarDate thirdStart = (await periodAt(2)).startDate;

      final BudgetPeriod second = await periodAt(1);
      final Income salary = await anchorIncomeOf(second);
      await repos.incomes.update(
        salary.id,
        isPaid: const Value<bool>(true),
        actualDate: Value<CalendarDate>(salary.expectedDate.addDays(-2)),
      );
      await service.refresh(space, today);

      // Later periods keep their scheduled dates.
      expect((await periodAt(2)).startDate, thirdStart);
    });

    test('the window collapses onto the day it arrived', () async {
      await anchorOn(15);
      await service.refresh(space, today);

      final BudgetPeriod second = await periodAt(1);
      final Income salary = await anchorIncomeOf(second);
      final CalendarDate actual = salary.expectedDate.addDays(-2);
      await repos.incomes.update(
        salary.id,
        isPaid: const Value<bool>(true),
        actualDate: Value<CalendarDate>(actual),
      );
      await service.refresh(space, today);

      final BudgetPeriod moved = await periodAt(1);
      expect(moved.windowStart, actual);
      expect(moved.windowEnd, actual);
    });

    test('a late receipt moves nothing, however often it is read', () async {
      await anchorOn(5);
      await service.refresh(space, d('2026-03-04'));
      final List<BudgetPeriod> before = await periods();
      final Income salary = (await repos.incomes.inSpace(space.id))
          .firstWhere((Income i) => i.expectedDate == d('2026-04-06'));
      await repos.incomes.markReceived(salary.id, actualDate: d('2026-04-08'));

      for (int i = 0; i < 2; i++) {
        await service.refresh(space, d('2026-04-08'));
        expect(
          (await periods())[2].startDate,
          before[2].startDate,
          reason: 'refresh $i',
        );
      }
    });

    test('two receipts on one day still open one cycle each', () async {
      await anchorOn(10);
      await service.refresh(space, today);
      final List<Income> salaries = await repos.incomes.inSpace(space.id);
      for (final Income salary in salaries.skip(1).take(2)) {
        await repos.incomes.markReceived(salary.id, actualDate: today);
      }

      await service.refresh(space, today);

      expect(
        (await periods()).take(3).map((BudgetPeriod p) => p.startDate),
        <CalendarDate>[d('2026-03-10'), d('2026-03-11'), d('2026-03-12')],
      );
    });

    test('two early receipts give the same periods at every refresh', () async {
      await anchorOn(30);
      await service.refresh(space, today);
      final List<Income> salaries = await repos.incomes.inSpace(space.id);
      for (final Income salary in salaries.take(2)) {
        await repos.incomes.markReceived(salary.id, actualDate: today);
      }

      await service.refresh(space, today);
      final List<CalendarDate> starts = <CalendarDate>[
        for (final BudgetPeriod p in await periods()) p.startDate,
      ];
      for (int i = 0; i < 2; i++) {
        final PeriodRefresh again = await service.refresh(space, today);
        expect(again.isEmpty, isTrue, reason: 'refresh $i');
      }

      expect(starts.take(3), <CalendarDate>[
        d('2026-02-27'),
        d('2026-03-10'),
        d('2026-03-11'),
      ]);
    });

    test('a receipt without a date moves nothing', () async {
      await anchorOn(15);
      await service.refresh(space, today);
      final CalendarDate before = (await periodAt(1)).startDate;

      // Received without a date: the period stays.
      final Income salary = await anchorIncomeOf(await periodAt(1));
      await repos.incomes.update(salary.id, isPaid: const Value<bool>(true));
      await service.refresh(space, today);

      expect((await periodAt(1)).startDate, before);
    });
  });

  group('a day off added on a payday', () {
    // 6 April 2026 is a Monday; 5 April falls on the Sunday before it.
    PeriodService withDayOff() => PeriodService(
      repos: repos,
      calendar: WorkingDayCalendar(
        customNonWorkingDays: <CalendarDate>{d('2026-04-06')},
      ),
    );

    Future<Income> aprilOf(IncomeRecurrenceRule rule) async =>
        (await repos.incomes.byId(incomeSlotId(rule.id, 2026, 4)))!;

    Future<void> refreshWithDayOff() =>
        withDayOff().refresh(space, today, calendarBefore: service.calendar);

    test('moves the salary together with its period', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      await service.refresh(space, today);
      final BudgetPeriod april = (await periods())[1];
      expect(april.startDate, d('2026-04-06'));

      await refreshWithDayOff();

      final Income salary = await aprilOf(rule);
      expect(
        (await repos.periods.anyById(april.id))!.startDate,
        d('2026-04-07'),
      );
      expect(salary.expectedDate, d('2026-04-07'));
      expect(salary.budgetPeriodId, april.id);
    });

    test('moves it without the earlier calendar, as after a restart', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      await service.refresh(space, today);
      await withDayOff().refresh(space, today);
      expect((await aprilOf(rule)).expectedDate, d('2026-04-07'));
    });

    test('moves a salary whose amount changed', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      await service.refresh(space, today);
      await repos.incomes.updateFutureAmounts(rule.id, m('3500'), from: today);
      await refreshWithDayOff();
      final Income salary = await aprilOf(rule);
      expect(
        (salary.expectedDate, salary.amount),
        (d('2026-04-07'), m('3500')),
      );
    });

    test('keeps a date moved by hand', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      await service.refresh(space, today);
      await repos.incomes.update(
        (await aprilOf(rule)).id,
        expectedDate: Value<CalendarDate>(d('2026-04-03')),
      );
      await refreshWithDayOff();
      expect((await aprilOf(rule)).expectedDate, d('2026-04-03'));
    });

    test('keeps a received salary', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      await service.refresh(space, today);
      await repos.incomes.markReceived((await aprilOf(rule)).id);
      await refreshWithDayOff();
      expect((await aprilOf(rule)).expectedDate, d('2026-04-06'));
    });

    test('brings the salary back when it is removed again', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      await service.refresh(space, today);
      await refreshWithDayOff();
      await service.refresh(space, today);
      expect((await aprilOf(rule)).expectedDate, d('2026-04-06'));
    });
  });

  test('Flow spaces are left alone entirely', () async {
    final Space flow = await repos.spaces.create(
      title: 'Freelance',
      spaceType: SpaceType.personal,
      budgetMode: BudgetMode.flow,
      ownerId: 'tester',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    final PeriodRefresh result = await service.refresh(flow, today);
    expect(result.isEmpty, isTrue);
    expect(await repos.periods.incomeDrivenIn(flow.id), isEmpty);
  });

  group('backfill', () {
    test('adds past dates as received and their periods, closed', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      expect(service.lastDateOf(scheduleOf(rule)!, today), d('2026-03-05'));

      await service.backfill(
        space,
        rule,
        from: d('2026-01-01'),
        today: today,
        currentReceived: false,
      );

      final List<Income> rows =
          (await repos.incomes.occurrencesWithDeleted(rule.id))
              .where((Income i) => !i.expectedDate.isAfter(today))
              .toList()
            ..sort(
              (Income a, Income b) => a.expectedDate.compareTo(b.expectedDate),
            );
      expect(
        rows.map((Income i) => (i.expectedDate.toIso(), i.isPaid)),
        <(String, bool)>[
          ('2026-01-05', true),
          ('2026-02-05', true),
          ('2026-03-05', false),
        ],
      );
      final List<BudgetPeriod> all = await periods();
      all.sort(
        (BudgetPeriod a, BudgetPeriod b) => a.startDate.compareTo(b.startDate),
      );
      expect(
        all
            .take(3)
            .map((BudgetPeriod p) => (p.startDate.toIso(), p.endDate?.toIso())),
        <(String, String?)>[
          ('2026-01-05', '2026-02-04'),
          ('2026-02-05', '2026-03-04'),
          ('2026-03-05', '2026-04-05'),
        ],
      );
    });

    test('marks the current date received when asked', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      await service.backfill(
        space,
        rule,
        from: d('2026-03-05'),
        today: today,
        currentReceived: true,
      );
      final Income current = (await repos.incomes.occurrencesWithDeleted(
        rule.id,
      )).firstWhere((Income i) => i.expectedDate == d('2026-03-05'));
      expect(current.isPaid, isTrue);
    });

    test('leaves a deleted date deleted and not received', () async {
      final IncomeRecurrenceRule rule = await anchorOn(5);
      Future<void> backfill({required bool currentReceived}) =>
          service.backfill(
            space,
            rule,
            from: d('2026-03-05'),
            today: today,
            currentReceived: currentReceived,
          );
      Future<Income> current() async =>
          (await repos.incomes.occurrencesWithDeleted(rule.id))
              .singleWhere((Income i) => i.expectedDate == d('2026-03-05'));
      await backfill(currentReceived: false);
      await repos.incomes.softDelete((await current()).id);

      await backfill(currentReceived: true);

      final Income after = await current();
      expect((after.isDeleted, after.isPaid), (true, false));
    });

    test('of a second income leaves out periods already closed', () async {
      final IncomeRecurrenceRule salary = await anchorOn(5);
      await service.backfill(
        space,
        salary,
        from: d('2026-01-01'),
        today: today,
        currentReceived: true,
      );
      final IncomeRecurrenceRule rent = await repos.incomeRules.create(
        spaceId: space.id,
        title: 'Rent from tenants',
        schedule: FixedDateSchedule(20),
        amount: m('400'),
      );

      await service.backfill(
        space,
        rent,
        from: d('2026-01-01'),
        today: today,
        currentReceived: true,
      );

      final List<Income> past = <Income>[
        for (final Income i in await repos.incomes.occurrencesOf(rent.id))
          if (!i.expectedDate.isAfter(today)) i,
      ];
      expect(past.map((Income i) => i.expectedDate), <CalendarDate>[
        d('2026-02-20'),
      ]);
    });
  });
}

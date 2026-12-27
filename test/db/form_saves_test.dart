import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/category_repository.dart';
import 'package:sielto/core/db/repositories/deadline_guard.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/record_writes.dart';
import 'package:sielto/features/incomes/income_scope_dialog.dart';
import 'package:sielto/features/payments/series_scope_dialog.dart';
import 'package:sielto/features/periods/period_service.dart';

/// The saves behind the forms that write several rows: all of them, or none.
void main() {
  late AppDatabase db;
  late Repositories repos;
  late PeriodService service;
  late Space space;

  final CalendarDate today = CalendarDate(2026, 3, 10);

  setUpAll(SpaceClock.initialize);

  setUp(() {
    db = inMemoryDatabase();
    repos = Repositories(
      db: db,
      clock: SpaceClock(
        timezone: 'UTC',
        now: () => DateTime.utc(2026, 3, 10, 12),
      ),
      userId: 'user-1',
    );
    service = PeriodService(
      repos: repos,
      calendar: WorkingDayCalendar.weekendsOnly(),
    );
  });

  tearDown(() => db.close());

  Future<void> createSpace(BudgetMode mode) async {
    space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: mode,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
  }

  group('an expense', () {
    late List<Payment> rent;

    setUp(() async {
      await createSpace(BudgetMode.budget);
      final String group = await repos.payments.createSeries(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(500),
        dates: <CalendarDate>[
          for (int month = 3; month <= 5; month++) CalendarDate(2026, month, 1),
        ],
        expenseType: ExpenseType.mandatory,
      );
      rent = await repos.payments.seriesOf(group);
    });

    PaymentFields fieldsOf(Payment p, {CalendarDate? dueDate}) => (
      title: 'New rent',
      amount: Decimal.fromInt(550),
      dueDate: dueDate ?? p.dueDate,
      expenseType: p.expenseType,
      categoryId: p.categoryId,
      notes: p.notes,
      isPaid: true,
    );

    test('carries an edit to later dates and its status to all', () async {
      await repos.editPayment(
        rent[1],
        fieldsOf(rent[1]),
        scope: SeriesScope.allFuture,
        paidScope: StatusScope.all,
      );

      final List<Payment> after = await repos.payments.seriesOf(
        rent[1].groupRecurringId!,
      );
      expect(
        <(String, Decimal, bool)>[
          for (final Payment p in after) (p.title, p.amount, p.isPaid),
        ],
        <(String, Decimal, bool)>[
          ('Rent', Decimal.fromInt(500), true),
          ('New rent', Decimal.fromInt(550), true),
          ('New rent', Decimal.fromInt(550), true),
        ],
      );
    });

    test('keeps the whole series when its own date is refused', () async {
      final BudgetPeriod period = await repos.periods.ensureContinuous(
        spaceId: space.id,
        startDate: CalendarDate(2026, 3, 1),
      );
      await repos.periods.setDeadline(
        period.id,
        date: CalendarDate(2026, 6, 1),
        isHard: true,
      );

      await expectLater(
        repos.editPayment(
          rent[1],
          fieldsOf(rent[1], dueDate: CalendarDate(2026, 7, 1)),
          scope: SeriesScope.wholeSeries,
        ),
        throwsA(isA<BeyondHardDeadline>()),
      );

      final List<Payment> after = await repos.payments.seriesOf(
        rent[1].groupRecurringId!,
      );
      expect(after, rent);
    });
  });

  group('a regular income', () {
    setUp(() => createSpace(BudgetMode.incomeDriven));

    test('is added as a further anchor with its past dates', () async {
      Future<void> add(String title, int day, {CalendarDate? pastFrom}) =>
          service.addRegularIncome(
            space,
            title: title,
            amount: Decimal.fromInt(1000),
            schedule: FixedDateSchedule(day),
            isAnchor: true,
            today: today,
            pastFrom: pastFrom,
            currentReceived: true,
          );
      await add('Salary', 5);
      await add('Pension', 9, pastFrom: CalendarDate(2026, 3, 9));

      final List<IncomeRecurrenceRule> rules = await repos.incomeRules.inSpace(
        space.id,
      );
      expect(
        <String>{
          for (final IncomeRecurrenceRule r in rules)
            if (r.isAnchor) r.title,
        },
        <String>{'Salary', 'Pension'},
      );
      final Income received = (await repos.incomes.inSpace(space.id))
          .singleWhere((Income i) => i.title == 'Pension' && i.isPaid);
      expect(received.expectedDate, CalendarDate(2026, 3, 9));
    });

    test('takes a new amount and schedule to its coming dates', () async {
      await service.addRegularIncome(
        space,
        title: 'Salary',
        amount: Decimal.fromInt(1000),
        schedule: const FixedDateSchedule(5),
        isAnchor: true,
        today: today,
      );
      await service.refresh(space, today);
      final IncomeRecurrenceRule rule = (await repos.incomeRules.inSpace(
        space.id,
      )).single;

      await service.editRegularIncome(
        space,
        rule,
        title: 'Salary',
        amount: Decimal.fromInt(1200),
        schedule: const FixedDateSchedule(15),
        isRescheduled: true,
        today: today,
      );

      final Income april = (await repos.incomes.inSpace(space.id)).singleWhere(
        (Income i) => i.expectedDate.year == 2026 && i.expectedDate.month == 4,
      );
      expect(april.expectedDate, CalendarDate(2026, 4, 15));
      expect(april.amount, Decimal.fromInt(1200));
    });

    test('takes an amount changed on one date to the later ones', () async {
      await service.addRegularIncome(
        space,
        title: 'Salary',
        amount: Decimal.fromInt(1000),
        schedule: const FixedDateSchedule(15),
        isAnchor: true,
        today: today,
      );
      await service.refresh(space, today);
      final List<Income> before = (await repos.incomes.inSpace(space.id))
        ..sort(
          (Income a, Income b) => a.expectedDate.compareTo(b.expectedDate),
        );
      final Income second = before[1];

      await repos.editIncome(second, (
        title: second.title,
        amount: Decimal.fromInt(1300),
        expectedDate: second.expectedDate,
        notes: null,
        isReceived: false,
        actualDate: null,
      ), scope: IncomeScope.allFuture);

      expect(
        (await repos.incomes.byId(before[0].id))?.amount,
        Decimal.fromInt(1000),
      );
      expect(
        (await repos.incomes.byId(before[2].id))?.amount,
        Decimal.fromInt(1300),
      );
      expect(
        (await repos.incomeRules.inSpace(space.id)).single.amount,
        Decimal.fromInt(1300),
      );
    });

    test('marked as received, passes over a date without an amount', () async {
      await service.addRegularIncome(
        space,
        title: 'Salary',
        amount: Decimal.fromInt(1000),
        schedule: const FixedDateSchedule(15),
        isAnchor: true,
        today: today,
      );
      await service.refresh(space, today);
      Future<List<Income>> firstFour() async =>
          ((await repos.incomes.inSpace(space.id))..sort(
                (Income a, Income b) =>
                    a.expectedDate.compareTo(b.expectedDate),
              ))
              .take(4)
              .toList();
      final List<Income> before = await firstFour();
      await repos.incomes.update(
        before[2].id,
        amount: const Value<Decimal?>(null),
      );

      await repos.editIncome(before[1], (
        title: before[1].title,
        amount: before[1].amount,
        expectedDate: before[1].expectedDate,
        notes: null,
        isReceived: true,
        actualDate: null,
      ), receivedScope: StatusScope.later);

      expect(
        <bool>[for (final Income i in await firstFour()) i.isPaid],
        <bool>[false, true, false, true],
      );
    });
  });

  test('a category keeps its colour when its new title is taken', () async {
    await createSpace(BudgetMode.flow);
    await repos.categories.create(spaceId: space.id, title: 'Bills');
    final Category food = await repos.categories.create(
      spaceId: space.id,
      title: 'Food',
      color: '#8FB996',
    );

    await expectLater(
      repos.categories.edit(
        food.id,
        newTitle: 'bills',
        color: '#A34B3A',
        icon: null,
        expenseType: ExpenseType.mandatory,
      ),
      throwsA(isA<CategoryTitleTaken>()),
    );

    final Category after = (await repos.categories.inSpace(space.id))
        .singleWhere((Category c) => c.id == food.id);
    expect(after, food);
  });
}

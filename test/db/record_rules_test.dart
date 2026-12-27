import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/freeze_guard.dart';
import 'package:sielto/core/db/synced_repository.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/record_writes.dart';

/// Rules the repositories hold for incomes, periods, categories and Spaces.
void main() {
  late AppDatabase db;
  late Repositories repos;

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
  });

  tearDown(() => db.close());

  Future<Space> makeSpace(String title) => repos.spaces.create(
    title: title,
    spaceType: SpaceType.family,
    budgetMode: BudgetMode.incomeDriven,
    ownerId: 'user-1',
    timezone: 'UTC',
    currencyCode: 'EUR',
  );

  test('an income of a closed period cannot be deleted', () async {
    final Space space = await makeSpace('Household');
    final Income salary = await repos.incomes.create(
      spaceId: space.id,
      title: 'Salary',
      expectedDate: const CalendarDate(2026, 1, 1),
    );
    final BudgetPeriod closed = await repos.periods.createIncomeDriven(
      spaceId: space.id,
      startDate: const CalendarDate(2026, 1, 1),
      endDate: const CalendarDate(2026, 1, 31),
      anchorDate: const CalendarDate(2026, 1, 1),
    );
    await repos.incomes.rebind(salary.id, closed.id);

    await expectLater(
      repos.incomes.softDelete(salary.id),
      throwsA(isA<PeriodFrozen>()),
    );
    expect((await repos.incomes.byId(salary.id))?.title, 'Salary');
  });

  group('a closed period refuses', () {
    const CalendarDate inJanuary = CalendarDate(2026, 1, 21);
    const CalendarDate inMarch = CalendarDate(2026, 3, 8);
    late Space space;
    late BudgetPeriod january;
    late BudgetPeriod march;

    setUp(() async {
      space = await makeSpace('Household');
      Future<BudgetPeriod> period(CalendarDate start, CalendarDate end) =>
          repos.periods.createIncomeDriven(
            spaceId: space.id,
            startDate: start,
            endDate: end,
            anchorDate: start,
          );
      january = await period(
        const CalendarDate(2026, 1, 1),
        const CalendarDate(2026, 1, 31),
      );
      march = await period(
        const CalendarDate(2026, 3, 1),
        const CalendarDate(2026, 3, 31),
      );
    });

    PaymentFields fields(CalendarDate dueDate) => (
      title: 'Gym',
      amount: Decimal.fromInt(50),
      dueDate: dueDate,
      expenseType: ExpenseType.variable,
      categoryId: null,
      notes: null,
      isPaid: false,
    );

    Future<Payment> expense() => repos.payments.create(
      spaceId: space.id,
      title: 'Gym',
      amount: Decimal.fromInt(50),
      dueDate: inMarch,
      expenseType: ExpenseType.variable,
      budgetPeriodId: march.id,
    );

    test('an expense moved by its date', () async {
      final Payment gym = await expense();

      await expectLater(
        repos.payments.update(
          gym.id,
          dueDate: const Value<CalendarDate>(inJanuary),
        ),
        throwsA(isA<PeriodFrozen>()),
      );
      expect((await repos.payments.byId(gym.id))!.dueDate, inMarch);
    });

    test('an expense filed by hand', () async {
      final Payment gym = await expense();

      await expectLater(
        repos.payments.setPeriod(
          gym.id,
          january.id,
          assignment: PeriodAssignment.manual,
        ),
        throwsA(isA<PeriodFrozen>()),
      );
      expect((await repos.payments.byId(gym.id))!.budgetPeriodId, march.id);
    });

    test('an income moved by its date', () async {
      final Income refund = await repos.incomes.create(
        spaceId: space.id,
        title: 'Refund',
        expectedDate: inMarch,
      );

      await expectLater(
        repos.incomes.update(
          refund.id,
          expectedDate: const Value<CalendarDate>(inJanuary),
        ),
        throwsA(isA<PeriodFrozen>()),
      );
      expect((await repos.incomes.byId(refund.id))!.expectedDate, inMarch);
    });

    test('no expense that stays filed in an open one', () async {
      final Payment gym = await expense();

      await repos.editPayment(
        gym,
        fields(inJanuary),
        pin: (periodId: march.id, assignment: PeriodAssignment.manual),
      );

      final Payment moved = (await repos.payments.byId(gym.id))!;
      expect((moved.dueDate, moved.budgetPeriodId), (inJanuary, march.id));
    });

    test('a new expense', () async {
      await expectLater(
        repos.addPayment(space.id, fields(inJanuary)),
        throwsA(isA<PeriodFrozen>()),
      );
      expect(await repos.payments.inSpace(space.id), isEmpty);
    });

    test('a whole series that starts in it', () async {
      await expectLater(
        repos.payments.createSeries(
          spaceId: space.id,
          title: 'Gym',
          amount: Decimal.fromInt(50),
          dates: const <CalendarDate>[inJanuary, inMarch],
          expenseType: ExpenseType.variable,
        ),
        throwsA(isA<PeriodFrozen>()),
      );
      expect(await repos.payments.inSpace(space.id), isEmpty);
    });

    test('a new income', () async {
      await expectLater(
        repos.incomes.create(
          spaceId: space.id,
          title: 'Refund',
          expectedDate: inJanuary,
        ),
        throwsA(isA<PeriodFrozen>()),
      );
      expect(await repos.incomes.inSpace(space.id), isEmpty);
    });

    test('no new expense filed in an open one', () async {
      await repos.addPayment(
        space.id,
        fields(inJanuary),
        pin: (periodId: march.id, assignment: PeriodAssignment.manual),
      );

      final Payment gym = (await repos.payments.inSpace(space.id)).single;
      expect((gym.dueDate, gym.budgetPeriodId), (inJanuary, march.id));
    });

    test('no new expense while it is reopened', () async {
      await repos.periods.unfreeze(
        january.id,
        DateTime.utc(2026, 3, 12, 12),
        'A receipt turned up',
      );

      await repos.addPayment(space.id, fields(inJanuary));

      final Payment gym = (await repos.payments.inSpace(space.id)).single;
      expect(gym.dueDate, inJanuary);
    });
  });

  test('deleting a Space removes its regular incomes and no others', () async {
    final Space gone = await makeSpace('Gone');
    final Space kept = await makeSpace('Kept');
    for (final Space s in <Space>[gone, kept]) {
      await repos.incomeRules.create(
        spaceId: s.id,
        title: 'Salary',
        schedule: FixedDateSchedule(5),
      );
    }

    await repos.spaces.deleteForever(gone.id);

    final List<IncomeRecurrenceRule> left = await db
        .select(db.incomeRecurrenceRules)
        .get();
    expect(left.map((IncomeRecurrenceRule r) => r.spaceId), <String>[kept.id]);
  });

  test('the categories of a Space include deleted ones, not those of another '
      'Space', () async {
    final Space here = await makeSpace('Here');
    final Space elsewhere = await makeSpace('Elsewhere');
    await repos.categories.create(spaceId: here.id, title: 'Food');
    final Category old = await repos.categories.create(
      spaceId: here.id,
      title: 'Old',
    );
    await repos.categories.softDelete(old.id);
    await repos.categories.create(spaceId: elsewhere.id, title: 'Travel');

    final List<Category> all = await repos.categories
        .watchAllEverInSpace(here.id)
        .first;

    expect(all.map((Category c) => c.title).toSet(), <String>{'Food', 'Old'});
  });

  for (final (bool generated, DateTime stamp) in <(bool, DateTime)>[
    // Older than any real edit, which wins on the server.
    (true, SyncedRepository.generated),
    (false, DateTime.utc(2026, 3, 10, 12)),
  ]) {
    test('a period with generated: $generated is stamped $stamp', () async {
      final Space space = await makeSpace('Household');

      final BudgetPeriod period = await repos.periods.createIncomeDriven(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 3, 1),
        endDate: const CalendarDate(2026, 3, 31),
        anchorDate: const CalendarDate(2026, 3, 1),
        generated: generated,
      );

      expect(period.clientEditedAt.toUtc(), stamp);
    });
  }
}

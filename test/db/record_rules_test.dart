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
    final BudgetPeriod closed = await repos.periods.createIncomeDriven(
      spaceId: space.id,
      startDate: const CalendarDate(2026, 1, 1),
      endDate: const CalendarDate(2026, 1, 31),
      anchorDate: const CalendarDate(2026, 1, 1),
    );
    final Income salary = await repos.incomes.create(
      spaceId: space.id,
      title: 'Salary',
      expectedDate: const CalendarDate(2026, 1, 1),
      budgetPeriodId: closed.id,
    );

    await expectLater(
      repos.incomes.softDelete(salary.id),
      throwsA(isA<PeriodFrozen>()),
    );
    expect((await repos.incomes.byId(salary.id))?.title, 'Salary');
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

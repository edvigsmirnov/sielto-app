import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/calendar/calendar_data.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/calendar/week_categories.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// What the Calendar's views read for the range they show.
void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SpaceClock.initialize();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    db = inMemoryDatabase();
    // A Wednesday.
    final SpaceClock clock = SpaceClock(
      timezone: 'UTC',
      now: () => DateTime.utc(2026, 3, 11, 12),
    );
    final Repositories repos = Repositories(
      db: db,
      clock: clock,
      userId: 'user-1',
    );
    final Space space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    final Category food = await repos.categories.create(
      spaceId: space.id,
      title: 'Food',
    );
    for (final CalendarDate day in const <CalendarDate>[
      CalendarDate(2026, 3, 9),
      CalendarDate(2026, 3, 12),
      CalendarDate(2026, 3, 25),
    ]) {
      await repos.payments.create(
        spaceId: space.id,
        title: 'Lunch',
        amount: Decimal.fromInt(12),
        dueDate: day,
        expenseType: ExpenseType.variable,
        categoryId: food.id,
      );
    }
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localSettingsProvider.overrideWithValue(await LocalSettings.load()),
        spaceClockProvider.overrideWithValue(clock),
      ],
    );
    container.listen(resolvedSpaceProvider, (_, _) {});
    await container.read(spaceListProvider.future);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('the month totals reach from its first day to its last', () async {
    container.listen(dailyTotalsProvider(CalendarView.month), (_, _) {});

    final Map<CalendarDate, DayTotals> totals = await container.read(
      dailyTotalsProvider(CalendarView.month).future,
    );

    expect(totals.keys.toSet(), <CalendarDate>{
      const CalendarDate(2026, 3, 9),
      const CalendarDate(2026, 3, 12),
      const CalendarDate(2026, 3, 25),
    });
  });

  test('the week names the categories of each of its days', () async {
    final Completer<void> categoriesLoaded = Completer<void>();
    container.listen(categoryIndexProvider, (
      _,
      AsyncValue<Map<String, Category>> categories,
    ) {
      if (categories.hasValue && !categoriesLoaded.isCompleted) {
        categoriesLoaded.complete();
      }
    }, fireImmediately: true);
    await categoriesLoaded.future;
    container.listen(weekCategoriesProvider, (_, _) {});

    final Map<CalendarDate, List<Category>> byDay = await container.read(
      weekCategoriesProvider.future,
    );

    expect(
      <CalendarDate, List<String>>{
        for (final MapEntry<CalendarDate, List<Category>> e in byDay.entries)
          e.key: <String>[for (final Category c in e.value) c.title],
      },
      <CalendarDate, List<String>>{
        const CalendarDate(2026, 3, 9): <String>['Food'],
        const CalendarDate(2026, 3, 12): <String>['Food'],
      },
    );
  });
}

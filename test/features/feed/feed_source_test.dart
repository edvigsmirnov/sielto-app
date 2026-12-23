import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/feed_source.dart';
import 'package:sielto/features/periods/period_service.dart';

void main() {
  group('the money runs short', () {
    FeedSource source({int? available, int? freeCash}) => FeedSource(
      records: const <FeedRecord>[],
      today: const CalendarDate(2026, 3, 10),
      coverage: const <String, bool>{},
      moneyEndsAt: const <String, bool>{},
      available: available == null ? null : Decimal.fromInt(available),
      freeCash: freeCash == null ? null : Decimal.fromInt(freeCash),
      paid: Decimal.zero,
      remaining: Decimal.zero,
      mode: BudgetMode.incomeDriven,
    );

    test('when the income is known and nothing is left', () {
      expect(source(available: 1000).runsShort, isTrue);
    });

    test('not when money is left', () {
      expect(source(available: 1000, freeCash: 100).runsShort, isFalse);
    });

    test('not when the income is not known', () {
      expect(source().runsShort, isFalse);
    });
  });

  group('regular income', () {
    late AppDatabase db;
    late Repositories repos;
    late Space space;
    late ProviderContainer container;
    const CalendarDate today = CalendarDate(2026, 3, 10);

    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SpaceClock.initialize();
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      db = inMemoryDatabase();
      final SpaceClock clock = SpaceClock(
        timezone: 'UTC',
        now: () => DateTime.utc(2026, 3, 10, 12),
      );
      repos = Repositories(db: db, clock: clock, userId: 'user-1');
      space = await repos.spaces.create(
        title: 'Household',
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.incomeDriven,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      await repos.incomeRules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.incomeDriven,
        title: 'Salary',
        amount: Decimal.fromInt(1000),
        schedule: FixedDateSchedule(10),
      );
      await PeriodService(
        repos: repos,
        calendar: WorkingDayCalendar.weekendsOnly(),
      ).refresh(space, today);
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(await LocalSettings.load()),
          spaceClockProvider.overrideWithValue(clock),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<Payment> spend(String title, int amount, CalendarDate day) =>
        repos.payments.create(
          spaceId: space.id,
          title: title,
          amount: Decimal.fromInt(amount),
          dueDate: day,
          expenseType: ExpenseType.mandatory,
        );

    /// The Feed's content once the periods and their figures are there.
    Future<FeedSource> loadedSource() {
      final Completer<FeedSource> loaded = Completer<FeedSource>();
      container.listen(feedSourceProvider, (_, FeedSource? next) {
        if (next != null && next.byPeriod && !loaded.isCompleted) {
          loaded.complete(next);
        }
      }, fireImmediately: true);
      return loaded.future;
    }

    test('an entry tells whether the money reaches it', () async {
      final Payment rent = await spend(
        'Rent',
        900,
        const CalendarDate(2026, 3, 12),
      );
      final Payment car = await spend(
        'Car',
        300,
        const CalendarDate(2026, 3, 20),
      );

      final FeedSource source = await loadedSource();

      expect(source.coverage[rent.id], isTrue);
      expect(source.coverage[car.id], isFalse);
    });

    test('only a period without entries is an empty one', () async {
      for (final Income i in await repos.incomes.inSpace(space.id)) {
        if (i.expectedDate.month >= 4) await repos.incomes.softDelete(i.id);
      }
      await spend('Rent', 900, const CalendarDate(2026, 4, 20));

      final FeedSource source = await loadedSource();

      // 10 May is a Sunday; the salary of June lies after the shown range.
      expect(source.emptyPeriodStarts, const <CalendarDate>[
        CalendarDate(2026, 5, 11),
        CalendarDate(2026, 6, 10),
      ]);
    });
  });
}

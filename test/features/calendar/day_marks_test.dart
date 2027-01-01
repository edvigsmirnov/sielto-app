import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/calendar/calendar_data.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/calendar/day_marks.dart';
import 'package:sielto/features/periods/holiday_service.dart';
import 'package:sielto/features/periods/period_providers.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SpaceClock.initialize();
  });

  test(
    'a grid at the turn of the year marks the next year\'s holidays',
    () async {
      final AppDatabase db = inMemoryDatabase();
      addTearDown(db.close);
      final Space space =
          await Repositories(
            db: db,
            clock: SpaceClock(timezone: 'UTC'),
            userId: 'user-1',
          ).spaces.create(
            title: 'Home',
            spaceType: SpaceType.personal,
            budgetMode: BudgetMode.flow,
            ownerId: 'user-1',
            timezone: 'UTC',
            currencyCode: 'EUR',
          );
      final CalendarDate newYear = CalendarDate(2027, 1, 1);
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          currentSpaceProvider.overrideWithValue(space),
          spacePeriodsProvider.overrideWithValue(
            const AsyncData<List<BudgetPeriod>>(<BudgetPeriod>[]),
          ),
          highLoadThresholdProvider.overrideWith((Ref ref) async => null),
          // Each year knows only its own holidays.
          calendarForYearProvider.overrideWith(
            (Ref ref, int year) async => ResolvedCalendar(
              calendar: WorkingDayCalendar(
                holidays: <CalendarDate>{if (year == 2027) newYear},
              ),
              missingYears: const <int>{},
              countryCode: 'DE',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(selectedDateProvider.notifier)
          .select(CalendarDate(2026, 12, 15));

      container.listen(dayMarksProvider(CalendarView.month), (_, _) {});
      final DayMarks marks = await container.read(
        dayMarksProvider(CalendarView.month).future,
      );
      expect(marks[newYear].isHoliday, isTrue);
    },
  );

  group('a month', () {
    /// The marks of March 2026 with these [periods] and [expenses].
    Future<DayMarks> marksOf({
      List<BudgetPeriod> periods = const <BudgetPeriod>[],
      Map<CalendarDate, int> expenses = const <CalendarDate, int>{},
      Decimal? threshold,
    }) async {
      final AppDatabase db = inMemoryDatabase();
      addTearDown(db.close);
      final Space space =
          await Repositories(
            db: db,
            clock: SpaceClock(timezone: 'UTC'),
            userId: 'user-1',
          ).spaces.create(
            title: 'Home',
            spaceType: SpaceType.personal,
            budgetMode: BudgetMode.incomeDriven,
            ownerId: 'user-1',
            timezone: 'UTC',
            currencyCode: 'EUR',
          );
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          currentSpaceProvider.overrideWithValue(space),
          spacePeriodsProvider.overrideWithValue(
            AsyncData<List<BudgetPeriod>>(periods),
          ),
          highLoadThresholdProvider.overrideWith((Ref ref) async => threshold),
          dailyTotalsProvider(CalendarView.month).overrideWith(
            (Ref ref) => Stream<Map<CalendarDate, DayTotals>>.value(
              <CalendarDate, DayTotals>{
                for (final MapEntry<CalendarDate, int> e in expenses.entries)
                  e.key: DayTotals.empty.add(
                    Decimal.fromInt(e.value),
                    isIncome: false,
                    isPaid: false,
                    amountKnown: true,
                  ),
              },
            ),
          ),
          calendarForYearProvider.overrideWith(
            (Ref ref, int year) async => ResolvedCalendar(
              calendar: WorkingDayCalendar.weekendsOnly(),
              missingYears: const <int>{},
              countryCode: null,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(selectedDateProvider.notifier)
          .select(CalendarDate(2026, 3, 10));
      container.listen(dayMarksProvider(CalendarView.month), (_, _) {});
      return container.read(dayMarksProvider(CalendarView.month).future);
    }

    BudgetPeriod periodPaid(CalendarDate from, CalendarDate to) => BudgetPeriod(
      id: '$from',
      spaceId: 'space',
      periodType: PeriodType.incomeDriven,
      startDate: to,
      windowStart: from,
      windowEnd: to,
      deadlineIsHard: false,
      holidayDataIncomplete: false,
      isDeleted: false,
      syncStatus: SyncStatus.synced,
      createdAt: DateTime.utc(2026),
      clientEditedAt: DateTime.utc(2026),
    );

    test('marks a payday only when its day is not certain', () async {
      final DayMarks marks = await marksOf(
        periods: <BudgetPeriod>[
          periodPaid(CalendarDate(2026, 3, 5), CalendarDate(2026, 3, 5)),
          periodPaid(CalendarDate(2026, 3, 23), CalendarDate(2026, 3, 25)),
        ],
      );

      expect(
        <int>[
          for (int day = 1; day <= 31; day++)
            if (marks[CalendarDate(2026, 3, day)].isUncertainIncome) day,
        ],
        <int>[23, 24, 25],
      );
    });

    test('marks a day with much spending from the limit on', () async {
      final DayMarks marks = await marksOf(
        threshold: Decimal.fromInt(100),
        expenses: <CalendarDate, int>{
          CalendarDate(2026, 3, 3): 99,
          CalendarDate(2026, 3, 4): 100,
          CalendarDate(2026, 3, 5): 101,
        },
      );

      expect(
        <int>[
          for (int day = 1; day <= 31; day++)
            if (marks[CalendarDate(2026, 3, day)].isHighLoad) day,
        ],
        <int>[4, 5],
      );
    });
  });

  for (final (String language, List<String> names) in <(String, List<String>)>[
    ('en', <String>["New Year's Day", 'Neujahr']),
    ('de', <String>['Neujahr']),
  ]) {
    test('a German holiday is named for a reader of "$language"', () async {
      const CalendarDate newYear = CalendarDate(2026, 1, 1);
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          currentSpaceProvider.overrideWithValue(null),
          holidayPlaceProvider.overrideWithBuild(
            (_, _) => (country: 'DE', region: null),
          ),
          customNonWorkingDaysProvider.overrideWithValue(
            const AsyncData<List<CustomNonWorkingDay>>(<CustomNonWorkingDay>[]),
          ),
          calendarForYearProvider.overrideWith(
            (Ref ref, int year) async => ResolvedCalendar(
              calendar: WorkingDayCalendar(holidays: <CalendarDate>{newYear}),
              missingYears: const <int>{},
              countryCode: 'DE',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ProviderSubscription<List<String>?> shown = container.listen(
        dayOffNamesProvider((day: newYear, language: language)),
        (_, _) {},
      );
      await container.read(calendarForYearProvider(2026).future);
      await container.read(holidayNamesProvider(language).future);

      expect(shown.read(), names);
    });
  }
}

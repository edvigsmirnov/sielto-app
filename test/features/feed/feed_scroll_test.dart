import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/feed/feed_window.dart';
import 'package:sielto/features/periods/period_providers.dart';
import 'package:sielto/features/periods/period_service.dart';

import '../../support/test_app.dart';

/// Feed scrolling: the selected period follows the list, and the window
/// widens while records or periods lie beyond.
void main() {
  late AppDatabase db;
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
  });

  tearDown(() => db.close());

  Widget harness() => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: const WithSpace(FeedPage()),
  );

  /// Shows the Feed and returns its providers once the list is there.
  Future<ProviderContainer> openFeed(WidgetTester tester) async {
    await tester.pumpWidget(harness());
    await pumpUntil(
      tester,
      () => find.byType(Scrollable).evaluate().isNotEmpty,
      awaited: 'the list',
    );
    await pumpUntilIdle(tester);
    return ProviderScope.containerOf(tester.element(find.byType(FeedPage)));
  }

  /// Flings the list down until [isReached], at most [maxFlings] times.
  Future<void> flingDownUntil(
    WidgetTester tester,
    bool Function() isReached, {
    int maxFlings = 8,
  }) async {
    for (int i = 0; i < maxFlings && !isReached(); i++) {
      await tester.fling(
        find.byType(Scrollable).first,
        const Offset(0, -3000),
        3000,
      );
      await pumpUntilIdle(tester);
    }
  }

  testWidgets('scrolling asks for periods past the standing horizon', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final SpaceClock clock = SpaceClock(timezone: 'UTC');
    final CalendarDate today = clock.today();
    late ProviderContainer c;
    bool isPastHorizon() =>
        c
            .read(periodReachProvider)
            ?.isAfter(today.addMonths(PeriodService.horizonMonths)) ??
        false;
    await tester.runAsync(() async {
      final Repositories repos = Repositories(
        db: db,
        clock: clock,
        userId: 'user-1',
      );
      final Space space = await repos.spaces.create(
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
        amount: Decimal.parse('1000'),
        schedule: FixedDateSchedule(1),
      );
      await PeriodService(
        repos: repos,
        calendar: WorkingDayCalendar.weekendsOnly(),
      ).refresh(space, today);
      for (int i = 0; i < 20; i++) {
        await repos.payments.create(
          spaceId: space.id,
          title: 'P$i',
          amount: Decimal.parse('10'),
          dueDate: today.addDays(i * 3),
          expenseType: ExpenseType.variable,
        );
      }
      c = await openFeed(tester);
      await flingDownUntil(tester, isPastHorizon);
    });

    expect(isPastHorizon(), isTrue);
    expect(
      c.read(feedWindowProvider).from,
      today.addMonths(-FeedWindow.stepMonths),
    );

    await unmount(tester);
  });

  for (final FeedDensity density in FeedDensity.values) {
    testWidgets('scrolling down keeps loading incomes, ${density.name}', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      await settings.setFeedDensity(density);
      final SpaceClock clock = SpaceClock(timezone: 'UTC');
      final CalendarDate today = clock.today();
      late ProviderContainer c;
      bool isYearAhead() =>
          c.read(feedWindowProvider).to.isAfter(today.addMonths(12));
      await tester.runAsync(() async {
        final Repositories repos = Repositories(
          db: db,
          clock: clock,
          userId: 'user-1',
        );
        final Space space = await repos.spaces.create(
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
          amount: Decimal.parse('1000'),
          schedule: FixedDateSchedule(1),
        );
        await PeriodService(
          repos: repos,
          calendar: WorkingDayCalendar.weekendsOnly(),
        ).refresh(space, today);
        c = await openFeed(tester);
        await flingDownUntil(tester, isYearAhead);
      });

      expect(isYearAhead(), isTrue);

      await unmount(tester);
    });
  }
}

import 'dart:async';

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
import 'package:sielto/core/ui/bulk_button.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/period_selector.dart';
import 'package:sielto/features/feed/feed_filter.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/feed/feed_selection.dart';
import 'package:sielto/features/periods/period_service.dart';

import '../../support/test_app.dart';

/// Search and selection in the Feed, over a real database.
void main() {
  late AppDatabase db;
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
  });

  tearDown(() => db.close());

  Widget harness({double textScale = 1}) => testApp(
    textScale: textScale,
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: WithSpace(const FeedPage()),
  );

  /// Pumps until [target] shows.
  Future<void> waitFor(WidgetTester tester, Finder target) => tester.runAsync(
    () => pumpUntil(
      tester,
      () => target.evaluate().isNotEmpty,
      awaited: '$target',
    ),
  );

  final CalendarDate today = SpaceClock(timezone: 'UTC').today();

  Future<Repositories> open(
    WidgetTester tester,
    Map<String, CalendarDate> expenses, {
    BudgetMode budgetMode = BudgetMode.flow,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    final Repositories repos = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC'),
      userId: 'user-1',
    );
    await tester.runAsync(() async {
      final Space space = await repos.spaces.create(
        title: 'Household',
        spaceType: SpaceType.family,
        budgetMode: budgetMode,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      if (budgetMode == BudgetMode.incomeDriven) {
        await repos.incomeRules.createFirstAsAnchor(
          spaceId: space.id,
          mode: budgetMode,
          title: 'Salary',
          amount: Decimal.fromInt(1000),
          schedule: FixedDateSchedule(1),
        );
        await PeriodService(
          repos: repos,
          calendar: WorkingDayCalendar.weekendsOnly(),
        ).refresh(space, today);
      }
      for (final MapEntry<String, CalendarDate> e in expenses.entries) {
        await repos.payments.create(
          spaceId: space.id,
          title: e.key,
          amount: Decimal.fromInt(10),
          dueDate: e.value,
          expenseType: ExpenseType.variable,
        );
      }
      await tester.pumpWidget(harness(textScale: textScale));
    });
    return repos;
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(FeedPage)));

  for (final int months in <int>[-14, 14]) {
    testWidgets('search finds an entry $months months away', (
      WidgetTester tester,
    ) async {
      await open(tester, <String, CalendarDate>{
        'Food': today,
        'Insurance': today.addMonths(months),
      });
      await waitFor(tester, find.text('Food'));

      containerOf(tester)
          .read(feedFilterProvider.notifier)
          .set(const FeedFilter(query: 'insur'));
      await waitFor(tester, find.text('Insurance'));

      expect(find.text('Insurance'), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('clearing the filters after no match shows the entries again', (
    WidgetTester tester,
  ) async {
    await open(tester, <String, CalendarDate>{'Food': today});
    await waitFor(tester, find.text('Food'));
    containerOf(tester)
        .read(feedFilterProvider.notifier)
        .set(const FeedFilter(query: 'insur'));
    await waitFor(tester, find.text('Nothing matches.'));

    await tester.tap(find.text('Clear filters'));
    await waitFor(tester, find.text('Food'));

    expect(find.text('Food'), findsOneWidget);
    expect(find.text('Nothing matches.'), findsNothing);
    await unmount(tester);
  });

  for (final (String name, CalendarDate due, int notices)
      in <(String, CalendarDate, int)>[
        ('nothing is overdue', today, 0),
        ('a payment is overdue', today.addDays(-1), 1),
      ]) {
    testWidgets('a search hides the four figures when $name', (
      WidgetTester tester,
    ) async {
      await open(tester, <String, CalendarDate>{'Food': due});
      await waitFor(tester, find.text('Food'));
      expect(find.text('Left to spend'), findsOneWidget);

      final FeedFilterController filter = containerOf(tester).read(
        feedFilterProvider.notifier,
      )..set(const FeedFilter(query: 'insur'));
      await waitFor(tester, find.text('Nothing matches.'));
      expect(find.text('Left to spend'), findsNothing);
      expect(find.text('Missed payments'), findsNWidgets(notices));

      filter.clear();
      await waitFor(tester, find.text('Left to spend'));
      expect(find.text('Left to spend'), findsOneWidget);
      await unmount(tester);
    });
  }

  for (final (String place, Set<ControlsScreen> atBottom)
      in <(String, Set<ControlsScreen>)>[
        ('above the list', <ControlsScreen>{}),
        ('at the bottom', <ControlsScreen>{ControlsScreen.feed}),
      ]) {
    testWidgets('a search beside missed payments hides the arrows $place', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() => settings.setControlsAtBottom(atBottom));
      await open(tester, <String, CalendarDate>{
        'Food': today.addDays(-1),
      }, budgetMode: BudgetMode.incomeDriven);
      await waitFor(tester, find.byType(PeriodSelector));
      await waitFor(tester, find.text('Missed payments'));
      expect(find.byType(PeriodSelector), findsOneWidget);

      final FeedFilterController filter = containerOf(tester).read(
        feedFilterProvider.notifier,
      )..set(const FeedFilter(query: 'insur'));
      await waitFor(tester, find.text('Nothing matches.'));
      expect(find.text('Missed payments'), findsOneWidget);
      expect(find.byType(PeriodSelector), findsNothing);

      filter.clear();
      await waitFor(tester, find.byType(PeriodSelector));
      expect(find.byType(PeriodSelector), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('the button of an empty Feed opens the add menu', (
    WidgetTester tester,
  ) async {
    await open(tester, <String, CalendarDate>{});
    await waitFor(tester, find.text('Add an entry'));

    await tester.tap(find.text('Add an entry'));
    await waitFor(tester, find.text('Add expense'));

    expect(find.text('Add expense'), findsOneWidget);
    expect(find.text('Add income'), findsOneWidget);
    await unmount(tester);
  });

  for (final (double textScale, int rows) in <(double, int)>[(1, 1), (2, 2)]) {
    testWidgets('two categories take $rows rows of the search at text scale '
        '$textScale', (WidgetTester tester) async {
      final Repositories repos = await open(tester, <String, CalendarDate>{
        'Food': today,
      }, textScale: textScale);
      await tester.runAsync(() async {
        final Space space = await db.select(db.spaces).getSingle();
        for (final String title in <String>['Garden', 'Music']) {
          await repos.categories.create(spaceId: space.id, title: title);
        }
      });
      await waitFor(tester, find.text('Food'));
      unawaited(showFeedFilter(tester.element(find.byType(FeedPage))));
      await waitFor(tester, find.text('Music'));
      await tester.pump(const Duration(seconds: 1));

      final Set<double> tops = <double>{
        for (final String title in <String>['Garden', 'Music'])
          tester.getTopLeft(find.widgetWithText(FilterChip, title)).dy,
      };
      expect(tops, hasLength(rows));
      await unmount(tester);
    });
  }

  testWidgets('a filter hides the arrows, since it hides neighbours', (
    WidgetTester tester,
  ) async {
    await open(tester, <String, CalendarDate>{'Food': today, 'Rent': today});
    await waitFor(tester, find.text('Food'));
    containerOf(tester).read(feedSelectionProvider.notifier).start();
    await waitFor(tester, find.text('Tap entries to select them'));
    await tester.tap(find.text('Food'));
    await waitFor(tester, find.byType(MoveButtons));
    expect(find.byType(MoveButtons), findsOneWidget);

    containerOf(tester)
        .read(feedFilterProvider.notifier)
        .set(const FeedFilter(query: 'food'));
    await waitFor(tester, find.text('Selected: 1'));
    await tester.pump();

    expect(find.text('Rent'), findsNothing);
    expect(find.text('Selected: 1'), findsOneWidget);
    expect(find.byType(MoveButtons), findsNothing);
    await unmount(tester);
  });

  testWidgets('an entry deleted elsewhere leaves the selection', (
    WidgetTester tester,
  ) async {
    final Repositories repos = await open(tester, <String, CalendarDate>{
      'Food': today,
      'Rent': today,
    });
    await waitFor(tester, find.text('Food'));
    final Payment food = (await tester.runAsync(
      () => (db.select(
        db.payments,
      )..where(($PaymentsTable t) => t.title.equals('Food'))).getSingle(),
    ))!;
    containerOf(tester).read(feedSelectionProvider.notifier).toggle(food.id);
    await waitFor(tester, find.byType(BulkActionsButton));
    expect(find.byType(BulkActionsButton), findsOneWidget);

    await tester.runAsync(() => repos.payments.softDelete(food.id));
    await tester.runAsync(
      () => pumpUntil(
        tester,
        () => find.byType(BulkActionsButton).evaluate().isEmpty,
        awaited: 'the end of the selection',
      ),
    );

    expect(find.text('Food'), findsNothing);
    expect(find.byType(BulkActionsButton), findsNothing);
    await unmount(tester);
  });
}

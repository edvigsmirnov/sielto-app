import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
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
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_filter.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/feed/feed_row.dart';
import 'package:sielto/features/feed/feed_window.dart';
import 'package:sielto/features/space/period_ledger.dart';

import '../../support/test_app.dart';

/// Which day the Feed's list stands at, and that it stays there.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;
  late DateTime now;

  const CalendarDate today = CalendarDate(2026, 10, 14);
  SpaceClock clock() => SpaceClock(timezone: 'UTC', now: () => now);

  setUpAll(initializeTestApp);

  setUp(() async {
    now = DateTime.utc(2026, 10, 14, 10);
    settings = await freshSettings();
    db = inMemoryDatabase();
    repos = Repositories(db: db, clock: clock(), userId: 'user-1');
  });

  tearDown(() => db.close());

  /// A Space with one expense a day over [days] days before today and 30 after.
  Future<void> createSpace(BudgetMode mode, {required int days}) async {
    space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: mode,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    if (mode == BudgetMode.incomeDriven) {
      await repos.incomeRules.createFirstAsAnchor(
        spaceId: space.id,
        mode: mode,
        title: 'Salary',
        amount: Decimal.fromInt(3000),
        schedule: FixedDateSchedule(1),
      );
    }
    await db.transaction(() async {
      for (int day = -days; day <= 60; day++) {
        await repos.payments.create(
          spaceId: space.id,
          title: day % 50 == 0 ? 'Rent' : 'Food',
          amount: Decimal.fromInt(10),
          dueDate: today.addDays(day),
          expenseType: ExpenseType.variable,
        );
      }
    });
  }

  Future<ProviderContainer> openFeed(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          spaceClockProvider.overrideWith((Ref ref) => clock()),
        ],
        home: const WithSpace(FeedPage()),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byType(FeedRowTile).evaluate().isNotEmpty,
      awaited: 'the list',
    );
    await pumpUntilIdle(tester);
    return ProviderScope.containerOf(tester.element(find.byType(FeedPage)));
  }

  final Finder list = find.byType(ReorderableListView);

  ScrollPosition position(WidgetTester tester) =>
      tester.widget<ReorderableListView>(list).scrollController!.position;

  /// The day of the first entry that is wholly in view.
  CalendarDate topDay(WidgetTester tester) {
    final double top = tester.getTopLeft(list).dy;
    final Iterable<(double, CalendarDate)> rows = find
        .byType(FeedRowTile)
        .evaluate()
        .map(
          (Element e) => (
            (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
            (e.widget as FeedRowTile).record.date,
          ),
        )
        .where(((double, CalendarDate) row) => row.$1 >= top);
    return rows
        .reduce(
          ((double, CalendarDate) a, (double, CalendarDate) b) =>
              a.$1 <= b.$1 ? a : b,
        )
        .$2;
  }

  testWidgets('after a search the list is back at the chosen period', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await createSpace(BudgetMode.incomeDriven, days: 400);
      final ProviderContainer app = await openFeed(tester);

      app
          .read(feedFilterProvider.notifier)
          .set(const FeedFilter(query: 'rent'));
      await pumpUntilIdle(tester);
      app.read(feedFilterProvider.notifier).clear();
      await pumpUntilIdle(tester);

      expect(
        app.read(feedWindowProvider).from.isBefore(today.addMonths(-12)),
        isTrue,
        reason: 'the search loaded the older entries',
      );
      expect(topDay(tester), app.read(selectedPeriodProvider)!.startDate);
    });

    await unmount(tester);
  });

  testWidgets('a new day leaves the list where it is', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await createSpace(BudgetMode.flow, days: 200);
      final ProviderContainer app = await openFeed(tester);
      app.read(feedWindowProvider.notifier).extendBackwards();
      await pumpUntilIdle(tester);
      final CalendarDate before = topDay(tester);

      now = DateTime.utc(2026, 10, 15, 8);
      app.invalidate(spaceClockProvider);
      await pumpUntilIdle(tester);

      expect(topDay(tester), before);
    });

    await unmount(tester);
  });

  testWidgets('older entries that load during a drag stay under the finger', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await createSpace(BudgetMode.flow, days: 400);
      final ProviderContainer app = await openFeed(tester);
      CalendarDate loadedFrom() => app.read(feedWindowProvider).from;
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(list),
      );
      await finger.moveBy(const Offset(0, 40));
      await tester.pump();

      int steps = 0;
      for (int i = 0; i < 400 && steps < 2; i++) {
        final CalendarDate from = loadedFrom();
        final double y = tester.getTopLeft(find.byType(FeedRowTile).first).dy;
        final Key row = tester.widget(find.byType(FeedRowTile).first).key!;
        await finger.moveBy(const Offset(0, 100));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump();
        expect(tester.getTopLeft(find.byKey(row)).dy - y, closeTo(100, 0.01));
        if (loadedFrom() != from) steps++;
      }
      await finger.up();
      await pumpUntilIdle(tester);

      expect(steps, 2, reason: 'the drag reached entries loaded on the way');
    });

    await unmount(tester);
  });

  testWidgets('a swipe goes on while older entries load', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await createSpace(BudgetMode.flow, days: 900);
      final ProviderContainer app = await openFeed(tester);
      final CalendarDate from = app.read(feedWindowProvider).from;

      int frames = 0;
      while (app.read(feedWindowProvider).from == from && frames < 600) {
        if (!position(tester).isScrollingNotifier.value) {
          await tester.fling(list, const Offset(0, 300), 8000);
        }
        await tester.pump(const Duration(milliseconds: 16));
        frames++;
      }
      expect(app.read(feedWindowProvider).from, from.addMonths(-3));
      final bool wasScrolling = position(tester).isScrollingNotifier.value;
      await tester.pump(const Duration(milliseconds: 16));

      expect(wasScrolling, isTrue, reason: 'the swipe loaded the entries');
      expect(position(tester).isScrollingNotifier.value, isTrue);
      await pumpUntilIdle(tester);
    });

    await unmount(tester);
  });

  testWidgets('holding Page Up reads through the older entries', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await createSpace(BudgetMode.flow, days: 200);
      await openFeed(tester);
      final Finder title = find.text('Food').hitTestable().first;
      Focus.of(tester.element(title)).requestFocus();
      await tester.pump();
      CalendarDate day = topDay(tester);

      for (int i = 0; i < 60; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await pumpUntilIdle(tester);
        final CalendarDate next = topDay(tester);
        expect(next.isAfter(day), isFalse, reason: 'page ${i + 1} went back');
        day = next;
      }

      expect(day, today.addDays(-200));
    });

    await unmount(tester);
  });

  testWidgets('a period chosen on the Dashboard scrolls the list there', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await createSpace(BudgetMode.incomeDriven, days: 60);
      final ProviderContainer app = await openFeed(tester);
      final BudgetPeriod next = app
          .read(incomePeriodsProvider)
          .firstWhere((BudgetPeriod p) => p.startDate.isAfter(today));

      app.read(selectedPeriodIdProvider.notifier).select(next.id);
      await pumpUntilIdle(tester);

      expect(topDay(tester), next.startDate);
    });

    await unmount(tester);
  });

  testWidgets('scrolling into another period does not jump to its start', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await createSpace(BudgetMode.incomeDriven, days: 60);
      final ProviderContainer app = await openFeed(tester);
      final BudgetPeriod opened = app.read(selectedPeriodProvider)!;
      final BudgetPeriod next = app
          .read(incomePeriodsProvider)
          .firstWhere((BudgetPeriod p) => p.startDate.isAfter(today));
      app.read(selectedPeriodIdProvider.notifier).select(next.id);
      await pumpUntilIdle(tester);

      await tester.drag(list, const Offset(0, 300));
      await pumpUntilIdle(tester);

      expect(app.read(selectedPeriodProvider)!.id, opened.id);
      expect(topDay(tester).isAfter(next.startDate.addDays(-7)), isTrue);
    });

    await unmount(tester);
  });

  testWidgets('opening the Feed builds only the rows around its place', (
    WidgetTester tester,
  ) async {
    int built = 0;
    debugOnRebuildDirtyWidget = (Element e, bool _) {
      if (e.widget is FeedRowTile) built++;
    };
    try {
      await tester.runAsync(() async {
        await createSpace(BudgetMode.flow, days: 90);
        await openFeed(tester);
      });
    } finally {
      debugOnRebuildDirtyWidget = null;
    }

    // Two placements of at most 30 rows each; above today lie 90.
    expect(built, lessThan(90));

    await unmount(tester);
  });
}

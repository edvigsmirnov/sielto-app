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
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/analytics/analytics_data.dart';
import 'package:sielto/features/analytics/analytics_page.dart';
import 'package:sielto/features/analytics/analytics_parts.dart';
import 'package:sielto/features/analytics/analytics_range.dart';
import 'package:sielto/features/analytics/donut_chart.dart';

import '../../support/test_app.dart';

/// Analytics drill-down over a real database.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Category food;
  late Future<void> Function(String title, String amount, String? categoryId)
  spend;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();

    final Repositories repos = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC'),
      userId: 'user-1',
    );
    final Space space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'user-1',
      timezone: 'Europe/Berlin',
      currencyCode: 'EUR',
    );
    food = await repos.categories.create(spaceId: space.id, title: 'Groceries');
    final Category transport = await repos.categories.create(
      spaceId: space.id,
      title: 'Transport',
    );

    // Inside the current month, whenever the suite runs.
    final CalendarDate today = SpaceClock(timezone: 'Europe/Berlin').today();
    spend = (String title, String amount, String? categoryId) =>
        repos.payments.create(
          spaceId: space.id,
          title: title,
          amount: Decimal.parse(amount),
          dueDate: today,
          expenseType: title == 'Rent'
              ? ExpenseType.mandatory
              : ExpenseType.variable,
          categoryId: categoryId,
        );

    await spend('Rewe', '600', food.id);
    await spend('Lidl', '380', food.id);
    await spend('Ticket', '420', transport.id);
    await spend('Rent', '900', transport.id);
  });

  tearDown(() => db.close());

  Widget harness({bool failing = false}) => testApp(
    overrides: [
      if (failing)
        analyticsSlicesProvider.overrideWith(
          (Ref ref, SliceQuery query) async => throw StateError('unreadable'),
        ),
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: const WithSpace(AnalyticsPage()),
  );

  Future<void> settle(WidgetTester tester, {bool pumpWidget = true}) =>
      tester.runAsync(() async {
        if (pumpWidget) await tester.pumpWidget(harness());
        await pumpUntilIdle(tester);
      });

  testWidgets('totals that cannot be read are not called empty', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(harness(failing: true));
      await pumpUntil(
        tester,
        () => find
            .text('Couldn’t load this data. Restart the app to try again.')
            .evaluate()
            .isNotEmpty,
        awaited: 'the error',
      );
    });

    expect(find.text('No spending in this range.'), findsNothing);
    await unmount(tester);
  });

  testWidgets('level 1 ranks the categories and draws the ring', (
    WidgetTester tester,
  ) async {
    await settle(tester);
    expect(tester.takeException(), isNull);

    expect(find.byType(DonutChart), findsOneWidget);
    // Each name shows twice: legend and list.
    expect(find.text('Transport'), findsNWidgets(2));
    final double transport = tester.getRect(find.text('Transport').last).top;
    final double groceries = tester.getRect(find.text('Groceries').last).top;
    // Transport 1320, Groceries 980.
    expect(transport, lessThan(groceries));

    expect(find.text('2 entries'), findsNWidgets(2));
    await unmount(tester);
  });

  testWidgets('a deleted category keeps its payments, labelled', (
    WidgetTester tester,
  ) async {
    await db.customStatement(
      "UPDATE categories SET is_deleted = 1 WHERE title = 'Transport'",
    );
    await settle(tester);

    expect(find.text('Transport (deleted)'), findsNWidgets(2));
    await unmount(tester);
  });

  testWidgets('the type filter re-cuts the same range', (
    WidgetTester tester,
  ) async {
    await settle(tester);
    // Only Rent is mandatory.
    await tester.tap(find.text('Mandatory'));
    await settle(tester, pumpWidget: false);

    expect(tester.takeException(), isNull);
    expect(find.text('Groceries'), findsNothing);
    expect(find.text('1 entry'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a category opens level 2, with the range average shown inline', (
    WidgetTester tester,
  ) async {
    await settle(tester);

    await tester.tap(find.text('Groceries').last);
    await settle(tester, pumpWidget: false);
    expect(tester.takeException(), isNull);
    expect(find.text('Rewe'), findsOneWidget);
    expect(find.text('Lidl'), findsOneWidget);
    expect(
      tester.getRect(find.text('Rewe')).top,
      lessThan(tester.getRect(find.text('Lidl')).top),
    );
    expect(find.text('Ticket'), findsNothing);

    expect(find.text('Average payment in the range'), findsOneWidget);
    // 980 over two payments.
    expect(find.textContaining('490'), findsWidgets);
    await unmount(tester);
  });

  testWidgets('level 2 shows the sum of the payments with one name', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() => spend('Lidl', '20', food.id));
    await settle(tester);

    await tester.tap(find.text('Groceries').last);
    await settle(tester, pumpWidget: false);

    final String value = tester
        .widget<SliceRow>(find.widgetWithText(SliceRow, 'Lidl'))
        .value;
    await unmount(tester);

    expect(value, '€400.00');
  });

  testWidgets('the range arrows move off the month and it empties', (
    WidgetTester tester,
  ) async {
    await settle(tester);
    await tester.tap(find.byTooltip('Earlier'));
    await settle(tester, pumpWidget: false);

    expect(tester.takeException(), isNull);
    expect(find.text('No spending in this range.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the range arrows stay in place whatever the label', (
    WidgetTester tester,
  ) async {
    await settle(tester);
    final AnalyticsChoiceController choice = ProviderScope.containerOf(
      tester.element(find.byType(AnalyticsPage)),
    ).read(analyticsChoiceProvider.notifier);
    Future<List<Offset>> arrowsAt(int month) async {
      choice.choose(
        AnalyticsRange(
          unit: RangeUnit.month,
          anchor: CalendarDate(2026, month, 1),
        ),
      );
      await tester.pump();
      return <Offset>[
        tester.getCenter(find.byIcon(Icons.chevron_left)),
        tester.getCenter(find.byIcon(Icons.chevron_right).first),
      ];
    }

    final List<Offset> atShortLabel = await arrowsAt(5);
    expect(find.text('May 2026'), findsOneWidget);
    final List<Offset> atLongLabel = await arrowsAt(9);
    expect(find.text('September 2026'), findsOneWidget);
    expect(atLongLabel, atShortLabel);
    await unmount(tester);
  });

  testWidgets('a payment written while the page is open shows up', (
    WidgetTester tester,
  ) async {
    await settle(tester);
    expect(find.text('No category'), findsNothing);

    final ProviderContainer c = ProviderScope.containerOf(
      tester.element(find.byType(AnalyticsPage)),
    );
    await tester.runAsync(
      () => c
          .read(repositoriesProvider)
          .payments
          .create(
            spaceId: c.read(currentSpaceProvider)!.id,
            title: 'Cafe',
            amount: Decimal.parse('4.50'),
            dueDate: c.read(spaceClockProvider).today(),
            expenseType: ExpenseType.variable,
          ),
    );
    await settle(tester, pumpWidget: false);

    expect(find.text('No category'), findsWidgets);
    await unmount(tester);
  });
}

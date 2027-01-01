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
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/dashboard_page.dart';
import 'package:sielto/features/dashboard/dashboard_parts.dart';
import 'package:sielto/features/dashboard/period_selector.dart';
import 'package:sielto/features/periods/period_providers.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/space/period_ledger.dart';

import '../../support/test_app.dart';

/// Regular-income Dashboard over a real database, with records written while a
/// form covers it.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Space space;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();

    final Repositories repos = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC'),
      userId: 'user-1',
    );
    space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: 'user-1',
      timezone: 'Europe/Berlin',
      currencyCode: 'EUR',
    );
    await repos.payments.create(
      spaceId: space.id,
      title: 'Groceries',
      amount: Decimal.parse('22.50'),
      // Inside the current month, whenever the suite runs.
      dueDate: SpaceClock(timezone: 'Europe/Berlin').today(),
      isPaid: true,
      expenseType: ExpenseType.variable,
    );
  });

  tearDown(() => db.close());

  Widget harness() => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
      recoveryKeySetProvider.overrideWithBuild((_, _) => true),
      // With nothing stored, `resolvedSpaceProvider` picks the fixture Space.
    ],
    home: const WithSpace(DashboardPage()),
  );

  Future<void> covered(
    WidgetTester tester,
    Future<void> Function(Repositories repos) write,
  ) async {
    late ProviderContainer c;
    await tester.runAsync(() async {
      await tester.pumpWidget(harness());
      await pumpUntil(
        tester,
        () => find.byType(DashboardPage).evaluate().isNotEmpty,
        awaited: 'the Dashboard',
      );
      await pumpUntilIdle(tester);
      final BuildContext ctx = tester.element(find.byType(DashboardPage));
      c = ProviderScope.containerOf(ctx);
      Navigator.of(ctx)
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await pumpUntil(
        tester,
        () => find.byType(DashboardPage).evaluate().isEmpty,
        awaited: 'the page over the Dashboard',
      );
      await write(c.read(repositoriesProvider));
      await pumpUntilIdle(tester);
      c.invalidate(periodRefreshProvider);
      Navigator.of(ctx).pop();
      await pumpUntil(
        tester,
        () => find.byType(DashboardPage).evaluate().isNotEmpty,
        awaited: 'the way back to the Dashboard',
      );
      await pumpUntilIdle(tester);
    });
    expect(c.read(periodLedgerProvider).hasValue, isTrue);
    expect(find.byType(LeafLoader), findsNothing);
    await unmount(tester);
  }

  Future<void> anchor(Repositories repos) =>
      repos.incomeRules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.incomeDriven,
        title: 'Salary',
        amount: Decimal.parse('1000'),
        schedule: FixedDateSchedule(5),
      );

  testWidgets('the end of the Dashboard scrolls clear of the system bar', (
    WidgetTester tester,
  ) async {
    const double barHeight = 48;
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(600, 400)
      ..padding = const FakeViewPadding(bottom: barHeight);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await anchor(
        Repositories(
          db: db,
          clock: SpaceClock(timezone: 'UTC'),
          userId: 'user-1',
        ),
      );
      await tester.pumpWidget(harness());
      await pumpUntil(
        tester,
        () => find.byType(ListView).evaluate().isNotEmpty,
        awaited: 'the figures',
      );
      await pumpUntilIdle(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -3000));
      await pumpUntilIdle(tester);
    });

    expect(
      tester.getRect(find.byType(AnalyticsLink)).bottom,
      lessThanOrEqualTo(400 - barHeight),
    );
    await unmount(tester);
  });

  testWidgets('first regular income', (WidgetTester tester) async {
    await covered(tester, anchor);
  });

  testWidgets('one-off income with an anchor present', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      final Repositories repos = Repositories(
        db: db,
        clock: SpaceClock(timezone: 'UTC'),
        userId: 'user-1',
      );
      await anchor(repos);
    });
    await covered(
      tester,
      (Repositories repos) => repos.incomes.create(
        spaceId: space.id,
        title: 'Bonus',
        expectedDate: SpaceClock(timezone: 'Europe/Berlin').today(),
        amount: Decimal.parse('50'),
      ),
    );
  });

  testWidgets('second regular income', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final Repositories repos = Repositories(
        db: db,
        clock: SpaceClock(timezone: 'UTC'),
        userId: 'user-1',
      );
      await anchor(repos);
    });
    await covered(
      tester,
      (Repositories repos) => repos.incomeRules.create(
        spaceId: space.id,
        title: 'Side',
        amount: Decimal.parse('100'),
        schedule: FixedDateSchedule(20),
      ),
    );
  });

  testWidgets('a closed period without an income amount does not ask for it', (
    WidgetTester tester,
  ) async {
    addTearDown(() => unmount(tester));
    late ProviderContainer container;
    await tester.runAsync(() async {
      final Repositories repos = Repositories(
        db: db,
        clock: SpaceClock(timezone: 'UTC'),
        userId: 'user-1',
      );
      final IncomeRecurrenceRule salary = await repos.incomeRules
          .createFirstAsAnchor(
            spaceId: space.id,
            mode: BudgetMode.incomeDriven,
            title: 'Salary',
            schedule: FixedDateSchedule(5),
          );
      await tester.pumpWidget(harness());
      await pumpUntil(
        tester,
        () => find.byType(DashboardPage).evaluate().isNotEmpty,
        awaited: 'the Dashboard',
      );
      await pumpUntilIdle(tester);
      container = ProviderScope.containerOf(
        tester.element(find.byType(DashboardPage)),
      );
      final CalendarDate today = SpaceClock(timezone: 'Europe/Berlin').today();
      await (await container.read(periodServiceProvider.future)).backfill(
        space,
        salary,
        from: today.addMonths(-4),
        today: today,
        currentReceived: false,
      );
      await pumpUntilIdle(tester);
      container
          .read(selectedPeriodIdProvider.notifier)
          .select(container.read(incomePeriodsProvider).first.id);
      await pumpUntil(
        tester,
        () => find.text('Period closed').evaluate().isNotEmpty,
        awaited: 'the closed period',
      );
    });

    expect(find.text('Income expected, no amount yet'), findsOneWidget);
    expect(find.text('Add the amount to see what’s left.'), findsNothing);
    expect(find.text('Set the amount'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a swipe on the dates at the bottom goes to the next period', (
    WidgetTester tester,
  ) async {
    addTearDown(() => unmount(tester));
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    late BudgetPeriod before;
    late BudgetPeriod after;
    await tester.runAsync(() async {
      await settings.setControlsAtBottom(<ControlsScreen>{
        ControlsScreen.dashboard,
      });
      await anchor(
        Repositories(
          db: db,
          clock: SpaceClock(timezone: 'UTC'),
          userId: 'user-1',
        ),
      );
      await tester.pumpWidget(harness());
      await pumpUntil(
        tester,
        () => find.byTooltip('Next period').evaluate().isNotEmpty,
        awaited: 'the period arrows',
      );
      await pumpUntilIdle(tester);
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(DashboardPage)),
      );
      before = container.read(selectedPeriodProvider)!;
      await tester.fling(
        find.byType(PeriodSelector),
        const Offset(-200, 0),
        1000,
      );
      await pumpUntilIdle(tester);
      after = container.read(selectedPeriodProvider)!;
    });

    expect(tester.getRect(find.byType(PeriodSelector)).bottom, 800);
    expect(after.startDate, before.endDate!.addDays(1));
    await unmount(tester);
  });
}

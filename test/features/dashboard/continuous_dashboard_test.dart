import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/dashboard_page.dart';
import 'package:sielto/features/dashboard/dashboard_parts.dart';
import 'package:sielto/features/security/key_manager.dart';

import '../../support/test_app.dart';

/// The Dashboards without pay cycles, Flow and Budget, over a real database.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late SpaceClock clock;
  late Repositories repos;
  late Space space;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
    clock = SpaceClock(
      timezone: 'Europe/Berlin',
      now: () => DateTime.utc(2026, 10, 14, 10),
    );
    repos = Repositories(db: db, clock: clock, userId: 'user-1');
  });

  tearDown(() => db.close());

  Future<void> createSpace(BudgetMode mode) async {
    space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: mode,
      ownerId: 'user-1',
      timezone: 'Europe/Berlin',
      currencyCode: 'EUR',
    );
  }

  Future<void> addExpense(
    String title,
    String amount,
    CalendarDate dueDate, {
    bool isPaid = false,
  }) => repos.payments.create(
    spaceId: space.id,
    title: title,
    amount: Decimal.parse(amount),
    dueDate: dueDate,
    expenseType: ExpenseType.variable,
    isPaid: isPaid,
  );

  Future<void> addIncome(String title, String amount, CalendarDate date) =>
      repos.incomes.create(
        spaceId: space.id,
        title: title,
        amount: Decimal.parse(amount),
        expectedDate: date,
      );

  /// Call inside `runAsync`.
  Future<void> openDashboard(WidgetTester tester) async {
    // Tall enough for every card.
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          spaceClockProvider.overrideWithValue(clock),
          recoveryKeySetProvider.overrideWithBuild((_, _) => true),
        ],
        home: const WithSpace(DashboardPage()),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byType(DashboardPage).evaluate().isNotEmpty,
      awaited: 'the Dashboard',
    );
    await pumpUntilIdle(tester);
  }

  /// Types [amount] into the open sheet and saves it.
  Future<void> saveAmount(WidgetTester tester, String amount) async {
    await pumpUntilIdle(tester);
    await tester.enterText(find.byType(TextField), amount);
    await tester.tap(find.text('Save'));
    await pumpUntilIdle(tester);
  }

  /// The amount the row named [label] shows.
  String amountOf(WidgetTester tester, String label) =>
      tester.widget<StatRow>(find.widgetWithText(StatRow, label)).value;

  for (final BudgetMode mode in <BudgetMode>[
    BudgetMode.flow,
    BudgetMode.budget,
  ]) {
    testWidgets('the end of the ${mode.name} Dashboard scrolls clear of the '
        'system bar', (WidgetTester tester) async {
      const double barHeight = 48;
      await tester.runAsync(() async {
        await createSpace(mode);
        await repos.periods.ensureContinuous(
          spaceId: space.id,
          startDate: CalendarDate(2026, 10, 1),
        );
        await openDashboard(tester);
        tester.view
          ..physicalSize = const Size(600, 400)
          ..padding = const FakeViewPadding(bottom: barHeight);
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
  }

  group('Flow', () {
    setUp(() async {
      await createSpace(BudgetMode.flow);
      await repos.spaces.setManualBalance(space.id, Decimal.fromInt(1000));
    });

    testWidgets('counts from the balance over what is still to come', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        // Paid before the balance was set, so the balance has it already.
        await addExpense(
          'Phone',
          '20',
          CalendarDate(2026, 10, 12),
          isPaid: true,
        );
        await addExpense('Rent', '300', CalendarDate(2026, 10, 16));
        await addExpense('Groceries', '50', CalendarDate(2026, 10, 20));
        await addIncome('Salary', '2000', CalendarDate(2026, 10, 25));
        await addExpense('Insurance', '100', CalendarDate(2026, 11, 1));

        await openDashboard(tester);
      });

      expect(find.text('€2,550.00'), findsOneWidget);
      expect(
        find.text('Planned spending: €35.00 a day for the next 10 days'),
        findsOneWidget,
      );
      expect(find.text('€1,000.00'), findsOneWidget);
      expect(
        find.text('set on October 14\n1 paid expense already included'),
        findsOneWidget,
      );
      expect(find.text('In 11 days'), findsOneWidget);
      expect(find.text('+€2,000.00'), findsOneWidget);
      expect(amountOf(tester, 'Planned'), '€470.00');
      expect(amountOf(tester, 'Paid'), '€20.00');
      expect(amountOf(tester, 'Left to pay'), '€450.00');

      await unmount(tester);
    });

    testWidgets('names the last day the money reaches', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await addExpense('Repair', '1500', CalendarDate(2026, 10, 20));

        await openDashboard(tester);
      });

      expect(find.text('Lasts until'), findsOneWidget);
      expect(find.text('October 19'), findsOneWidget);
      expect(find.text('Overspend: €500.00'), findsOneWidget);
      expect(find.text('Left to spend'), findsNothing);

      await unmount(tester);
    });

    testWidgets('a new balance changes the figures', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await addExpense('Rent', '300', CalendarDate(2026, 10, 16));
        await openDashboard(tester);
        expect(find.text('€700.00'), findsOneWidget);

        await tester.tap(find.text('Balance'));
        await saveAmount(tester, '1200');
      });

      expect(find.text('€1,200.00'), findsOneWidget);
      expect(find.text('€900.00'), findsOneWidget);
      expect(find.text('€700.00'), findsNothing);

      await unmount(tester);
    });
  });

  group('Budget', () {
    late BudgetPeriod period;

    setUp(() async {
      await createSpace(BudgetMode.budget);
      period = await repos.periods.ensureContinuous(
        spaceId: space.id,
        startDate: CalendarDate(2026, 10, 1),
      );
      await addExpense(
        'Hotel',
        '600',
        CalendarDate(2026, 10, 10),
        isPaid: true,
      );
      await addExpense('Tickets', '250', CalendarDate(2026, 10, 20));
    });

    testWidgets('takes the expenses from the budget and its top-ups', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await repos.periods.setBudgetTarget(period.id, Decimal.fromInt(2000));
        await repos.periods.setDeadline(
          period.id,
          date: CalendarDate(2026, 10, 30),
          isHard: false,
        );
        await addIncome('Gift', '150', CalendarDate(2026, 10, 12));

        await openDashboard(tester);
      });

      expect(find.text('Left of the budget'), findsOneWidget);
      expect(find.text('€1,300.00'), findsOneWidget);
      expect(find.text('of €2,150.00'), findsOneWidget);
      expect(find.text('October 30'), findsOneWidget);
      expect(find.text('16 days left'), findsOneWidget);
      expect(amountOf(tester, 'Budget'), '€2,000.00');
      expect(amountOf(tester, 'Top-ups'), '€150.00');
      expect(amountOf(tester, 'Total budget'), '€2,150.00');
      expect(amountOf(tester, 'Planned'), '€850.00');
      expect(amountOf(tester, 'Paid'), '€600.00');
      expect(amountOf(tester, 'Left to pay'), '€250.00');

      await unmount(tester);
    });

    testWidgets('leaves out what falls after a fixed date', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await repos.periods.setBudgetTarget(period.id, Decimal.fromInt(2000));
        await repos.periods.setDeadline(
          period.id,
          date: CalendarDate(2026, 10, 13),
          isHard: true,
        );

        await openDashboard(tester);
      });

      expect(find.text('Fixed'), findsOneWidget);
      expect(find.text('1 day ago'), findsOneWidget);
      expect(find.text('€1,400.00'), findsOneWidget);
      expect(amountOf(tester, 'Planned'), '€600.00');

      await unmount(tester);
    });

    testWidgets('stores a date as fixed when asked', (
      WidgetTester tester,
    ) async {
      late BudgetPeriod stored;
      await tester.runAsync(() async {
        await repos.periods.setDeadline(
          period.id,
          date: CalendarDate(2026, 10, 31),
          isHard: false,
        );
        await openDashboard(tester);
        await tester.tap(find.textContaining('31').first);
        await pumpUntilIdle(tester);
        await tester.tap(find.widgetWithText(SwitchListTile, 'Fixed date'));
        await tester.pump();
        await tester.tap(find.text('Save'));
        await pumpUntilIdle(tester);
        stored = (await repos.periods.continuousFor(space.id))!;
      });

      expect(
        (stored.deadlineDate, stored.deadlineIsHard),
        (CalendarDate(2026, 10, 31), true),
      );
      await unmount(tester);
    });

    testWidgets('shows what is spent until a budget is set', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await openDashboard(tester);
        expect(find.text('Spent'), findsOneWidget);
        expect(find.text('€600.00'), findsNWidgets(2));

        await tester.tap(find.text('Set a budget'));
        await saveAmount(tester, '900');
      });

      expect(find.text('Spent'), findsNothing);
      expect(find.text('Left of the budget'), findsOneWidget);
      expect(find.text('€50.00'), findsOneWidget);
      expect(amountOf(tester, 'Budget'), '€900.00');

      await unmount(tester);
    });
  });
}

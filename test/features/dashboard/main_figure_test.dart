import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/dashboard_parts.dart';
import 'package:sielto/features/dashboard/figure_info.dart';
import 'package:sielto/features/space/period_ledger.dart';

import '../../support/test_app.dart';

/// A period from 7 September to 4 October with an income of 1,000 and an
/// expense of 1,200 on 17 September, unless a test names another amount.
void main() {
  late AppDatabase db;
  late PeriodLedger Function(CalendarDate today, {Decimal? rent}) ledgerOn;

  setUpAll(SpaceClock.initialize);

  setUp(() async {
    db = inMemoryDatabase();
    final Repositories repos = Repositories(
      db: db,
      clock: SpaceClock(
        timezone: 'UTC',
        now: () => DateTime.utc(2026, 9, 7, 12),
      ),
      userId: 'user-1',
    );
    final Space space = await repos.spaces.create(
      title: 'Home',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    final BudgetPeriod period = await repos.periods.createIncomeDriven(
      spaceId: space.id,
      startDate: const CalendarDate(2026, 9, 7),
      endDate: const CalendarDate(2026, 10, 4),
      anchorDate: const CalendarDate(2026, 9, 7),
    );
    final Income income = await repos.incomes.create(
      spaceId: space.id,
      title: 'Bonus',
      expectedDate: const CalendarDate(2026, 9, 7),
      amount: Decimal.fromInt(1000),
      budgetPeriodId: period.id,
    );
    final Payment expense = await repos.payments.create(
      spaceId: space.id,
      title: 'Rent',
      amount: Decimal.fromInt(1200),
      dueDate: const CalendarDate(2026, 9, 17),
      expenseType: ExpenseType.mandatory,
      budgetPeriodId: period.id,
    );
    ledgerOn = (CalendarDate today, {Decimal? rent}) => buildPeriodLedger(
      period: period,
      payments: <Payment>[expense.copyWith(amount: rent)],
      incomes: <Income>[income],
      anchorRuleIds: const <String>{},
      today: today,
    );
  });

  tearDown(() => db.close());

  Future<void> pumpFigure(WidgetTester tester, CalendarDate today) async {
    final PeriodLedger ledger = ledgerOn(today);
    await tester.pumpWidget(
      testApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => MainFigure(
              ledger: ledger,
              money: context.moneyIn('EUR'),
              label: 'Left to spend',
              what: 'what',
              startLabel: 'Income',
              shortAdvice: 'Add an income',
              endsOn: ledger.period.endDate,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a running period short today shows today and its advice', (
    WidgetTester tester,
  ) async {
    await pumpFigure(tester, const CalendarDate(2026, 9, 20));

    expect(find.text('September 20'), findsOneWidget);
    await tester.tap(find.byType(InfoButton));
    await tester.pumpAndSettle();
    expect(find.text('Add an income'), findsOneWidget);
  });

  testWidgets('the bar of the bills counts an income that is not regular', (
    WidgetTester tester,
  ) async {
    final PeriodLedger ledger = ledgerOn(
      const CalendarDate(2026, 9, 7),
      rent: Decimal.fromInt(200),
    );
    await tester.pumpWidget(
      testApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => CascadeCard(
              bills: ledger.cascade!.mandatory,
              baseRemainder: ledger.baseRemainder,
              baseCoverage: ledger.baseCoverage,
              money: context.moneyIn('EUR'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.8,
    );
  });

  testWidgets('a past period shows the day its money ran out', (
    WidgetTester tester,
  ) async {
    await pumpFigure(tester, const CalendarDate(2026, 12, 26));

    expect(find.text('September 16'), findsOneWidget);
    await tester.tap(find.byType(InfoButton));
    await tester.pumpAndSettle();
    expect(find.text('Add an income'), findsNothing);
  });
}

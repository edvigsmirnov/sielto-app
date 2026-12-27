import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/payments/payment_preview.dart';
import 'package:sielto/features/periods/period_service.dart';
import 'package:sielto/features/space/budget_ledger.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// What the expense form promises before a payment is saved.
void main() {
  late AppDatabase db;
  late Repositories repos;
  late Space space;

  const CalendarDate today = CalendarDate(2026, 3, 10);

  setUpAll(SpaceClock.initialize);

  setUp(() {
    db = inMemoryDatabase();
    repos = Repositories(
      db: db,
      clock: SpaceClock(
        timezone: 'UTC',
        now: () => DateTime.utc(2026, 3, 10, 12),
      ),
      userId: 'tester',
    );
  });

  tearDown(() => db.close());

  Future<void> createSpace(BudgetMode mode) async {
    space = await repos.spaces.create(
      title: 'Home',
      spaceType: SpaceType.family,
      budgetMode: mode,
      ownerId: 'tester',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
  }

  Future<Payment> expense(CalendarDate date, int amount) =>
      repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(amount),
        dueDate: date,
        expenseType: ExpenseType.mandatory,
      );

  PlannedPayments plan(
    List<CalendarDate> dates, {
    int amount = 40,
    int paidCount = 0,
    Payment? replacing,
  }) => PlannedPayments(
    dates: dates,
    amount: Decimal.fromInt(amount),
    paidCount: paidCount,
    replacing: replacing,
  );

  group('a Flow Space with 1000 set on 10 March', () {
    setUp(() async {
      await createSpace(BudgetMode.flow);
      await repos.spaces.setManualBalance(space.id, Decimal.fromInt(1000));
    });

    Future<PaymentPreview> preview(PlannedPayments planned) async {
      final Space current = (await repos.spaces.byId(space.id))!;
      return previewOf(
        planned,
        buildFlowLedger(
          space: current,
          payments: await repos.payments.inSpace(space.id),
          incomes: const <Income>[],
          today: today,
        ),
        balanceSet: current.balanceSet,
      )!;
    }

    const List<CalendarDate> monthly = <CalendarDate>[
      CalendarDate(2026, 2, 1),
      CalendarDate(2026, 3, 1),
      CalendarDate(2026, 4, 1),
    ];
    for (final (int paidCount, int left) in <(int, int)>[
      (0, 880),
      (1, 920),
      (3, 960),
    ]) {
      test(
        'a series from February with $paidCount paid leaves $left',
        () async {
          final PaymentPreview shown = await preview(
            plan(monthly, paidCount: paidCount),
          );
          expect(shown.before, Decimal.fromInt(1000));
          expect(shown.after, Decimal.fromInt(left));
        },
      );
    }

    test('an edit counts the payment once, with its new amount', () async {
      final Payment rent = await expense(const CalendarDate(2026, 3, 20), 300);
      final PaymentPreview shown = await preview(
        plan(<CalendarDate>[rent.dueDate], amount: 350, replacing: rent),
      );
      expect(shown.before, Decimal.fromInt(700));
      expect(shown.after, Decimal.fromInt(650));
      expect(shown.change, Decimal.fromInt(-50));
    });

    test(
      'an overdue expense marked as paid in the form still counts',
      () async {
        final Payment rent = await expense(const CalendarDate(2026, 3, 1), 300);
        final PaymentPreview shown = await preview(
          plan(
            <CalendarDate>[rent.dueDate],
            amount: 300,
            paidCount: 1,
            replacing: rent,
          ),
        );
        expect(shown.after, Decimal.fromInt(700));
        expect(shown.change, Decimal.zero);
      },
    );

    test('an expense already in the balance stays out of an edit', () async {
      final Payment rent = await repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(300),
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
        isPaid: true,
      );
      final PaymentPreview shown = await preview(
        plan(
          <CalendarDate>[rent.dueDate],
          amount: 350,
          paidCount: 1,
          replacing: rent,
        ),
      );
      expect(shown.after, Decimal.fromInt(1000));
    });

    for (final (int amount, bool isShort) in <(int, bool)>[
      (1000, false),
      (1001, true),
    ]) {
      test('an expense of $amount is short: $isShort', () async {
        final PaymentPreview shown = await preview(
          plan(const <CalendarDate>[CalendarDate(2026, 3, 20)], amount: amount),
        );
        expect(shown.isShort, isShort);
      });
    }

    test('without an amount nothing changes', () async {
      final PaymentPreview shown = await preview(
        const PlannedPayments(dates: monthly, amount: null),
      );
      expect(shown.after, Decimal.fromInt(1000));
      expect(shown.change, Decimal.zero);
    });
  });

  group('the period of April, with a salary on the 1st', () {
    Future<PaymentPreview?> preview(
      PlannedPayments planned, {
      Decimal? salary,
    }) async {
      await createSpace(BudgetMode.incomeDriven);
      final IncomeRecurrenceRule rule = await repos.incomeRules.create(
        spaceId: space.id,
        title: 'Salary',
        amount: salary,
        schedule: FixedDateSchedule(1),
        isAnchor: true,
      );
      await PeriodService(
        repos: repos,
        calendar: WorkingDayCalendar.weekendsOnly(),
      ).refresh(space, today);
      final BudgetPeriod period = (await repos.periods.incomeDrivenIn(space.id))
          .singleWhere(
            (BudgetPeriod p) => p.covers(const CalendarDate(2026, 4, 10)),
          );
      return previewOf(
        planned,
        buildPeriodLedger(
          period: period,
          payments: const <Payment>[],
          incomes: await repos.incomes.inSpace(space.id),
          anchorRuleIds: <String>{rule.id},
          today: today,
        ),
      );
    }

    test('a series counts only the payments inside the period', () async {
      final PaymentPreview? shown = await preview(
        plan(<CalendarDate>[
          for (int week = 0; week < 12; week++)
            const CalendarDate(2026, 4, 10).addDays(7 * week),
        ]),
        salary: Decimal.fromInt(3000),
      );
      // 10, 17 and 24 April.
      expect(shown?.change, Decimal.fromInt(-120));
    });

    test('a single payment counts outside the period too', () async {
      final PaymentPreview? shown = await preview(
        plan(const <CalendarDate>[CalendarDate(2026, 3, 30)]),
        salary: Decimal.fromInt(3000),
      );
      expect(shown?.change, Decimal.fromInt(-40));
    });

    test('a salary without an amount gives no preview', () async {
      expect(
        await preview(plan(const <CalendarDate>[CalendarDate(2026, 4, 10)])),
        isNull,
      );
    });
  });

  test('a Budget Space without a fund shows what is spent', () async {
    await createSpace(BudgetMode.budget);
    final Payment hotel = await expense(today, 600);
    final PaymentPreview shown = previewOf(
      plan(const <CalendarDate>[today]),
      buildBudgetLedger(
        period: await repos.periods.ensureContinuous(
          spaceId: space.id,
          startDate: today,
        ),
        payments: <Payment>[hotel],
        incomes: const <Income>[],
        today: today,
      ),
    )!;
    expect(shown.isSpent, isTrue);
    expect(shown.before, Decimal.fromInt(600));
    expect(shown.after, Decimal.fromInt(640));
    expect(shown.isShort, isFalse);
  });
}

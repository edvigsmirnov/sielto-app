import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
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
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/payments/title_field.dart';
import 'package:sielto/features/periods/period_service.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/space/space_ledger.dart';

import '../../support/test_app.dart';

/// The expense form over a real database.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  /// The salary comes between 5 and 10 March.
  const CalendarDate payday = CalendarDate(2026, 3, 10);

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
    repos = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC'),
      userId: 'user-1',
    );
    space = await repos.spaces.create(
      title: 'Home',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
  });

  tearDown(() => db.close());

  Widget harness(PaymentFormPage form) => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: Consumer(
      builder: (BuildContext context, WidgetRef ref, Widget? _) {
        if (ref.watch(currentSpaceProvider) == null) {
          return const SizedBox.shrink();
        }
        // As in the app, the screen below keeps the figures loaded.
        ref
          ..watch(incomePeriodsProvider)
          ..watch(flowLedgerProvider);
        return Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (BuildContext _) => form)),
            child: const Text('open'),
          ),
        );
      },
    ),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await settle(tester);
  }

  Future<void> openForm(WidgetTester tester, PaymentFormPage form) async {
    tester.view
      ..physicalSize = const Size(420, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(() => tester.pumpWidget(harness(form)));
    await settle(tester);
    await tap(tester, find.text('open'));
  }

  Future<void> pickDay(WidgetTester tester, Finder field, int day) async {
    await tap(tester, field);
    await tap(tester, find.text('$day').last);
    await tap(tester, find.text('OK'));
  }

  Finder saveButton() => find.widgetWithText(FilledButton, 'Save');
  Finder paidSwitch() => find.byType(Switch).last;
  Finder amountField() => find.byType(TextField).at(1);

  Future<T> onDb<T>(WidgetTester tester, Future<T> Function() run) async =>
      (await tester.runAsync(run)) as T;

  Future<List<Payment>> stored(WidgetTester tester) => onDb(
    tester,
    () async => await repos.payments.inSpace(space.id)
      ..sort((Payment a, Payment b) => a.dueDate.compareTo(b.dueDate)),
  );

  /// Three cycles; the second starts on [payday] in 2026.
  Future<List<BudgetPeriod>> createCycles({int year = 2026}) async {
    await db
        .update(db.spaces)
        .write(
          const SpacesCompanion(
            budgetMode: Value<BudgetMode>(BudgetMode.incomeDriven),
          ),
        );
    return <BudgetPeriod>[
      for (int month = 2; month <= 4; month++)
        await repos.periods.createIncomeDriven(
          spaceId: space.id,
          startDate: CalendarDate(year, month, 10),
          endDate: CalendarDate(year, month + 1, 9),
          anchorDate: CalendarDate(year, month, 10),
          windowStart: CalendarDate(year, month, 5),
          windowEnd: CalendarDate(year, month, 10),
        ),
    ];
  }

  /// Three monthly expenses of 30.
  Future<Payment> createSeries(
    WidgetTester tester, {
    required CalendarDate start,
    bool firstPaid = false,
  }) async {
    await onDb(
      tester,
      () => repos.payments.createSeries(
        spaceId: space.id,
        title: 'Gym',
        amount: Decimal.fromInt(30),
        dates: <CalendarDate>[start, start.addMonths(1), start.addMonths(2)],
        expenseType: ExpenseType.variable,
        paidCount: firstPaid ? 1 : 0,
      ),
    );
    return (await stored(tester)).first;
  }

  testWidgets('a category leaves the type of a saved expense alone', (
    WidgetTester tester,
  ) async {
    final Payment rent = await onDb(tester, () async {
      await repos.categories.create(
        spaceId: space.id,
        title: 'Fun',
        color: '#8FB996',
        expenseType: ExpenseType.variable,
      );
      return repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(300),
        dueDate: payday,
        expenseType: ExpenseType.mandatory,
      );
    });
    await openForm(tester, PaymentFormPage(paymentId: rent.id));
    await tap(tester, find.text('No category'));
    await tap(tester, find.text('Fun').last);
    await tap(tester, saveButton());

    final Payment edited = (await stored(tester)).single;
    expect(edited.categoryId, isNotNull);
    expect(edited.expenseType, ExpenseType.mandatory);
    await unmount(tester);
  });

  testWidgets('a date away from payday drops the chosen period', (
    WidgetTester tester,
  ) async {
    // Ahead of today: a period of the past is closed.
    final int year = SpaceClock(timezone: 'UTC').today().year + 1;
    await onDb(tester, () => createCycles(year: year));
    await openForm(
      tester,
      PaymentFormPage(initialDate: CalendarDate(year, 3, 8)),
    );
    await tester.enterText(find.byType(TextField).at(0), 'Food');
    await tester.enterText(amountField(), '40');
    await settle(tester);
    await tap(tester, find.text('Next period'));
    await pickDay(tester, find.byIcon(Icons.calendar_today_outlined), 20);
    expect(find.text('Next period'), findsNothing);
    await tap(tester, saveButton());

    final Payment created = (await stored(tester)).single;
    expect(created.dueDate, CalendarDate(year, 3, 20));
    expect(created.periodAssignment, PeriodAssignment.auto);
    await unmount(tester);
  });

  testWidgets('a chosen period is kept when later dates change too', (
    WidgetTester tester,
  ) async {
    // Ahead of today: a period of the past is closed.
    final int year = SpaceClock(timezone: 'UTC').today().year + 1;
    final List<BudgetPeriod> cycles = await onDb(
      tester,
      () => createCycles(year: year),
    );
    final Payment first = await createSeries(
      tester,
      start: CalendarDate(year, 3, 8),
    );
    await openForm(tester, PaymentFormPage(paymentId: first.id));
    await tester.enterText(amountField(), '35');
    await settle(tester);
    await tap(tester, find.text('Next period'));
    await tap(tester, saveButton());
    await tap(tester, find.text('This and later'));

    final List<Payment> rows = await stored(tester);
    expect(
      rows.map((Payment p) => (p.amount.toString(), p.periodAssignment)),
      <(String, PeriodAssignment)>[
        ('35', PeriodAssignment.manual),
        ('35', PeriodAssignment.auto),
        ('35', PeriodAssignment.auto),
      ],
    );
    expect(rows.first.budgetPeriodId, cycles[1].id);
    await unmount(tester);
  });

  testWidgets('an edited paid expense changes with the later dates', (
    WidgetTester tester,
  ) async {
    final Payment first = await createSeries(
      tester,
      start: payday,
      firstPaid: true,
    );
    await openForm(tester, PaymentFormPage(paymentId: first.id));
    await tester.enterText(amountField(), '35');
    await settle(tester);
    await tap(tester, saveButton());
    await tap(tester, find.text('This and later'));

    expect(
      (await stored(tester))
          .map((Payment p) => (p.dueDate, p.amount.toString(), p.isPaid)),
      <(CalendarDate, String, bool)>[
        (payday, '35', true),
        (payday.addMonths(1), '35', false),
        (payday.addMonths(2), '35', false),
      ],
    );
    await unmount(tester);
  });

  testWidgets('the preview leaves out an expense marked as paid', (
    WidgetTester tester,
  ) async {
    await onDb(
      tester,
      () => repos.spaces.setManualBalance(space.id, Decimal.fromInt(100)),
    );
    // Dated before the balance was set, so once paid it is part of it.
    await openForm(tester, const PaymentFormPage(initialDate: payday));
    await tester.enterText(find.byType(TextField).at(0), 'Food');
    await tester.enterText(amountField(), '40');
    await settle(tester);
    expect(find.text('€60.00'), findsOneWidget);

    await tap(tester, paidSwitch());

    expect(find.text('€60.00'), findsNothing);
    await unmount(tester);
  });

  group('while an earlier name is suggested', () {
    Future<TextEditingController> typeGas(WidgetTester tester) async {
      await onDb(
        tester,
        () => repos.payments.create(
          spaceId: space.id,
          title: 'Gas station',
          amount: Decimal.fromInt(40),
          dueDate: payday,
          expenseType: ExpenseType.variable,
        ),
      );
      await openForm(tester, const PaymentFormPage());
      final Finder name = find.byType(TextField).at(0);
      await tester.enterText(name, 'Gas');
      await settle(tester);
      expect(find.text('Gas station'), findsOneWidget);
      return tester.widget<TextField>(name).controller!;
    }

    testWidgets('Next keeps the typed name', (WidgetTester tester) async {
      final TextEditingController name = await typeGas(tester);

      await tester.testTextInput.receiveAction(TextInputAction.next);
      await settle(tester);

      expect(name.text, 'Gas');
      await unmount(tester);
    });

    testWidgets('an arrow key marks the name that Next then takes', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      final TextEditingController name = await typeGas(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      expect(
        tester.getSemantics(find.text('Gas station')),
        isSemantics(isSelected: true, isButton: true, hasTapAction: true),
      );
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await settle(tester);

      expect(name.text, 'Gas station');
      semantics.dispose();
      await unmount(tester);
    });
  });

  testWidgets('a form closed right after typing a name leaves no error', (
    WidgetTester tester,
  ) async {
    await openForm(tester, const PaymentFormPage());
    await tester.enterText(find.byType(TextField).at(0), 'Gas');

    await unmount(tester);
    await tester.pump(TitleField.debounce);

    expect(tester.takeException(), isNull);
  });

  testWidgets('a chosen period follows the expense to another payday', (
    WidgetTester tester,
  ) async {
    // Ahead of today: a period of the past is closed.
    final int year = SpaceClock(timezone: 'UTC').today().year + 1;
    final List<BudgetPeriod> cycles = await onDb(
      tester,
      () => createCycles(year: year),
    );
    final Payment rent = await onDb(tester, () async {
      final Payment created = await repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(300),
        dueDate: CalendarDate(year, 3, 8),
        expenseType: ExpenseType.variable,
      );
      await repos.payments.setPeriod(
        created.id,
        cycles[1].id,
        assignment: PeriodAssignment.manual,
      );
      return created;
    });
    await openForm(tester, PaymentFormPage(paymentId: rent.id));
    await tap(tester, find.byIcon(Icons.calendar_today_outlined));
    await tap(tester, find.byTooltip('Next month'));
    await tap(tester, find.text('8').last);
    await tap(tester, find.text('OK'));
    await tap(tester, saveButton());

    final Payment moved = (await stored(tester)).single;
    expect(moved.dueDate, CalendarDate(year, 4, 8));
    expect(moved.budgetPeriodId, cycles[2].id);
    expect(moved.periodAssignment, PeriodAssignment.manual);
    await unmount(tester);
  });

  testWidgets('a repeating expense shows all its payments and their total', (
    WidgetTester tester,
  ) async {
    final CalendarDate today = SpaceClock(timezone: 'UTC').today();
    await onDb(tester, () async {
      await createCycles();
      await repos.incomeRules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.incomeDriven,
        title: 'Salary',
        amount: Decimal.fromInt(3000),
        schedule: FixedDateSchedule(1),
      );
      await PeriodService(
        repos: repos,
        calendar: WorkingDayCalendar.weekendsOnly(),
      ).refresh((await repos.spaces.byId(space.id))!, today);
    });
    await openForm(tester, PaymentFormPage(initialDate: today));
    await tester.enterText(amountField(), '50');
    await tap(tester, find.text('Repeating'));
    await tap(tester, find.text('Weekly'));

    // The form starts with 12 repeats, more than one period holds.
    expect(
      find.text('12 payments, €50.00 each. Total: €600.00'),
      findsOneWidget,
    );
    await unmount(tester);
  });

  testWidgets('an expense deleted in its form comes back with Undo', (
    WidgetTester tester,
  ) async {
    final Payment rent = await onDb(
      tester,
      () => repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(300),
        dueDate: payday,
        expenseType: ExpenseType.variable,
      ),
    );
    await openForm(tester, PaymentFormPage(paymentId: rent.id));

    await tap(tester, find.byIcon(Icons.delete_outline));
    expect(find.byType(PaymentFormPage), findsNothing);
    expect(await stored(tester), isEmpty);
    await tap(tester, find.text('Undo'));

    expect((await stored(tester)).map((Payment p) => p.id), <String>[rent.id]);
    await unmount(tester);
  });

  testWidgets('a date in another year is shown with its year', (
    WidgetTester tester,
  ) async {
    final int year = SpaceClock(timezone: 'UTC').today().year + 2;
    await openForm(
      tester,
      PaymentFormPage(initialDate: CalendarDate(year, 11, 11)),
    );

    expect(find.text('November 11, $year'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('another Space clears the category, not what was typed', (
    WidgetTester tester,
  ) async {
    final Space trip = await onDb(tester, () async {
      await settings.setCurrentSpaceId(space.id);
      await repos.categories.create(
        spaceId: space.id,
        title: 'Groceries',
        color: '#8FB996',
        expenseType: ExpenseType.variable,
      );
      return repos.spaces.create(
        title: 'Trip',
        spaceType: SpaceType.trip,
        budgetMode: BudgetMode.flow,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
    });
    await openForm(tester, const PaymentFormPage());
    await tester.enterText(find.byType(TextField).at(0), 'Bread');
    await tester.enterText(amountField(), '5');
    await settle(tester);
    final ProviderContainer app = ProviderScope.containerOf(
      tester.element(find.byType(PaymentFormPage)),
    );
    await tap(tester, find.text('No category'));
    await tap(tester, find.text('Groceries').last);

    await onDb(
      tester,
      () => app.read(currentSpaceIdProvider.notifier).select(trip.id),
    );
    await settle(tester);
    await tap(tester, saveButton());

    final Payment bread = await onDb(
      tester,
      () => db.select(db.payments).getSingle(),
    );
    expect(bread.spaceId, trip.id);
    expect(bread.title, 'Bread');
    expect(bread.categoryId, isNull);
    await unmount(tester);
  });
}

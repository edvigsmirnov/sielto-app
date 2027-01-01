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
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/categories/category_form_page.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/periods/freeze_providers.dart';
import 'package:sielto/features/spaces/space_form_page.dart';

import '../support/test_app.dart';

/// The page under a form. Watches the closed periods, as the Feed does: a form
/// reads them once, when it opens.
class _Home extends ConsumerWidget {
  const _Home();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(freezeLookupProvider);
    return const Scaffold();
  }
}

/// Each form in use: filled in, saved, read back and edited.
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

  Future<void> createSpace([BudgetMode mode = BudgetMode.flow]) async {
    space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: mode,
      ownerId: 'user-1',
      timezone: 'Europe/Berlin',
      currencyCode: 'EUR',
    );
  }

  /// A period that ended long enough ago to be closed.
  Future<String> createClosedPeriod() async =>
      (await repos.periods.createIncomeDriven(
        spaceId: space.id,
        startDate: CalendarDate(2026, 8, 5),
        endDate: CalendarDate(2026, 9, 4),
        anchorDate: CalendarDate(2026, 8, 5),
      )).id;

  /// Opens a form over [_Home]. Call inside `runAsync`.
  Future<void> openForm(
    WidgetTester tester,
    void Function(BuildContext context) open,
  ) async {
    // Tall enough for a whole form.
    tester.view.physicalSize = const Size(600, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          spaceClockProvider.overrideWithValue(clock),
        ],
        home: const WithSpace(_Home()),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byType(_Home).evaluate().isNotEmpty,
      awaited: 'the page under the form',
    );
    await pumpUntilIdle(tester);
    open(tester.element(find.byType(_Home)));
    await pumpUntilIdle(tester);
  }

  void pushForm(BuildContext context, Widget form) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (BuildContext _) => form));

  Finder inField(String label, Finder matching) => find.descendant(
    of: find.byWidgetPredicate(
      (Widget w) => w is LabelledField && w.label == label,
    ),
    matching: matching,
  );

  Finder textField(String label) => inField(label, find.byType(TextField));

  Future<void> tapAndRest(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await pumpUntilIdle(tester);
  }

  /// Saves the form and waits until it closes.
  Future<void> save(WidgetTester tester, {String button = 'Save'}) async {
    // The button wakes up a frame after the last input.
    await pumpUntilIdle(tester);
    await tester.tap(find.widgetWithText(FilledButton, button));
    await pumpUntil(
      tester,
      () => find.widgetWithText(FilledButton, button).evaluate().isEmpty,
      awaited: 'the form to close',
    );
    await pumpUntilIdle(tester);
  }

  group('The expense form', () {
    testWidgets('saves what was filled in', (WidgetTester tester) async {
      late Category bills;
      late List<Payment> expenses;
      await tester.runAsync(() async {
        await createSpace();
        bills = await repos.categories.create(
          spaceId: space.id,
          title: 'Bills',
          expenseType: ExpenseType.mandatory,
        );
        await openForm(
          tester,
          (BuildContext context) =>
              openPaymentForm(context, date: CalendarDate(2026, 10, 20)),
        );

        await tester.enterText(textField('Name'), 'Rent');
        await tester.enterText(textField('Amount'), '1234.50');
        await tapAndRest(tester, find.text('No category'));
        await tapAndRest(tester, find.text('Bills'));
        await tester.enterText(textField('Note'), 'October');
        await tapAndRest(tester, find.text('Already paid'));
        await save(tester);
        expenses = await repos.payments.inSpace(space.id);
      });

      final Payment saved = expenses.single;
      expect(saved.title, 'Rent');
      expect(saved.amount, Decimal.parse('1234.50'));
      expect(saved.dueDate, CalendarDate(2026, 10, 20));
      expect(saved.categoryId, bills.id);
      expect(
        saved.expenseType,
        ExpenseType.mandatory,
        reason: 'the default of the category',
      );
      expect(saved.notes, 'October');
      expect(saved.isPaid, isTrue);

      await unmount(tester);
    });

    testWidgets('shows a saved expense and changes only what was edited', (
      WidgetTester tester,
    ) async {
      late Payment before;
      late Payment? after;
      await tester.runAsync(() async {
        await createSpace();
        await repos.categories.create(spaceId: space.id, title: 'Bills');
        final Category food = await repos.categories.create(
          spaceId: space.id,
          title: 'Food',
        );
        before = await repos.payments.create(
          spaceId: space.id,
          title: 'Groceries',
          amount: Decimal.parse('22.50'),
          dueDate: CalendarDate(2026, 10, 15),
          expenseType: ExpenseType.variable,
          categoryId: food.id,
          notes: 'Market',
        );
        await openForm(
          tester,
          (BuildContext context) =>
              openPaymentForm(context, paymentId: before.id),
        );
        expect(inField('Name', find.text('Groceries')), findsOneWidget);
        expect(inField('Amount', find.text('22.50')), findsOneWidget);
        expect(inField('Date', find.text('October 15')), findsOneWidget);
        expect(inField('Category', find.text('Food')), findsOneWidget);
        expect(inField('Note', find.text('Market')), findsOneWidget);

        await tester.enterText(textField('Amount'), '75');
        await save(tester);
        after = await repos.payments.byId(before.id);
      });

      expect(after?.amount, Decimal.fromInt(75));
      expect(after?.title, before.title);
      expect(after?.dueDate, before.dueDate);
      expect(after?.categoryId, before.categoryId);
      expect(after?.notes, before.notes);
      expect(after?.isPaid, before.isPaid);

      await unmount(tester);
    });

    testWidgets('only adds a note once the period is closed', (
      WidgetTester tester,
    ) async {
      late Payment? after;
      await tester.runAsync(() async {
        await createSpace(BudgetMode.incomeDriven);
        final Payment expense = await repos.payments.create(
          spaceId: space.id,
          title: 'Groceries',
          amount: Decimal.parse('22.50'),
          dueDate: CalendarDate(2026, 8, 10),
          expenseType: ExpenseType.variable,
          notes: 'Market',
        );
        await repos.payments.rebind(expense.id, await createClosedPeriod());
        await openForm(
          tester,
          (BuildContext context) =>
              openPaymentForm(context, paymentId: expense.id),
        );
        expect(tester.widget<TextField>(textField('Amount')).enabled, isFalse);

        await tester.enterText(textField('Add a note'), 'Receipt found');
        await save(tester);
        after = await repos.payments.byId(expense.id);
      });

      expect(after?.notes, 'Market\n---\n[added 2026-10-14]: Receipt found');
      expect(after?.amount, Decimal.parse('22.50'));

      await unmount(tester);
    });

    testWidgets('deletes every date of a repeating payment', (
      WidgetTester tester,
    ) async {
      late List<Payment> left;
      await tester.runAsync(() async {
        await createSpace();
        final String series = await repos.payments.createSeries(
          spaceId: space.id,
          title: 'Pool',
          amount: Decimal.ten,
          dates: <CalendarDate>[
            CalendarDate(2026, 10, 20),
            CalendarDate(2026, 11, 20),
          ],
          expenseType: ExpenseType.variable,
        );
        final Payment first = (await repos.payments.seriesOf(series)).first;
        await openForm(
          tester,
          (BuildContext context) =>
              openPaymentForm(context, paymentId: first.id),
        );

        await tapAndRest(tester, find.text('Delete the repeating payment'));
        await tapAndRest(tester, find.text('All of them'));
        left = await repos.payments.seriesOf(series);
      });

      expect(left, isEmpty);

      await unmount(tester);
    });
  });

  group('The income form', () {
    testWidgets('saves what was filled in', (WidgetTester tester) async {
      late List<Income> incomes;
      await tester.runAsync(() async {
        await createSpace();
        await openForm(
          tester,
          (BuildContext context) =>
              openIncomeForm(context, date: CalendarDate(2026, 10, 13)),
        );

        await tester.enterText(textField('Name'), 'Freelance');
        await tester.enterText(textField('Amount'), '800');
        await tester.enterText(textField('Note'), 'Logo');
        await tapAndRest(tester, find.text('Already received'));
        await save(tester);
        incomes = await repos.incomes.inSpace(space.id);
      });

      final Income saved = incomes.single;
      expect(saved.title, 'Freelance');
      expect(saved.amount, Decimal.fromInt(800));
      expect(saved.expectedDate, CalendarDate(2026, 10, 13));
      expect(saved.notes, 'Logo');
      expect(saved.isPaid, isTrue);

      await unmount(tester);
    });

    testWidgets('saves a regular income on the last day of the month', (
      WidgetTester tester,
    ) async {
      late List<IncomeRecurrenceRule> rules;
      await tester.runAsync(() async {
        await createSpace();
        await openForm(tester, openIncomeForm);

        await tester.enterText(textField('Name'), 'Salary');
        await tester.enterText(textField('Amount'), '2000');
        await tapAndRest(tester, find.text('Make it regular'));
        await tapAndRest(
          tester,
          inField('Day of the month', find.byType(InputDecorator)),
        );
        await tapAndRest(tester, find.text('31'));
        expect(inField('Day of the month', find.text('31')), findsOneWidget);
        await save(tester);
        rules = await repos.incomeRules.inSpace(space.id);
      });

      final IncomeRecurrenceRule saved = rules.single;
      expect(saved.title, 'Salary');
      expect(saved.amount, Decimal.fromInt(2000));
      expect(saved.scheduleType, ScheduleType.fixedDate);
      expect(saved.fixedDay, 31);

      await unmount(tester);
    });

    testWidgets('shows a saved income and changes only what was edited', (
      WidgetTester tester,
    ) async {
      late Income before;
      late Income? after;
      await tester.runAsync(() async {
        await createSpace();
        before = await repos.incomes.create(
          spaceId: space.id,
          title: 'Freelance',
          amount: Decimal.fromInt(800),
          expectedDate: CalendarDate(2026, 10, 20),
          notes: 'Logo',
        );
        await openForm(
          tester,
          (BuildContext context) =>
              openIncomeForm(context, incomeId: before.id),
        );
        expect(inField('Name', find.text('Freelance')), findsOneWidget);
        expect(inField('Expected on', find.text('October 20')), findsOneWidget);
        expect(inField('Note', find.text('Logo')), findsOneWidget);

        await tester.enterText(textField('Amount'), '950');
        await save(tester);
        after = await repos.incomes.byId(before.id);
      });

      expect(after?.amount, Decimal.fromInt(950));
      expect(after?.title, before.title);
      expect(after?.expectedDate, before.expectedDate);
      expect(after?.notes, before.notes);
      expect(after?.isPaid, before.isPaid);

      await unmount(tester);
    });

    testWidgets('only adds a note once the period is closed', (
      WidgetTester tester,
    ) async {
      late Income? after;
      await tester.runAsync(() async {
        await createSpace(BudgetMode.incomeDriven);
        final Income income = await repos.incomes.create(
          spaceId: space.id,
          title: 'Bonus',
          amount: Decimal.fromInt(300),
          expectedDate: CalendarDate(2026, 8, 10),
        );
        await repos.incomes.rebind(income.id, await createClosedPeriod());
        await openForm(
          tester,
          (BuildContext context) =>
              openIncomeForm(context, incomeId: income.id),
        );
        expect(tester.widget<TextField>(textField('Amount')).enabled, isFalse);

        await tester.enterText(textField('Add a note'), 'From work');
        await save(tester);
        after = await repos.incomes.byId(income.id);
      });

      expect(after?.notes, '[added 2026-10-14]: From work');
      expect(after?.amount, Decimal.fromInt(300));

      await unmount(tester);
    });
  });

  testWidgets('the Space form creates a Space of the chosen type', (
    WidgetTester tester,
  ) async {
    late List<Space> spaces;
    await tester.runAsync(() async {
      await createSpace();
      await openForm(
        tester,
        (BuildContext context) => pushForm(context, const SpaceFormPage()),
      );

      await tester.enterText(textField('Name'), 'Trip');
      await tapAndRest(tester, find.text('Budget'));
      expect(
        find.descendant(
          of: find.widgetWithText(SageCard, 'Budget'),
          matching: find.byIcon(Icons.radio_button_checked),
        ),
        findsOneWidget,
      );
      await save(tester, button: 'Create Space');
      spaces = await repos.spaces.watchAll().first;
    });

    final Space created = spaces.singleWhere((Space s) => s.id != space.id);
    expect(created.title, 'Trip');
    expect(created.budgetMode, BudgetMode.budget);
    expect(created.storageMode, StorageMode.local);

    await unmount(tester);
  });

  testWidgets('the category form saves name, colour and type', (
    WidgetTester tester,
  ) async {
    late List<Category> categories;
    await tester.runAsync(() async {
      await createSpace();
      await openForm(
        tester,
        (BuildContext context) => pushForm(context, const CategoryFormPage()),
      );

      await tester.enterText(textField('Name'), 'Bills');
      await tapAndRest(tester, find.bySemanticsLabel('Colour 3'));
      await tapAndRest(tester, find.text('Mandatory'));
      await save(tester);
      categories = await repos.categories.inSpace(space.id);
    });

    final Category saved = categories.single;
    expect(saved.title, 'Bills');
    expect(saved.color, '#A34B3A');
    expect(saved.expenseType, ExpenseType.mandatory);

    await unmount(tester);
  });
}

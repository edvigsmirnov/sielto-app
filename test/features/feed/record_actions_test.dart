import 'package:decimal/decimal.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_page.dart';

import '../../support/test_app.dart';

/// What the Feed does to one entry: tick, swipe, tap and menu.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late SpaceClock clock;
  late Repositories repos;
  late Space space;

  final CalendarDate dueDate = CalendarDate(2026, 10, 15);

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
    clock = SpaceClock(
      timezone: 'Europe/Berlin',
      now: () => DateTime.utc(2026, 10, 14, 10),
    );
    repos = Repositories(db: db, clock: clock, userId: 'user-1');
    space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'user-1',
      timezone: 'Europe/Berlin',
      currencyCode: 'EUR',
    );
  });

  tearDown(() => db.close());

  Future<String> addExpense({
    ExpenseType type = ExpenseType.variable,
    bool isPaid = false,
  }) async => (await repos.payments.create(
    spaceId: space.id,
    title: 'Groceries',
    amount: Decimal.parse('22.50'),
    dueDate: dueDate,
    expenseType: type,
    isPaid: isPaid,
  )).id;

  Future<String> addIncome({Decimal? amount}) async =>
      (await repos.incomes.create(
        spaceId: space.id,
        title: 'Salary',
        amount: amount,
        expectedDate: dueDate,
      )).id;

  /// Shows the Feed with the entry [title]. Call inside `runAsync`.
  Future<void> openFeed(WidgetTester tester, String title) async {
    await tester.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          spaceClockProvider.overrideWithValue(clock),
        ],
        home: const WithSpace(FeedPage()),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text(title).evaluate().isNotEmpty,
      awaited: 'the entry $title',
    );
    await pumpUntilIdle(tester);
  }

  Future<void> tapAndRest(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await pumpUntilIdle(tester);
  }

  Future<void> openMenu(WidgetTester tester, String title) async {
    await tester.tap(find.text(title), buttons: kSecondaryButton);
    await pumpUntilIdle(tester);
  }

  testWidgets('the circle marks an expense as paid', (
    WidgetTester tester,
  ) async {
    late Payment? expense;
    await tester.runAsync(() async {
      final String id = await addExpense();
      await openFeed(tester, 'Groceries');

      await tapAndRest(tester, find.bySemanticsLabel('Mark as paid'));
      expense = await repos.payments.byId(id);
    });

    expect(expense?.isPaid, isTrue);
    expect(find.bySemanticsLabel('Mark as not paid'), findsOneWidget);

    await unmount(tester);
  });

  for (final (String answer, bool staysPaid) in <(String, bool)>[
    ('Cancel', true),
    ('Continue', false),
  ]) {
    testWidgets('unmarking a mandatory expense asks first: $answer', (
      WidgetTester tester,
    ) async {
      late Payment? expense;
      await tester.runAsync(() async {
        final String id = await addExpense(
          type: ExpenseType.mandatory,
          isPaid: true,
        );
        await openFeed(tester, 'Groceries');

        await tapAndRest(tester, find.bySemanticsLabel('Mark as not paid'));
        await tapAndRest(tester, find.text(answer));
        expense = await repos.payments.byId(id);
      });

      expect(expense?.isPaid, staysPaid);

      await unmount(tester);
    });
  }

  testWidgets('the circle of an income asks when it arrived', (
    WidgetTester tester,
  ) async {
    late Income? income;
    await tester.runAsync(() async {
      final String id = await addIncome(amount: Decimal.fromInt(2000));
      await openFeed(tester, 'Salary');

      await tapAndRest(tester, find.bySemanticsLabel('Mark as received'));
      expect(find.bySemanticsLabel('Actually received on'), findsOneWidget);
      await tapAndRest(tester, find.text('Save'));
      income = await repos.incomes.byId(id);
    });

    expect(income?.isPaid, isTrue);
    expect(income?.actualDate, dueDate);

    await unmount(tester);
  });

  testWidgets('the circle of an income without an amount opens its form', (
    WidgetTester tester,
  ) async {
    late Income? income;
    await tester.runAsync(() async {
      final String id = await addIncome();
      await openFeed(tester, 'Salary');

      await tapAndRest(tester, find.bySemanticsLabel('Mark as received'));
      income = await repos.incomes.byId(id);
    });

    expect(find.text('Edit income'), findsOneWidget);
    expect(income?.isPaid, isFalse);

    await unmount(tester);
  });

  testWidgets('a swipe deletes an entry and Undo brings it back', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await addExpense();
      await openFeed(tester, 'Groceries');

      await tester.drag(find.text('Groceries'), const Offset(500, 0));
      await pumpUntil(
        tester,
        () => find.text('Undo').hitTestable().evaluate().isNotEmpty,
        awaited: 'the message with Undo',
      );
      expect(find.text('Deleted "Groceries"'), findsOneWidget);
      expect(await repos.payments.inSpace(space.id), isEmpty);

      await tester.tap(find.text('Undo'));
      await pumpUntilIdle(tester);
    });

    expect(find.text('Groceries'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('a tap opens the entry in its form', (WidgetTester tester) async {
    await tester.runAsync(() async {
      await addExpense();
      await openFeed(tester, 'Groceries');

      await tapAndRest(tester, find.text('Groceries'));
    });

    expect(find.text('Edit expense'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Groceries'), findsOneWidget);
    expect(find.widgetWithText(TextField, '22.50'), findsOneWidget);

    await unmount(tester);
  });

  for (final (String action, String date) in <(String, String)>[
    ('Duplicate to the day before', 'October 14'),
    ('Duplicate to the day after', 'October 16'),
  ]) {
    testWidgets('$action opens an unsaved copy', (WidgetTester tester) async {
      late List<Payment> expenses;
      await tester.runAsync(() async {
        await addExpense();
        await openFeed(tester, 'Groceries');

        await openMenu(tester, 'Groceries');
        await tapAndRest(tester, find.text(action));
        expenses = await repos.payments.inSpace(space.id);
      });

      expect(find.text('Add expense'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Groceries'), findsOneWidget);
      expect(find.textContaining(date), findsOneWidget);
      expect(expenses, hasLength(1));

      await unmount(tester);
    });
  }

  testWidgets('an entry added on the day before starts empty', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await addExpense();
      await openFeed(tester, 'Groceries');

      await openMenu(tester, 'Groceries');
      await tapAndRest(tester, find.text('Add on the day before'));
    });

    expect(find.text('Add expense'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Groceries'), findsNothing);
    expect(find.textContaining('October 14'), findsOneWidget);

    await unmount(tester);
  });
}

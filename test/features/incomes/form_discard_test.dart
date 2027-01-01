import 'package:decimal/decimal.dart';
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
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/incomes/income_rule_form_page.dart';
import 'package:sielto/features/payments/payment_form_page.dart';

import '../../support/test_app.dart';

/// Going back from the three forms of a record, with and without edits.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  const CalendarDate day = CalendarDate(2026, 3, 20);

  /// Shown with a separator, 3,000, while the database gives 3000.
  final Decimal amount = Decimal.fromInt(3000);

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

  Widget harness(Widget form) => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: WithSpace(
      Scaffold(
        body: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => form)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

  Future<IncomeRecurrenceRule> createRule() => repos.incomeRules.create(
    spaceId: space.id,
    title: 'Record',
    amount: amount,
    schedule: FixedDateSchedule(20),
  );

  final Map<String, Future<Widget> Function()> forms =
      <String, Future<Widget> Function()>{
        'expense': () async => PaymentFormPage(
          paymentId: (await repos.payments.create(
            spaceId: space.id,
            title: 'Record',
            amount: amount,
            dueDate: day,
            expenseType: ExpenseType.variable,
          )).id,
        ),
        'income': () async => IncomeFormPage(
          incomeId: (await repos.incomes.create(
            spaceId: space.id,
            title: 'Record',
            amount: amount,
            expectedDate: day,
          )).id,
        ),
        'regular income': () async =>
            IncomeRuleFormPage(rule: await createRule()),
      };

  /// Opens the form of a saved record.
  Future<void> openForm(
    WidgetTester tester,
    Future<Widget> Function() create,
  ) async {
    tester.view
      ..physicalSize = const Size(420, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(
      () async => tester.pumpWidget(harness(await create())),
    );
    await settle(tester);
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.text('3,000'), findsOneWidget);
  }

  Future<void> goBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  for (final MapEntry<String, Future<Widget> Function()> form
      in forms.entries) {
    testWidgets('the ${form.key} form closes at once without an edit', (
      WidgetTester tester,
    ) async {
      await openForm(tester, form.value);

      await goBack(tester);

      expect(find.text('Discard your changes?'), findsNothing);
      expect(find.text('open'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the ${form.key} form asks before it drops an amount', (
      WidgetTester tester,
    ) async {
      await openForm(tester, form.value);
      await tester.enterText(find.text('3,000'), '3500');

      await goBack(tester);

      expect(find.text('Discard your changes?'), findsOneWidget);
      expect(find.text('3,500'), findsOneWidget);
      await unmount(tester);
    });
  }
}

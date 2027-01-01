import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/choice_field.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/incomes/income_rule_form_page.dart';

import '../../support/test_app.dart';

/// The income form over a real database.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  const CalendarDate expected = CalendarDate(2026, 3, 20);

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

  Widget harness(Widget form, SpaceClock? clock) => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
      if (clock != null) ...[
        spaceClockProvider.overrideWithValue(clock),
        repositoriesProvider.overrideWithValue(
          Repositories(db: db, clock: clock, userId: 'user-1'),
        ),
      ],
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

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await settle(tester);
  }

  Future<void> openForm(
    WidgetTester tester,
    Widget form, {
    SpaceClock? clock,
  }) async {
    tester.view
      ..physicalSize = const Size(420, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(() => tester.pumpWidget(harness(form, clock)));
    await settle(tester);
    await tap(tester, find.text('open'));
  }

  Future<void> pickDay(WidgetTester tester, Finder field, int day) async {
    await tap(tester, field);
    await tap(tester, find.text('$day').last);
    await tap(tester, find.text('OK'));
  }

  Finder dateFields() => find.byIcon(Icons.calendar_today_outlined);
  Finder receivedSwitch() => find.byType(Switch).last;
  Finder saveButton() => find.widgetWithText(FilledButton, 'Save');

  Future<Income> createIncome(WidgetTester tester, {Decimal? amount}) async =>
      (await tester.runAsync(() async {
        final IncomeRecurrenceRule rule = await repos.incomeRules.create(
          spaceId: space.id,
          title: 'Salary',
          amount: amount,
          schedule: FixedDateSchedule(20),
        );
        return repos.incomes.create(
          spaceId: space.id,
          title: 'Salary',
          expectedDate: expected,
          amount: amount,
          recurrenceRuleId: rule.id,
        );
      }))!;

  Future<Income> stored(WidgetTester tester) async =>
      (await tester.runAsync(() => repos.incomes.inSpace(space.id)))!.single;

  final Map<String, Future<void> Function(WidgetTester)> questions =
      <String, Future<void> Function(WidgetTester)>{
        'This income repeats': (WidgetTester tester) =>
            tester.enterText(find.byType(TextField).at(1), '350'),
        'Mark the other dates as received too?': (WidgetTester tester) =>
            tester.tap(receivedSwitch()),
      };
  for (final MapEntry<String, Future<void> Function(WidgetTester)> question
      in questions.entries) {
    testWidgets('dismissing "${question.key}" keeps the form open', (
      WidgetTester tester,
    ) async {
      final Income income = await createIncome(
        tester,
        amount: Decimal.fromInt(300),
      );
      await openForm(tester, IncomeFormPage(incomeId: income.id));
      await question.value(tester);
      await settle(tester);
      await tap(tester, saveButton());
      expect(find.text(question.key), findsOneWidget);

      await tester.binding.handlePopRoute();
      await settle(tester);

      expect(find.text(question.key), findsNothing);
      expect(find.byType(IncomeFormPage), findsOneWidget);
      expect(await stored(tester), income);
      await unmount(tester);
    });
  }

  testWidgets('a new received income keeps the chosen date of receipt', (
    WidgetTester tester,
  ) async {
    await openForm(tester, const IncomeFormPage(initialDate: expected));
    await tester.enterText(find.byType(TextField).at(0), 'Gift');
    await tester.enterText(find.byType(TextField).at(1), '50');
    await tap(tester, receivedSwitch());
    await pickDay(tester, dateFields().last, 10);
    await tap(tester, saveButton());

    final Income income = await stored(tester);
    expect(income.expectedDate, expected);
    expect(income.actualDate, const CalendarDate(2026, 3, 10));
    await unmount(tester);
  });

  testWidgets('the date of receipt follows the expected date until chosen', (
    WidgetTester tester,
  ) async {
    await openForm(tester, const IncomeFormPage(initialDate: expected));
    await tester.enterText(find.byType(TextField).at(0), 'Gift');
    await tester.enterText(find.byType(TextField).at(1), '50');
    await tap(tester, receivedSwitch());
    await pickDay(tester, dateFields().first, 10);
    await tap(tester, saveButton());

    expect((await stored(tester)).actualDate, const CalendarDate(2026, 3, 10));
    await unmount(tester);
  });

  testWidgets('a regular income has no note and saves without an amount', (
    WidgetTester tester,
  ) async {
    await openForm(tester, const IncomeFormPage(initialDate: expected));
    await tester.enterText(find.byType(TextField).at(0), 'Salary');
    await tap(tester, receivedSwitch());
    expect(tester.widget<FilledButton>(saveButton()).enabled, isFalse);

    await tap(tester, find.byType(Switch).first);

    expect(find.text('Note'), findsNothing);
    expect(tester.widget<FilledButton>(saveButton()).enabled, isTrue);
    await unmount(tester);
  });

  testWidgets('a regular income starts on the day chosen before', (
    WidgetTester tester,
  ) async {
    await openForm(tester, const IncomeFormPage(initialDate: expected));

    await tap(tester, find.byType(Switch).first);

    expect(find.widgetWithText(ChoiceField<int>, '20'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a schedule changed and set back closes without a question', (
    WidgetTester tester,
  ) async {
    await openForm(tester, const IncomeFormPage(regular: true));
    await tap(tester, find.text('A weekday'));
    await tap(tester, find.text('A fixed date'));

    await tester.binding.handlePopRoute();
    await settle(tester);

    expect(find.byType(IncomeFormPage), findsNothing);
    await unmount(tester);
  });

  /// The next form opens in a Space that plans by its incomes.
  Future<void> planByIncomes(WidgetTester tester) => tester.runAsync(
    () => db
        .update(db.spaces)
        .write(
          const SpacesCompanion(
            budgetMode: Value<BudgetMode>(BudgetMode.incomeDriven),
          ),
        ),
  );

  testWidgets('a regular income adds the earlier dates asked for', (
    WidgetTester tester,
  ) async {
    await planByIncomes(tester);
    await openForm(
      tester,
      const IncomeFormPage(regular: true),
      clock: SpaceClock(
        timezone: 'UTC',
        now: () => DateTime.utc(2026, 10, 14, 12),
      ),
    );
    await tester.enterText(find.byType(TextField).at(0), 'Salary');
    await tester.enterText(find.byType(TextField).at(1), '50');
    await settle(tester);
    await tap(tester, saveButton());
    await tap(tester, find.text('Yes, it arrived'));
    await tap(tester, find.text('3 months back'));

    final List<Income> incomes = (await tester.runAsync(
      () => repos.incomes.inSpace(space.id),
    ))!;
    expect(
      <String>[
        for (final Income i in incomes)
          if (i.isPaid) i.expectedDate.toIso(),
      ],
      <String>['2026-07-01', '2026-08-03', '2026-09-01', '2026-10-01'],
    );
    await unmount(tester);
  });

  testWidgets('the number of earlier months takes digits only', (
    WidgetTester tester,
  ) async {
    await planByIncomes(tester);
    await openForm(tester, const IncomeFormPage(regular: true));
    await tester.enterText(find.byType(TextField).at(0), 'Salary');
    await tester.enterText(find.byType(TextField).at(1), '50');
    await settle(tester);
    await tap(tester, saveButton());
    await tap(tester, find.text('Yes, it arrived'));
    await tap(tester, find.text('Another number of months'));

    await tester.enterText(find.byType(TextField).last, 'five');
    await settle(tester);
    expect(tester.widget<FilledButton>(saveButton().last).enabled, isFalse);
    await tester.enterText(find.byType(TextField).last, '2');
    await settle(tester);

    expect(tester.widget<FilledButton>(saveButton().last).enabled, isTrue);
    await unmount(tester);
  });

  for (final (bool isAnchor, int day, String note) in <(bool, int, String)>[
    (true, 18, 'The period starts on this day.'),
    (true, 22, 'This date doesn’t change the numbers.'),
    (false, 18, 'This date doesn’t change the numbers.'),
  ]) {
    testWidgets('received on the $day., anchor $isAnchor: "$note"', (
      WidgetTester tester,
    ) async {
      final Income income = (await tester.runAsync(() async {
        final IncomeRecurrenceRule rule = await repos.incomeRules.create(
          spaceId: space.id,
          title: 'Salary',
          schedule: FixedDateSchedule(20),
          isAnchor: isAnchor,
        );
        return repos.incomes.create(
          spaceId: space.id,
          title: 'Salary',
          expectedDate: expected,
          amount: Decimal.fromInt(300),
          recurrenceRuleId: rule.id,
          isPaid: true,
          actualDate: CalendarDate(2026, 3, day),
        );
      }))!;
      await openForm(tester, IncomeFormPage(incomeId: income.id));

      expect(find.text(note), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('an income deleted in its form comes back with Undo', (
    WidgetTester tester,
  ) async {
    final Income income = await createIncome(tester);
    await openForm(tester, IncomeFormPage(incomeId: income.id));

    await tap(tester, find.byIcon(Icons.delete_outline));
    expect(find.byType(IncomeFormPage), findsNothing);
    await tap(tester, find.text('Undo'));

    expect((await stored(tester)).id, income.id);
    await unmount(tester);
  });

  testWidgets('the form of a regular income deleted elsewhere closes', (
    WidgetTester tester,
  ) async {
    final IncomeRecurrenceRule rule = (await tester.runAsync(
      () => repos.incomeRules.create(
        spaceId: space.id,
        title: 'Rent',
        schedule: FixedDateSchedule(5),
      ),
    ))!;
    await openForm(tester, IncomeRuleFormPage(rule: rule));
    expect(find.byType(IncomeRuleFormPage), findsOneWidget);

    await tester.runAsync(
      () => repos.incomeRules.deleteRule(
        rule.id,
        mode: BudgetMode.flow,
        today: expected,
      ),
    );
    await settle(tester);

    expect(find.byType(IncomeRuleFormPage), findsNothing);
    await unmount(tester);
  });
}

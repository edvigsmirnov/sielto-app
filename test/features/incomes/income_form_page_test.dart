import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/incomes/income_form_page.dart';

/// The income form over a real database.
class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  const CalendarDate expected = CalendarDate(2026, 3, 20);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
    SpaceClock.initialize();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    settings = await LocalSettings.load();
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

  Widget harness(IncomeFormPage form) => EasyLocalization(
    supportedLocales: AppLocales.supported,
    path: AppLocales.path,
    fallbackLocale: AppLocales.fallback,
    startLocale: AppLocales.en,
    saveLocale: false,
    ignorePluralRules: false,
    assetLoader: const _FileAssetLoader(),
    child: ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localSettingsProvider.overrideWithValue(settings),
      ],
      child: Builder(
        builder: (BuildContext context) => MaterialApp(
          theme: SageTheme.light,
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: context.localizationDelegates,
          home: Consumer(
            builder: (BuildContext context, WidgetRef ref, Widget? _) =>
                ref.watch(currentSpaceProvider) == null
                ? const SizedBox.shrink()
                : Scaffold(
                    body: TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (BuildContext _) => form,
                        ),
                      ),
                      child: const Text('open'),
                    ),
                  ),
          ),
        ),
      ),
    ),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) => tester.runAsync(() async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });

  /// Closes the database streams, whose timers would outlive the test.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await settle(tester);
  }

  Future<void> openForm(WidgetTester tester, IncomeFormPage form) async {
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
}

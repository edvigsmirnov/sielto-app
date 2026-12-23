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
import 'package:sielto/features/incomes/income_rule_form_page.dart';
import 'package:sielto/features/payments/payment_form_page.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

/// Going back from the three forms of a record, with and without edits.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  const CalendarDate day = CalendarDate(2026, 3, 20);

  /// Shown with a separator, 3,000, while the database gives 3000.
  final Decimal amount = Decimal.fromInt(3000);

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

  Widget harness(Widget form) => EasyLocalization(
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

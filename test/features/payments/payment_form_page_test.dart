import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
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
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// The expense form over a real database.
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

  /// The salary comes between 5 and 10 March.
  const CalendarDate payday = CalendarDate(2026, 3, 10);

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

  Widget harness(PaymentFormPage form) => EasyLocalization(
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
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (BuildContext _) => form),
                  ),
                  child: const Text('open'),
                ),
              );
            },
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

  /// Three cycles; the second starts on [payday].
  Future<List<BudgetPeriod>> createCycles() async {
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
          startDate: CalendarDate(2026, month, 10),
          endDate: CalendarDate(2026, month + 1, 9),
          anchorDate: CalendarDate(2026, month, 10),
          windowStart: CalendarDate(2026, month, 5),
          windowEnd: CalendarDate(2026, month, 10),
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
    await onDb(tester, createCycles);
    await openForm(
      tester,
      const PaymentFormPage(initialDate: CalendarDate(2026, 3, 8)),
    );
    await tester.enterText(find.byType(TextField).at(0), 'Food');
    await tester.enterText(amountField(), '40');
    await settle(tester);
    await tap(tester, find.text('Next period'));
    await pickDay(tester, find.byIcon(Icons.calendar_today_outlined), 20);
    expect(find.text('Next period'), findsNothing);
    await tap(tester, saveButton());

    final Payment created = (await stored(tester)).single;
    expect(created.dueDate, const CalendarDate(2026, 3, 20));
    expect(created.periodAssignment, PeriodAssignment.auto);
    await unmount(tester);
  });

  testWidgets('a chosen period is kept when later dates change too', (
    WidgetTester tester,
  ) async {
    final List<BudgetPeriod> cycles = await onDb(tester, createCycles);
    final Payment first = await createSeries(
      tester,
      start: const CalendarDate(2026, 3, 8),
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
}

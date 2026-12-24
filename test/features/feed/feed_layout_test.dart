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
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_columns.dart';
import 'package:sielto/features/feed/feed_filter.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/feed/feed_row.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

/// Where the Feed opens, and what its rows and its search show per layout.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  const CalendarDate today = CalendarDate(2026, 3, 15);
  const Size phone = Size(400, 860);
  const Size desktop = Size(1300, 900);
  final SpaceClock clock = SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.utc(2026, 3, 15, 12),
  );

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
    repos = Repositories(db: db, clock: clock, userId: 'user-1');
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

  Widget harness({double textScale = 1}) => EasyLocalization(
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
        spaceClockProvider.overrideWithValue(clock),
      ],
      child: Builder(
        builder: (BuildContext context) => MaterialApp(
          theme: SageTheme.light,
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: context.localizationDelegates,
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Consumer(
            builder: (BuildContext context, WidgetRef ref, Widget? _) =>
                ref.watch(currentSpaceProvider) == null
                ? const SizedBox.shrink()
                : const FeedPage(),
          ),
        ),
      ),
    ),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) => tester.runAsync(() async {
    for (int i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });

  /// Closes the database streams, whose timers would outlive the test.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  Future<void> openFeed(
    WidgetTester tester,
    Size size, {
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(
      () => tester.pumpWidget(harness(textScale: textScale)),
    );
    await settle(tester);
  }

  /// One entry a day around today, in every shape a row can take.
  Future<void> createEntries() async {
    final Category food = await repos.categories.create(
      spaceId: space.id,
      title: 'Food',
    );
    const String note = 'With Tatiana, near the office, soup and tea for both';
    const String longTitle = 'Lunch with the whole family in the old town';
    for (int day = -40; day <= 40; day++) {
      await repos.payments.create(
        spaceId: space.id,
        title: day.isEven ? 'Lunch' : longTitle,
        // The test font is wide: 123.50 already goes under the title.
        amount: Decimal.parse(day % 13 == 0 ? '123.50' : '1'),
        dueDate: today.addDays(day),
        expenseType: ExpenseType.variable,
        categoryId: day % 4 < 2 ? food.id : null,
        notes: day % 5 == 0 ? null : note,
      );
    }
  }

  for (final FeedDensity density in FeedDensity.values) {
    for (final double textScale in <double>[1, 1.5, 2]) {
      testWidgets('entries with notes: the ${density.name} Feed opens at '
          'today, text scale $textScale', (WidgetTester tester) async {
        await tester.runAsync(() async {
          await settings.setFeedDensity(density);
          await createEntries();
        });

        await openFeed(tester, phone, textScale: textScale);

        final Finder header = find.byKey(
          ValueKey<String>(const FeedHeader.day(today).key),
        );
        expect(header, findsOneWidget);
        expect(
          tester.getTopLeft(header).dy,
          moreOrLessEquals(
            tester.getTopLeft(find.byType(ReorderableListView)).dy,
            epsilon: 1,
          ),
        );
        await unmount(tester);
      });
    }
  }

  for (final MapEntry<String, Size> layout in <String, Size>{
    'phone': phone,
    'desktop': desktop,
  }.entries) {
    testWidgets('a refused edit has its mark, ${layout.key}', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        final Payment payment = await repos.payments.create(
          spaceId: space.id,
          title: 'Rent',
          amount: Decimal.fromInt(12),
          dueDate: today,
          expenseType: ExpenseType.variable,
        );
        await (db.update(
          db.payments,
        )..where(($PaymentsTable t) => t.id.equals(payment.id))).write(
          const PaymentsCompanion(
            syncStatus: Value<SyncStatus>(SyncStatus.rejected),
          ),
        );
      });

      await openFeed(tester, layout.value);

      expect(find.byTooltip('Edit not accepted'), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('a table row of a closed period shows a lock', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: SageTheme.light,
        home: Scaffold(
          body: FeedRowTile(
            record: const FeedRecord(
              id: 'a',
              date: today,
              title: 'Rent',
              amount: null,
              isIncome: false,
              isPaid: false,
              sortOrder: 0,
              expenseType: ExpenseType.variable,
            ),
            table: const FeedTableCells(
              date: '15 Mar',
              leftAfter: null,
              short: false,
              layout: FeedColumnLayout(),
            ),
            isFrozen: true,
            isCovered: true,
            holdHint: 'select',
            density: FeedDensity.compact,
            money: MoneyFormat(locale: 'en', currencyCode: 'EUR'),
            category: null,
            onTap: () {},
            onTogglePaid: () {},
            onDelete: () {},
            onLongPress: () {},
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
  });

  testWidgets('a search chip opens the panel above the table on the desktop', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(12),
        dueDate: today,
        expenseType: ExpenseType.variable,
      ),
    );
    await openFeed(tester, desktop);
    ProviderScope.containerOf(tester.element(find.byType(FeedPage)))
        .read(feedFilterProvider.notifier)
        .set(const FeedFilter(query: 'rent'));
    await settle(tester);

    await tester.tap(find.text('"rent"'));
    await settle(tester);

    expect(find.byType(FeedFilterPanel), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.textContaining('1 entry'), findsOneWidget);
    await unmount(tester);
  });
}

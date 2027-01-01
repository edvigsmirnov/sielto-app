import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/money_format.dart';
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

import '../../support/test_app.dart';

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

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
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

  Widget harness({double textScale = 1}) => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
      spaceClockProvider.overrideWithValue(clock),
    ],
    textScale: textScale,
    home: WithSpace(const FeedPage()),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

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

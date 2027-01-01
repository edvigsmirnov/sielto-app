import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/calendar/calendar_page.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/feed/feed_row.dart';
import 'package:sielto/features/overdue/overdue.dart';

import '../../support/test_app.dart';

/// Where a hold on an entry opens its menu, a screen reader says so.
void main() {
  late AppDatabase db;
  late LocalSettings settings;

  const CalendarDate today = CalendarDate(2026, 3, 15);
  final SpaceClock clock = SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.utc(2026, 3, 15, 12),
  );

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
    final Repositories repos = Repositories(
      db: db,
      clock: clock,
      userId: 'user-1',
    );
    final Space space = await repos.spaces.create(
      title: 'Home',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    for (final CalendarDate day in <CalendarDate>[today, today.addDays(-3)]) {
      await repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(600),
        dueDate: day,
        expenseType: ExpenseType.mandatory,
      );
    }
  });

  tearDown(() => db.close());

  for (final (String name, Widget page) in <(String, Widget)>[
    ('the Day view', const CalendarPage()),
    (
      'Missed payments',
      OverduePage(
        money: MoneyFormat(locale: 'en', currencyCode: 'EUR'),
      ),
    ),
  ]) {
    testWidgets('a hold on an entry in $name is said to open the menu', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      addTearDown(() => unmount(tester));
      await tester.runAsync(() async {
        await tester.pumpWidget(
          testApp(
            overrides: [
              databaseProvider.overrideWithValue(db),
              localSettingsProvider.overrideWithValue(settings),
              spaceClockProvider.overrideWithValue(clock),
              calendarViewProvider.overrideWithBuild(
                (_, _) => CalendarView.day,
              ),
            ],
            home: WithSpace(page),
          ),
        );
        await pumpUntil(
          tester,
          () => find.byType(FeedRowTile).evaluate().isNotEmpty,
          awaited: 'the entry in $name',
        );
      });

      expect(holdHintOf(tester, find.byType(FeedRowTile)), 'open the menu');
      handle.dispose();
      await unmount(tester);
    });
  }
}

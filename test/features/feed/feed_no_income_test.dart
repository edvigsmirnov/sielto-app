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
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/periods/period_service.dart';

import '../../support/test_app.dart';

/// Feed figures for a cycle without income.
void main() {
  late AppDatabase db;
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
  });

  tearDown(() => db.close());

  Widget harness() => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: const WithSpace(FeedPage()),
  );

  testWidgets('a cycle whose income was deleted shows zero', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      final SpaceClock clock = SpaceClock(timezone: 'UTC');
      final CalendarDate today = clock.today();
      final Repositories repos = Repositories(
        db: db,
        clock: clock,
        userId: 'user-1',
      );
      final Space space = await repos.spaces.create(
        title: 'Household',
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.incomeDriven,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      await repos.incomeRules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.incomeDriven,
        title: 'Salary',
        amount: Decimal.parse('1000'),
        schedule: FixedDateSchedule(1),
      );
      await PeriodService(
        repos: repos,
        calendar: WorkingDayCalendar.weekendsOnly(),
      ).refresh(space, today);
      for (final Income i in await repos.incomes.inSpace(space.id)) {
        await repos.incomes.softDelete(i.id);
      }
      await repos.payments.create(
        spaceId: space.id,
        title: 'Groceries',
        amount: Decimal.parse('22.50'),
        dueDate: today,
        isPaid: true,
        expenseType: ExpenseType.variable,
      );

      await tester.pumpWidget(harness());
      await pumpUntil(
        tester,
        () => find.text('Groceries').evaluate().isNotEmpty,
        awaited: 'the expense',
      );
      await pumpUntilIdle(tester);
    });

    expect(find.text('Left to spend'), findsOneWidget);
    expect(find.text('€0.00'), findsWidgets);
    expect(find.text('—'), findsNothing);
    expect(find.text('Not covered'), findsNothing);

    await unmount(tester);
  });
}

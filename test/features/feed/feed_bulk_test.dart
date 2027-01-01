import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
import 'package:sielto/features/feed/feed_filter.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/feed/feed_selection.dart';
import 'package:sielto/features/periods/period_service.dart';

import '../../support/test_app.dart';

/// The actions on several entries: a paid expense, an unpaid one, one of a
/// closed period and an income without an amount.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late SpaceClock clock;
  late Repositories repos;
  late Space space;
  late Set<String> mixed;

  const CalendarDate today = CalendarDate(2026, 10, 14);

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
    clock = SpaceClock(
      timezone: 'UTC',
      now: () => DateTime.utc(2026, 10, 14, 10),
    );
    repos = Repositories(db: db, clock: clock, userId: 'user-1');
    // The periods from August on, as the app had them back then.
    final Repositories august = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC', now: () => DateTime.utc(2026, 8, 3)),
      userId: 'user-1',
    );
    space = await august.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    await august.incomeRules.createFirstAsAnchor(
      spaceId: space.id,
      mode: BudgetMode.incomeDriven,
      title: 'Salary',
      amount: Decimal.fromInt(3000),
      schedule: FixedDateSchedule(1),
    );
    await PeriodService(
      repos: august,
      calendar: WorkingDayCalendar.weekendsOnly(),
    ).refresh(space, const CalendarDate(2026, 8, 3));

    Future<String> spend(
      String title,
      CalendarDate day, {
      bool isPaid = false,
    }) async => (await august.payments.create(
      spaceId: space.id,
      title: title,
      amount: Decimal.fromInt(10),
      dueDate: day,
      expenseType: ExpenseType.variable,
      isPaid: isPaid,
    )).id;
    mixed = <String>{
      await spend('Rent', today, isPaid: true),
      await spend('Internet', today),
      await spend('Old bill', const CalendarDate(2026, 8, 10)),
      (await august.incomes.create(
        spaceId: space.id,
        title: 'Bonus',
        expectedDate: today,
      )).id,
    };
  });

  tearDown(() => db.close());

  /// Shows the Feed with the mixed entries selected and opens their menu.
  Future<ProviderContainer> openMenu(WidgetTester tester) async {
    // High enough for every entry of the period.
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          spaceClockProvider.overrideWithValue(clock),
          repositoriesProvider.overrideWithValue(repos),
        ],
        // The rings of the actions button never rest.
        disableAnimations: true,
        home: const WithSpace(FeedPage()),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('Internet').evaluate().isNotEmpty,
      awaited: 'the entries',
    );
    await pumpUntilIdle(tester);
    final ProviderContainer app = ProviderScope.containerOf(
      tester.element(find.byType(FeedPage)),
    );
    for (final String id in mixed) {
      app.read(feedSelectionProvider.notifier).toggle(id);
    }
    await pumpUntilIdle(tester);
    await tester.tap(find.byTooltip('Actions'));
    await pumpUntilIdle(tester);
    return app;
  }

  /// Taps [target] and waits for the message, which leaves by itself.
  Future<String> tapAndRead(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    final Finder message = find.descendant(
      of: find.byType(SnackBar),
      matching: find.byType(Text),
    );
    await pumpUntil(
      tester,
      () => message.evaluate().isNotEmpty,
      awaited: 'the message',
    );
    return tester.widget<Text>(message.first).data!;
  }

  Future<Set<String>> paidTitles() async => <String>{
    for (final Payment p in await repos.payments.inSpace(space.id))
      if (p.isPaid) p.title,
    for (final Income i in await repos.incomes.inSpace(space.id))
      if (i.isPaid) i.title,
  };

  testWidgets('marking a mixed selection leaves out what cannot be marked', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await openMenu(tester);

      final String said = await tapAndRead(
        tester,
        find.text('Mark as paid or received'),
      );

      expect(await paidTitles(), <String>{'Rent', 'Internet'});
      expect(
        said,
        'Unchanged, because their period is closed: 1 · '
        'Unchanged, because the amount is missing: 1',
      );
    });

    await unmount(tester);
  });

  testWidgets('taking the marks away changes only the marked entries', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await openMenu(tester);

      await tester.tap(find.text('Mark as not paid or received'));
      await pumpUntilIdle(tester);

      expect(await paidTitles(), isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    await unmount(tester);
  });

  testWidgets('a new category reaches every expense, closed ones too', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      final Category home = await repos.categories.create(
        spaceId: space.id,
        title: 'Home',
      );
      await openMenu(tester);

      await tester.tap(find.text('Change category'));
      await pumpUntilIdle(tester);
      await tester.tap(find.text('Home').last);
      await pumpUntilIdle(tester);

      expect(
        <String, String?>{
          for (final Payment p in await repos.payments.inSpace(space.id))
            p.title: p.categoryId,
        },
        <String, String?>{
          'Rent': home.id,
          'Internet': home.id,
          'Old bill': home.id,
        },
      );
    });

    await unmount(tester);
  });

  testWidgets(
    'deleting keeps the closed entry, and Undo brings back the rest',
    (WidgetTester tester) async {
      Future<Set<String>> titles() async => <String>{
        for (final Payment p in await repos.payments.inSpace(space.id)) p.title,
        for (final Income i in await repos.incomes.inSpace(space.id))
          if (i.title == 'Bonus') i.title,
      };
      await tester.runAsync(() async {
        await openMenu(tester);

        final String said = await tapAndRead(tester, find.text('Delete'));
        expect(
          said,
          'Deleted: 3 · Unchanged, because their period is closed: 1',
        );
        expect(await titles(), <String>{'Old bill'});

        await pumpUntil(
          tester,
          () => find.text('Undo').hitTestable().evaluate().isNotEmpty,
          awaited: 'Undo',
        );
        await tester.tap(find.text('Undo'));
        await pumpUntilIdle(tester);
        expect(await titles(), <String>{
          'Rent',
          'Internet',
          'Old bill',
          'Bonus',
        });
      });

      await unmount(tester);
    },
  );

  testWidgets('a search takes hidden entries out of the actions', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      final ProviderContainer app = await openMenu(tester);
      Navigator.of(tester.element(find.text('Delete'))).pop();
      await pumpUntilIdle(tester);

      app
          .read(feedFilterProvider.notifier)
          .set(const FeedFilter(query: 'internet'));
      await pumpUntilIdle(tester);
      expect(find.text('Selected: 1'), findsOneWidget);
      app.read(feedFilterProvider.notifier).clear();
      await pumpUntilIdle(tester);

      expect(find.text('Selected: 4'), findsOneWidget);
    });

    await unmount(tester);
  });
}

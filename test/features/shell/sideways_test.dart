import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/periods/period_service.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/shell/main_shell.dart';
import 'package:sielto/features/space/period_ledger.dart';

import '../../support/test_app.dart';

/// A phone held sideways: the content keeps the height that bars take upright.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  const CalendarDate today = CalendarDate(2026, 3, 15);
  const Size sideways = Size(914, 411);
  const Size upright = Size(411, 914);
  const double keyboardHeight = 236;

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

  /// One expense a day, [firstDay] and [lastDay] counted from today.
  Future<void> addExpenses({required int firstDay, required int lastDay}) =>
      repos.db.transaction(() async {
        for (int day = firstDay; day <= lastDay; day++) {
          await repos.payments.create(
            spaceId: space.id,
            title: 'Expense $day',
            amount: Decimal.fromInt(5),
            dueDate: today.addDays(day),
            isPaid: day < 0,
            expenseType: ExpenseType.variable,
          );
        }
      });

  Future<void> show(WidgetTester tester, Widget page, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        disableAnimations: true,
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          spaceClockProvider.overrideWithValue(clock),
          keyManagerProvider.overrideWithValue(
            DatabaseKeyManager(directory: Directory.systemTemp),
          ),
          recoveryKeySetProvider.overrideWithBuild((_, _) => true),
        ],
        home: WithSpace(page),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byType(page.runtimeType).evaluate().isNotEmpty,
      awaited: 'the page',
    );
    await pumpUntilIdle(tester);
  }

  for (final (String name, Size size, bool isBeside)
      in const <(String, Size, bool)>[
        ('a phone held sideways', sideways, true),
        ('a phone as wide as a desktop window', Size(1040, 440), true),
        ('an upright phone', upright, false),
        ('half of a split screen', Size(411, 440), false),
      ]) {
    testWidgets('the tabs of $name stand ${isBeside ? 'beside' : 'below'} '
        'the page', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await show(tester, const MainShell(), size);
      });

      expect(
        (
          rail: find.byType(NavigationRail).evaluate().length,
          bar: find.byType(NavigationBar).evaluate().length,
        ),
        (rail: isBeside ? 1 : 0, bar: isBeside ? 0 : 1),
      );
      await unmount(tester);
    });
  }

  testWidgets('a tab beside the page opens its page', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await addExpenses(firstDay: 0, lastDay: 0);
      await show(tester, const MainShell(), sideways);
      await tester.tap(find.text('Feed'));
      await pumpUntilIdle(tester);
    });

    expect(find.text('Expense 0').hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('month and views of the Calendar share a row on a small phone', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await show(tester, const MainShell(), const Size(790, 360));
      await tester.tap(find.text('Calendar'));
      await pumpUntilIdle(tester);
    });

    expect(
      tester.getCenter(find.byIcon(Icons.chevron_left)).dy,
      inInclusiveRange(
        tester.getTopLeft(find.text('Day')).dy,
        tester.getBottomLeft(find.text('Year')).dy,
      ),
    );
    await unmount(tester);
  });

  testWidgets('the Feed opens at today, under the figures', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await addExpenses(firstDay: -8, lastDay: 20);
      await show(tester, const FeedPage(), sideways);
    });

    final double figuresEnd = tester.getBottomLeft(find.text('Left to pay')).dy;
    final double todayStart = tester.getTopLeft(find.text('Today')).dy;
    expect(todayStart, greaterThan(figuresEnd));
    expect(find.text('Expense 0').hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the figures leave as the Feed scrolls down and return as it '
      'scrolls up', (WidgetTester tester) async {
    late int shownAfterDown;
    late int shownAfterUp;
    int shown() => find.text('Left to pay').hitTestable().evaluate().length;
    await tester.runAsync(() async {
      await addExpenses(firstDay: -8, lastDay: 20);
      await show(tester, const FeedPage(), sideways);
      await tester.drag(find.text('Expense 0'), const Offset(0, -160));
      await pumpUntilIdle(tester);
      shownAfterDown = shown();
      await tester.dragFrom(const Offset(450, 200), const Offset(0, 160));
      await pumpUntilIdle(tester);
      shownAfterUp = shown();
    });

    expect((down: shownAfterDown, up: shownAfterUp), (down: 0, up: 1));
    await unmount(tester);
  });

  for (final (String place, int steps, String entry)
      in const <(String, int, String)>[
        ('under the figures', 1, 'Expense -1'),
        ('out of view', 5, 'Expense -3'),
      ]) {
    testWidgets('an entry $place comes into view once it takes the focus', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await addExpenses(firstDay: -8, lastDay: 20);
        await show(tester, const FeedPage(), sideways);
        Focus.of(tester.element(find.text('Expense 0'))).requestFocus();
        await tester.pump();
        for (int step = 0; step < steps; step++) {
          FocusManager.instance.primaryFocus!.previousFocus();
          await pumpUntilIdle(tester);
        }
      });

      expect(find.text(entry).hitTestable(), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('a drag that starts on the figures scrolls the Feed', (
    WidgetTester tester,
  ) async {
    late double before;
    late double after;
    double entryTop() => tester.getTopLeft(find.text('Expense 1')).dy;
    await tester.runAsync(() async {
      await addExpenses(firstDay: -8, lastDay: 20);
      await show(tester, const FeedPage(), sideways);
      before = entryTop();
      await tester.drag(find.text('Left to pay'), const Offset(0, -60));
      await pumpUntilIdle(tester);
      after = entryTop();
    });

    expect(after, lessThan(before));
    await unmount(tester);
  });

  testWidgets('an entry above that a screen reader asks for comes into view', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await addExpenses(firstDay: -8, lastDay: 20);
      await show(tester, const FeedPage(), sideways);
      tester
          .renderObject(find.text('Expense -2', skipOffstage: false))
          .showOnScreen();
      await pumpUntilIdle(tester);
    });

    expect(find.text('Expense -2').hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the next period is selected once its first day is on top', (
    WidgetTester tester,
  ) async {
    late int lastDayBefore;
    late CalendarDate? selectedStart;
    await tester.runAsync(() async {
      space = await repos.spaces.create(
        title: 'Salaried',
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.incomeDriven,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      await settings.setCurrentSpaceId(space.id);
      await repos.incomeRules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.incomeDriven,
        title: 'Salary',
        amount: Decimal.fromInt(1000),
        schedule: FixedDateSchedule(20),
      );
      await PeriodService(
        repos: repos,
        calendar: WorkingDayCalendar.weekendsOnly(),
      ).refresh(space, today);
      await addExpenses(firstDay: -8, lastDay: 20);
      await show(tester, const FeedPage(), sideways);

      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(FeedPage)),
      );
      CalendarDate? startOfSelected() => container
          .read(incomePeriodsProvider)
          .where(
            (BudgetPeriod p) =>
                p.id == container.read(selectedPeriodIdProvider),
          )
          .firstOrNull
          ?.startDate;
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(find.byType(CustomScrollView)),
      );
      for (
        int step = 0;
        step < 300 && startOfSelected() != const CalendarDate(2026, 3, 20);
        step++
      ) {
        await finger.moveBy(const Offset(0, -10));
        await tester.pump();
      }
      selectedStart = startOfSelected();
      await finger.up();
      await pumpUntilIdle(tester);
      lastDayBefore = find.text('Expense 4').hitTestable().evaluate().length;
    });

    expect(
      (selected: selectedStart, entriesBeforeIt: lastDayBefore),
      (selected: const CalendarDate(2026, 3, 20), entriesBeforeIt: 0),
    );
    await unmount(tester);
  });

  testWidgets('the figures are back after a turn that moves a short Feed to '
      'its top', (WidgetTester tester) async {
    await tester.runAsync(() async {
      await addExpenses(firstDay: 0, lastDay: 2);
      await show(tester, const FeedPage(), sideways);
      await tester.drag(find.text('Expense 0'), const Offset(0, -160));
      await pumpUntilIdle(tester);
      tester.view.physicalSize = upright;
      await pumpUntilIdle(tester);
      tester.view.physicalSize = sideways;
      await pumpUntilIdle(tester);
    });

    expect(find.text('Left to pay').hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a figure of eight digits stays on one line on a small phone', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await repos.payments.create(
        spaceId: space.id,
        title: 'House',
        amount: Decimal.fromInt(12345678),
        dueDate: today,
        isPaid: false,
        expenseType: ExpenseType.variable,
      );
      await show(tester, const FeedPage(), const Size(640, 360));
    });

    final Finder tile = find.ancestor(
      of: find.text('Left to pay'),
      matching: find.byType(InkWell),
    );
    final Finder amount = find.descendant(
      of: tile,
      matching: find.textContaining('12,345,678'),
    );
    expect(
      tester.getBottomLeft(amount).dy,
      lessThan(tester.getBottomLeft(tile).dy),
    );
    await unmount(tester);
  });

  for (final (String name, Size size, bool isSaveShown)
      in const <(String, Size, bool)>[
        ('sideways, without Save', sideways, false),
        ('upright, with Save', upright, true),
      ]) {
    testWidgets('the keyboard leaves the focused field in view $name', (
      WidgetTester tester,
    ) async {
      late Rect field;
      await tester.runAsync(() async {
        await show(tester, const PaymentFormPage(), size);
        await tester.tap(find.byType(TextField).first);
        tester.view.viewInsets = const FakeViewPadding(bottom: keyboardHeight);
        await pumpUntilIdle(tester);
        field = tester.getRect(find.byType(EditableText).first);
      });

      expect(find.byType(EditableText).first.hitTestable(), findsOneWidget);
      expect(field.bottom, lessThan(size.height - keyboardHeight));
      expect(
        find.text('Save').hitTestable(),
        isSaveShown ? findsOneWidget : findsNothing,
      );
      await unmount(tester);
    });
  }

  testWidgets('Save returns when the keyboard closes sideways', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await show(tester, const PaymentFormPage(), sideways);
      await tester.tap(find.byType(TextField).first);
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboardHeight);
      await pumpUntilIdle(tester);
      tester.view.viewInsets = FakeViewPadding.zero;
      await pumpUntilIdle(tester);
    });

    expect(find.text('Save').hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('every key of the PIN page is in reach sideways', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await show(
        tester,
        Scaffold(
          body: PinEntry(title: 'Enter your PIN', onAccepted: (String _) {}),
        ),
        sideways,
      );
    });

    final List<String> reachable = <String>[
      for (int digit = 0; digit <= 9; digit++)
        if (find.text('$digit').hitTestable().evaluate().isNotEmpty) '$digit',
    ];
    expect(reachable, <String>[for (int d = 0; d <= 9; d++) '$d']);
    await unmount(tester);
  });

  Future<void> openNewPin(WidgetTester tester, Size size) async {
    await show(
      tester,
      Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () => choosePin(context),
          child: const Text('Open'),
        ),
      ),
      size,
    );
    await tester.tap(find.text('Open'));
    await pumpUntilIdle(tester);
  }

  testWidgets(
    'the keys for a new PIN stand between the bars of a small phone',
    (WidgetTester tester) async {
      const double barHeight = 48;
      const Size phone = Size(800, 360);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: barHeight);
      await tester.runAsync(() => openNewPin(tester, phone));

      expect(
        tester.getRect(find.byTooltip('Erase')).bottom,
        lessThanOrEqualTo(phone.height - barHeight),
      );
      await unmount(tester);
    },
  );

  testWidgets('the keys stay in place when the new PIN is repeated', (
    WidgetTester tester,
  ) async {
    late Rect first;
    await tester.runAsync(() async {
      await openNewPin(tester, sideways);
      first = tester.getRect(find.text('5'));
      for (int digit = 0; digit < 4; digit++) {
        await tester.tap(find.text('5'));
        await tester.pump();
      }
      await tester.tap(find.byTooltip('Continue'));
      await pumpUntilIdle(tester);
    });

    expect(find.text('Repeat the PIN'), findsOneWidget);
    expect(tester.getRect(find.text('5')), first);
    await unmount(tester);
  });
}

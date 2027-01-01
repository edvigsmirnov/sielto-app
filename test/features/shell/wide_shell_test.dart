import 'dart:async';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/calendar/calendar_page.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/calendar/day_view.dart';
import 'package:sielto/features/dashboard/dashboard_page.dart';
import 'package:sielto/features/feed/feed_columns.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/members/members_page.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/settings/settings_page.dart';
import 'package:sielto/features/shell/app_header.dart';
import 'package:sielto/features/shell/columns_bar.dart';
import 'package:sielto/features/shell/main_shell.dart';
import 'package:sielto/features/shell/shell_tab.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/spaces/space_switcher_sheet.dart';
import 'package:sielto/features/sync/activity.dart';
import 'package:sielto/features/sync/sync_controller.dart';

import '../../support/test_app.dart';

/// The panels and columns of wide windows.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  const CalendarDate today = CalendarDate(2026, 3, 15);
  const Size oneColumn = Size(1100, 900);
  const Size threeColumns = Size(1500, 900);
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
    await settings.setCurrentSpaceId(space.id);
    await repos.payments.create(
      spaceId: space.id,
      title: 'Cinema',
      amount: Decimal.fromInt(12),
      dueDate: today,
      expenseType: ExpenseType.variable,
    );
  });

  tearDown(() => db.close());

  Widget harness() => testApp(
    // The button for the selected entries pulses without end.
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
    home: WithSpace(const MainShell()),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

  Future<ProviderContainer> openShell(WidgetTester tester, Size size) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(() => tester.pumpWidget(harness()));
    await settle(tester);
    return ProviderScope.containerOf(tester.element(find.byType(MainShell)));
  }

  Future<void> pressCtrlN(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
  }

  /// Opens a new expense in the panel and types a title.
  Future<void> typeEntry(WidgetTester tester) async {
    await pressCtrlN(tester);
    await tester.enterText(
      find
          .descendant(
            of: find.byType(PaymentFormPage),
            matching: find.byType(TextField),
          )
          .first,
      'Dentist',
    );
    await settle(tester);
    expect(find.text('Dentist'), findsOneWidget);
  }

  final Map<String, Future<void> Function(WidgetTester)> replacements =
      <String, Future<void> Function(WidgetTester)>{
        'another entry': (WidgetTester tester) => tester.tap(
          find.descendant(
            of: find.byType(FeedPage),
            matching: find.text('Cinema'),
          ),
        ),
        'Ctrl+N': pressCtrlN,
        'the profile': (WidgetTester tester) =>
            tester.tap(find.byType(SettingsButton).first),
      };
  for (final MapEntry<String, Future<void> Function(WidgetTester)> next
      in replacements.entries) {
    testWidgets(
      'opening ${next.key} asks before it drops an unfinished entry',
      (WidgetTester tester) async {
        await openShell(tester, threeColumns);
        await typeEntry(tester);

        await next.value(tester);
        await settle(tester);
        expect(find.text('Discard your changes?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await settle(tester);
        expect(find.text('Dentist'), findsOneWidget);

        await next.value(tester);
        await settle(tester);
        await tester.tap(find.text('Discard'));
        await settle(tester);
        expect(find.text('Dentist'), findsNothing);
        await unmount(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  for (final (String layout, Size size) in <(String, Size)>[
    ('one column', oneColumn),
    ('three columns', threeColumns),
  ]) {
    testWidgets('$layout: Select and an arrow reorder the Feed table', (
      WidgetTester tester,
    ) async {
      await repos.payments.create(
        spaceId: space.id,
        title: 'Bakery',
        amount: Decimal.fromInt(3),
        dueDate: today,
        expenseType: ExpenseType.variable,
      );
      final ProviderContainer container = await openShell(tester, size);
      container.read(shellTabProvider.notifier).show(ShellTabController.feed);
      await settle(tester);
      Finder inFeed(Finder f) =>
          find.descendant(of: find.byType(FeedPage), matching: f);
      bool cinemaIsFirst() =>
          tester.getTopLeft(inFeed(find.text('Cinema'))).dy <
          tester.getTopLeft(inFeed(find.text('Bakery'))).dy;
      expect(cinemaIsFirst(), isTrue);

      await tester.tap(inFeed(find.text('Select')));
      await settle(tester);
      expect(inFeed(find.text('Select')), findsNothing);
      await tester.tap(inFeed(find.text('Cinema')));
      await settle(tester);
      await tester.tap(inFeed(find.byTooltip('Move down')));
      await settle(tester);

      expect(cinemaIsFirst(), isFalse);
      expect(inFeed(find.text('Selected: 1')), findsOneWidget);
      await unmount(tester);
    });
  }

  for (final (String layout, Size size, List<String> columns, String calendar)
      in const <(String, Size, List<String>, String)>[
        (
          'three columns',
          threeColumns,
          <String>['Home', 'Balance', 'Cinema'],
          'March 2026',
        ),
        (
          'one column',
          Size(1100, 900),
          <String>['Home', 'Balance'],
          'Calendar',
        ),
      ]) {
    testWidgets('$layout: a screen reader finds every part on screen', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      String announced() => <String>[
        for (final SemanticsNode node
            in tester.semantics.simulatedAccessibilityTraversal())
          node.label,
      ].join('\n');
      Matcher containsAllOf(List<String> parts) =>
          allOf(<Matcher>[for (final String part in parts) contains(part)]);

      await openShell(tester, size);
      expect(announced(), containsAllOf(<String>[...columns, calendar]));

      await typeEntry(tester);
      expect(announced(), containsAllOf(<String>[...columns, 'Already paid']));

      // A question covers the whole window.
      await tester.tap(find.byType(SettingsButton).first);
      await settle(tester);
      expect(announced(), contains('Discard your changes?'));
      expect(announced(), isNot(contains('Balance')));
      handle.dispose();
      await unmount(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets('the Feed buttons keep their words whole beside a panel', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(
      tester,
      const Size(1000, 900),
    );
    container.read(shellTabProvider.notifier).show(ShellTabController.feed);
    await settle(tester);
    await tester.tap(find.byType(SettingsButton).first);
    await settle(tester);

    final Finder add = find
        .descendant(of: find.byType(FeedPage), matching: find.text('Add'))
        .hitTestable();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(add, findsOneWidget);
    final double fontSize = Theme.of(tester.element(add))
        .textTheme
        .labelLarge!
        .fontSize!;
    expect(tester.getSize(add).height, lessThan(2 * fontSize));
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the Feed names its keys for search and a new expense', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(tester, oneColumn);
    container.read(shellTabProvider.notifier).show(ShellTabController.feed);
    await settle(tester);
    // The toolbar holds an invisible copy of its buttons.
    expect(
      findTooltip('Search and filter (Ctrl+F)').hitTestable(),
      findsOneWidget,
    );

    await tester.tap(
      find
          .descendant(of: find.byType(FeedPage), matching: find.text('Add'))
          .hitTestable(),
    );
    await settle(tester);

    expect(
      tester.getCenter(find.text('Ctrl+N')).dy,
      closeTo(tester.getCenter(find.text('Add expense')).dy, 1),
    );
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('selecting in the Feed table says "click"', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(tester, oneColumn);
    container.read(shellTabProvider.notifier).show(ShellTabController.feed);
    await settle(tester);

    await tester.tap(
      find
          .descendant(of: find.byType(FeedPage), matching: find.text('Select'))
          .hitTestable(),
    );
    await settle(tester);

    expect(find.text('Click entries to select them'), findsOneWidget);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('Fit to contents in the columns menu sets and keeps the widths', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(tester, oneColumn);
    container.read(shellTabProvider.notifier).show(ShellTabController.feed);
    await settle(tester);
    expect(container.read(feedColumnsProvider).widths, isEmpty);

    await tester.tap(find.byTooltip('Columns'));
    await settle(tester);
    await tester.tap(find.text('Fit to contents'));
    await settle(tester);

    final FeedColumnLayout fitted = container.read(feedColumnsProvider);
    expect(fitted.widths.keys, contains(FeedColumn.amount));
    expect(FeedColumnLayout.decode(settings.feedColumns), fitted);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('system Back closes the panel and keeps the app open', (
    WidgetTester tester,
  ) async {
    await openShell(tester, oneColumn);
    await tester.tap(find.byType(SettingsButton).first);
    await settle(tester);
    expect(find.byType(SettingsPage), findsOneWidget);

    final bool handled = await tester.binding.handlePopRoute();
    await settle(tester);

    expect(handled, isTrue);
    expect(find.byType(SettingsPage), findsNothing);
    expect(await tester.binding.handlePopRoute(), isFalse);
    await unmount(tester);
  });

  /// The width of the side panel that holds [page]: 0 when closed or covered.
  double panelWidth(WidgetTester tester, Type page) => tester
      .getSize(
        find
            .ancestor(
              of: find.byType(page, skipOffstage: false),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      )
      .width;
  final Finder spacesButton = find.descendant(
    of: find.byType(ColumnsBar),
    matching: find.byIcon(Icons.unfold_more),
  );

  testWidgets('Spaces opened after Settings cover them where both do not fit', (
    WidgetTester tester,
  ) async {
    await openShell(tester, oneColumn);
    await tester.tap(find.byType(SettingsButton).first);
    await settle(tester);
    await tester.tap(spacesButton);
    await settle(tester);

    expect(panelWidth(tester, SpacesPage), 441);
    expect(panelWidth(tester, SettingsPage), 0);
    await unmount(tester);
  });

  testWidgets('side panels that do not both fit show the latest one', (
    WidgetTester tester,
  ) async {
    await openShell(tester, oneColumn);
    await tester.tap(spacesButton);
    await settle(tester);
    await tester.tap(find.byType(SettingsButton).first);
    await settle(tester);

    expect(panelWidth(tester, SettingsPage), 441);
    expect(panelWidth(tester, SpacesPage), 0);

    await tester.tap(spacesButton);
    await settle(tester);

    expect(panelWidth(tester, SpacesPage), 441);
    expect(panelWidth(tester, SettingsPage), 0);

    await tester.tap(spacesButton);
    await settle(tester);

    expect(find.byType(SpacesPage), findsNothing);
    expect(panelWidth(tester, SettingsPage), 441);
    await unmount(tester);
  });

  for (final (String answer, String kept) in <(String, String)>[
    ('Cancel', 'the typed one'),
    ('Discard', 'the new one'),
  ]) {
    testWidgets(
      'a second new income in another column asks, and $answer keeps $kept',
      (WidgetTester tester) async {
        await openShell(tester, threeColumns);
        final Finder form = find.byType(IncomeFormPage);
        unawaited(
          openIncomeForm(
            tester.element(find.byType(DashboardPage)),
            regular: false,
            here: true,
          ),
        );
        await settle(tester);
        await tester.enterText(
          find.descendant(of: form, matching: find.byType(TextField)).first,
          'Bonus',
        );
        await settle(tester);

        unawaited(
          openIncomeForm(tester.element(find.byType(FeedPage)), date: today),
        );
        await settle(tester);
        expect(find.text('Discard your changes?'), findsOne);
        await tester.tap(find.text(answer));
        await settle(tester);

        expect(form, findsOne);
        expect(
          find.text('Bonus'),
          answer == 'Cancel' ? findsOne : findsNothing,
        );
        await unmount(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets('at double text size a panel shows the whole title, and its '
      'back button says that it goes back', (WidgetTester tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openShell(tester, oneColumn);
    await pressCtrlN(tester);

    final Finder title = find.descendant(
      of: find.byType(PaymentFormPage),
      matching: find.text('Add expense'),
    );
    final RenderParagraph paragraph = tester.renderObject(title);
    expect(
      paragraph.size.height,
      paragraph.getMaxIntrinsicHeight(double.infinity),
    );
    expect(find.bySemanticsLabel(RegExp('^Back')), findsOne);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('system Back asks about an unfinished entry in the panel', (
    WidgetTester tester,
  ) async {
    await openShell(tester, oneColumn);
    await typeEntry(tester);

    await tester.binding.handlePopRoute();
    await settle(tester);

    expect(find.text('Discard your changes?'), findsOneWidget);
    await unmount(tester);
  });

  Future<void> resize(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    await settle(tester);
  }

  Future<bool> systemBack(WidgetTester tester) async {
    final bool handled = await tester.binding.handlePopRoute();
    await settle(tester);
    return handled;
  }

  for (final (String layout, Size wide) in <(String, Size)>[
    ('one column', oneColumn),
    ('three columns', threeColumns),
  ]) {
    testWidgets('$layout made narrow and wide again keep an unfinished entry', (
      WidgetTester tester,
    ) async {
      await openShell(tester, wide);
      await typeEntry(tester);

      await resize(tester, const Size(800, 1280));
      expect(find.text('Dentist').hitTestable(), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);

      await systemBack(tester);
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      await resize(tester, wide);
      expect(find.text('Dentist').hitTestable(), findsOneWidget);
      await unmount(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets(
    'a narrow window shows its tabs again once the entry is dropped',
    (WidgetTester tester) async {
      await openShell(tester, oneColumn);
      await typeEntry(tester);
      await resize(tester, const Size(800, 1280));

      await systemBack(tester);
      await tester.tap(find.text('Discard'));
      await settle(tester);

      expect(find.byType(PaymentFormPage), findsNothing);
      expect(find.byType(NavigationBar).hitTestable(), findsOneWidget);
      expect(find.byType(DashboardPage).hitTestable(), findsOneWidget);
      await unmount(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('an income typed in the Dashboard column survives every width', (
    WidgetTester tester,
  ) async {
    await openShell(tester, threeColumns);
    unawaited(
      openIncomeForm(
        tester.element(find.byType(DashboardPage)),
        regular: false,
        here: true,
      ),
    );
    await settle(tester);
    await tester.enterText(
      find
          .descendant(
            of: find.byType(IncomeFormPage),
            matching: find.byType(TextField),
          )
          .first,
      'Bonus',
    );
    await settle(tester);

    for (final Size size in const <Size>[
      oneColumn,
      Size(800, 1280),
      threeColumns,
    ]) {
      await resize(tester, size);
      expect(find.text('Bonus').hitTestable(), findsOneWidget, reason: '$size');
    }
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'a click on the Space name shows the list in a collapsed column',
    (WidgetTester tester) async {
      final ProviderContainer container = await openShell(tester, threeColumns);
      final Finder list = find.byType(SpacesPage).hitTestable();
      await tester.tap(spacesButton);
      await settle(tester);
      await tester.runAsync(
        container.read(columnsLayoutProvider.notifier).toggleDashboard,
      );
      await settle(tester);
      expect(list, findsNothing);

      await tester.tap(spacesButton);
      await settle(tester);

      expect(list, findsOneWidget);
      await unmount(tester);
    },
  );

  testWidgets('a collapsed column is announced as a button', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => settings.setColumnsLayout(<String>['400', '480', '1', '0']),
    );
    await openShell(tester, threeColumns);

    expect(
      tester.getSemantics(
        find.descendant(
          of: find.byType(RotatedBox),
          matching: find.text('Dashboard'),
        ),
      ),
      isSemantics(label: 'Dashboard', isButton: true, hasTapAction: true),
    );
    await unmount(tester);
  });

  testWidgets('the bar above the columns stands clear of the status bar', (
    WidgetTester tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 24);
    await openShell(tester, oneColumn);
    await tester.tap(find.byType(SettingsButton).first);
    await settle(tester);

    final double barBottom = tester.getBottomLeft(find.byType(ColumnsBar)).dy;
    expect(barBottom, 24 + ColumnsBar.height);
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: find.byType(ColumnsBar),
              matching: find.byType(FocusTraversalGroup),
            ),
          )
          .dy,
      24,
    );
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: find.byType(SettingsPage),
              matching: find.byIcon(Icons.chevron_left),
            ),
          )
          .dy,
      lessThan(barBottom + 24),
    );
    await unmount(tester);
  });

  testWidgets('three columns: Back returns to the year, then leaves the app', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(tester, threeColumns);
    container.read(shellTabProvider.notifier).show(ShellTabController.feed);
    container.read(calendarViewProvider.notifier)
      ..select(CalendarView.year)
      ..open(CalendarView.month);
    await settle(tester);

    expect(await systemBack(tester), isTrue);
    expect(container.read(calendarViewProvider), CalendarView.year);
    expect(await systemBack(tester), isFalse);
    await unmount(tester);
  });

  testWidgets('Members in a reminder open beside the columns', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(tester, threeColumns);
    container.read(retentionNoticeProvider.notifier).post(<RetentionNotice>[
      (spaceId: space.id, spaceTitle: 'Home', name: 'Tatiana'),
    ]);
    await settle(tester);

    await tester.tap(find.widgetWithText(SnackBarAction, 'Members'));
    await settle(tester);

    expect(find.byType(MembersPage).hitTestable(), findsOneWidget);
    expect(find.byType(FeedPage).hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  /// A message with "Show" about a change on [day] by another member.
  Future<void> reportChange(
    WidgetTester tester,
    ProviderContainer container,
    CalendarDate day,
  ) async {
    container.read(activityProvider.notifier).post(<Activity>[
      (
        change: (
          spaceId: space.id,
          income: false,
          kind: ChangeKind.values.first,
          title: 'Cinema',
          amount: Decimal.fromInt(12),
          date: day,
          author: 'user-2',
          conflict: null,
          mine: null,
          theirs: clock.nowUtc(),
        ),
        who: 'Tatiana',
      ),
    ]);
    await settle(tester);
  }

  testWidgets('"Show" on a phone closes Settings and shows the day', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(
      tester,
      const Size(412, 860),
    );
    await tester.tap(find.byType(SettingsButton).hitTestable().first);
    await settle(tester);
    final CalendarDate day = today.addDays(3);
    await reportChange(tester, container, day);

    await tester.tap(find.text('Show'));
    await settle(tester);

    expect(find.byType(SettingsPage), findsNothing);
    expect(container.read(selectedDateProvider), day);
    expect(find.byType(DayView).hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('"Show" asks before it closes an unfinished entry', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(tester, oneColumn);
    await typeEntry(tester);
    await resize(tester, const Size(800, 1280));
    await reportChange(tester, container, today.addDays(3));

    await tester.tap(find.text('Show'));
    await settle(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);

    expect(find.text('Dentist').hitTestable(), findsOneWidget);
    expect(container.read(selectedDateProvider), today);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('"Show" opens a collapsed Calendar on the day', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => settings.setColumnsLayout(<String>['400', '480', '0', '1']),
    );
    final ProviderContainer container = await openShell(tester, threeColumns);
    expect(find.byType(DayView).hitTestable(), findsNothing);
    final CalendarDate day = today.addDays(3);
    await reportChange(tester, container, day);

    await tester.tap(find.text('Show'));
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(container.read(selectedDateProvider), day);
    expect(find.byType(DayView).hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('wide side columns leave room for the Feed', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => settings.setColumnsLayout(<String>['720', '720', '0', '0']),
    );
    await openShell(tester, const Size(1280, 900));

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(FeedPage)).width, 300);
    expect(tester.getRect(find.byType(CalendarPage)).right, 1280);
    await unmount(tester);
  });

  testWidgets('the arrow above three columns goes to the next period', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      final Space salaried = await repos.spaces.create(
        title: 'Household',
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.incomeDriven,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      await repos.incomeRules.createFirstAsAnchor(
        spaceId: salaried.id,
        mode: BudgetMode.incomeDriven,
        title: 'Salary',
        amount: Decimal.fromInt(1000),
        schedule: FixedDateSchedule(5),
      );
      await settings.setCurrentSpaceId(salaried.id);
    });
    final ProviderContainer container = await openShell(tester, threeColumns);
    final BudgetPeriod before = container.read(selectedPeriodProvider)!;

    await tester.tap(
      find.descendant(
        of: find.byType(ColumnsBar),
        matching: find.byTooltip('Next period'),
      ),
    );
    await settle(tester);

    final BudgetPeriod after = container.read(selectedPeriodProvider)!;
    expect(after.startDate, before.endDate!.addDays(1));
    await unmount(tester);
  });
}

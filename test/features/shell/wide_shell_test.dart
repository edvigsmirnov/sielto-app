import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/calendar/calendar_page.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/calendar/day_view.dart';
import 'package:sielto/features/feed/feed_columns.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/security/recovery_key.dart';
import 'package:sielto/features/settings/settings_page.dart';
import 'package:sielto/features/shell/app_header.dart';
import 'package:sielto/features/shell/columns_bar.dart';
import 'package:sielto/features/shell/main_shell.dart';
import 'package:sielto/features/shell/shell_tab.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/spaces/space_switcher_sheet.dart';
import 'package:sielto/features/sync/activity.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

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

  Widget harness() => EasyLocalization(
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
        keyManagerProvider.overrideWithValue(
          DatabaseKeyManager(directory: Directory.systemTemp),
        ),
        recoveryKeySetProvider.overrideWithBuild((_, _) => true),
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
                : const MainShell(),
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
      find.byTooltip('Search and filter (Ctrl+F)').hitTestable(),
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

  testWidgets('selecting in the Feed table hides its keys and says "click"', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openShell(tester, oneColumn);
    container.read(shellTabProvider.notifier).show(ShellTabController.feed);
    await settle(tester);
    final Finder keys = find.textContaining('Space marks paid');
    expect(keys, findsOneWidget);

    await tester.tap(
      find
          .descendant(of: find.byType(FeedPage), matching: find.text('Select'))
          .hitTestable(),
    );
    await settle(tester);

    expect(find.text('Click entries to select them'), findsOneWidget);
    expect(keys, findsNothing);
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

  testWidgets('"Show" opens a collapsed Calendar on the day', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => settings.setColumnsLayout(<String>['400', '480', '0', '1']),
    );
    final ProviderContainer container = await openShell(tester, threeColumns);
    expect(find.byType(DayView).hitTestable(), findsNothing);
    final CalendarDate day = today.addDays(3);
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

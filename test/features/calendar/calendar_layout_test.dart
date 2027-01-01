import 'package:decimal/decimal.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/calendar/calendar_cell.dart';
import 'package:sielto/features/calendar/calendar_data.dart';
import 'package:sielto/features/calendar/calendar_page.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/calendar/day_view.dart';
import 'package:sielto/features/calendar/month_view.dart';
import 'package:sielto/features/calendar/week_view.dart';
import 'package:sielto/features/calendar/year_view.dart';
import 'package:sielto/features/shell/shell_tab.dart';

import '../../support/test_app.dart';

/// The Calendar's wheel and keys, and its views in small windows and with
/// large text.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;

  const CalendarDate today = CalendarDate(2026, 8, 14);
  const Size phone = Size(360, 740);
  const Size phoneSideways = Size(740, 360);
  const Size desktop = Size(1400, 900);
  final SpaceClock clock = SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.utc(2026, 8, 14, 12),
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

  Widget harness({
    double textScale = 1,
    ShellMode? mode,
    Locale locale = AppLocales.en,
    List<Override> reads = const <Override>[],
  }) => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
      spaceClockProvider.overrideWithValue(clock),
      ...reads,
    ],
    locale: locale,
    textScale: textScale,
    home: Builder(
      builder: (BuildContext context) => WithSpace(
        ShellLayout(
          mode: mode ?? ShellLayout.of(context),
          child: const CalendarPage(),
        ),
      ),
    ),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

  Future<ProviderContainer> openCalendar(
    WidgetTester tester,
    Size size,
    CalendarView view, {
    double textScale = 1,
    ShellMode? mode,
    Locale locale = AppLocales.en,
    List<Override> reads = const <Override>[],
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(
      () => tester.pumpWidget(
        harness(textScale: textScale, mode: mode, locale: locale, reads: reads),
      ),
    );
    await settle(tester);
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(CalendarPage)),
    );
    container.read(calendarViewProvider.notifier).select(view);
    await settle(tester);
    return container;
  }

  Future<void> spend(
    CalendarDate day,
    String amount, {
    String title = 'Food',
  }) => repos.payments.create(
    spaceId: space.id,
    title: title,
    amount: Decimal.parse(amount),
    dueDate: day,
    expenseType: ExpenseType.variable,
  );

  Future<void> wheelOver(WidgetTester tester, Finder target) async {
    final TestPointer mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(target));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
    await settle(tester);
  }

  testWidgets('the wheel scrolls the list of the day and keeps the day', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      for (int i = 0; i < 25; i++) {
        await spend(today, '10', title: 'Row $i');
      }
    });
    final ProviderContainer container = await openCalendar(
      tester,
      desktop,
      CalendarView.month,
    );
    final double before = tester.getTopLeft(find.text('Row 0')).dy;

    await wheelOver(tester, find.byType(DayView));

    expect(container.read(selectedDateProvider), today);
    expect(tester.getTopLeft(find.text('Row 0')).dy, before - 120);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the wheel over a short list of the day keeps the day', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openCalendar(
      tester,
      desktop,
      CalendarView.month,
    );

    await wheelOver(tester, find.byType(DayView));

    expect(container.read(selectedDateProvider), today);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the wheel over the month steps it', (WidgetTester tester) async {
    final ProviderContainer container = await openCalendar(
      tester,
      desktop,
      CalendarView.month,
    );

    await wheelOver(tester, find.byType(MonthView));

    expect(
      container.read(selectedDateProvider),
      const CalendarDate(2026, 9, 14),
    );
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  for (final (LogicalKeyboardKey key, CalendarDate expected)
      in <(LogicalKeyboardKey, CalendarDate)>[
        (LogicalKeyboardKey.arrowRight, const CalendarDate(2026, 9, 14)),
        (LogicalKeyboardKey.arrowLeft, const CalendarDate(2026, 7, 14)),
        // Six months in a row at this width.
        (LogicalKeyboardKey.arrowDown, const CalendarDate(2027, 2, 14)),
        (LogicalKeyboardKey.arrowUp, const CalendarDate(2026, 2, 14)),
      ]) {
    testWidgets('${key.keyLabel} moves by months in the Year view', (
      WidgetTester tester,
    ) async {
      final ProviderContainer container = await openCalendar(
        tester,
        desktop,
        CalendarView.year,
      );
      final double row = tester.getTopLeft(find.text('Jan')).dy;
      expect(tester.getTopLeft(find.text('Jun')).dy, row);
      expect(tester.getTopLeft(find.text('Jul')).dy, greaterThan(row));

      // The Calendar takes the keys once its tab opens.
      container
          .read(shellTabProvider.notifier)
          .show(ShellTabController.calendar);
      await settle(tester);
      await tester.sendKeyEvent(key);
      await settle(tester);

      expect(container.read(selectedDateProvider), expected);
      await unmount(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  for (final CalendarView view in <CalendarView>[
    CalendarView.week,
    CalendarView.month,
  ]) {
    testWidgets(
      'the Menu key opens the menu of the day chosen with arrows, ${view.name}',
      (WidgetTester tester) async {
        final ProviderContainer container = await openCalendar(
          tester,
          desktop,
          view,
        );
        container
            .read(shellTabProvider.notifier)
            .show(ShellTabController.calendar);
        await settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await settle(tester);

        await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
        await settle(tester);

        final Finder menu = find
            .ancestor(
              of: find.text('Add expense'),
              matching: find.byType(Material),
            )
            .first;
        final Finder day = find.byWidgetPredicate(
          (Widget w) => w is DayCellTap && w.isSelected,
        );
        expect(
          find.descendant(of: menu, matching: find.textContaining('Saturday')),
          findsOneWidget,
        );
        expect(tester.getTopLeft(menu), tester.getCenter(day));
        // The key adds on today, not on this day.
        expect(find.text('Ctrl+N'), findsNothing);
        await unmount(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets('the Menu key opens nothing in the Year view', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openCalendar(
      tester,
      desktop,
      CalendarView.year,
    );
    container.read(shellTabProvider.notifier).show(ShellTabController.calendar);
    await settle(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(tester);

    expect(find.text('Add expense'), findsNothing);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  const List<String> named = <String>[
    'Today (T)',
    'Week (W)',
    'Month (M)',
    'Year (Y)',
    'Earlier (Page Up)',
    'Later (Page Down)',
  ];
  for (final (String where, Size size, TargetPlatform platform, int expected)
      in <(String, Size, TargetPlatform, int)>[
        ('a wide desktop window', desktop, TargetPlatform.linux, 1),
        ('a narrow desktop window', phone, TargetPlatform.linux, 0),
        ('a tablet', desktop, TargetPlatform.android, 0),
      ]) {
    testWidgets('tooltips name $expected key each in $where', (
      WidgetTester tester,
    ) async {
      await openCalendar(tester, size, CalendarView.month);

      expect(
        <String, int>{
          for (final String tooltip in named)
            tooltip: findTooltip(tooltip).evaluate().length,
        },
        <String, int>{for (final String tooltip in named) tooltip: expected},
      );
      await unmount(tester);
    }, variant: TargetPlatformVariant.only(platform));
  }

  for (final Set<ControlsScreen> atBottom in <Set<ControlsScreen>>[
    <ControlsScreen>{ControlsScreen.calendar},
    <ControlsScreen>{},
  ]) {
    final String place = atBottom.isEmpty ? 'top' : 'bottom';
    testWidgets('a swipe steps the month with the controls at the $place', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() => settings.setControlsAtBottom(atBottom));
      final ProviderContainer container = await openCalendar(
        tester,
        phone,
        CalendarView.month,
      );

      await tester.fling(find.byType(MonthView), const Offset(-200, 0), 1000);
      await settle(tester);

      expect(
        container.read(selectedDateProvider),
        const CalendarDate(2026, 9, 14),
      );
      await unmount(tester);
    });
  }

  testWidgets('choosing the view again hides the way back', (
    WidgetTester tester,
  ) async {
    await openCalendar(tester, phone, CalendarView.year);
    await tester.tap(find.text('Mar'));
    await settle(tester);
    expect(find.byTooltip('Return'), findsOneWidget);

    await tester.tap(find.text('Month'));
    await settle(tester);

    expect(find.byTooltip('Return'), findsNothing);
    await unmount(tester);
  });

  for (final (Size size, double textScale) in <(Size, double)>[
    (phone, 1),
    (phone, 2),
    (desktop, 1),
    (desktop, 1.25),
    (desktop, 2),
  ]) {
    testWidgets('the Year view fits its cards at ${size.width.round()} wide, '
        'text scale $textScale', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await repos.incomes.create(
          spaceId: space.id,
          title: 'Salary',
          expectedDate: today,
          amount: Decimal.fromInt(12345),
        );
        await spend(today, '10987');
      });
      await openCalendar(tester, size, CalendarView.year, textScale: textScale);
      await tester.ensureVisible(find.text('Aug'));
      await settle(tester);

      expect(tester.takeException(), isNull);
      final Rect card = tester.getRect(
        find.ancestor(of: find.text('Aug'), matching: find.byType(InkWell)),
      );
      final Iterable<Element> figures = find
          .descendant(
            of: find.byType(YearView),
            matching: find.textContaining('€'),
          )
          .evaluate();
      expect(figures, hasLength(3));
      for (final Element figure in figures) {
        final RenderBox box = figure.renderObject! as RenderBox;
        final Rect shown = MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        );
        expect(card.expandToInclude(shown), card);
      }
      await unmount(tester);
    });
  }

  testWidgets('a day total shows every digit at double text size', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() => spend(today, '1234.56'));
    await openCalendar(tester, phone, CalendarView.day, textScale: 2);

    final RenderParagraph total = tester.renderObject<RenderParagraph>(
      find
          .descendant(
            of: find.byType(DayView),
            matching: find.text('−€1,234.56', findRichText: true),
          )
          .first,
    );
    expect(
      total.size.width,
      moreOrLessEquals(
        total.getMaxIntrinsicWidth(double.infinity),
        epsilon: 0.5,
      ),
    );
    await unmount(tester);
  });

  for (final (Size size, double textScale) in <(Size, double)>[
    (phoneSideways, 1),
    (phone, 2),
  ]) {
    testWidgets('Cancel of the week picker can be tapped at $size, text scale '
        '$textScale', (WidgetTester tester) async {
      await openCalendar(tester, size, CalendarView.week, textScale: textScale);
      final Finder stepper = find.ancestor(
        of: find.byTooltip('Later'),
        matching: find.byType(Row),
      );
      await tester.tap(
        find.descendant(
          of: stepper.first,
          matching: find.textContaining('Aug'),
        ),
      );
      await settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      await unmount(tester);
    });
  }

  testWidgets('the week list names a week as the title does', (
    WidgetTester tester,
  ) async {
    await openCalendar(tester, phone, CalendarView.week);
    await tester.tap(find.text('August 10 – 16'));
    await settle(tester);

    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('August 10 – 16'),
      ),
      findsOneWidget,
    );
    await unmount(tester);
  });

  testWidgets('a week on two lines of the week list is centred', (
    WidgetTester tester,
  ) async {
    await openCalendar(tester, phone, CalendarView.week, textScale: 2);
    await tester.tap(find.text('August 10 – 16'));
    await settle(tester);

    final RenderParagraph week = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('August 10 – 16', findRichText: true),
      ),
    );
    final List<TextBox> lines = week.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 14),
    );
    expect(lines.length, greaterThan(1), reason: 'the text wraps');
    expect(
      lines.last.toRect().center.dx,
      moreOrLessEquals(week.size.width / 2, epsilon: 1),
    );
    await unmount(tester);
  });

  testWidgets('the week above its day pane shows all seven days', (
    WidgetTester tester,
  ) async {
    await openCalendar(
      tester,
      const Size(700, 1600),
      CalendarView.week,
      mode: ShellMode.columns,
    );

    final ScrollableState week = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(WeekView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(week.position.maxScrollExtent, 0);
    await unmount(tester);
  });

  for (final (double textScale, bool hasWords) in <(double, bool)>[
    (1, true),
    (2, false),
  ]) {
    testWidgets('the add button beside the date of the day pane '
        '${hasWords ? 'has its word' : 'is an icon'} at text scale '
        '$textScale', (WidgetTester tester) async {
      await openCalendar(
        tester,
        desktop,
        CalendarView.month,
        textScale: textScale,
      );

      expect(find.byIcon(Icons.add), findsOneWidget);
      expect(find.text('Add'), hasWords ? findsOneWidget : findsNothing);
      await unmount(tester);
    });
  }

  testWidgets('days of the month stay large enough to tap held sideways', (
    WidgetTester tester,
  ) async {
    await openCalendar(tester, phoneSideways, CalendarView.month);

    expect(
      tester.getSize(find.byType(DayCellTap).first).height,
      greaterThanOrEqualTo(kMinInteractiveDimension),
    );
    await unmount(tester);
  });

  testWidgets('the pause between two wheel steps goes by the time of the '
      'turns, not by the clock', (WidgetTester tester) async {
    final ProviderContainer container = await openCalendar(
      tester,
      desktop,
      CalendarView.month,
    );
    final TestPointer mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(find.byType(MonthView)));

    final List<CalendarDate> shown = <CalendarDate>[];
    for (final int milliseconds in <int>[10000, 10100, 11000]) {
      await tester.sendEventToBinding(
        mouse.scroll(
          const Offset(0, 120),
          timeStamp: Duration(milliseconds: milliseconds),
        ),
      );
      shown.add(container.read(selectedDateProvider));
    }
    await settle(tester);

    expect(shown, const <CalendarDate>[
      CalendarDate(2026, 9, 14),
      CalendarDate(2026, 9, 14),
      CalendarDate(2026, 10, 14),
    ]);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the toolbar fits every window width in Russian', (
    WidgetTester tester,
  ) async {
    await openCalendar(
      tester,
      const Size(1300, 800),
      CalendarView.month,
      textScale: 1.3,
      mode: ShellMode.sidebar,
      locale: AppLocales.ru,
    );

    final List<double> tooNarrow = <double>[];
    for (double width = 1300; width >= 880; width -= 12) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pump();
      if (tester.takeException() != null) tooNarrow.add(width);
    }

    expect(tooNarrow, isEmpty);
    await unmount(tester);
  });

  for (final (CalendarView view, String title, String field)
      in <(CalendarView, String, String)>[
        (CalendarView.week, 'August 10 – 16', 'August 3 – 9'),
        (CalendarView.month, 'August 2026', 'Sep'),
      ]) {
    for (final double textScale in <double>[1, 2]) {
      testWidgets('the date list of the ${view.name} has whole names and '
          'fields large enough for a finger, text scale $textScale', (
        WidgetTester tester,
      ) async {
        await openCalendar(tester, phone, view, textScale: textScale);
        await tester.tap(find.text(title));
        await settle(tester);

        final Finder names = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(RichText),
        );
        expect(names, findsAtLeast(8));
        final List<String> cut = <String>[
          for (final RenderParagraph name
              in tester.renderObjectList<RenderParagraph>(names))
            if (name.getMinIntrinsicHeight(name.size.width) >
                name.size.height + 0.5)
              name.text.toPlainText(),
        ];
        expect(cut, isEmpty);
        expect(
          tester
              .getSize(
                find.ancestor(
                  of: find.text(field),
                  matching: find.byType(InkWell),
                ),
              )
              .height,
          greaterThanOrEqualTo(kMinInteractiveDimension),
        );
        await unmount(tester);
      });
    }
  }

  testWidgets('the list of years closes with Cancel', (
    WidgetTester tester,
  ) async {
    await openCalendar(tester, phone, CalendarView.year);
    await tester.tap(find.text('2026'));
    await settle(tester);

    await tester.tap(find.text('Cancel'));
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    await unmount(tester);
  });

  for (final CalendarView view in CalendarView.values) {
    testWidgets('a failed read is named in the ${view.name} view', (
      WidgetTester tester,
    ) async {
      final StateError broken = StateError('unreadable');
      await openCalendar(
        tester,
        phone,
        view,
        reads: <Override>[
          dailyTotalsProvider.overrideWith(
            (Ref ref, CalendarView _) =>
                Stream<Map<CalendarDate, DayTotals>>.error(broken),
          ),
          monthlyTotalsProvider.overrideWith(
            (Ref ref) => Stream<Map<CalendarDate, DayTotals>>.error(broken),
          ),
          dayPaymentsProvider.overrideWith(
            (Ref ref, CalendarDate _) => Stream<List<Payment>>.error(broken),
          ),
        ],
      );

      expect(
        find.text('Couldn’t load this data. Restart the app to try again.'),
        findsOneWidget,
      );
      expect(find.text('Nothing planned'), findsNothing);
      await unmount(tester);
    });
  }

  group('a bonus without an amount', () {
    setUp(
      () => repos.incomes.create(
        spaceId: space.id,
        title: 'Bonus',
        expectedDate: today,
      ),
    );

    testWidgets('leaves a dot in its month of the Year view', (
      WidgetTester tester,
    ) async {
      await openCalendar(tester, phone, CalendarView.year);

      final Finder august = find.ancestor(
        of: find.text('Aug'),
        matching: find.byType(InkWell),
      );
      expect(
        <String?>[
          for (final Text t in tester.widgetList<Text>(
            find.descendant(of: august, matching: find.byType(Text)),
          ))
            t.data,
        ],
        <String>['Aug', '·'],
      );
      await unmount(tester);
    });

    testWidgets('is not counted as zero in the total of its day', (
      WidgetTester tester,
    ) async {
      await openCalendar(tester, phone, CalendarView.day);

      expect(
        find.descendant(
          of: find.byType(DayView),
          matching: find.text('Amount unknown'),
        ),
        // The total and the row of the bonus.
        findsNWidgets(2),
      );
      await unmount(tester);
    });
  });

  testWidgets('an own day off without a name is not called a public holiday', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() => repos.customDays.add(date: today));
    await openCalendar(tester, phone, CalendarView.day);

    expect(find.text('Your own non-working day'), findsOneWidget);
    expect(find.text('Public holiday'), findsNothing);
    await unmount(tester);
  });

  for (final (Size size, CalendarView view, List<String> expected)
      in <(Size, CalendarView, List<String>)>[
        (
          phone,
          CalendarView.month,
          <String>[
            '35',
            'The day’s spending, less its income',
            '+35',
            'The day’s income, less its spending',
            'Selected day: opens in the Day view',
          ],
        ),
        (
          desktop,
          CalendarView.month,
          <String>[
            '35',
            'Spent or planned that day',
            '+35',
            'Income that day',
            'Selected day',
          ],
        ),
        (
          desktop,
          CalendarView.week,
          <String>[
            '−35',
            'Spent or planned that day',
            '+35',
            'Income that day',
            'Selected day',
          ],
        ),
      ]) {
    testWidgets('the legend describes the ${view.name} as it looks at '
        '${size.width.round()} wide', (WidgetTester tester) async {
      await openCalendar(tester, size, view);
      await tester.tap(find.byTooltip('What the colours mean'));
      await settle(tester);

      final Set<String?> shown = <String?>{
        for (final Text t in tester.widgetList<Text>(find.byType(Text))) t.data,
      };
      expect(shown.intersection(expected.toSet()), expected.toSet());
      await unmount(tester);
    });
  }

  testWidgets('a screen reader hears "Today" on one day only', (
    WidgetTester tester,
  ) async {
    await openCalendar(tester, phone, CalendarView.month);

    expect(
      find
          .bySemanticsLabel(RegExp(r'\. Today'))
          .evaluate()
          .map(
            (Element e) => tester.getSemantics(find.byWidget(e.widget)).label,
          ),
      <Matcher>[startsWith('Friday, Aug')],
    );
    await unmount(tester);
  });

  for (final (CalendarDate day, bool canGoOn) in <(CalendarDate, bool)>[
    (const CalendarDate(2036, 11, 14), true),
    (const CalendarDate(2036, 12, 14), false),
  ]) {
    testWidgets('the week picker at ${day.toIso()} goes on: $canGoOn', (
      WidgetTester tester,
    ) async {
      final ProviderContainer container = await openCalendar(
        tester,
        phone,
        CalendarView.week,
      );
      container.read(selectedDateProvider.notifier).select(day);
      await settle(tester);
      await tester.tap(
        find.descendant(
          of: find
              .ancestor(of: find.byTooltip('Later'), matching: find.byType(Row))
              .first,
          matching: find.textContaining('2036'),
        ),
      );
      await settle(tester);

      final Finder next = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithIcon(IconButton, Icons.chevron_right),
      );
      expect(tester.widget<IconButton>(next).onPressed != null, canGoOn);
      await unmount(tester);
    });
  }

  Finder chosenDay() =>
      find.byWidgetPredicate((Widget w) => w is DayCellTap && w.isSelected);

  testWidgets('the week scrolls to the day chosen with the arrow keys', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openCalendar(
      tester,
      const Size(420, 700),
      CalendarView.week,
      mode: ShellMode.columns,
    );
    container.read(shellTabProvider.notifier).show(ShellTabController.calendar);
    await settle(tester);

    // Friday to Sunday.
    for (int i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester);
    }

    expect(
      container.read(selectedDateProvider),
      const CalendarDate(2026, 8, 16),
    );
    final Rect week = tester.getRect(find.byType(WeekView));
    final Rect sunday = tester.getRect(chosenDay());
    expect(sunday.top, greaterThanOrEqualTo(week.top));
    expect(sunday.bottom, lessThanOrEqualTo(week.bottom));
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('after Tab, the arrow keys take the focus along', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openCalendar(
      tester,
      desktop,
      CalendarView.month,
    );
    container.read(shellTabProvider.notifier).show(ShellTabController.calendar);
    await settle(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await settle(tester);
    final String afterTab = tester.widget<DayCellTap>(chosenDay()).label;
    expect(
      primaryFocus!.context!.findAncestorWidgetOfExactType<DayCellTap>()?.label,
      afterTab,
    );
    // Into the next month, whose days are other widgets.
    for (int i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    expect(
      container.read(selectedDateProvider),
      const CalendarDate(2026, 9, 4),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(tester);

    expect(
      find.descendant(
        of: find
            .ancestor(
              of: find.text('Add expense'),
              matching: find.byType(Material),
            )
            .first,
        matching: find.textContaining('September 4'),
      ),
      findsOneWidget,
    );
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('Enter opens the month chosen with the arrow keys', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await openCalendar(
      tester,
      desktop,
      CalendarView.year,
    );
    container.read(shellTabProvider.notifier).show(ShellTabController.calendar);
    await settle(tester);

    for (final LogicalKeyboardKey key in <LogicalKeyboardKey>[
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.enter,
    ]) {
      await tester.sendKeyEvent(key);
      await settle(tester);
    }

    expect(container.read(calendarViewProvider), CalendarView.month);
    expect(
      container.read(selectedDateProvider),
      const CalendarDate(2026, 9, 1),
    );
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the date above the days is a button', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await openCalendar(tester, phone, CalendarView.month);

    expect(
      tester.getSemantics(find.text('August 2026')),
      isSemantics(isButton: true, hasTapAction: true, label: 'August 2026'),
    );
    semantics.dispose();
    await unmount(tester);
  });

  testWidgets('a window that grows over an open day has no way back to the '
      'month on screen', (WidgetTester tester) async {
    await openCalendar(tester, phone, CalendarView.month);
    await tester.tap(find.text('20'));
    await settle(tester);
    expect(find.byTooltip('Return'), findsOneWidget);

    tester.view.physicalSize = desktop;
    await settle(tester);

    expect(find.byType(MonthView), findsOneWidget);
    expect(find.byTooltip('Return'), findsNothing);
    await unmount(tester);
  });
}

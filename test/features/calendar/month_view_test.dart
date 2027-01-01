import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/calendar/calendar_cell.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/calendar/day_marks.dart';
import 'package:sielto/features/calendar/month_view.dart';

/// Month grid from plain values; no database.
void main() {
  const CalendarDate august = CalendarDate(2026, 8, 14);
  const CalendarDate today = CalendarDate(2026, 8, 14);

  final MoneyFormat money = MoneyFormat(locale: 'en', currencyCode: 'EUR');
  late final DateLabels dates;

  // No localization delegate here, so intl needs initialising.
  setUpAll(() {
    initializeDateFormatting();
    dates = DateLabels('en');
  });

  Future<CalendarDate?> pumpMonth(
    WidgetTester tester, {
    Map<CalendarDate, DayTotals> totals = const <CalendarDate, DayTotals>{},
    DayMarks marks = DayMarks.empty,
    CalendarDate selected = august,
  }) async {
    CalendarDate? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: SageTheme.light,
        home: Scaffold(
          body: MonthView(
            month: august,
            selected: selected,
            totals: totals,
            marks: marks,
            today: today,
            money: money,
            dates: dates,
            onOpenDay: (CalendarDate date) => opened = date,
            onHoldDay: (CalendarDate _) {},
          ),
        ),
      ),
    );
    return opened;
  }

  testWidgets('a day that moved under the mouse loses its grey when the mouse '
      'leaves it', (WidgetTester tester) async {
    final GlobalKey cell = GlobalKey();
    Future<void> pumpCell({required bool framed}) {
      final Widget day = DayCellTap(
        key: cell,
        label: 'day',
        isSelected: false,
        onTap: () {},
        onHold: () {},
        child: const SizedBox.square(dimension: 40),
      );
      return tester.pumpWidget(
        MaterialApp(
          theme: SageTheme.light,
          home: Scaffold(
            body: Center(child: framed ? RepaintBoundary(child: day) : day),
          ),
        ),
      );
    }

    await pumpCell(framed: false);
    final Finder grey = find.byWidgetPredicate(
      (Widget widget) =>
          widget is DecoratedBox &&
          widget.position == DecorationPosition.foreground &&
          widget.decoration ==
              BoxDecoration(
                color: SageColors.light.ink.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(SageRadius.chip),
              ),
    );
    final TestGesture mouse = await tester.createGesture(
      kind: ui.PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: tester.getCenter(find.byKey(cell)));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    await pumpCell(framed: true);
    await tester.pumpAndSettle();
    expect(grey, findsOneWidget);

    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(grey, findsNothing);
  });

  testWidgets('draws six whole weeks of cells', (WidgetTester tester) async {
    await pumpMonth(tester);
    expect(find.byType(CellDecoration), findsNWidgets(monthGridDays));
  });

  testWidgets('starts on the Monday before the first of the month', (
    WidgetTester tester,
  ) async {
    await pumpMonth(tester);
    // August 2026 starts on a Saturday; the first cell is 27 July.
    final Rect first = tester.getRect(find.byType(CellDecoration).first);
    final Rect twentySeven = tester.getRect(find.text('27').first);
    expect(first.contains(twentySeven.center), isTrue);
  });

  testWidgets('every day of the month has a cell', (WidgetTester tester) async {
    await pumpMonth(tester);
    for (int day = 1; day <= 31; day++) {
      expect(
        find.text(day.toString()),
        findsWidgets,
        reason: 'August $day is missing',
      );
    }
  });

  testWidgets('a narrow month shows one figure a day, the balance', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpMonth(
      tester,
      totals: <CalendarDate, DayTotals>{
        const CalendarDate(2026, 8, 12): DayTotals.empty
            .add(
              Decimal.parse('75'),
              isIncome: false,
              isPaid: false,
              amountKnown: true,
            )
            .add(
              Decimal.parse('110'),
              isIncome: true,
              isPaid: false,
              amountKnown: true,
            ),
      },
    );

    expect(find.text('+35'), findsOneWidget);
    expect(find.text('75'), findsNothing);
  });

  testWidgets('a narrow month gives spending a minus only today', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    DayTotals spent(int amount) => DayTotals.empty.add(
      Decimal.fromInt(amount),
      isIncome: false,
      isPaid: false,
      amountKnown: true,
    );
    await pumpMonth(
      tester,
      totals: <CalendarDate, DayTotals>{
        today: spent(75),
        const CalendarDate(2026, 8, 12): spent(64),
      },
    );

    expect(find.text('−75'), findsOneWidget);
    expect(find.text('64'), findsOneWidget);
  });

  testWidgets('income has a plus, spending no sign, and both share one size', (
    WidgetTester tester,
  ) async {
    await pumpMonth(
      tester,
      totals: <CalendarDate, DayTotals>{
        const CalendarDate(2026, 8, 12): DayTotals.empty.add(
          Decimal.parse('75'),
          isIncome: false,
          isPaid: false,
          amountKnown: true,
        ),
        const CalendarDate(2026, 8, 27): DayTotals.empty.add(
          Decimal.parse('3224'),
          isIncome: true,
          isPaid: false,
          amountKnown: true,
        ),
      },
    );

    final Text small = tester.widget<Text>(find.text('75'));
    final Text large = tester.widget<Text>(find.textContaining('224'));
    expect(large.data, startsWith('+'));
    expect(small.style!.fontSize, large.style!.fontSize);
  });

  for (final (String which, CalendarDate day) in <(String, CalendarDate)>[
    ('today', today),
    ('another day', const CalendarDate(2026, 8, 18)),
  ]) {
    testWidgets('the stripes of a salary day keep clear of its date, $which', (
      WidgetTester tester,
    ) async {
      await pumpMonth(
        tester,
        marks: DayMarks(<CalendarDate, DayMark>{
          day: const DayMark(isUncertainIncome: true),
        }, threshold: null),
      );
      final SageColors sage = SageColors.light;
      final Color ground = CellDecoration.groundOf(
        sage,
        DayMark.none,
        isToday: day == today,
      );
      final Color stripe = Color.alphaBlend(
        sage.sand.withValues(alpha: 0.75),
        ground,
      );
      final Finder cell = find.byWidgetPredicate(
        (Widget w) => w is CellDecoration && w.mark.isUncertainIncome,
      );
      final Rect date = tester.getRect(
        find.descendant(of: cell, matching: find.text('${day.day}')),
      );
      final Rect whole = tester.getRect(cell);

      final ui.Image image = (await tester.runAsync(
        () => captureImage(tester.element(find.byType(MonthView))),
      ))!;
      final ByteData pixels = (await tester.runAsync<ByteData?>(
        () => image.toByteData(),
      ))!;
      // Sand is warm; the ground, the ink and their mixes are not.
      double warmth(Color c) => c.r - c.b;
      int stripedIn(Rect area) {
        int count = 0;
        for (int y = area.top.ceil(); y < area.bottom.floor(); y++) {
          for (int x = area.left.ceil(); x < area.right.floor(); x++) {
            final int at = (y * image.width + x) * 4;
            final Color pixel = Color.fromARGB(
              255,
              pixels.getUint8(at),
              pixels.getUint8(at + 1),
              pixels.getUint8(at + 2),
            );
            if (warmth(pixel) > 0.6 * warmth(stripe)) count++;
          }
        }
        return count;
      }

      expect(stripedIn(whole), greaterThan(0));
      expect(stripedIn(date), 0);
      image.dispose();
    });
  }

  testWidgets('a day with a record but no figure still shows something', (
    WidgetTester tester,
  ) async {
    await pumpMonth(
      tester,
      totals: <CalendarDate, DayTotals>{
        const CalendarDate(2026, 8, 27): DayTotals.empty.add(
          Decimal.zero,
          isIncome: true,
          isPaid: false,
          amountKnown: false,
        ),
      },
    );
    expect(find.text('·'), findsOneWidget);
  });

  testWidgets('tapping a cell reports its date', (WidgetTester tester) async {
    CalendarDate? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: SageTheme.light,
        home: Scaffold(
          body: MonthView(
            month: august,
            selected: august,
            totals: const <CalendarDate, DayTotals>{},
            marks: DayMarks.empty,
            today: today,
            money: money,
            dates: dates,
            onOpenDay: (CalendarDate date) => opened = date,
            onHoldDay: (CalendarDate _) {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('20'));
    expect(opened, const CalendarDate(2026, 8, 20));
  });

  testWidgets('today takes the accent fill, the selection an outline', (
    WidgetTester tester,
  ) async {
    await pumpMonth(tester, selected: const CalendarDate(2026, 8, 20));

    final SageColors sage = SageColors.light;
    final List<CellDecoration> cells = tester
        .widgetList<CellDecoration>(find.byType(CellDecoration))
        .toList();
    final CellDecoration filled = cells.singleWhere(
      (CellDecoration c) => c.isToday,
    );
    final CellDecoration outlined = cells.singleWhere(
      (CellDecoration c) => c.isSelected,
    );
    expect(filled, isNot(outlined));
    expect(
      CellDecoration.groundOf(sage, filled.mark, isToday: true),
      sage.accent,
    );
    expect(
      CellDecoration.groundOf(sage, outlined.mark, isToday: false),
      sage.card,
    );
  });

  testWidgets('a non-working day is washed and a holiday gains a dot', (
    WidgetTester tester,
  ) async {
    const CalendarDate saturday = CalendarDate(2026, 8, 15);
    const CalendarDate holiday = CalendarDate(2026, 8, 17);
    await pumpMonth(
      tester,
      // Not const: CalendarDate overrides `==`.
      marks: DayMarks(<CalendarDate, DayMark>{
        saturday: const DayMark(isNonWorking: true),
        holiday: const DayMark(isNonWorking: true, isHoliday: true),
      }, threshold: null),
    );

    final SageColors sage = SageColors.light;
    final List<CellDecoration> washed = tester
        .widgetList<CellDecoration>(find.byType(CellDecoration))
        .where((CellDecoration c) => c.mark.isNonWorking)
        .toList();
    expect(washed.length, 2);
    for (final CellDecoration cell in washed) {
      expect(
        CellDecoration.groundOf(sage, cell.mark, isToday: false),
        sage.warningTint,
      );
    }
    expect(
      washed.where((CellDecoration c) => c.mark.isHoliday).length,
      1,
      reason: 'the weekend gets the wash, only the holiday gets the dot',
    );
  });

  testWidgets('days outside the month are dimmed, not hidden', (
    WidgetTester tester,
  ) async {
    await pumpMonth(tester);
    final int dimmed = tester
        .widgetList<CellDecoration>(find.byType(CellDecoration))
        .where((CellDecoration c) => c.dimmed)
        .length;
    // 5 days of July and 6 of September.
    expect(dimmed, monthGridDays - 31);
  });
}

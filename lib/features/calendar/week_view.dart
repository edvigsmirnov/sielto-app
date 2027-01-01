import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/calendar/calendar_cell.dart';
import 'package:sielto/features/calendar/day_marks.dart';
import 'package:sielto/features/categories/category_title.dart';

/// Seven rows, Monday first: date, figures and top categories.
class WeekView extends StatelessWidget {
  const WeekView({
    required this.week,
    required this.selected,
    required this.totals,
    required this.marks,
    required this.categories,
    required this.today,
    required this.money,
    required this.dates,
    required this.onOpenDay,
    required this.onHoldDay,
    super.key,
  });

  /// Always a Monday.
  final CalendarDate week;

  final CalendarDate selected;
  final Map<CalendarDate, DayTotals> totals;
  final DayMarks marks;

  /// Up to [maxCategoryNames] per day, in spend order.
  final Map<CalendarDate, List<Category>> categories;

  final CalendarDate today;
  final MoneyFormat money;
  final DateLabels dates;
  final ValueChanged<CalendarDate> onOpenDay;
  final ValueChanged<CalendarDate> onHoldDay;

  static const int maxCategoryNames = 3;

  /// Seven rows with category names, unscrolled.
  static double naturalHeight(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle? style) =>
        scaler.scale(style?.fontSize ?? 14) * (style?.height ?? 1.5);
    final double row =
        2 * SageSpace.md + line(text.bodyLarge) + 2 + line(text.bodySmall);
    return 7 * row + 6 * SageSpace.sm + SageSpace.lg;
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.only(bottom: SageSpace.lg),
    // Every row is built, so the chosen one can always be scrolled into view.
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SageSpace.sm,
      children: <Widget>[
        for (int day = 0; day < 7; day++) _row(week.addDays(day)),
      ],
    ),
  );

  Widget _row(CalendarDate date) => _WeekRow(
    date: date,
    totals: totals[date],
    mark: marks[date],
    categories: categories[date] ?? const <Category>[],
    isSelected: date == selected,
    today: today,
    money: money,
    dates: dates,
    onTap: () => onOpenDay(date),
    onHold: () => onHoldDay(date),
  );
}

class _WeekRow extends StatelessWidget {
  const _WeekRow({
    required this.date,
    required this.totals,
    required this.mark,
    required this.categories,
    required this.isSelected,
    required this.today,
    required this.money,
    required this.dates,
    required this.onTap,
    required this.onHold,
  });

  final CalendarDate date;
  final DayTotals? totals;
  final DayMark mark;
  final List<Category> categories;
  final bool isSelected;
  final CalendarDate today;
  final MoneyFormat money;
  final DateLabels dates;
  final VoidCallback onTap;
  final VoidCallback onHold;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final DayTotals? day = totals;
    final bool isToday = date == today;
    final Color ink = CellDecoration.inkOf(sage, mark, isToday: isToday);

    return DayCellTap(
      label: describeDay(
        date,
        totals: totals,
        mark: mark,
        today: today,
        money: money,
        dates: dates,
      ),
      isSelected: isSelected,
      onTap: onTap,
      onHold: onHold,
      radius: SageRadius.card,
      child: CellDecoration(
        mark: mark,
        isSelected: isSelected,
        isToday: isToday,
        radius: SageRadius.card,
        child: Container(
          margin: const EdgeInsets.all(SageSpace.xs),
          padding: const EdgeInsets.all(SageSpace.md - SageSpace.xs),
          decoration: BoxDecoration(
            color: CellDecoration.textGroundOf(sage, mark, isToday: isToday),
            borderRadius: BorderRadius.circular(SageRadius.card - SageSpace.xs),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // The figures go under the date when both do not fit.
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: SageSpace.sm,
                children: <Widget>[
                  Text(
                    dates.weekdayShortAndDate(date, reference: today),
                    style: text.bodyLarge?.copyWith(
                      color: ink,
                      fontWeight: isSelected || isToday
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                  _Figures(
                    totals: day,
                    money: money,
                    isToday: isToday,
                    ink: ink,
                  ),
                ],
              ),
              if (categories.isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  categories.map((Category c) => c.shownTitle).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(
                    color: isToday ? ink : sage.inkLabel,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Figures extends StatelessWidget {
  const _Figures({
    required this.totals,
    required this.money,
    required this.isToday,
    required this.ink,
  });

  final DayTotals? totals;
  final MoneyFormat money;
  final bool isToday;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final DayTotals? day = totals;

    if (day == null || day.isEmpty) {
      return Text(
        tr('calendar.noRecords'),
        style: text.bodyMedium?.copyWith(color: isToday ? ink : sage.inkLabel),
      );
    }

    final List<Widget> figures = <Widget>[
      if (day.expenses > Decimal.zero)
        Text(
          money.shortSigned(-day.expenses),
          style: text.labelLarge?.copyWith(color: isToday ? ink : sage.danger),
        ),
      if (day.income > Decimal.zero)
        Text(
          money.shortSigned(day.income),
          style: text.labelLarge?.copyWith(
            color: isToday ? ink : sage.accentStrong,
          ),
        ),
    ];

    // Only an income without amount.
    if (figures.isEmpty) {
      return Text(
        tr('income.amountUnknown'),
        style: text.bodyMedium?.copyWith(color: isToday ? ink : sage.inkLabel),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: figures,
    );
  }
}

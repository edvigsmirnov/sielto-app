import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/calendar/calendar_cell.dart';

/// Twelve month cards: in, out, and net when there are both. Tap opens the
/// month.
class YearView extends StatelessWidget {
  const YearView({
    required this.year,
    required this.totals,
    required this.today,
    required this.selected,
    required this.money,
    required this.dates,
    required this.onOpenMonth,
    super.key,
  });

  final int year;

  /// Keyed by the first of each month.
  final Map<CalendarDate, DayTotals> totals;

  final CalendarDate today;
  final CalendarDate selected;
  final MoneyFormat money;
  final DateLabels dates;
  final ValueChanged<CalendarDate> onOpenMonth;

  @override
  Widget build(BuildContext context) {
    final List<Widget> months = <Widget>[
      for (int month = 1; month <= 12; month++)
        _MonthCard(
          month: CalendarDate(year, month, 1),
          totals: totals[CalendarDate(year, month, 1)],
          isCurrent: today.year == year && today.month == month,
          isSelected: selected.year == year && selected.month == month,
          money: money,
          dates: dates,
          onTap: () => onOpenMonth(CalendarDate(year, month, 1)),
        ),
    ];
    final double textHeight = _MonthCard.naturalHeight(context);
    if (ShellLayout.of(context) == ShellMode.phone) {
      return LayoutBuilder(
        builder: (BuildContext context, BoxConstraints box) {
          final double cardWidth = (box.maxWidth - 2 * SageSpace.sm) / 3;
          return GridView(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisExtent: math.max(cardWidth / 0.82, textHeight),
              mainAxisSpacing: SageSpace.sm,
              crossAxisSpacing: SageSpace.sm,
            ),
            padding: const EdgeInsets.only(bottom: SageSpace.lg),
            children: months,
          );
        },
      );
    }
    // Wide, cards keep one size and as many fit in a row as there is room.
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxWidth),
        child: GridView(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: _maxCardWidth,
            mainAxisExtent: math.max(104, textHeight),
            mainAxisSpacing: SageSpace.sm,
            crossAxisSpacing: SageSpace.sm,
          ),
          padding: const EdgeInsets.only(bottom: SageSpace.lg),
          children: months,
        ),
      ),
    );
  }

  static const double _maxWidth = 1140;
  static const double _maxCardWidth = 200;

  /// Months in a row of the wide layout's grid in a view this [width].
  static int monthsPerRow(double width) =>
      (math.min(width, _maxWidth) / (_maxCardWidth + SageSpace.sm)).ceil();
}

class _MonthCard extends StatelessWidget {
  const _MonthCard({
    required this.month,
    required this.totals,
    required this.isCurrent,
    required this.isSelected,
    required this.money,
    required this.dates,
    required this.onTap,
  });

  final CalendarDate month;
  final DayTotals? totals;
  final bool isCurrent;
  final bool isSelected;
  final MoneyFormat money;
  final DateLabels dates;
  final VoidCallback onTap;

  /// Room for the name and three figures at the text size in use.
  static double naturalHeight(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    // The figures take the line height of the body text around them.
    final double figureLine = text.bodyMedium?.height ?? 1.5;
    final double name =
        scaler.scale(text.labelLarge?.fontSize ?? 14) *
        (text.labelLarge?.height ?? 1.5);
    return 2 * (SageSpace.sm + 1.5) +
        name +
        SageSpace.xs +
        2 * scaler.scale(_Line.plainSize) * figureLine +
        2 +
        scaler.scale(_Line.emphasisedSize) * figureLine;
  }

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final DayTotals? sums = totals;
    final bool empty = sums == null || sums.isEmpty;
    final bool both =
        !empty && sums.income > Decimal.zero && sums.expenses > Decimal.zero;

    return Semantics(
      label: <String>[
        dates.monthYear(month),
        if (empty) tr('calendar.noRecords'),
        ...describeTotals(sums, money),
      ].join('. '),
      button: true,
      selected: isSelected,
      excludeSemantics: true,
      onTap: onTap,
      child: GridCellFocus(
        isSelected: isSelected,
        builder: (BuildContext context, FocusNode focus) => InkWell(
          focusNode: focus,
          onTap: onTap,
          borderRadius: BorderRadius.circular(SageRadius.card),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isSelected ? sage.accentTint : sage.card,
              borderRadius: BorderRadius.circular(SageRadius.card),
              border: Border.all(
                color: isSelected ? sage.accentStrong : sage.border,
                width: isSelected ? 1.5 : 1,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(SageSpace.sm),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    dates.monthShort(month),
                    maxLines: 1,
                    style: text.labelLarge?.copyWith(
                      color: isCurrent
                          ? sage.accentStrong
                          : (empty ? sage.inkLabel : sage.inkHeading),
                    ),
                  ),
                  const SizedBox(height: SageSpace.xs),
                  // A dot for a month with only an income without amount.
                  if (empty || !sums.hasMoney)
                    Text(
                      empty ? '—' : '·',
                      style: text.bodyMedium?.copyWith(color: sage.inkLabel),
                    )
                  else ...<Widget>[
                    if (sums.income > Decimal.zero)
                      _Line(
                        text: '↑${money.short(sums.income)}',
                        color: sage.accentStrong,
                        emphasised: !both,
                      ),
                    if (sums.expenses > Decimal.zero)
                      _Line(
                        text: '↓${money.short(sums.expenses)}',
                        color: sage.danger,
                        emphasised: !both,
                      ),
                    if (both) ...<Widget>[
                      const SizedBox(height: 2),
                      _Line(
                        text: money.shortSigned(sums.net),
                        color: sums.net < Decimal.zero
                            ? sage.danger
                            : sage.accentStrong,
                        emphasised: true,
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.text,
    required this.color,
    this.emphasised = false,
  });

  final String text;
  final Color color;

  /// Net, at title weight.
  final bool emphasised;

  static const double plainSize = 11;
  static const double emphasisedSize = 13;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      text,
      maxLines: 1,
      style: TextStyle(
        fontSize: emphasised ? emphasisedSize : plainSize,
        fontWeight: emphasised ? FontWeight.w700 : FontWeight.w600,
        color: color,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    ),
  );
}

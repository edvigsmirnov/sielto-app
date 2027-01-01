import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';

/// Picks a day, week, month or year, by [view].
Future<CalendarDate?> pickCalendarDate(
  BuildContext context, {
  required CalendarView view,
  required CalendarDate selected,
  required CalendarDate today,
}) async {
  final int firstYear = today.year - 10;
  final int lastYear = today.year + 10;

  if (view == CalendarView.day) return pickDate(context, selected);

  if (view == CalendarView.year) {
    return showDialog<CalendarDate>(
      context: context,
      builder: (BuildContext dialog) => AlertDialog(
        content: SizedBox(
          width: 300,
          height: 300,
          child: YearPicker(
            firstDate: DateTime.utc(firstYear),
            lastDate: DateTime.utc(lastYear),
            selectedDate: selected.toUtcMidnight(),
            currentDate: today.toUtcMidnight(),
            onChanged: (DateTime year) =>
                Navigator.of(dialog)
                    .pop(selected.addMonths((year.year - selected.year) * 12)),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: Text(tr('common.cancel')),
          ),
        ],
      ),
    );
  }

  return showDialog<CalendarDate>(
    context: context,
    builder: (BuildContext dialog) => AlertDialog(
      contentPadding: const EdgeInsets.all(SageSpace.md),
      content: SizedBox(
        width: 300,
        child: _GrainPicker(
          weeks: view == CalendarView.week,
          selected: selected,
          firstYear: firstYear,
          lastYear: lastYear,
        ),
      ),
    ),
  );
}

/// Month view: a year stepper over twelve months. Week view: a month stepper
/// over its weeks.
class _GrainPicker extends StatefulWidget {
  const _GrainPicker({
    required this.weeks,
    required this.selected,
    required this.firstYear,
    required this.lastYear,
  });

  final bool weeks;
  final CalendarDate selected;
  final int firstYear;
  final int lastYear;

  @override
  State<_GrainPicker> createState() => _GrainPickerState();
}

class _GrainPickerState extends State<_GrainPicker> {
  late CalendarDate _page = widget.selected.firstOfMonth;

  void _step(int by) =>
      setState(() => _page = _page.addMonths(widget.weeks ? by : by * 12));

  @override
  Widget build(BuildContext context) {
    final DateLabels dates = context.dates;
    final bool canBack = widget.weeks
        ? _page.addMonths(-1).year >= widget.firstYear
        : _page.year > widget.firstYear;
    final bool canForward = widget.weeks
        ? _page.addMonths(1).year <= widget.lastYear
        : _page.year < widget.lastYear;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              onPressed: canBack ? () => _step(-1) : null,
              icon: const Icon(Icons.chevron_left),
              tooltip: tr('calendar.previous'),
            ),
            Expanded(
              child: Text(
                widget.weeks ? dates.monthYear(_page) : '${_page.year}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              onPressed: canForward ? () => _step(1) : null,
              icon: const Icon(Icons.chevron_right),
              tooltip: tr('calendar.next'),
            ),
          ],
        ),
        const SizedBox(height: SageSpace.sm),
        if (widget.weeks)
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  for (final CalendarDate monday in _weeksOf(_page))
                    _Choice(
                      label: dates.range(monday, monday.addDays(6)),
                      isSelected: widget.selected.startOfWeek == monday,
                      onTap: () => Navigator.of(context).pop(monday),
                    ),
                ],
              ),
            ),
          )
        else
          Flexible(
            child: GridView(
              shrinkWrap: true,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisExtent: _Choice.heightOf(context),
              ),
              children: <Widget>[
                for (int m = 1; m <= 12; m++)
                  _Choice(
                    label: dates.monthShort(CalendarDate(_page.year, m, 1)),
                    isSelected:
                        widget.selected.year == _page.year &&
                        widget.selected.month == m,
                    onTap: () => Navigator.of(context).pop(
                      widget.selected.addMonths(
                        (_page.year - widget.selected.year) * 12 +
                            m -
                            widget.selected.month,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('common.cancel')),
          ),
        ),
      ],
    );
  }

  /// Mondays of every week with a day in [month].
  static List<CalendarDate> _weeksOf(CalendarDate month) => <CalendarDate>[
    for (
      CalendarDate d = month.firstOfMonth.startOfWeek;
      !d.isAfter(month.lastOfMonth);
      d = d.addDays(7)
    )
      d,
  ];
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  static const double _margin = 2;

  /// Room for a one-line label at the text size in use, never lower than a
  /// finger needs.
  static double heightOf(BuildContext context) {
    final TextStyle? style = Theme.of(context).textTheme.bodyMedium;
    final double line =
        MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 14) *
        (style?.height ?? 1.5);
    return math.max(
          kMinInteractiveDimension,
          (line + 2 * SageSpace.sm).ceilToDouble(),
        ) +
        2 * _margin;
  }

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Padding(
      padding: const EdgeInsets.all(_margin),
      child: Material(
        color: isSelected ? sage.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(SageRadius.chip),
        child: Semantics(
          button: true,
          selected: isSelected,
          inMutuallyExclusiveGroup: true,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(SageRadius.chip),
            child: Container(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              padding: const EdgeInsets.symmetric(vertical: SageSpace.sm),
              child: Center(
                heightFactor: 1,
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: isSelected ? sage.accentOn : sage.ink),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

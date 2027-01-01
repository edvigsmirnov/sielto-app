import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/calendar/calendar_cell.dart';
import 'package:sielto/features/calendar/day_marks.dart';
import 'package:sielto/features/help/help_page.dart';

/// How the days on screen show their sums.
enum LegendFigures {
  /// Income with a plus, spending without a sign.
  gainSigned,

  /// Income with a plus, spending with a minus.
  signed,

  /// One figure: income less spending, with a plus when more came in.
  balance,
}

/// Explains the cell decorations using [CellDecoration] itself. [hasDayView]
/// tells whether a tap on a day opens the Day view.
Future<void> showCalendarLegend(
  BuildContext context, {
  required BudgetMode mode,
  required MoneyFormat money,
  required LegendFigures figures,
  required bool hasDayView,
  required Decimal? loadThreshold,
}) {
  Widget legend(BuildContext sheet) => _legend(
    sheet,
    origin: context,
    mode: mode,
    money: money,
    figures: figures,
    hasDayView: hasDayView,
    loadThreshold: loadThreshold,
  );
  return showExplanation(context, builder: legend, width: 400);
}

Widget _legend(
  BuildContext sheet, {
  required BuildContext origin,
  required BudgetMode mode,
  required MoneyFormat money,
  required LegendFigures figures,
  required bool hasDayView,
  required Decimal? loadThreshold,
}) {
  final SageColors sage = sheet.sage;
  final bool isBalance = figures == LegendFigures.balance;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      SheetTitle(tr('calendar.legend.title')),
      const SizedBox(height: SageSpace.xs),
      Text(
        tr(
          'calendar.legend.units',
          namedArgs: <String, String>{'symbol': money.symbol},
        ),
        style: Theme.of(sheet).textTheme.bodySmall,
      ),
      const SizedBox(height: SageSpace.md),
      _Entry(
        figure: (figures == LegendFigures.signed ? '−35' : '35', sage.danger),
        label: tr(
          isBalance ? 'calendar.legend.dayMinus' : 'calendar.legend.expenses',
        ),
      ),
      _Entry(
        figure: ('+35', sage.accentStrong),
        label: tr(
          isBalance ? 'calendar.legend.dayPlus' : 'calendar.legend.income',
        ),
      ),
      _Entry(
        figure: ('·', sage.inkLabel),
        label: tr('calendar.legend.noAmount'),
      ),
      _Entry(
        figure: ('1', sage.accentOn),
        isToday: true,
        label: tr('calendar.legend.today'),
      ),
      _Entry(
        figure: ('1', sage.ink),
        isSelected: true,
        label: tr(
          hasDayView
              ? 'calendar.legend.selectedOpens'
              : 'calendar.legend.selected',
        ),
      ),
      _Entry(
        mark: const DayMark(isNonWorking: true),
        label: tr('calendar.legend.nonWorking'),
      ),
      _Entry(
        mark: const DayMark(isNonWorking: true, isHoliday: true),
        label: tr('calendar.legend.holiday'),
      ),
      _Entry(
        mark: const DayMark(isHighLoad: true),
        label: loadThreshold == null
            ? tr('calendar.legend.highLoad')
            : tr(
                'calendar.legend.highLoadOver',
                namedArgs: <String, String>{
                  'amount': money.format(loadThreshold),
                },
              ),
      ),
      if (mode == BudgetMode.incomeDriven)
        _Entry(
          mark: const DayMark(isUncertainIncome: true),
          label: tr('calendar.legend.uncertainIncome'),
        ),
      if (mode == BudgetMode.budget) ...<Widget>[
        _Entry(
          mark: const DayMark(deadline: DeadlineKind.hard),
          label: tr('calendar.legend.hardDeadline'),
        ),
        _Entry(
          mark: const DayMark(deadline: DeadlineKind.soft),
          label: tr('calendar.legend.softDeadline'),
        ),
      ],
      const SizedBox(height: SageSpace.sm),
      MoreInHelp(HelpTopic.calendar, origin: origin),
    ],
  );
}

class _Entry extends StatelessWidget {
  const _Entry({
    required this.label,
    this.mark = DayMark.none,
    this.figure,
    this.isSelected = false,
    this.isToday = false,
  });

  final String label;
  final DayMark mark;
  final (String, Color)? figure;
  final bool isSelected;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final (String, Color)? f = figure;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SageSpace.xs),
      child: Row(
        children: <Widget>[
          SizedBox.square(
            dimension: 32,
            child: CellDecoration(
              mark: mark,
              isSelected: isSelected,
              isToday: isToday,
              child: Center(
                child: f == null
                    ? null
                    : Text(
                        f.$1,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: f.$2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: SageSpace.md),
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}

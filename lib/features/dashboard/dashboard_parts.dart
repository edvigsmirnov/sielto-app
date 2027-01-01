import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/analytics/analytics_page.dart';
import 'package:sielto/features/dashboard/figure_info.dart';
import 'package:sielto/features/dashboard/rolling_amount.dart';
import 'package:sielto/features/help/help_page.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Dashboard blocks shared by the three modes.

/// Hero figure. Shows the remainder while covered, otherwise the day the money
/// runs out, in red.
class MainFigure extends StatelessWidget {
  const MainFigure({
    required this.ledger,
    required this.money,
    required this.label,
    required this.what,
    required this.startLabel,
    required this.shortAdvice,
    this.spendLabel,
    this.subtitle,
    this.endsOn,
    this.onTap,
    super.key,
  });

  /// Its walk must be judged and have a start.
  final SpaceLedger ledger;

  final MoneyFormat money;
  final String label;

  /// What the figure means while covered.
  final String what;

  /// Names the start and the spending in the worked sum.
  final String startLabel;
  final String? spendLabel;

  /// What helps when an expense due today is not covered.
  final String shortAdvice;

  /// Last day of the period shown; null while it is open-ended.
  final CalendarDate? endsOn;

  /// Line under the figure, e.g. Flow's average daily spend.
  final String? subtitle;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final DateLabels dates = context.dates;
    final CalendarDate today = ledger.today;
    final LedgerRun run = ledger.cascade!.all;
    final Decimal? amount = ledger.freeCash;
    final Coverage? coverage = ledger.coverage;
    final CalendarDate? lastDay = ledger.lastCoveredDay;
    final bool short = amount == null;
    final String? lastDayLabel = lastDay == null
        ? null
        : dates.dayMonth(lastDay, reference: today);
    final bool runsOut = short && lastDay != null;
    // An expense due today that the money cannot cover.
    final bool isOver = endsOn?.isBefore(today) ?? false;
    final bool shortToday = runsOut && !isOver && lastDay.isBefore(today);

    final FigureInfo info = FigureInfo(
      topic: HelpTopic.figures,
      title: shortToday
          ? tr('info.shortNow')
          : runsOut
          ? tr(
              'info.lastsTitle',
              namedArgs: <String, String>{'date': lastDayLabel!},
            )
          : label,
      what: shortToday
          ? tr('info.shortToday')
          : runsOut
          ? tr('info.lasts', namedArgs: <String, String>{'date': lastDayLabel!})
          : what,
      sum: runSum(run, money, startLabel: startLabel, spendLabel: spendLabel),
      note: coverage == null ? null : tr('info.dot.${coverage.name}'),
      advice: shortToday
          ? shortAdvice
          : runsOut && !isOver
          ? tr('info.lastsAdvice')
          : null,
    );

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(SageRadius.card),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: SageSpace.md),
        child: Column(
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Flexible(
                  child: Text(
                    shortToday
                        ? tr('dashboard.shortFrom')
                        : runsOut
                        ? tr('dashboard.lasts')
                        : label,
                    textAlign: TextAlign.center,
                    style: text.bodyMedium?.copyWith(color: sage.inkLabel),
                  ),
                ),
                InfoButton(info),
              ],
            ),
            const SizedBox(height: SageSpace.xs),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: switch ((amount, shortToday ? today : lastDay)) {
                      (final Decimal value, _) => RollingAmount(
                        value: value,
                        money: money,
                        style: text.displaySmall?.copyWith(color: sage.ink),
                      ),
                      (null, final CalendarDate day) => Text(
                        dates.dayMonth(day, reference: today),
                        textAlign: TextAlign.center,
                        style: text.displaySmall?.copyWith(color: sage.danger),
                      ),
                      (null, null) => Text(
                        money.format(run.finalBalance),
                        textAlign: TextAlign.center,
                        style: text.displaySmall?.copyWith(color: sage.danger),
                      ),
                    },
                  ),
                ),
                if (coverage != null) ...<Widget>[
                  const SizedBox(width: SageSpace.sm),
                  CoverageDot(coverage),
                ],
              ],
            ),
            // Covered, but the money runs out before the end.
            if (!short && lastDayLabel != null) ...<Widget>[
              const SizedBox(height: SageSpace.xs),
              Text(
                tr(
                  'dashboard.moneyEndsOn',
                  namedArgs: <String, String>{'date': lastDayLabel},
                ),
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: sage.warning),
              ),
            ],
            if (subtitle != null) ...<Widget>[
              const SizedBox(height: SageSpace.xs),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: sage.inkLabel),
              ),
            ],
            if (short && run.finalBalance < Decimal.zero) ...<Widget>[
              const SizedBox(height: SageSpace.xs),
              Text(
                tr(
                  'dashboard.overspend',
                  namedArgs: <String, String>{
                    'amount': money.format(-run.finalBalance),
                  },
                ),
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: sage.danger),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Spent total, for a cycle without a fund or income.
class SpentFigure extends StatelessWidget {
  const SpentFigure({
    required this.amount,
    required this.money,
    required this.what,
    super.key,
  });

  final Decimal amount;
  final MoneyFormat money;

  /// What the figure means.
  final String what;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SageSpace.md),
      child: Column(
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                tr('budget.spent'),
                style: text.bodyMedium?.copyWith(color: context.sage.inkLabel),
              ),
              InfoButton(
                FigureInfo(
                  topic: HelpTopic.figures,
                  title: tr('budget.spent'),
                  what: what,
                ),
              ),
            ],
          ),
          const SizedBox(height: SageSpace.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(money.format(amount), style: text.displaySmall),
          ),
        ],
      ),
    );
  }
}

/// What is left after the mandatory payments alone.
class CascadeCard extends StatelessWidget {
  const CascadeCard({
    required this.bills,
    required this.baseRemainder,
    required this.baseCoverage,
    required this.money,
    this.info,
    super.key,
  });

  /// The walk over the mandatory payments; the bar shows the remainder as a
  /// share of all its income.
  final LedgerRun bills;

  final Decimal? baseRemainder;

  /// Null when the cycle is not judged.
  final Coverage? baseCoverage;

  final MoneyFormat money;

  final FigureInfo? info;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final Decimal? remainder = baseRemainder;

    return SageCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Flexible(
                child: Text(tr('dashboard.afterBills'), style: text.titleSmall),
              ),
              if (info != null) InfoButton(info!),
            ],
          ),
          const SizedBox(height: SageSpace.sm),
          StatRow(
            label: tr('dashboard.afterBillsLeft'),
            value: remainder == null
                ? tr('dashboard.notCovered')
                : money.format(remainder),
            valueColor: CoverageDot.colorOf(context, baseCoverage),
            emphasised: true,
          ),
          const SizedBox(height: SageSpace.sm),
          _RemainderBar(
            available: bills.available + bills.incoming,
            remainder: remainder,
            coverage: baseCoverage,
          ),
        ],
      ),
    );
  }
}

/// Share of the money left after mandatory payments.
class _RemainderBar extends StatelessWidget {
  const _RemainderBar({
    required this.available,
    required this.remainder,
    required this.coverage,
  });

  final Decimal available;
  final Decimal? remainder;
  final Coverage? coverage;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    // Empty when nothing is left or nothing was available.
    final double share = (remainder == null || available <= Decimal.zero)
        ? 0
        : (remainder!.toDouble() / available.toDouble()).clamp(0.0, 1.0);

    return ClipRRect(
      borderRadius: BorderRadius.circular(SageRadius.pill),
      child: ExcludeSemantics(
        child: LinearProgressIndicator(
          value: share,
          minHeight: 6,
          backgroundColor: sage.accentTintAlt,
          valueColor: AlwaysStoppedAnimation<Color>(
            CoverageDot.colorOf(context, coverage),
          ),
        ),
      ),
    );
  }
}

/// Planned, paid, still to pay.
class TotalsCard extends StatelessWidget {
  const TotalsCard({required this.ledger, required this.money, super.key});

  final SpaceLedger ledger;
  final MoneyFormat money;

  @override
  Widget build(BuildContext context) {
    final Decimal planned = ledger.totalPlanned;
    final Decimal paid = ledger.totalPaid;
    final Decimal remaining = ledger.totalRemaining;
    return SageCard(
      child: Column(
        children: <Widget>[
          StatRow(
            label: tr('dashboard.planned'),
            value: money.format(planned),
            labelTrailing: InfoButton(
              dense: true,
              FigureInfo(
                topic: HelpTopic.figures,
                title: tr('dashboard.planned'),
                what: tr('info.totals'),
                sum: <SumLine>[
                  SumLine('', money.format(planned), tr('info.planned')),
                  SumLine('−', money.format(paid), tr('info.paid')),
                  SumLine('=', money.format(remaining), tr('info.toPay')),
                ],
              ),
            ),
          ),
          StatRow(label: tr('dashboard.paid'), value: money.format(paid)),
          StatRow(
            label: tr('dashboard.leftToPay'),
            value: money.format(remaining),
          ),
        ],
      ),
    );
  }
}

/// "In 5 days — Salary: 2 400 €", on the accent tint.
class NearestIncomeCard extends StatelessWidget {
  const NearestIncomeCard({
    required this.income,
    required this.today,
    required this.money,
    super.key,
  });

  final Income? income;
  final CalendarDate today;
  final MoneyFormat money;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final Income? row = income;

    if (row == null) {
      return SageCard(
        child: Text(
          tr('dashboard.noUpcomingIncome'),
          textAlign: TextAlign.center,
          style: text.bodyMedium,
        ),
      );
    }

    final int days = today.daysUntil(row.expectedDate);
    final Decimal? amount = row.amount;

    return SageCard(
      color: sage.accentTint,
      onTap: () => openIncomeForm(context, incomeId: row.id, here: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(tr('dashboard.nearestIncome'), style: text.titleSmall),
          const SizedBox(height: SageSpace.xs),
          Text(
            days == 0
                ? tr('dashboard.incomeToday')
                : plural('dashboard.incomeInDays', days),
            style: text.bodySmall?.copyWith(color: sage.inkSecondary),
          ),
          const SizedBox(height: SageSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Expanded(
                child: Text(
                  row.title,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: SageSpace.md),
              Flexible(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      amount == null
                          ? tr('income.amountUnknown')
                          : '+${money.format(amount)}',
                      style: text.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: amount == null
                            ? sage.inkLabel
                            : sage.accentStrong,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The Space's mode.
class ModeBadge extends StatelessWidget {
  const ModeBadge(this.mode, {super.key});

  final String mode;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: SageSpace.md,
          vertical: SageSpace.xs,
        ),
        decoration: BoxDecoration(
          color: sage.accentTintAlt,
          borderRadius: BorderRadius.circular(SageRadius.pill),
        ),
        child: Text(
          mode,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: sage.accentStrong),
        ),
      ),
    );
  }
}

/// Link to Analytics at the foot of the Dashboard.
class AnalyticsLink extends StatelessWidget {
  const AnalyticsLink({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: () => AnalyticsPage.open(context),
      child: Text(
        // A no-break space keeps the arrow with the last word.
        '${tr('analytics.open')}\u00a0\u2192',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(color: context.sage.accentStrong),
      ),
    ),
  );
}

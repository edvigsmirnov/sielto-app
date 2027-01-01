import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/period/freeze.dart';
import 'package:sielto/features/dashboard/dashboard_parts.dart';
import 'package:sielto/features/dashboard/figure_info.dart';
import 'package:sielto/features/dashboard/period_selector.dart';
import 'package:sielto/features/help/help_page.dart';
import 'package:sielto/features/incomes/anchor_help.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/incomes/income_rules_page.dart';
import 'package:sielto/features/overdue/overdue.dart';
import 'package:sielto/features/periods/freeze_providers.dart';
import 'package:sielto/features/periods/freeze_ui.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Regular-income Space dashboard: no anchor yet, anchor without an amount, or
/// the period figures.
class PeriodDashboardBody extends ConsumerWidget {
  const PeriodDashboardBody({required this.space, super.key});

  final Space space;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      AsyncBody<List<IncomeRecurrenceRule>>(
        ref.watch(incomeRulesProvider),
        builder: (List<IncomeRecurrenceRule> rules) {
          if (!rules.any((IncomeRecurrenceRule r) => r.isAnchor)) {
            return const _NoAnchorState();
          }
          return AsyncBody<PeriodLedger>(
            ref.watch(periodLedgerProvider),
            builder: (PeriodLedger data) =>
                _PeriodBody(space: space, ledger: data),
          );
        },
      );
}

/// No regular income yet. The Feed and Calendar still work.
class _NoAnchorState extends StatelessWidget {
  const _NoAnchorState();

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(SageSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.savings_outlined,
              size: 40,
              color: context.sage.inkLabel,
            ),
            const SizedBox(height: SageSpace.lg),
            Text(
              tr('period.noAnchorTitle'),
              textAlign: TextAlign.center,
              style: text.titleSmall,
            ),
            const SizedBox(height: SageSpace.sm),
            Text(
              tr('period.noAnchorBody'),
              textAlign: TextAlign.center,
              style: text.bodySmall,
            ),
            const SizedBox(height: SageSpace.lg),
            FilledButton(
              onPressed: () =>
                  openIncomeForm(context, regular: true, here: true),
              child: Text(tr('income.add')),
            ),
            Builder(
              builder: (BuildContext button) => TextButton(
                onPressed: () => showInfo(button, anchorInfo()),
                child: Text(tr('income.anchorHelpTitle')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodBody extends ConsumerWidget {
  const _PeriodBody({required this.space, required this.ledger});

  final Space space;
  final PeriodLedger ledger;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final MoneyFormat money = context.moneyIn(space.currencyCode);

    final bool atBottom = controlsAtBottom(
      context,
      ref,
      ControlsScreen.dashboard,
    );

    final Widget list = ListView(
      padding: atBottom
          ? const EdgeInsets.all(SageSpace.gutter)
          : scrollPadding(context, const EdgeInsets.all(SageSpace.gutter)),
      children: <Widget>[
        if (!atBottom &&
            ShellLayout.of(context) == ShellMode.phone) ...<Widget>[
          const PeriodSelector(),
          const SizedBox(height: SageSpace.sm),
        ],
        FreezeBanner(period: ledger.period),
        if (!ledger.isComputable)
          _FloatingAnchorCard(ledger: ledger, money: money)
        // No income in the cycle: show the spent total.
        else if (!ledger.hasIncome)
          SpentFigure(
            amount: ledger.totalPaid,
            money: money,
            what: tr('info.spentPeriod'),
          )
        else ...<Widget>[
          MainFigure(
            // Another period starts with a figure of its own: no difference
            // rolls from one to the other.
            key: ValueKey<String>(ledger.period.id),
            ledger: ledger,
            money: money,
            label: tr('dashboard.freeMoney'),
            what: tr('info.leftPeriod'),
            startLabel: tr('info.income'),
            shortAdvice: tr('info.shortIncomeAdvice'),
            endsOn: ledger.period.endDate,
          ),
          const SizedBox(height: SageSpace.md),
          CascadeCard(
            bills: ledger.cascade!.mandatory,
            baseRemainder: ledger.baseRemainder,
            baseCoverage: ledger.baseCoverage,
            money: money,
            info: FigureInfo(
              topic: HelpTopic.figures,
              title: tr('dashboard.afterBills'),
              what: tr('info.afterBills'),
              sum: runSum(
                ledger.cascade!.mandatory,
                money,
                startLabel: tr('info.income'),
                spendLabel: tr('info.bills'),
              ),
              advice: ledger.cascade!.mandatory.hasCutoff
                  ? tr('info.billsAdvice')
                  : null,
            ),
          ),
        ],
        const SizedBox(height: SageSpace.md),
        OverdueChip(
          money: money,
          margin: const EdgeInsets.only(bottom: SageSpace.md),
        ),
        TotalsCard(ledger: ledger, money: money),
        const SizedBox(height: SageSpace.md),
        NearestIncomeCard(
          income: ledger.nearestIncome,
          today: ledger.today,
          money: money,
        ),
        const SizedBox(height: SageSpace.md),
        SageCard(
          onTap: () => pushPage<void>(context, const IncomeRulesPage()),
          child: Row(
            children: <Widget>[
              Icon(Icons.repeat, size: 20, color: context.sage.inkLabel),
              const SizedBox(width: SageSpace.md),
              Expanded(
                child: Text(
                  tr('income.regularTitle'),
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: context.sage.inkLabel),
            ],
          ),
        ),
        const AnalyticsLink(),
      ],
    );
    if (!atBottom) return list;
    return Column(
      children: <Widget>[
        Expanded(child: list),
        const SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: SageSpace.gutter),
            child: PeriodSelector(),
          ),
        ),
      ],
    );
  }
}

/// Anchor income without an amount: expenses shown, remainder not computed.
class _FloatingAnchorCard extends ConsumerWidget {
  const _FloatingAnchorCard({required this.ledger, required this.money});

  final PeriodLedger ledger;
  final MoneyFormat money;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final TextTheme text = Theme.of(context).textTheme;
    // The amount of a closed period can't be set any more.
    final bool frozen =
        ref.watch(freezeLookupProvider).stateOf(ledger.period) ==
        FreezeState.frozen;

    return SageCard(
      padding: const EdgeInsets.all(SageSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(tr('period.amountUnknownTitle'), style: text.titleSmall),
          if (!frozen) ...<Widget>[
            const SizedBox(height: SageSpace.sm),
            Text(tr('period.amountUnknownBody'), style: text.bodySmall),
          ],
          const SizedBox(height: SageSpace.md),
          const Hairline(),
          const SizedBox(height: SageSpace.md),
          Row(
            children: <Widget>[
              Expanded(
                child: StatColumn(
                  label: tr('dashboard.planned'),
                  value: money.format(ledger.totalPlanned),
                ),
              ),
              if (!frozen)
                TextButton(
                  onPressed: () => openIncomeForm(
                    context,
                    incomeId: ledger.anchorWithoutAmount?.id,
                    here: true,
                  ),
                  child: Text(tr('period.setAmount')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

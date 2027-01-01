import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/space/budget_ledger.dart';

/// Edits the fund target. Empty clears it.
Future<void> editBudgetFund(
  BuildContext context,
  WidgetRef ref, {
  required BudgetLedger ledger,
}) => showAmountSheet(
  context,
  title: tr('budget.fundSheetTitle'),
  body: tr('budget.fundSheetBody'),
  money: context.moneyIn(ref.space.currencyCode),
  initial: ledger.target,
  optional: true,
  hint: tr('budget.targetHint'),
  onSave: (Decimal? value) => ref
      .read(repositoriesProvider)
      .periods
      .setBudgetTarget(ledger.period.id, value),
);

/// Edits the event date and whether it is hard.
Future<void> editBudgetDeadline(
  BuildContext context,
  WidgetRef ref, {
  required BudgetLedger ledger,
}) => showAdaptiveSheet<void>(
  context,
  builder: (BuildContext _) => _DeadlineSheet(ledger: ledger),
);

class _DeadlineSheet extends ConsumerStatefulWidget {
  const _DeadlineSheet({required this.ledger});

  final BudgetLedger ledger;

  @override
  ConsumerState<_DeadlineSheet> createState() => _DeadlineSheetState();
}

class _DeadlineSheetState extends ConsumerState<_DeadlineSheet> {
  late CalendarDate? _date = widget.ledger.deadline;
  late bool _isHard = widget.ledger.deadlineIsHard;
  bool _saving = false;

  Future<void> _pick() async {
    final CalendarDate start = _date ?? widget.ledger.today;
    final CalendarDate? picked = await pickDate(context, start);
    if (picked == null) return;
    setState(() => _date = picked);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref
          .read(repositoriesProvider)
          .periods
          .setDeadline(widget.ledger.period.id, date: _date, isHard: _isHard);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (mounted) closeOwnRoute(context);
  }

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final DateLabels dates = context.dates;

    return FormSheet(
      title: tr('budget.deadlineSheetTitle'),
      body: tr('budget.deadlineSheetBody'),
      action: FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(tr('common.save')),
      ),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: DateField(
                label: _date == null
                    ? tr('budget.noDeadline')
                    : dates.dayMonth(_date!, reference: widget.ledger.today),
                onTap: _pick,
              ),
            ),
            if (_date != null)
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: tr('common.clear'),
                color: sage.inkLabel,
                onPressed: () => setState(() {
                  _date = null;
                  _isHard = false;
                }),
              ),
          ],
        ),
        const SizedBox(height: SageSpace.md),
        // Soft: a marker only. Hard: refuses later records.
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _isHard,
          onChanged: _date == null
              ? null
              : (bool value) => setState(() => _isHard = value),
          title: Text(tr('budget.hardDeadline'), style: text.bodyLarge),
          subtitle: Text(tr('budget.hardDeadlineHint'), style: text.bodySmall),
        ),
      ],
    );
  }
}

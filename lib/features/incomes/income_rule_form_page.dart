import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/format/money_input.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/incomes/schedule_editor.dart';
import 'package:sielto/features/periods/period_service.dart';

/// Edits a regular income's rule. The occurrence form edits one month.
Future<void> openIncomeRuleForm(
  BuildContext context, {
  required IncomeRecurrenceRule rule,
}) => pushPage<void>(context, IncomeRuleFormPage(rule: rule));

class IncomeRuleFormPage extends ConsumerStatefulWidget {
  const IncomeRuleFormPage({required this.rule, super.key});

  final IncomeRecurrenceRule rule;

  @override
  ConsumerState<IncomeRuleFormPage> createState() => _IncomeRuleFormPageState();
}

class _IncomeRuleFormPageState extends ConsumerState<IncomeRuleFormPage> {
  late final TextEditingController _title = TextEditingController(
    text: widget.rule.title,
  );
  late final TextEditingController _amount = TextEditingController(
    text: moneyText(widget.rule.amount),
  );

  late ScheduleDraft _schedule = _draftOf(widget.rule);
  bool _saving = false;

  static ScheduleDraft _draftOf(IncomeRecurrenceRule rule) =>
      const ScheduleDraft().copyWith(
        type: rule.scheduleType,
        fixedDay: rule.fixedDay,
        ordinal: rule.weekdayOrdinal,
        weekday: rule.weekdayDay,
        rangeStart: rule.dateRangeStart,
        rangeEnd: rule.dateRangeEnd,
        boundaryAnchor: rule.boundaryAnchor,
        boundaryCount: rule.boundaryCount,
      );

  @override
  void initState() {
    super.initState();
    for (final TextEditingController c in <TextEditingController>[
      _title,
      _amount,
    ]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  Decimal? get _parsedAmount => parseAmount(_amount.text, allowZero: false);

  bool get _amountIsWellFormed =>
      _amount.text.trim().isEmpty || _parsedAmount != null;

  bool get _isValid =>
      _title.text.trim().isNotEmpty &&
      _amountIsWellFormed &&
      _schedule.isValid &&
      !_saving;

  bool get _scheduleChanged => _schedule != _draftOf(widget.rule);

  bool get _hasEdits =>
      _title.text != widget.rule.title ||
      !_amountIsWellFormed ||
      _parsedAmount != widget.rule.amount ||
      _scheduleChanged;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final PeriodService service = await ref.read(
        periodServiceProvider.future,
      );
      await service.editRegularIncome(
        ref.read(currentSpaceProvider)!,
        widget.rule,
        title: _title.text,
        amount: _parsedAmount,
        schedule: _schedule.schedule,
        isRescheduled: _scheduleChanged,
        today: ref.read(spaceClockProvider).today(),
      );

      ref.invalidate(periodRefreshProvider);
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _regenerate() async {
    final bool confirmed = await confirmDialog(
      context,
      title: tr('income.regenerateTitle'),
      body: tr(
        'income.regenerateBody',
        namedArgs: <String, String>{'title': widget.rule.title},
      ),
      confirmLabel: tr('income.regenerate'),
    );
    if (!confirmed || !mounted) return;

    setState(() => _saving = true);
    try {
      final PeriodService service = await ref.read(
        periodServiceProvider.future,
      );
      final int changed = await service.regenerate(
        ref.read(currentSpaceProvider)!,
        widget.rule.id,
        ref.read(spaceClockProvider).today(),
      );
      ref.invalidate(periodRefreshProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).say(
        changed == 0
            ? tr('income.regenerateNothing')
            : plural('income.regenerated', changed),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Space space = ref.space;
    final MoneyFormat money = context.moneyIn(space.currencyCode);

    return DiscardGuard(
      isDirty: () => _hasEdits,
      child: Scaffold(
        backgroundColor: context.sage.surface,
        appBar: sageAppBar(context, title: Text(tr('income.ruleTitle'))),
        bottomNavigationBar: FormActionBar(
          child: FilledButton(
            onPressed: _isValid ? _save : null,
            child: Text(tr('common.save')),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(SageSpace.formGutter),
            children: <Widget>[
              LabelledField(
                label: tr('income.fieldTitle'),
                child: TextField(
                  controller: _title,
                  inputFormatters: titleLimit,
                  textCapitalization: TextCapitalization.sentences,
                ),
              ),
              const SizedBox(height: SageSpace.lg),
              LabelledField(
                label: tr('income.fieldAmount'),
                child: MoneyField(
                  controller: _amount,
                  money: money,
                  hintText: tr('income.amountOptional'),
                  onSubmitted: (String _) {
                    if (desktopInput && _isValid) _save();
                  },
                ),
              ),
              const SizedBox(height: SageSpace.xs),
              Text(
                tr('income.ruleAmountHint'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: SageSpace.lg),
              ScheduleEditor(
                draft: _schedule,
                onChanged: (ScheduleDraft next) =>
                    setState(() => _schedule = next),
              ),
              if (_scheduleChanged) ...<Widget>[
                const SizedBox(height: SageSpace.sm),
                Text(
                  tr('income.ruleScheduleHint'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: context.sage.warning),
                ),
              ],
              if (space.budgetMode == BudgetMode.incomeDriven) ...<Widget>[
                const SizedBox(height: SageSpace.sm),
                TextButton.icon(
                  onPressed: _saving ? null : _regenerate,
                  icon: const Icon(Icons.restart_alt),
                  label: Text(tr('income.regenerate')),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

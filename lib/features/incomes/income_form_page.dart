import 'dart:math';

import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/format/money_input.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/period/freeze.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/record_menu.dart';
import 'package:sielto/features/feed/record_writes.dart';
import 'package:sielto/features/help/figure_info.dart';
import 'package:sielto/features/incomes/anchor_help.dart';
import 'package:sielto/features/incomes/income_rule_form_page.dart';
import 'package:sielto/features/incomes/income_scope_dialog.dart';
import 'package:sielto/features/incomes/receipt_dialog.dart';
import 'package:sielto/features/incomes/schedule_editor.dart';
import 'package:sielto/features/payments/entry_form.dart';
import 'package:sielto/features/payments/series_scope_dialog.dart';
import 'package:sielto/features/periods/freeze_providers.dart';
import 'package:sielto/features/periods/freeze_ui.dart';
import 'package:sielto/features/periods/period_choice.dart';
import 'package:sielto/features/periods/period_providers.dart';
import 'package:sielto/features/periods/period_service.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// One form for one-off and regular incomes. "Make regular" saves a rule.
Future<void> openIncomeForm(
  BuildContext context, {
  String? incomeId,
  CalendarDate? date,
  bool regular = false,
  bool here = false,
}) => DetailHost.push(
  context,
  MaterialPageRoute<void>(
    settings: RouteSettings(arguments: incomeId),
    builder: (BuildContext _) =>
        IncomeFormPage(incomeId: incomeId, initialDate: date, regular: regular),
  ),
  here: here,
);

class IncomeFormPage extends ConsumerStatefulWidget {
  const IncomeFormPage({
    this.incomeId,
    this.initialDate,
    this.regular = false,
    super.key,
  });

  final bool regular;

  final String? incomeId;
  final CalendarDate? initialDate;

  @override
  ConsumerState<IncomeFormPage> createState() => _IncomeFormPageState();
}

class _IncomeFormPageState extends ConsumerState<IncomeFormPage>
    with EntryForm<IncomeFormPage> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _notes = TextEditingController();

  /// Text appended to a frozen occurrence's note.
  final TextEditingController _addedNote = TextEditingController();

  CalendarDate? _date;
  bool _isReceived = false;

  /// Null: the expected date.
  CalendarDate? _actualDate;

  late bool _isRegular = widget.regular;
  ScheduleDraft _schedule = const ScheduleDraft();
  bool _isScheduleTouched = false;

  /// [_fingerprint] as loaded; back asks before losing a change.
  String? _pristine;

  String get _fingerprint => <Object?>[
    _title.text,
    // The field groups the digits after loading: 3000 and 3,000 are equal.
    parseMoney(_amount.text) ?? _amount.text,
    _date,
    _notes.text,
    _addedNote.text,
    _isReceived,
    _actualDate,
    _isRegular,
    // By value: a schedule set back to what it was is no change.
    if (_isRegular) _schedule.hashCode,
    _isAnchor,
  ].join('|');

  /// income_driven Spaces only, once an anchor exists.
  bool _isAnchor = true;
  bool _anchorChoiceApplies = false;

  /// This row is an occurrence of an anchor rule.
  bool _isAnchorOccurrence = false;

  Income? _existing;
  bool _loaded = false;

  /// Frozen: amount, both dates and the receipt flag are read-only.
  FreezeState _freeze = FreezeState.open;

  bool get _isFrozen => _freeze == FreezeState.frozen;

  @override
  void initState() {
    super.initState();
    redrawOnChange(<TextEditingController>[_title, _amount]);
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _notes.dispose();
    _addedNote.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final Repositories repos = ref.read(repositoriesProvider);
    final String? id = widget.incomeId;

    if (id != null) {
      final Income? row = await repos.incomes.byId(id);
      if (row != null) {
        _existing = row;
        _title.text = row.title;
        _amount.text = moneyText(row.amount);
        _notes.text = row.notes ?? '';
        _date = row.expectedDate;
        _isReceived = row.isPaid;
        _actualDate = row.actualDate;
        _freeze = ref.read(freezeLookupProvider).of(row.budgetPeriodId);

        _isAnchorOccurrence = await repos.incomeRules.isAnchor(
          row.recurrenceRuleId,
        );
      }
    } else {
      await _loadAnchorChoice();
    }

    _date ??= widget.initialDate ?? todayWithinDeadline;
    _pristine = _fingerprint;
    if (mounted) setState(() => _loaded = true);
  }

  /// The first regular income of a Space becomes the anchor without asking.
  Future<void> _loadAnchorChoice() async {
    final Space? space = ref.read(currentSpaceProvider);
    final bool applies =
        space?.budgetMode == BudgetMode.incomeDriven &&
        (await ref
                .read(repositoriesProvider)
                .incomeRules
                .anchorsInSpace(space!.id))
            .isNotEmpty;
    if (mounted) setState(() => _anchorChoiceApplies = applies);
  }

  /// Null: amount not known yet.
  Decimal? get _parsedAmount => parseAmount(_amount.text, allowZero: false);

  bool get _amountFieldIsWellFormed =>
      _amount.text.trim().isEmpty || _parsedAmount != null;

  /// Saves without an amount, but a received income needs one.
  bool get _isValid =>
      _title.text.trim().isNotEmpty &&
      _amountFieldIsWellFormed &&
      (_isRegular
          ? _schedule.isValid
          : !_isReceived || _parsedAmount != null) &&
      !isSaving;

  Future<void> _save() => whileSaving(() async {
    final Repositories repos = ref.read(repositoriesProvider);
    final Income? existing = _existing;
    if (existing != null && _isFrozen) {
      await repos.editClosed(
        FeedRecord.fromIncome(existing),
        title: _title.text,
        addition: _addedNote.text,
        today: ref.read(spaceClockProvider).today(),
      );
    } else if (existing == null && _isRegular) {
      if (!await _addRegular()) return;
    } else {
      final String notes = _notes.text.trim();
      final IncomeFields fields = (
        title: _title.text,
        amount: _parsedAmount,
        expectedDate: _date!,
        notes: notes.isEmpty ? null : notes,
        isReceived: _isReceived,
        actualDate: _isReceived ? _actualDate ?? _date : null,
      );
      if (existing == null) {
        await repos.incomes.create(
          spaceId: ref.read(currentSpaceProvider)!.id,
          title: fields.title,
          expectedDate: fields.expectedDate,
          amount: fields.amount,
          notes: fields.notes,
          isPaid: fields.isReceived,
          actualDate: fields.actualDate,
        );
      } else if (!await _edit(existing, fields)) {
        return;
      }
    }
    ref.invalidate(periodRefreshProvider);
    close();
  });

  /// False when a question is dismissed: nothing is saved then.
  Future<bool> _addRegular() async {
    final Space space = ref.read(currentSpaceProvider)!;
    final _PastAnswer? past = space.budgetMode == BudgetMode.incomeDriven
        ? await _askPastDates()
        : const _PastAnswer.skip();
    if (past == null || !mounted) return false;
    final PeriodService service = await ref.read(periodServiceProvider.future);
    await service.addRegularIncome(
      space,
      title: _title.text,
      amount: _parsedAmount,
      schedule: _schedule.schedule,
      isAnchor: _anchorChoiceApplies && _isAnchor,
      today: ref.read(spaceClockProvider).today(),
      pastFrom: past.from,
      currentReceived: past.received,
    );
    return true;
  }

  /// A schedule already under way asks whether its latest date arrived, and
  /// how far back to add earlier ones. Null when either question is
  /// dismissed.
  Future<_PastAnswer?> _askPastDates() async {
    final PeriodService service = await ref.read(periodServiceProvider.future);
    final CalendarDate today = ref.read(spaceClockProvider).today();
    final CalendarDate last = service.lastDateOf(_schedule.schedule, today);
    if (!mounted) return null;

    final String date = context.dates.dayMonth(last, reference: today);
    final _Past? past = await choiceDialog<_Past>(
      context,
      title: tr(
        'income.pastTitle',
        namedArgs: <String, String>{'title': _title.text, 'date': date},
      ),
      columns: 1,
      choices: <(String, _Past)>[
        if (_parsedAmount != null) (tr('income.pastReceived'), _Past.received),
        (tr('income.pastExpected'), _Past.expected),
        (tr('income.pastSkip'), _Past.skip),
      ],
    );
    if (past == null || !mounted) return null;
    if (past == _Past.skip) return const _PastAnswer.skip();

    int? months = await choiceDialog<int>(
      context,
      title: tr('income.pastEarlierTitle'),
      body: tr('income.pastEarlierBody'),
      columns: 1,
      choices: <(String, int)>[
        (tr('income.pastEarlierNone'), 0),
        for (final int n in const <int>[3, 6, 12])
          (plural('income.pastEarlierMonths', n), n),
        (tr('income.pastEarlierOther'), -1),
      ],
    );
    if (months == -1 && mounted) {
      months = int.tryParse(
        await textDialog(
              context,
              title: tr('income.pastEarlierAsk'),
              keyboardType: TextInputType.number,
              digitsOnly: true,
              allowEmpty: false,
              maxLength: 3,
            ) ??
            '',
      );
    }
    if (months == null) return null;
    // Ten years back at most.
    months = min(months, 120);
    final CalendarDate start = last.addMonths(-months);
    return _PastAnswer(
      from: months == 0 ? last : CalendarDate(start.year, start.month, 1),
      received: past == _Past.received,
    );
  }

  /// Amount changes on a series ask how far they reach; date and note change
  /// this occurrence only. False when a question is dismissed: nothing is
  /// saved then.
  Future<bool> _edit(Income existing, IncomeFields fields) async {
    final bool isRepeated = existing.recurrenceRuleId != null;
    IncomeScope scope = IncomeScope.thisOne;
    if (isRepeated && fields.amount != existing.amount) {
      scope = await askIncomeScope(context);
      if (scope == IncomeScope.cancelled || !mounted) return false;
    }
    StatusScope receivedScope = StatusScope.thisOne;
    if (isRepeated && fields.isReceived != existing.isPaid) {
      receivedScope = await askStatusScope(
        context,
        titleKey: fields.isReceived
            ? 'statusScope.received'
            : 'statusScope.notReceived',
        bodyKey: fields.isReceived ? 'statusScope.receivedBody' : null,
      );
      if (receivedScope == StatusScope.cancelled || !mounted) return false;
    }
    await ref
        .read(repositoriesProvider)
        .editIncome(
          existing,
          fields,
          scope: scope,
          receivedScope: receivedScope,
        );
    return true;
  }

  Future<void> _showMore(Income income) async {
    final FeedRecord record = FeedRecord.fromIncome(income);
    final RecordAction? action = await askRecordAction(context, ref, record);
    if (action == null || !mounted) return;
    await openIncomeForm(context, date: record.date.addDays(action.dayShift));
  }

  Future<void> _openRule() async {
    final String? ruleId = _existing?.recurrenceRuleId;
    if (ruleId == null) return;

    final IncomeRecurrenceRule? rule = await ref
        .read(repositoriesProvider)
        .incomeRules
        .byId(ruleId);
    if (rule == null || !mounted) return;
    await openIncomeRuleForm(context, rule: rule);
  }

  Future<void> _pickDate({required bool actual}) async {
    final CalendarDate current =
        (actual ? _actualDate : null) ??
        _date ??
        ref.read(spaceClockProvider).today();
    final CalendarDate? picked = await pickDate(
      context,
      current,
      last: hardDeadline,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (actual) {
        _actualDate = picked;
      } else {
        _date = picked;
      }
    });
  }

  /// A new schedule starts at the chosen day, until the schedule itself was
  /// changed.
  void _setRegular(bool isRegular) => setState(() {
    _isRegular = isRegular;
    if (isRegular && !_isScheduleTouched) {
      _schedule = ScheduleDraft(fixedDay: _date!.day);
    }
  });

  @override
  Widget build(BuildContext context) {
    final Space space = ref.space;
    final CalendarDate today = ref.watch(todayProvider);
    if (_existing?.id case final String id) {
      closeWhenGone(spaceIncomesProvider, (Income i) => i.id == id);
    }
    ref.listen(currentSpaceIdProvider, (_, _) {
      if (_existing == null) _loadAnchorChoice();
    });
    final MoneyFormat money = context.moneyIn(space.currencyCode);
    final DateLabels dates = context.dates;

    final Widget title = Text(
      tr(
        widget.incomeId != null
            ? 'income.edit'
            : ref.space.budgetMode == BudgetMode.budget
            ? 'budget.topUp'
            : 'income.add',
      ),
    );
    if (!_loaded) {
      return Scaffold(
        appBar: sageAppBar(context, title: title),
        body: const Center(child: LeafLoader()),
      );
    }

    final bool isOccurrence = _existing != null;
    final bool partOfSeries = _existing?.recurrenceRuleId != null;

    final bool canDelete = isOccurrence && !_isFrozen && !_isAnchorOccurrence;
    void delete() => deleteAndClose(FeedRecord.fromIncome(_existing!));
    final bool wide = isWide(context);
    return DiscardGuard(
      isDirty: () => _pristine != null && _fingerprint != _pristine,
      child: Scaffold(
        backgroundColor: context.sage.surface,
        appBar: sageAppBar(
          context,
          title: title,
          actions: <Widget>[
            if (_existing case final Income existing)
              IconButton(
                icon: const Icon(Icons.more_horiz),
                tooltip: tr('common.more'),
                onPressed: () => _showMore(existing),
              ),
            // No delete in a frozen period or for an anchor occurrence; the rule is
            // deleted from the regular income list.
            if (canDelete && !wide)
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: tr('common.delete'),
                onPressed: delete,
              ),
          ],
        ),
        bottomNavigationBar: FormActionBar(
          onDelete: canDelete && wide ? delete : null,
          child: FilledButton(
            onPressed: _isValid ? _save : null,
            child: Text(tr('common.save')),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(SageSpace.formGutter),
            children: <Widget>[
              if (_isFrozen) const FreezeNotice(),
              // Link to the rule behind this occurrence.
              if (partOfSeries)
                Padding(
                  padding: const EdgeInsets.only(bottom: SageSpace.md),
                  child: SageCard(
                    onTap: _openRule,
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.repeat,
                          size: 18,
                          color: context.sage.inkLabel,
                        ),
                        const SizedBox(width: SageSpace.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                tr('income.partOfSeries'),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                tr('income.editRule'),
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(
                                      color: context.sage.accentStrong,
                                    ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: context.sage.inkLabel,
                        ),
                      ],
                    ),
                  ),
                ),
              LabelledField(
                label: tr('income.fieldTitle'),
                child: TextField(
                  controller: _title,
                  autofocus: desktopInput && _existing == null,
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
                  enabled: !_isFrozen,
                  hintText: tr('income.amountOptional'),
                  onSubmitted: (String _) {
                    if (desktopInput && _isValid) _save();
                  },
                ),
              ),
              const SizedBox(height: SageSpace.lg),

              // Regular incomes take dates from the schedule.
              if (!_isRegular) ...<Widget>[
                LabelledField(
                  label: tr('income.fieldDate'),
                  child: DateField(
                    label: dates.dayMonth(_date!, reference: today),
                    onTap: _isFrozen ? null : () => _pickDate(actual: false),
                  ),
                ),
                const SizedBox(height: SageSpace.sm),
                _LandsIn(
                  date: _date!,
                  amount: _isAnchorOccurrence ? null : _parsedAmount,
                  money: money,
                  replacingId: _existing?.id,
                ),
                const SizedBox(height: SageSpace.lg),
              ],

              if (!isOccurrence) ...<Widget>[
                SwitchListTile.adaptive(
                  value: _isRegular,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('income.makeRegular')),
                  onChanged: _setRegular,
                ),
                if (_isRegular) ...<Widget>[
                  const SizedBox(height: SageSpace.md),
                  ScheduleEditor(
                    draft: _schedule,
                    onChanged: (ScheduleDraft next) => setState(() {
                      _schedule = next;
                      _isScheduleTouched = true;
                    }),
                  ),
                  // income_driven only.
                  if (_anchorChoiceApplies &&
                      space.budgetMode == BudgetMode.incomeDriven) ...<Widget>[
                    const SizedBox(height: SageSpace.lg),
                    LabelledField(
                      label: tr('income.role'),
                      child: SegmentedChoice<bool>(
                        values: const <bool>[true, false],
                        selected: _isAnchor,
                        labelOf: (bool anchor) => anchor
                            ? tr('income.roleAnchor')
                            : tr('income.roleAdditional'),
                        onChanged: (bool anchor) =>
                            setState(() => _isAnchor = anchor),
                      ),
                    ),
                    const SizedBox(height: SageSpace.xs),
                    NoteWithInfo(
                      _isAnchor
                          ? tr('income.roleAnchorHint')
                          : tr('income.roleAdditionalHint'),
                      info: anchorInfo(),
                    ),
                  ],
                ],
                const SizedBox(height: SageSpace.lg),
              ],

              // A note belongs to one date; a regular income has none.
              if (!_isRegular) ...<Widget>[
                NotesField(
                  label: tr('income.fieldNotes'),
                  controller: _notes,
                  added: _addedNote,
                  frozen: _isFrozen,
                  existing: _existing?.notes,
                ),
                SwitchListTile.adaptive(
                  value: _isReceived,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('income.markReceived')),
                  subtitle: _isReceived && _parsedAmount == null
                      ? Semantics(
                          liveRegion: true,
                          child: Text(
                            tr('income.amountRequired'),
                            style: TextStyle(color: context.sage.danger),
                          ),
                        )
                      : null,
                  onChanged: _isFrozen
                      ? null
                      : (bool value) => setState(() => _isReceived = value),
                ),
                if (_isReceived) ...<Widget>[
                  const SizedBox(height: SageSpace.sm),
                  LabelledField(
                    label: tr('income.fieldActualDate'),
                    child: DateField(
                      label: dates.dayMonth(
                        _actualDate ?? _date!,
                        reference: today,
                      ),
                      onTap: _isFrozen ? null : () => _pickDate(actual: true),
                    ),
                  ),
                  if (_actualDate != null && _actualDate != _date)
                    Padding(
                      padding: const EdgeInsets.only(top: SageSpace.xs),
                      child: Text(
                        receiptDateNote(
                          expected: _date!,
                          received: _actualDate!,
                          isAnchor: _isAnchorOccurrence,
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Which cycle a one-off income joins and its effect on free money.
class _LandsIn extends ConsumerWidget {
  const _LandsIn({
    required this.date,
    required this.amount,
    required this.money,
    required this.replacingId,
  });

  final CalendarDate date;

  /// Null hides the figures.
  final Decimal? amount;
  final MoneyFormat money;

  /// The income being edited; the draft replaces it.
  final String? replacingId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(currentSpaceProvider)?.budgetMode !=
        BudgetMode.incomeDriven) {
      return const SizedBox.shrink();
    }

    final BudgetPeriod? period = periodsAround(
      ref.watch(incomePeriodsProvider),
      date,
    ).current;
    final CalendarDate? end = period?.endDate;
    if (period == null || end == null) return const SizedBox.shrink();

    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;

    final PeriodLedger? ledger = ref.watch(ledgerOfPeriodProvider(period.id));
    final Decimal? draft = amount;
    final Decimal? before = ledger?.freeCash;
    final Decimal? after = draft == null
        ? null
        : ledger?.freeCashWithIncome(date, draft, replacingId: replacingId);

    return TintBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            tr(
              'income.landsIn',
              namedArgs: <String, String>{
                'period': context.dates.range(
                  period.startDate,
                  end,
                  reference: ref.watch(todayProvider),
                ),
              },
            ),
            style: text.bodySmall?.copyWith(color: sage.inkSecondary),
          ),
          if (before != null && after != null) ...<Widget>[
            const SizedBox(height: SageSpace.xs),
            Row(
              children: <Widget>[
                Text(
                  money.format(before),
                  style: text.titleSmall?.copyWith(color: sage.inkSecondary),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: SageSpace.sm),
                  child: Icon(
                    Icons.arrow_forward,
                    size: 16,
                    color: sage.inkLabel,
                  ),
                ),
                Flexible(
                  child: Text(
                    money.format(after),
                    overflow: TextOverflow.ellipsis,
                    style: text.titleMedium?.copyWith(color: sage.accentStrong),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

enum _Past { received, expected, skip }

/// [from] is null when the past dates are skipped.
class _PastAnswer {
  const _PastAnswer({required this.from, required this.received});

  const _PastAnswer.skip() : from = null, received = false;

  final CalendarDate? from;
  final bool received;
}

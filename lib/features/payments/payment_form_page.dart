import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/format/money_input.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/period/freeze.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/categories/category_picker.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/record_menu.dart';
import 'package:sielto/features/feed/record_writes.dart';
import 'package:sielto/features/payments/entry_form.dart';
import 'package:sielto/features/payments/payment_preview.dart';
import 'package:sielto/features/payments/recurrence.dart';
import 'package:sielto/features/payments/series_scope_dialog.dart';
import 'package:sielto/features/payments/title_field.dart';
import 'package:sielto/features/periods/freeze_providers.dart';
import 'package:sielto/features/periods/freeze_ui.dart';
import 'package:sielto/features/periods/period_choice.dart';
import 'package:sielto/features/periods/period_providers.dart';
import 'package:sielto/features/space/budget_ledger.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Without [paymentId] it creates a record.
Future<void> openPaymentForm(
  BuildContext context, {
  String? paymentId,
  CalendarDate? date,
  PaymentDraft? draft,
}) => DetailHost.push(
  context,
  MaterialPageRoute<void>(
    settings: RouteSettings(arguments: paymentId),
    builder: (BuildContext _) =>
        PaymentFormPage(paymentId: paymentId, initialDate: date, draft: draft),
  ),
);

/// An empty form on the day before or after [payment], or an unsaved copy.
Future<void> openPaymentBeside(
  BuildContext context,
  Payment payment,
  RecordAction action,
) {
  final CalendarDate date = payment.dueDate.addDays(action.dayShift);
  return openPaymentForm(
    context,
    date: date,
    draft: action.isCopy ? PaymentDraft.from(payment, date) : null,
  );
}

/// Prefilled unsaved record, from "duplicate before/after".
@immutable
class PaymentDraft {
  const PaymentDraft({
    required this.title,
    required this.amount,
    required this.date,
    required this.expenseType,
    this.categoryId,
    this.notes,
  });

  /// Copies onto [date], without `group_recurring_id` and `is_paid`.
  factory PaymentDraft.from(Payment payment, CalendarDate date) => PaymentDraft(
    title: payment.title,
    amount: payment.amount,
    date: date,
    expenseType: payment.expenseType,
    categoryId: payment.categoryId,
    notes: payment.notes,
  );

  final String title;
  final Decimal amount;
  final CalendarDate date;
  final ExpenseType expenseType;
  final String? categoryId;
  final String? notes;
}

class PaymentFormPage extends ConsumerStatefulWidget {
  const PaymentFormPage({
    this.paymentId,
    this.initialDate,
    this.draft,
    super.key,
  });

  final String? paymentId;
  final CalendarDate? initialDate;
  final PaymentDraft? draft;

  @override
  ConsumerState<PaymentFormPage> createState() => _PaymentFormPageState();
}

class _PaymentFormPageState extends ConsumerState<PaymentFormPage>
    with EntryForm<PaymentFormPage> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _notes = TextEditingController();

  /// Text appended to a frozen record's note.
  final TextEditingController _addedNote = TextEditingController();

  CalendarDate? _date;
  ExpenseType _type = ExpenseType.variable;
  String? _categoryId;
  bool _isPaid = false;

  bool _paidAll = false;
  bool _isRecurring = false;
  RecurrenceInterval _interval = RecurrenceInterval.monthly;

  /// Null: open-ended, up to [recurrenceHorizonMonths].
  int? _occurrences = 12;

  Payment? _existing;
  bool _loaded = false;

  /// [_fingerprint] as loaded; back asks before losing a change.
  String? _pristine;

  String get _fingerprint => <Object?>[
    _title.text,
    // The field groups the digits after loading: 3000 and 3,000 are equal.
    parseMoney(_amount.text) ?? _amount.text,
    _date,
    _categoryId,
    _type,
    _notes.text,
    _addedNote.text,
    _isPaid,
    _paidAll,
    _isRecurring,
    _interval,
    _occurrences,
    _periodChoice,
  ].join('|');

  /// Frozen: only the title, the category and an appended note are editable.
  FreezeState _freeze = FreezeState.open;

  bool get _isFrozen => _freeze == FreezeState.frozen;

  /// income-driven Spaces only.
  PeriodChoice _periodChoice = PeriodChoice.byDate;
  PeriodChoice _loadedPeriodChoice = PeriodChoice.byDate;

  /// Cycles around the form's date.
  PeriodPair get _periods =>
      periodsAround(ref.read(incomePeriodsProvider), _date!);

  /// Series length and this occurrence's position, loaded with the record.
  int _seriesLength = 0;
  int _seriesPosition = 0;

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
    final PaymentDraft? draft = widget.draft;
    final String? id = widget.paymentId;

    if (id != null) {
      final Payment? row = await ref
          .read(repositoriesProvider)
          .payments
          .byId(id);
      if (row != null) {
        _existing = row;
        _title.text = row.title;
        _amount.text = moneyText(row.amount);
        _notes.text = row.notes ?? '';
        _date = row.dueDate;
        _type = row.expenseType;
        _categoryId = row.categoryId;
        _isPaid = row.isPaid;
        _freeze = ref.read(freezeLookupProvider).of(row.budgetPeriodId);
        _periodChoice = choiceOf(
          row,
          periodsAround(ref.read(incomePeriodsProvider), row.dueDate),
        );
        _loadedPeriodChoice = _periodChoice;

        final String? group = row.groupRecurringId;
        if (group != null) {
          final List<Payment> series = await ref
              .read(repositoriesProvider)
              .payments
              .seriesOf(group);
          _seriesLength = series.length;
          _seriesPosition =
              series.indexWhere((Payment p) => p.id == row.id) + 1;
        }
      }
    } else if (draft != null) {
      _title.text = draft.title;
      _amount.text = moneyText(draft.amount);
      _notes.text = draft.notes ?? '';
      _date = draft.date;
      _type = draft.expenseType;
      _categoryId = draft.categoryId;
    }

    _date ??= widget.initialDate ?? todayWithinDeadline;
    _pristine = _fingerprint;
    if (mounted) setState(() => _loaded = true);
  }

  Decimal? get _parsedAmount => parseAmount(_amount.text);

  /// Trimmed title and a non-negative amount. Zero is a dated to-do.
  bool get _isValid =>
      _title.text.trim().isNotEmpty && _parsedAmount != null && !isSaving;

  bool get _repeats => _isRecurring && _existing == null;

  /// Oldest first; one date unless the expense repeats.
  List<CalendarDate> get _dates => _repeats
      ? recurrenceDates(start: _date!, interval: _interval, count: _occurrences)
      : <CalendarDate>[_date!];

  int _paidCountOf(List<CalendarDate> dates) =>
      !_isPaid ? 0 : (_repeats && _paidAll ? dates.length : 1);

  /// Dates outside this range warn but do not block.
  bool get _dateLooksOdd {
    final CalendarDate? date = _date;
    if (date == null) return false;
    final SpaceClock clock = ref.read(spaceClockProvider);
    final CalendarDate created = clock.dateOf(
      ref.read(currentSpaceProvider)!.createdAt,
    );
    return date.isBefore(created.addMonths(-12 * 5)) ||
        date.isAfter(clock.today().addMonths(12 * 10));
  }

  /// income-driven only, not for a series, and only when the date is inside a
  /// boundary's uncertainty window.
  bool _showPeriodChoice(Space space) =>
      space.budgetMode == BudgetMode.incomeDriven &&
      !_isFrozen &&
      !_isRecurring &&
      _periods.next != null &&
      periodIsAmbiguousOn(ref.read(incomePeriodsProvider), _date!);

  Future<void> _pickDate() async {
    final CalendarDate current = _date ?? ref.read(spaceClockProvider).today();
    final CalendarDate? picked = await pickDate(
      context,
      current,
      last: hardDeadline,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = picked;
      if (!periodIsAmbiguousOn(ref.read(incomePeriodsProvider), picked)) {
        _periodChoice = PeriodChoice.byDate;
      }
    });
  }

  Future<void> _save() => whileSaving(() async {
    final Payment? existing = _existing;
    if (_isFrozen) {
      await ref
          .read(repositoriesProvider)
          .editClosed(
            FeedRecord.fromPayment(existing!),
            title: _title.text,
            addition: _addedNote.text,
            today: ref.read(spaceClockProvider).today(),
            categoryId: _categoryId,
          );
    } else {
      final String notes = _notes.text.trim();
      final PaymentFields fields = (
        title: _title.text,
        amount: _parsedAmount!,
        dueDate: _date!,
        expenseType: _type,
        categoryId: _categoryId,
        notes: notes.isEmpty ? null : notes,
        isPaid: _isPaid,
      );
      if (existing == null) {
        await _add(fields);
      } else if (!await _edit(existing, fields)) {
        return;
      }
    }
    // The recompute binds the payment to its period.
    ref.invalidate(periodRefreshProvider);
    close();
  });

  Future<void> _add(PaymentFields fields) async {
    final Repositories repos = ref.read(repositoriesProvider);
    final String spaceId = ref.read(currentSpaceProvider)!.id;
    if (!_repeats) {
      await repos.addPayment(
        spaceId,
        fields,
        pin: _periodChoice == PeriodChoice.byDate ? null : _pin,
      );
      return;
    }
    final List<CalendarDate> dates = _dates;
    await repos.payments.createSeries(
      spaceId: spaceId,
      title: fields.title,
      amount: fields.amount,
      dates: dates,
      expenseType: fields.expenseType,
      categoryId: fields.categoryId,
      notes: fields.notes,
      paidCount: _paidCountOf(dates),
    );
  }

  /// False when a question is dismissed: nothing is saved then.
  Future<bool> _edit(Payment existing, PaymentFields fields) async {
    final bool isMoved = fields.dueDate != existing.dueDate;
    final bool isUnpaid = existing.isPaid && !fields.isPaid;
    if (existing.expenseType == ExpenseType.mandatory &&
        (isMoved || isUnpaid) &&
        !await confirmMandatory(
          context,
          isMoved ? MandatoryChange.move : MandatoryChange.unpay,
        )) {
      return false;
    }
    final SeriesScope scope = await _resolveScope(existing, fields);
    if (scope == SeriesScope.cancelled || !mounted) return false;
    StatusScope paidScope = StatusScope.thisOne;
    if (existing.groupRecurringId != null && fields.isPaid != existing.isPaid) {
      paidScope = await askStatusScope(
        context,
        titleKey: fields.isPaid ? 'statusScope.paid' : 'statusScope.notPaid',
      );
      if (paidScope == StatusScope.cancelled || !mounted) return false;
    }
    // A period chosen by hand stands beside the date, so it moves with it.
    final bool keepsPeriod =
        _periodChoice == _loadedPeriodChoice &&
        (!isMoved || _periodChoice == PeriodChoice.byDate);
    await ref
        .read(repositoriesProvider)
        .editPayment(
          existing,
          fields,
          scope: scope,
          paidScope: paidScope,
          pin: keepsPeriod ? null : _pin,
        );
    return true;
  }

  /// `byDate` writes the containing period back as `auto`. Null when no period
  /// covers the date.
  PeriodPin? get _pin {
    final BudgetPeriod? target = _periods.forChoice(_periodChoice);
    if (target == null) return null;
    return (
      periodId: target.id,
      assignment: _periodChoice == PeriodChoice.byDate
          ? PeriodAssignment.auto
          : PeriodAssignment.manual,
    );
  }

  /// Deletes the whole series or from this occurrence on.
  Future<void> _deleteSeries() async {
    final Payment? existing = _existing;
    final String? group = existing?.groupRecurringId;
    if (existing == null || group == null) return;

    final SeriesScope scope = await askSeriesDeleteScope(context);
    if (scope == SeriesScope.cancelled || !mounted) return;
    if (existing.expenseType == ExpenseType.mandatory &&
        !await confirmMandatory(context, MandatoryChange.delete)) {
      return;
    }
    if (!mounted) return;

    await guardWrite(context, () async {
      final Repositories repos = ref.read(repositoriesProvider);
      await repos.payments.deleteSeries(
        group,
        from: scope == SeriesScope.allFuture ? existing.dueDate : null,
      );
    });
    ref.invalidate(periodRefreshProvider);
    close();
  }

  /// Records in a series ask for the scope.
  /// Date and paid status are the occurrence's own, so changing only those
  /// asks nothing.
  Future<SeriesScope> _resolveScope(
    Payment payment,
    PaymentFields fields,
  ) async {
    if (payment.groupRecurringId == null) return SeriesScope.thisOne;
    final bool shared =
        fields.title.trim() != payment.title ||
        fields.amount != payment.amount ||
        fields.expenseType != payment.expenseType ||
        fields.categoryId != payment.categoryId ||
        fields.notes != payment.notes;
    if (!shared) return SeriesScope.thisOne;
    if (!mounted) return SeriesScope.cancelled;
    return askSeriesScope(context);
  }

  Future<void> _showMore(Payment payment) async {
    final RecordAction? action = await askRecordAction(
      context,
      ref,
      FeedRecord.fromPayment(payment),
    );
    if (action == null || !mounted) return;
    await openPaymentBeside(context, payment, action);
  }

  @override
  Widget build(BuildContext context) {
    final Space space = ref.space;
    final CalendarDate today = ref.watch(todayProvider);
    if (_existing?.id case final String id) {
      closeWhenGone(spacePaymentsProvider, (Payment p) => p.id == id);
    }
    // Neither belongs to another Space; what was typed stays.
    ref.listen(currentSpaceIdProvider, (_, _) {
      if (_existing != null) return;
      setState(() {
        _categoryId = null;
        _periodChoice = PeriodChoice.byDate;
      });
    });
    final SageColors sage = context.sage;
    final MoneyFormat money = context.moneyIn(space.currencyCode);

    final Widget title = Text(
      tr(widget.paymentId == null ? 'payment.add' : 'payment.edit'),
    );
    if (!_loaded) {
      return Scaffold(
        appBar: sageAppBar(context, title: title),
        body: const Center(child: LeafLoader()),
      );
    }

    final bool canDelete = _existing != null && !_isFrozen;
    void delete() => deleteAndClose(FeedRecord.fromPayment(_existing!));
    final bool wide = isWide(context);
    // On a low screen the preview scrolls with the fields.
    final bool low = isLow(context);
    final List<CalendarDate> dates = _dates;
    final Widget? preview = _isFrozen
        ? null
        : _LivePreview(
            planned: PlannedPayments(
              dates: dates,
              amount: _parsedAmount,
              paidCount: _paidCountOf(dates),
              replacing: _existing,
            ),
            money: money,
            // A series is filed by its dates.
            periodChoice: _repeats ? PeriodChoice.byDate : _periodChoice,
            margin: low
                ? const EdgeInsets.only(bottom: SageSpace.md)
                : const EdgeInsets.fromLTRB(
                    SageSpace.formGutter,
                    SageSpace.md,
                    SageSpace.formGutter,
                    0,
                  ),
          );
    return DiscardGuard(
      isDirty: () => _pristine != null && _fingerprint != _pristine,
      child: Scaffold(
        backgroundColor: sage.surface,
        appBar: sageAppBar(
          context,
          title: title,
          actions: <Widget>[
            if (_existing case final Payment existing)
              IconButton(
                icon: const Icon(Icons.more_horiz),
                tooltip: tr('common.more'),
                onPressed: () => _showMore(existing),
              ),
            // No delete in a frozen period.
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
          child: Column(
            children: <Widget>[
              if (!low) ?preview,
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(SageSpace.formGutter),
                  children: <Widget>[
                    if (low) ?preview,
                    if (_isFrozen) const FreezeNotice(),
                    if (_seriesLength > 1) ...<Widget>[
                      _SeriesNotice(
                        position: _seriesPosition,
                        length: _seriesLength,
                        onDeleteSeries: _isFrozen ? null : _deleteSeries,
                      ),
                      const SizedBox(height: SageSpace.md),
                    ],
                    LabelledField(
                      label: tr('payment.fieldTitle'),
                      child: TitleField(
                        controller: _title,
                        spaceId: space.id,
                        autofocus: desktopInput && _existing == null,
                      ),
                    ),
                    const SizedBox(height: SageSpace.lg),
                    LabelledField(
                      label: tr('payment.fieldAmount'),
                      child: MoneyField(
                        controller: _amount,
                        money: money,
                        enabled: !_isFrozen,
                        onSubmitted: (String _) {
                          if (desktopInput && _isValid) _save();
                        },
                      ),
                    ),
                    const SizedBox(height: SageSpace.lg),
                    LabelledField(
                      label: tr('payment.fieldDate'),
                      child: DateField(
                        label: context.dates.dayMonth(_date!, reference: today),
                        onTap: _isFrozen ? null : _pickDate,
                        warn: _dateLooksOdd,
                      ),
                    ),
                    if (_dateLooksOdd)
                      Padding(
                        padding: const EdgeInsets.only(top: SageSpace.xs),
                        child: Text(
                          tr('payment.dateOutOfRange'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: sage.warning),
                        ),
                      ),
                    const SizedBox(height: SageSpace.lg),
                    LabelledField(
                      label: tr('payment.fieldCategory'),
                      child: CategoryPickerField(
                        selectedId: _categoryId,
                        onChanged: (Category? category) => setState(() {
                          _categoryId = category?.id;
                          // The category sets the default type for new records only.
                          if (category != null && _existing == null) {
                            _type = category.expenseType;
                          }
                        }),
                      ),
                    ),
                    const SizedBox(height: SageSpace.lg),
                    LabelledField(
                      label: tr('payment.fieldType'),
                      child: SegmentedChoice<ExpenseType>(
                        values: ExpenseType.values,
                        selected: _type,
                        labelOf: (ExpenseType t) => tr('expenseType.${t.name}'),
                        onChanged: (ExpenseType t) => setState(() => _type = t),
                        enabled: !_isFrozen,
                      ),
                    ),
                    if (_showPeriodChoice(space)) ...<Widget>[
                      const SizedBox(height: SageSpace.lg),
                      LabelledField(
                        label: tr('payment.fieldPeriod'),
                        child: SegmentedChoice<PeriodChoice>(
                          values: PeriodChoice.values,
                          selected: _periodChoice,
                          labelOf: (PeriodChoice c) => switch (c) {
                            PeriodChoice.byDate => tr('payment.periodAuto'),
                            PeriodChoice.current => tr('payment.periodCurrent'),
                            PeriodChoice.next => tr('payment.periodNext'),
                          },
                          onChanged: (PeriodChoice c) =>
                              setState(() => _periodChoice = c),
                        ),
                      ),
                      const SizedBox(height: SageSpace.xs),
                      Text(
                        tr('payment.periodHint'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    if (_existing == null) ...<Widget>[
                      const SizedBox(height: SageSpace.lg),
                      _RecurrenceFields(
                        isRecurring: _isRecurring,
                        interval: _interval,
                        occurrences: _occurrences,
                        onRecurringChanged: (bool value) =>
                            setState(() => _isRecurring = value),
                        onIntervalChanged: (RecurrenceInterval value) =>
                            setState(() => _interval = value),
                        onOccurrencesChanged: (int? value) =>
                            setState(() => _occurrences = value),
                      ),
                    ],
                    const SizedBox(height: SageSpace.lg),
                    NotesField(
                      label: tr('payment.fieldNotes'),
                      controller: _notes,
                      added: _addedNote,
                      frozen: _isFrozen,
                      existing: _existing?.notes,
                    ),
                    SwitchListTile.adaptive(
                      value: _isPaid,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('payment.markPaid')),
                      onChanged: _isFrozen
                          ? null
                          : (bool value) => setState(() => _isPaid = value),
                    ),
                    if (_isPaid && _isRecurring && _existing == null)
                      SegmentedChoice<bool>(
                        values: const <bool>[false, true],
                        selected: _paidAll,
                        labelOf: (bool all) =>
                            tr(all ? 'payment.paidAll' : 'payment.paidFirst'),
                        onChanged: (bool all) => setState(() => _paidAll = all),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Live preview of the draft, in memory. Walks Flow's ledger, the Budget fund
/// or the draft's income cycle.
class _LivePreview extends ConsumerWidget {
  const _LivePreview({
    required this.planned,
    required this.money,
    required this.periodChoice,
    required this.margin,
  });

  final PlannedPayments planned;
  final MoneyFormat money;
  final PeriodChoice periodChoice;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;

    final Space? space = ref.watch(currentSpaceProvider);
    // The period the draft is filed under, not the one on screen.
    final BudgetPeriod? period = space?.budgetMode == BudgetMode.incomeDriven
        ? periodsAround(
            ref.watch(incomePeriodsProvider),
            planned.dates.first,
          ).forChoice(periodChoice)
        : null;
    final SpaceLedger? ledger = switch (space?.budgetMode) {
      BudgetMode.incomeDriven =>
        period == null ? null : ref.watch(ledgerOfPeriodProvider(period.id)),
      BudgetMode.budget => ref.watch(budgetLedgerProvider).value,
      _ => ref.watch(flowLedgerProvider).value,
    };
    final PaymentPreview? preview = ledger == null
        ? null
        : previewOf(planned, ledger, balanceSet: space?.balanceSet);
    // No preview when the salary has no amount.
    if (preview == null) return const SizedBox.shrink();

    final String label = switch (ledger) {
      BudgetLedger() => tr(
        preview.isSpent ? 'budget.spent' : 'budget.remaining',
      ),
      _ => tr('dashboard.freeMoney'),
    };
    final String? periodLabel = switch (period) {
      BudgetPeriod(:final CalendarDate startDate, endDate: final end?) =>
        context.dates.range(
          startDate,
          end,
          reference: ref.watch(todayProvider),
        ),
      _ => null,
    };
    String figure(Decimal? value) {
      if (value == null) return tr('dashboard.notCovered');
      return value < Decimal.zero
          ? money.formatSigned(value)
          : money.format(value);
    }

    final Decimal change = preview.change;
    final int count = planned.dates.length;

    return Container(
      width: double.infinity,
      margin: margin,
      padding: const EdgeInsets.all(SageSpace.md),
      decoration: BoxDecoration(
        color: sage.accentTint,
        borderRadius: BorderRadius.circular(SageRadius.card),
      ),
      child: Column(
        children: <Widget>[
          Text(
            periodLabel == null ? label : '$label ($periodLabel)',
            textAlign: TextAlign.center,
            style: text.bodySmall?.copyWith(color: sage.inkSecondary),
          ),
          const SizedBox(height: SageSpace.xs),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: SageSpace.xs,
            children: <Widget>[
              Text(
                figure(preview.before),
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
              Text(
                figure(preview.after),
                style: text.titleMedium?.copyWith(
                  color: preview.isShort ? sage.danger : sage.ink,
                ),
              ),
              if (change != Decimal.zero) ...<Widget>[
                const SizedBox(width: SageSpace.sm),
                Tag(
                  money.formatSigned(change),
                  ink: change < Decimal.zero ? sage.danger : sage.accentStrong,
                  fill: change < Decimal.zero
                      ? sage.dangerTint
                      : sage.accentTint,
                ),
              ],
            ],
          ),
          if (planned.amount case final Decimal amount
              when count > 1) ...<Widget>[
            const SizedBox(height: SageSpace.xs),
            Text(
              tr(
                'payment.recurringPreview',
                namedArgs: <String, String>{
                  'now': money.format(amount),
                  'total': money.format(amount * Decimal.fromInt(count)),
                  'count': '$count',
                },
              ),
              textAlign: TextAlign.center,
              style: text.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

/// Marks a payment as part of a series and offers deleting the series.
class _SeriesNotice extends StatelessWidget {
  const _SeriesNotice({
    required this.position,
    required this.length,
    required this.onDeleteSeries,
  });

  final int position;
  final int length;

  /// Null in a frozen period.
  final VoidCallback? onDeleteSeries;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(SageSpace.md),
      decoration: BoxDecoration(
        color: sage.canvas,
        borderRadius: BorderRadius.circular(SageRadius.button),
        border: Border.all(color: sage.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.repeat, size: 18, color: sage.inkLabel),
              const SizedBox(width: SageSpace.sm),
              Expanded(
                child: Text(
                  tr(
                    'payment.seriesPosition',
                    namedArgs: <String, String>{
                      'position': '$position',
                      'count': '$length',
                    },
                  ),
                  style: text.bodyMedium,
                ),
              ),
            ],
          ),
          if (onDeleteSeries != null) ...<Widget>[
            const SizedBox(height: SageSpace.xs),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: onDeleteSeries,
                style: TextButton.styleFrom(foregroundColor: sage.danger),
                child: Text(tr('payment.deleteSeries')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One-off or repeating, and how many times.
class _RecurrenceFields extends StatelessWidget {
  const _RecurrenceFields({
    required this.isRecurring,
    required this.interval,
    required this.occurrences,
    required this.onRecurringChanged,
    required this.onIntervalChanged,
    required this.onOccurrencesChanged,
  });

  final bool isRecurring;
  final RecurrenceInterval interval;
  final int? occurrences;
  final ValueChanged<bool> onRecurringChanged;
  final ValueChanged<RecurrenceInterval> onIntervalChanged;
  final ValueChanged<int?> onOccurrencesChanged;

  /// Null: indefinitely.
  static const List<int?> _choices = <int?>[3, 6, 12, 24, null];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      SegmentedChoice<bool>(
        values: const <bool>[false, true],
        selected: isRecurring,
        labelOf: (bool value) =>
            value ? tr('payment.recurring') : tr('payment.oneOff'),
        onChanged: onRecurringChanged,
      ),
      if (isRecurring) ...<Widget>[
        const SizedBox(height: SageSpace.md),
        SegmentedChoice<RecurrenceInterval>(
          values: RecurrenceInterval.values,
          selected: interval,
          labelOf: (RecurrenceInterval value) => tr('recurrence.${value.name}'),
          onChanged: onIntervalChanged,
        ),
        const SizedBox(height: SageSpace.md),
        Wrap(
          spacing: SageSpace.sm,
          children: <Widget>[
            for (final int? choice in _choices)
              ChoiceChip(
                selected: occurrences == choice,
                label: Text(
                  choice == null
                      ? tr('recurrence.indefinitely')
                      : plural('recurrence.times', choice),
                ),
                onSelected: (bool _) => onOccurrencesChanged(choice),
              ),
          ],
        ),
      ],
    ],
  );
}

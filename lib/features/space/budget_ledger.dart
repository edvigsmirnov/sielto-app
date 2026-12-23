import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/domain/ledger/available_money.dart';
import 'package:sielto/domain/ledger/ledger_entry.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Budget Space figures. The walk starts from the fund: target plus top-ups.
/// Without a fund there is no walk.
class BudgetLedger extends SpaceLedger {
  const BudgetLedger({
    required this.period,
    required this.target,
    required this.contributions,
    required super.cascade,
    required super.entries,
    required this.beyondDeadline,
    required super.today,
    required super.totalPlanned,
    required super.totalPaid,
  });

  /// The continuous period, which holds the fund and the deadline.
  final BudgetPeriod period;

  /// Null without a fund.
  final Decimal? target;

  /// Top-ups dated within the hard deadline, if there is one.
  final Decimal contributions;

  /// Ids of records after the hard deadline. Dimmed and excluded.
  final Set<String> beyondDeadline;

  CalendarDate? get deadline => period.deadlineDate;

  bool get deadlineIsHard => period.deadlineIsHard;

  bool get hasFund => target != null;

  @override
  Decimal get available => (target ?? Decimal.zero) + contributions;

  /// Null without a deadline; negative once passed.
  int? get daysToDeadline =>
      deadline == null ? null : today.daysUntil(deadline!);
}

/// In Budget mode every income is a top-up and joins the fund, unless it is
/// dated after a hard deadline.
BudgetLedger buildBudgetLedger({
  required BudgetPeriod period,
  required List<Payment> payments,
  required List<Income> incomes,
  required CalendarDate today,
}) {
  final List<LedgerEntry> expenses = <LedgerEntry>[
    for (final Payment p in payments) paymentEntry(p),
  ];
  // A top-up without an amount still has a date to check.
  final List<LedgerEntry> topUps = <LedgerEntry>[
    for (final Income i in incomes)
      LedgerEntry(
        id: i.id,
        date: i.expectedDate,
        amount: i.amount ?? Decimal.zero,
        isIncome: true,
        title: i.title,
      ),
  ];

  final BudgetContext context = BudgetContext(
    budgetTarget: period.budgetTarget,
    contributions: _sumOf(topUps),
    entries: <LedgerEntry>[...expenses, ...topUps],
    deadlineDate: period.deadlineDate,
    deadlineIsHard: period.deadlineIsHard,
  );
  final Set<String> beyond = <String>{
    for (final LedgerEntry e in context.beyondDeadline) e.id,
  };
  final List<LedgerEntry> inside = <LedgerEntry>[
    for (final LedgerEntry e in expenses)
      if (!beyond.contains(e.id)) e,
  ];
  final Decimal contributions = _sumOf(
    topUps.where((LedgerEntry e) => !beyond.contains(e.id)),
  );

  Decimal planned = Decimal.zero;
  Decimal paid = Decimal.zero;
  for (final Payment p in payments) {
    if (beyond.contains(p.id)) continue;
    planned += p.amount;
    if (p.isPaid) paid += p.amount;
  }

  final Decimal? target = period.budgetTarget;
  return BudgetLedger(
    period: period,
    target: target,
    contributions: contributions,
    cascade: target == null
        ? null
        : LedgerWalker.cascade(
            available: target + contributions,
            entries: inside,
          ),
    entries: inside,
    beyondDeadline: beyond,
    today: today,
    totalPlanned: planned,
    totalPaid: paid,
  );
}

Decimal _sumOf(Iterable<LedgerEntry> entries) =>
    entries.fold(Decimal.zero, (Decimal sum, LedgerEntry e) => sum + e.amount);

/// The continuous period of a Flow or Budget Space.
final Provider<AsyncValue<BudgetPeriod?>> continuousPeriodProvider =
    Provider<AsyncValue<BudgetPeriod?>>((Ref ref) {
      final Space? space = ref.watch(currentSpaceProvider);
      if (space == null) return const AsyncValue<BudgetPeriod?>.loading();
      return ref
          .watch(spacePeriodsProvider)
          .whenData(
            (List<BudgetPeriod> rows) => rows
                .where(
                  (BudgetPeriod p) => p.periodType == PeriodType.continuous,
                )
                .firstOrNull,
          );
    });

/// A fixed Budget deadline, which no record may pass.
final Provider<CalendarDate?> hardDeadlineProvider = Provider<CalendarDate?>((
  Ref ref,
) {
  final BudgetPeriod? period = ref.watch(continuousPeriodProvider).value;
  return period != null && period.deadlineIsHard ? period.deadlineDate : null;
});

final Provider<AsyncValue<BudgetLedger>>
budgetLedgerProvider = Provider<AsyncValue<BudgetLedger>>((Ref ref) {
  // Fills regular income dates.
  ref.watch(periodRefreshProvider);
  final AsyncValue<List<Payment>> payments = ref.watch(spacePaymentsProvider);
  final AsyncValue<List<Income>> incomes = ref.watch(spaceIncomesProvider);
  final AsyncValue<BudgetPeriod?> period = ref.watch(continuousPeriodProvider);

  final Object? error = payments.error ?? incomes.error ?? period.error;
  if (error != null) {
    return AsyncValue<BudgetLedger>.error(error, StackTrace.current);
  }

  final List<Payment>? paymentRows = payments.value;
  final List<Income>? incomeRows = incomes.value;
  final BudgetPeriod? row = period.value;
  if (paymentRows == null || incomeRows == null || row == null) {
    return const AsyncValue<BudgetLedger>.loading();
  }

  return AsyncValue<BudgetLedger>.data(
    buildBudgetLedger(
      period: row,
      payments: paymentRows,
      incomes: incomeRows,
      today: ref.watch(spaceClockProvider).today(),
    ),
  );
});

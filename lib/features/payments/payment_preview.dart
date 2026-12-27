import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/domain/ledger/available_money.dart';
import 'package:sielto/domain/ledger/ledger_entry.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/space/budget_ledger.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// The payments an expense form will save.
@immutable
class PlannedPayments {
  const PlannedPayments({
    required this.dates,
    required this.amount,
    this.paidCount = 0,
    this.replacing,
  });

  /// Oldest first; one date unless the expense repeats.
  final List<CalendarDate> dates;

  /// Of each payment. Null while the form has no valid amount.
  final Decimal? amount;

  /// How many are saved as paid, from the first on.
  final int paidCount;

  /// The payment being edited.
  final Payment? replacing;
}

/// The money left before and after a draft is saved, or the money spent in a
/// Budget Space without a fund.
@immutable
class PaymentPreview {
  const PaymentPreview({
    required this.before,
    required this.after,
    required this.change,
    required this.isSpent,
  });

  /// Null when the money does not cover everything planned.
  final Decimal? before;
  final Decimal? after;

  /// What the draft adds to the balance; zero while an edit changes nothing.
  final Decimal change;

  /// The figures are money spent, not money left.
  final bool isSpent;

  bool get isShort =>
      after == null || (!isSpent && (after ?? Decimal.zero) < Decimal.zero);
}

/// Walks [ledger] with [planned] added, in memory. [balanceSet] is when the
/// balance of a Flow Space was entered. Null while the money of [ledger]
/// is unknown.
PaymentPreview? previewOf(
  PlannedPayments planned,
  SpaceLedger ledger, {
  BalanceTime? balanceSet,
}) {
  final Decimal? available = ledger.available;
  if (available == null) return null;

  LedgerEntry entryOf(int index, Decimal amount) => LedgerEntry(
    id: 'draft:$index',
    date: planned.dates[index],
    amount: amount,
    isIncome: false,
    // Marked as paid by this edit, it is paid after any balance was set.
    isPaid: index < planned.paidCount && (planned.replacing?.isPaid ?? true),
    paidAt: planned.replacing?.paidAt,
    // Last within its day.
    sortOrder: 1 << 30,
  );

  bool counts(LedgerEntry entry) {
    if (ledger is PeriodLedger) {
      // A single payment can be filed under the period next to its date.
      return planned.dates.length == 1 || ledger.period.covers(entry.date);
    }
    return ledger is! FlowLedger ||
        balanceSet == null ||
        !FlowContext.isInBalance(entry, balanceSet);
  }

  LedgerRun run(List<LedgerEntry> draft, {String? replacingId}) => previewRun(
    available: available,
    entries: ledger.entries,
    draft: draft,
    replacingId: replacingId,
  );
  final LedgerRun before = run(const <LedgerEntry>[]);
  final LedgerRun after = run(<LedgerEntry>[
    if (planned.amount case final Decimal amount)
      for (int i = 0; i < planned.dates.length; i++)
        if (entryOf(i, amount) case final LedgerEntry entry when counts(entry))
          entry,
  ], replacingId: planned.replacing?.id);

  final bool isSpent = ledger is BudgetLedger && !ledger.hasFund;
  Decimal? shown(LedgerRun run) {
    // Budget entries are all expenses.
    if (isSpent) return run.available - run.finalBalance;
    if (run.freeCash case final Decimal free) return free;
    // An overspend is a negative figure.
    return run.finalBalance < Decimal.zero ? run.finalBalance : null;
  }

  return PaymentPreview(
    before: shown(before),
    after: shown(after),
    change: after.finalBalance - before.finalBalance,
    isSpent: isSpent,
  );
}

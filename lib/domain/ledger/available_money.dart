import 'package:decimal/decimal.dart';
import 'package:meta/meta.dart';
import 'package:sielto/domain/ledger/ledger_entry.dart';
import 'package:sielto/domain/value/calendar_date.dart';

/// The walk's starting sum and the entries it sees. The only difference
/// between modes.
@immutable
class LedgerContext {
  const LedgerContext({required this.available, required this.entries});

  final Decimal available;
  final List<LedgerEntry> entries;
}

/// When the balance of a Flow Space was set, and the day that was there.
typedef BalanceTime = ({DateTime at, CalendarDate day});

/// Flow mode. Excludes expenses paid before the balance was set: the balance
/// already reflects them.
abstract final class FlowContext {
  static LedgerContext build({
    required Decimal manualBalance,
    required List<LedgerEntry> entries,
    BalanceTime? balanceSet,
  }) {
    final List<LedgerEntry> kept = balanceSet == null
        ? entries
        : entries
              .where((LedgerEntry e) => !isInBalance(e, balanceSet))
              .toList();
    return LedgerContext(available: manualBalance, entries: kept);
  }

  static int excludedCount({
    required List<LedgerEntry> entries,
    BalanceTime? balanceSet,
  }) {
    if (balanceSet == null) return 0;
    return entries.where((LedgerEntry e) => isInBalance(e, balanceSet)).length;
  }

  /// Whether [entry] was paid before the balance was set. Where the time of
  /// payment is not known, the date decides, the day of the balance included.
  static bool isInBalance(LedgerEntry entry, BalanceTime balanceSet) {
    if (!entry.isExpense || !entry.isPaid) return false;
    final DateTime? paidAt = entry.paidAt;
    return paidAt == null
        ? !entry.date.isAfter(balanceSet.day)
        : paidAt.isBefore(balanceSet.at);
  }
}

/// Budget mode: the entries dated after a hard [deadline]. They are excluded
/// from the fit, not deleted. A soft deadline excludes nothing.
List<LedgerEntry> entriesBeyondDeadline(
  List<LedgerEntry> entries, {
  required CalendarDate? deadline,
  required bool isHard,
}) {
  if (deadline == null || !isHard) return const <LedgerEntry>[];
  return entries.where((LedgerEntry e) => e.date.isAfter(deadline)).toList();
}

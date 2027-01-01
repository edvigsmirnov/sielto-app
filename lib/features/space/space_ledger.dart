import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/ledger/available_money.dart';
import 'package:sielto/domain/ledger/daily_projection.dart';
import 'package:sielto/domain/ledger/ledger_entry.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/periods/period_providers.dart';

/// Live payments of the open Space.
final Provider<AsyncValue<List<Payment>>> spacePaymentsProvider = openSpaceRows(
  (Repositories repos, String spaceId) => repos.payments.watchInSpace(spaceId),
);

final Provider<AsyncValue<List<Income>>> spaceIncomesProvider = openSpaceRows(
  (Repositories repos, String spaceId) => repos.incomes.watchInSpace(spaceId),
);

final Provider<AsyncValue<List<IncomeRecurrenceRule>>> incomeRulesProvider =
    openSpaceRows(
      (Repositories repos, String spaceId) =>
          repos.incomeRules.watchInSpace(spaceId),
    );

final Provider<AsyncValue<List<Category>>> spaceCategoriesProvider =
    openSpaceRows(
      (Repositories repos, String spaceId) =>
          repos.categories.watchInSpace(spaceId),
    );

/// Includes soft-deleted categories.
final Provider<AsyncValue<Map<String, Category>>> categoryIndexProvider =
    openSpaceRows(
      (Repositories repos, String spaceId) => repos.categories
          .watchAllEverInSpace(spaceId)
          .map(
            (List<Category> rows) => <String, Category>{
              for (final Category c in rows) c.id: c,
            },
          ),
    );

LedgerEntry paymentEntry(Payment p) => LedgerEntry(
  id: p.id,
  date: p.dueDate,
  amount: p.amount,
  isIncome: false,
  sortOrder: p.sortOrder,
  expenseType: p.expenseType,
  isPaid: p.isPaid,
  paidAt: p.paidAt,
  title: p.title,
);

/// Null for an income without an amount.
LedgerEntry? incomeEntry(Income i) {
  final Decimal? amount = i.amount;
  if (amount == null) return null;
  return LedgerEntry(
    id: i.id,
    date: i.expectedDate,
    amount: amount,
    isIncome: true,
    sortOrder: i.sortOrder,
    isPaid: i.isPaid,
    title: i.title,
  );
}

/// The sum of [payments], and the part of it that is paid.
({Decimal planned, Decimal paid}) totalsOf(Iterable<Payment> payments) {
  Decimal planned = Decimal.zero;
  Decimal paid = Decimal.zero;
  for (final Payment p in payments) {
    planned += p.amount;
    if (p.isPaid) paid += p.amount;
  }
  return (planned: planned, paid: paid);
}

/// The first income on or after [from] that has not arrived; null without one.
Income? nearestIncome(Iterable<Income> incomes, {required CalendarDate from}) {
  Income? nearest;
  for (final Income i in incomes) {
    if (i.isPaid || i.expectedDate.isBefore(from)) continue;
    if (nearest == null || i.expectedDate.isBefore(nearest.expectedDate)) {
      nearest = i;
    }
  }
  return nearest;
}

/// What every mode's figures share: one walk of [entries] and its totals.
@immutable
abstract class SpaceLedger {
  const SpaceLedger({
    required this.cascade,
    required this.entries,
    required this.today,
    required this.totalPlanned,
    required this.totalPaid,
  });

  /// Null when the starting amount is unknown.
  final LedgerCascade? cascade;

  final List<LedgerEntry> entries;
  final CalendarDate today;

  /// Expenses, paid or not.
  final Decimal totalPlanned;
  final Decimal totalPaid;

  /// What the walk starts from; null when unknown.
  Decimal? get available;

  /// Without it there is no coverage dot, cutoff or end date.
  bool get isJudged => true;

  Decimal get totalRemaining => totalPlanned - totalPaid;

  Coverage? get coverage => isJudged ? cascade?.coverage : null;

  /// Null when not covered; an unjudged walk reports the plain remainder.
  Decimal? get freeCash =>
      isJudged ? cascade?.all.freeCash : cascade?.all.finalBalance;

  /// After mandatory expenses only.
  Decimal? get baseRemainder =>
      isJudged ? cascade?.mandatory.freeCash : cascade?.mandatory.finalBalance;

  Coverage? get baseCoverage => isJudged ? cascade?.mandatory.coverage : null;

  /// Last day the money reaches, when short.
  CalendarDate? get lastCoveredDay => isJudged ? cascade?.lastCoveredDay : null;

  ({String entryId, bool below})? get moneyEndsAt =>
      isJudged ? cascade?.moneyEndsAt : null;

  List<LedgerStep> get _steps => isJudged
      ? cascade?.all.steps ?? const <LedgerStep>[]
      : const <LedgerStep>[];

  Map<String, bool> get coverageByEntry => <String, bool>{
    for (final LedgerStep step in _steps) step.entry.id: step.isCovered,
  };

  Map<String, Decimal> get balanceByEntry => <String, Decimal>{
    for (final LedgerStep step in _steps) step.entry.id: step.balanceAfter,
  };
}

/// Flow Space figures, shared by every screen.
class FlowLedger extends SpaceLedger {
  const FlowLedger({
    required this.available,
    required LedgerCascade super.cascade,
    required super.entries,
    required this.excludedCount,
    required super.today,
    required super.totalPlanned,
    required super.totalPaid,
    required this.nearestIncome,
    required this.projection,
  });

  /// Manual balance plus incomes received since it was set.
  @override
  final Decimal available;

  /// Rows the double-count rule excluded.
  final int excludedCount;

  /// Next income not yet arrived.
  final Income? nearestIncome;

  final DailyProjection projection;

  @override
  LedgerCascade get cascade => super.cascade!;
}

extension BalanceDay on Space {
  /// Null while no balance is set. The day is in the Space's timezone.
  BalanceTime? get balanceSet => switch (manualBalanceUpdatedAt) {
    final DateTime at => (
      at: at,
      day: SpaceClock(timezone: timezone).dateOf(at),
    ),
    null => null,
  };

  CalendarDate? get balanceSetOn => balanceSet?.day;
}

/// Incomes received by the day of the balance snapshot are part of it; later
/// ones are added. An income past its date and not received counts nowhere.
FlowLedger buildFlowLedger({
  required Space space,
  required List<Payment> payments,
  required List<Income> incomes,
  required CalendarDate today,
}) {
  final BalanceTime? balanceSet = space.balanceSet;
  final Decimal manualBalance = space.manualBalance ?? Decimal.zero;

  Decimal receivedSinceSnapshot = Decimal.zero;
  final List<LedgerEntry> entries = <LedgerEntry>[];

  for (final Payment p in payments) {
    entries.add(paymentEntry(p));
  }

  for (final Income i in incomes) {
    final LedgerEntry? entry = incomeEntry(i);
    if (entry == null) continue;
    if (!i.isPaid) {
      if (!entry.date.isBefore(today)) entries.add(entry);
      continue;
    }
    final CalendarDate receivedOn = i.actualDate ?? i.expectedDate;
    final bool insideSnapshot =
        balanceSet != null && !receivedOn.isAfter(balanceSet.day);
    if (!insideSnapshot) receivedSinceSnapshot += entry.amount;
  }

  final LedgerContext context = FlowContext.build(
    manualBalance: manualBalance + receivedSinceSnapshot,
    entries: entries,
    balanceSet: balanceSet,
  );

  final (:Decimal planned, :Decimal paid) = totalsOf(payments);

  return FlowLedger(
    available: context.available,
    cascade: LedgerWalker.cascade(
      available: context.available,
      entries: context.entries,
    ),
    entries: context.entries,
    excludedCount: FlowContext.excludedCount(
      entries: entries,
      balanceSet: balanceSet,
    ),
    today: today,
    totalPlanned: planned,
    totalPaid: paid,
    nearestIncome: nearestIncome(incomes, from: today),
    projection: DailyProjection.walk(
      available: context.available,
      entries: context.entries,
      from: today,
    ),
  );
}

/// The walk with a draft added, in memory. [replacingId] removes the record
/// being edited.
LedgerRun previewRun({
  required Decimal available,
  required List<LedgerEntry> entries,
  required List<LedgerEntry> draft,
  String? replacingId,
}) => LedgerWalker.walk(
  available: available,
  entries: <LedgerEntry>[
    for (final LedgerEntry e in entries)
      if (e.id != replacingId) e,
    ...draft,
  ],
);

final Provider<AsyncValue<FlowLedger>> flowLedgerProvider =
    Provider<AsyncValue<FlowLedger>>((Ref ref) {
      // Fills regular income dates.
      ref.watch(periodRefreshProvider);
      final Space? space = ref.watch(currentSpaceProvider);
      if (space == null) return const AsyncValue<FlowLedger>.loading();

      final AsyncValue<List<Payment>> payments = ref.watch(
        spacePaymentsProvider,
      );
      final AsyncValue<List<Income>> incomes = ref.watch(spaceIncomesProvider);

      final Object? error = payments.error ?? incomes.error;
      if (error != null) {
        return AsyncValue<FlowLedger>.error(
          error,
          payments.stackTrace ?? incomes.stackTrace ?? StackTrace.current,
        );
      }

      final List<Payment>? paymentRows = payments.value;
      final List<Income>? incomeRows = incomes.value;
      if (paymentRows == null || incomeRows == null) {
        return const AsyncValue<FlowLedger>.loading();
      }

      return AsyncValue<FlowLedger>.data(
        buildFlowLedger(
          space: space,
          payments: paymentRows,
          incomes: incomeRows,
          today: ref.watch(spaceClockProvider).today(),
        ),
      );
    });

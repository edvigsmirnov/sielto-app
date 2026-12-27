import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/freeze_guard.dart';
import 'package:sielto/core/db/repositories/deadline_guard.dart';
import 'package:sielto/core/db/repositories/payment_repository.dart';
import 'package:sielto/domain/period/freeze.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/incomes/income_scope_dialog.dart';
import 'package:sielto/features/payments/series_scope_dialog.dart';

/// What the expense form fills in.
typedef PaymentFields = ({
  String title,
  Decimal amount,
  CalendarDate dueDate,
  ExpenseType expenseType,
  String? categoryId,
  String? notes,
  bool isPaid,
});

/// What the income form fills in. [actualDate] is null until received.
typedef IncomeFields = ({
  String title,
  Decimal? amount,
  CalendarDate expectedDate,
  String? notes,
  bool isReceived,
  CalendarDate? actualDate,
});

/// The period an expense is filed under, and whether by hand.
typedef PeriodPin = ({String periodId, PeriodAssignment assignment});

/// The sort order of each entry of a day, from its place in [ids].
Map<String, int> sortOrdersOf(List<String> ids) => <String, int>{
  for (int i = 0; i < ids.length; i++)
    ids[i]: i * PaymentRepository.sortOrderGap,
};

/// Writes to a Feed record, payment or income alike.
extension RecordWrites on Repositories {
  Future<int> softDeleteRecord(FeedRecord r) =>
      r.isIncome ? incomes.softDelete(r.id) : payments.softDelete(r.id);

  Future<int> restoreRecord(FeedRecord r) =>
      r.isIncome ? incomes.restore(r.id) : payments.restore(r.id);

  /// Paid, or received on [actualDate]; an income needs an amount.
  Future<int> setRecordDone(
    FeedRecord r, {
    required bool done,
    CalendarDate? actualDate,
  }) => r.isIncome
      ? _setReceived(r.id, done, actualDate: actualDate)
      : payments.setPaid(r.id, isPaid: done);

  Future<int> moveRecord(FeedRecord r, CalendarDate date) => r.isIncome
      ? incomes.update(r.id, expectedDate: Value<CalendarDate>(date))
      : payments.update(r.id, dueDate: Value<CalendarDate>(date));

  /// Gives [records] the places in [orders], all or none; the others keep
  /// theirs.
  Future<void> setRecordOrders(
    Iterable<FeedRecord> records,
    Map<String, int> orders,
  ) => db.transaction(() async {
    for (final FeedRecord r in records) {
      final int? order = orders[r.id];
      if (order == null || order == r.sortOrder) continue;
      r.isIncome
          ? await incomes.setSortOrder(r.id, order)
          : await payments.update(r.id, sortOrder: Value<int>(order));
    }
  });

  /// Marks each of [records] as paid or received, or takes the mark away, and
  /// returns those it changed. An income without an amount cannot be received.
  Future<List<FeedRecord>> setAllDone(
    List<FeedRecord> records, {
    required bool done,
  }) => _eachAllowed(<FeedRecord>[
    for (final FeedRecord r in records)
      if (r.isPaid != done && !(done && r.lacksAmount)) r,
  ], (FeedRecord r) => setRecordDone(r, done: done));

  /// Returns the ones it deleted.
  Future<List<FeedRecord>> softDeleteAll(List<FeedRecord> records) =>
      _eachAllowed(records, softDeleteRecord);

  /// Incomes have no category and are left alone.
  Future<void> setCategory(List<FeedRecord> records, String? categoryId) =>
      _eachAllowed(
        <FeedRecord>[
          for (final FeedRecord r in records)
            if (!r.isIncome) r,
        ],
        (FeedRecord r) =>
            payments.update(r.id, categoryId: Value<String?>(categoryId)),
      );

  /// Leaves out the records whose closed period or deadline refuses [write].
  Future<List<FeedRecord>> _eachAllowed(
    List<FeedRecord> records,
    Future<int> Function(FeedRecord r) write,
  ) async {
    final List<FeedRecord> written = <FeedRecord>[];
    for (final FeedRecord r in records) {
      try {
        await write(r);
        written.add(r);
      } on PeriodFrozen {
        continue;
      } on BeyondHardDeadline {
        continue;
      }
    }
    return written;
  }

  /// Saves what a closed period still lets change of [record]: the title, the
  /// category of an expense, and [addition] after the note, dated [today].
  Future<int> editClosed(
    FeedRecord record, {
    required String title,
    required String addition,
    required CalendarDate today,
    String? categoryId,
  }) {
    final Value<String?> notes = addition.trim().isEmpty
        ? const Value<String?>.absent()
        : Value<String?>(
            FreezeEvaluator.appendNote(record.notes, addition.trim(), today),
          );
    return record.isIncome
        ? incomes.update(record.id, title: Value<String>(title), notes: notes)
        : payments.update(
            record.id,
            title: Value<String>(title),
            categoryId: Value<String?>(categoryId),
            notes: notes,
          );
  }

  /// Adds one expense, filed under [pin] when given, else by its date.
  Future<void> addPayment(
    String spaceId,
    PaymentFields fields, {
    PeriodPin? pin,
  }) => db.transaction(() async {
    final Payment created = await payments.create(
      spaceId: spaceId,
      title: fields.title,
      amount: fields.amount,
      dueDate: fields.dueDate,
      expenseType: fields.expenseType,
      categoryId: fields.categoryId,
      budgetPeriodId: pin?.periodId,
      notes: fields.notes,
      isPaid: fields.isPaid,
    );
    if (pin != null) await _pin(created.id, pin);
  });

  /// Saves [fields] over [before], all or nothing. [scope] carries what a
  /// series shares to its other dates, [paidScope] the paid status.
  Future<void> editPayment(
    Payment before,
    PaymentFields fields, {
    SeriesScope scope = SeriesScope.thisOne,
    StatusScope paidScope = StatusScope.thisOne,
    PeriodPin? pin,
  }) => db.transaction(() async {
    if (scope != SeriesScope.thisOne) {
      await payments.updateSeries(
        before.groupRecurringId!,
        from: scope == SeriesScope.allFuture ? before.dueDate : null,
        title: Value<String>(fields.title),
        amount: Value<Decimal>(fields.amount),
        expenseType: Value<ExpenseType>(fields.expenseType),
        categoryId: Value<String?>(fields.categoryId),
        notes: Value<String?>(fields.notes),
      );
    }
    // Before the date, which a row pinned by hand may take from any period.
    if (pin != null) await _pin(before.id, pin);
    // In every scope: the series update leaves out paid occurrences, and
    // date, paid status and period belong to this one alone.
    await payments.update(
      before.id,
      title: Value<String>(fields.title),
      amount: Value<Decimal>(fields.amount),
      dueDate: fields.dueDate == before.dueDate
          ? const Value<CalendarDate>.absent()
          : Value<CalendarDate>(fields.dueDate),
      expenseType: Value<ExpenseType>(fields.expenseType),
      categoryId: Value<String?>(fields.categoryId),
      notes: Value<String?>(fields.notes),
      isPaid: Value<bool>(fields.isPaid),
    );
    await spreadPaid(before, paidScope, paid: fields.isPaid);
  });

  Future<void> _pin(String paymentId, PeriodPin pin) =>
      payments.setPeriod(paymentId, pin.periodId, assignment: pin.assignment);

  /// Saves [fields] over [before], all or nothing. [scope] carries the amount
  /// to the regular income and its later dates, [receivedScope] the received
  /// status.
  Future<void> editIncome(
    Income before,
    IncomeFields fields, {
    IncomeScope scope = IncomeScope.thisOne,
    StatusScope receivedScope = StatusScope.thisOne,
  }) => db.transaction(() async {
    await incomes.update(
      before.id,
      title: Value<String>(fields.title),
      amount: Value<Decimal?>(fields.amount),
      expectedDate: Value<CalendarDate>(fields.expectedDate),
      notes: Value<String?>(fields.notes),
      isPaid: Value<bool>(fields.isReceived),
      actualDate: Value<CalendarDate?>(fields.actualDate),
    );
    await spreadReceived(before, receivedScope, received: fields.isReceived);
    if (scope != IncomeScope.allFuture) return;
    final String ruleId = before.recurrenceRuleId!;
    await incomeRules.setAmount(ruleId, fields.amount);
    await incomes.updateFutureAmounts(
      ruleId,
      fields.amount,
      from: before.expectedDate,
    );
  });

  /// Gives the dates of [pivot]'s series that [scope] reaches its paid status.
  /// Frozen ones keep theirs.
  Future<void> spreadPaid(
    Payment pivot,
    StatusScope scope, {
    required bool paid,
  }) async {
    final String? group = pivot.groupRecurringId;
    if (group == null) return;
    for (final Payment p in await payments.seriesOf(group)) {
      if (p.id == pivot.id ||
          p.isPaid == paid ||
          !scope.reaches(p.dueDate, pivot.dueDate)) {
        continue;
      }
      await _unlessFrozen(() => payments.setPaid(p.id, isPaid: paid));
    }
  }

  /// [spreadPaid] for a regular income; dates without an amount stay
  /// unreceived.
  Future<void> spreadReceived(
    Income pivot,
    StatusScope scope, {
    required bool received,
  }) async {
    final String? rule = pivot.recurrenceRuleId;
    if (rule == null) return;
    for (final Income i in await incomes.occurrencesOf(rule)) {
      if (i.id == pivot.id ||
          i.isPaid == received ||
          (received && i.amount == null) ||
          !scope.reaches(i.expectedDate, pivot.expectedDate)) {
        continue;
      }
      await _unlessFrozen(() => _setReceived(i.id, received));
    }
  }

  Future<int> _setReceived(
    String id,
    bool received, {
    CalendarDate? actualDate,
  }) => received
      ? incomes.markReceived(id, actualDate: actualDate)
      : incomes.update(
          id,
          isPaid: const Value<bool>(false),
          actualDate: const Value<CalendarDate?>(null),
        );

  Future<void> _unlessFrozen(Future<int> Function() write) async {
    try {
      await write();
    } on PeriodFrozen {
      return;
    }
  }
}

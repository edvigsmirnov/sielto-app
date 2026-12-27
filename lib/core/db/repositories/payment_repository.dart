import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/freeze_guard.dart';
import 'package:sielto/core/db/repositories/budget_period_repository.dart';
import 'package:sielto/core/db/repositories/deadline_guard.dart';
import 'package:sielto/core/db/synced_repository.dart';
import 'package:sielto/domain/period/freeze.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';

class PaymentRepository extends SyncedRepository<$PaymentsTable, Payment> {
  PaymentRepository({
    required super.db,
    required super.clock,
    required super.userId,
  });

  /// Gap between manual positions, so a drag usually needs one write.
  static const int sortOrderGap = 1024;

  @override
  TableInfo<$PaymentsTable, Payment> get table => db.payments;

  late final FreezeGuard _freeze = FreezeGuard(db: db, clock: clock);
  late final DeadlineGuard _deadline = DeadlineGuard(
    periods: BudgetPeriodRepository(db: db, clock: clock, userId: userId),
  );

  /// Fields a frozen period protects. Title, category and appended notes stay
  /// editable.
  static bool _touchesProtected({
    required bool amount,
    required bool dueDate,
    required bool expenseType,
    required bool isPaid,
  }) => amount || dueDate || expenseType || isPaid;

  /// Ordered by date, manual position, then id. `sort_order` is not unique.
  Future<List<Payment>> inSpace(String spaceId) =>
      _selectInSpace(spaceId).get();

  Stream<List<Payment>> watchInSpace(String spaceId) =>
      _selectInSpace(spaceId).watch();

  /// Due between [from] and [to], inclusive.
  Stream<List<Payment>> watchAround(
    String spaceId,
    CalendarDate from,
    CalendarDate to,
  ) =>
      (_selectInSpace(spaceId)..where(
            ($PaymentsTable t) =>
                t.dueDate.isBiggerOrEqualValue(from.toIso()) &
                t.dueDate.isSmallerOrEqualValue(to.toIso()),
          ))
          .watch();

  SimpleSelectStatement<$PaymentsTable, Payment> _selectInSpace(
    String spaceId,
  ) =>
      selectAliveInSpace(spaceId)
        ..orderBy(<OrderClauseGenerator<$PaymentsTable>>[
          ($PaymentsTable t) => OrderingTerm(expression: t.dueDate),
          ($PaymentsTable t) => OrderingTerm(expression: t.sortOrder),
          ($PaymentsTable t) => OrderingTerm(expression: t.id),
        ]);

  Future<List<Payment>> onDay(String spaceId, CalendarDate day) =>
      _selectOnDay(spaceId, day).get();

  Stream<List<Payment>> watchOnDay(String spaceId, CalendarDate day) =>
      _selectOnDay(spaceId, day).watch();

  SimpleSelectStatement<$PaymentsTable, Payment> _selectOnDay(
    String spaceId,
    CalendarDate day,
  ) =>
      _selectInSpace(spaceId)
        ..where(($PaymentsTable t) => t.dueDate.equals(day.toIso()));

  Future<Payment?> byId(String id) =>
      (selectAlive()..where(($PaymentsTable t) => t.id.equals(id)))
          .getSingleOrNull();

  /// Appends to the end of its day. Throws [PeriodFrozen] in a frozen period.
  Future<Payment> create({
    required String spaceId,
    required String title,
    required Decimal amount,
    required CalendarDate dueDate,
    required ExpenseType expenseType,
    String? categoryId,
    String? budgetPeriodId,
    String? notes,
    bool isPaid = false,
  }) async {
    await _deadline.refuseIfBeyondDeadline(spaceId, dueDate);
    await _freeze.refuseNewEntry(spaceId, dueDate, periodId: budgetPeriodId);

    final ({String author, DateTime editedAt}) s = stamp();
    final PaymentsCompanion row = PaymentsCompanion.insert(
      id: SyncedRepository.newId(),
      spaceId: spaceId,
      title: title.trim(),
      amount: amount,
      dueDate: dueDate,
      expenseType: expenseType,
      categoryId: Value<String?>(categoryId),
      budgetPeriodId: Value<String?>(budgetPeriodId),
      notes: Value<String?>(notes),
      isPaid: Value<bool>(isPaid),
      paidAt: Value<DateTime?>(isPaid ? await _paidAt(spaceId, dueDate) : null),
      sortOrder: Value<int>(await nextSortOrder(spaceId, dueDate)),
      syncStatus: const Value<SyncStatus>(SyncStatus.pending),
      lastModifiedBy: Value<String?>(s.author),
      clientEditedAt: s.editedAt,
      createdAt: s.editedAt,
    );
    return db.into(db.payments).insertReturning(row);
  }

  /// Applies only the given fields and re-stamps the row.
  Future<int> update(
    String id, {
    Value<String> title = const Value<String>.absent(),
    Value<Decimal> amount = const Value<Decimal>.absent(),
    Value<CalendarDate> dueDate = const Value<CalendarDate>.absent(),
    Value<ExpenseType> expenseType = const Value<ExpenseType>.absent(),
    Value<String?> categoryId = const Value<String?>.absent(),
    Value<String?> notes = const Value<String?>.absent(),
    Value<bool> isPaid = const Value<bool>.absent(),
    Value<int> sortOrder = const Value<int>.absent(),
  }) async {
    // Reordering is allowed in a frozen period.
    final bool protected = _touchesProtected(
      amount: amount.present,
      dueDate: dueDate.present,
      expenseType: expenseType.present,
      isPaid: isPaid.present,
    );
    Payment? row;
    if (protected || notes.present) {
      row = await byId(id);
      if (protected || !FreezeEvaluator.onlyAppends(row?.notes, notes.value)) {
        await _freeze.refuseIfFrozen(row?.budgetPeriodId);
      }
      if (dueDate.present && row != null && dueDate.value != row.dueDate) {
        await _deadline.refuseIfBeyondDeadline(row.spaceId, dueDate.value);
        // A row pinned by hand keeps its period whatever its date.
        if (row.periodAssignment == PeriodAssignment.auto) {
          await _freeze.refuseIfDateFrozen(row.spaceId, dueDate.value);
        }
      }
    }

    return (db.update(
      db.payments,
    )..where(($PaymentsTable t) => t.id.equals(id))).write(
      stamped(
        PaymentsCompanion(
          title: title.present
              ? Value<String>(title.value.trim())
              : const Value<String>.absent(),
          amount: amount,
          dueDate: dueDate,
          expenseType: expenseType,
          categoryId: categoryId,
          notes: notes,
          isPaid: isPaid,
          // Saving a paid one again keeps the time it was paid.
          paidAt: !isPaid.present || isPaid.value == row?.isPaid
              ? const Value<DateTime?>.absent()
              : Value<DateTime?>(isPaid.value ? clock.nowUtc() : null),
          sortOrder: sortOrder,
        ),
      ),
    );
  }

  /// Every live payment of [fromCategoryIds], frozen periods included: the
  /// category stays editable there. Returns them as they were, for
  /// [restoreCategories].
  Future<List<Payment>> recategorize(
    Iterable<String> fromCategoryIds,
    String? toCategoryId,
  ) => db.transaction(() async {
    final List<Payment> before =
        await (selectAlive()
              ..where(($PaymentsTable t) => t.categoryId.isIn(fromCategoryIds)))
            .get();
    await _setCategory(before, toCategoryId);
    return before;
  });

  /// Gives each payment the category it has in [before].
  Future<void> restoreCategories(List<Payment> before) =>
      db.transaction(() async {
        for (final String? categoryId in <String?>{
          for (final Payment p in before) p.categoryId,
        }) {
          await _setCategory(
            before.where((Payment p) => p.categoryId == categoryId),
            categoryId,
          );
        }
      });

  Future<int> _setCategory(Iterable<Payment> rows, String? categoryId) =>
      (db.update(db.payments)..where(
            ($PaymentsTable t) => t.id.isIn(rows.map((Payment p) => p.id)),
          ))
          .write(
            stamped(PaymentsCompanion(categoryId: Value<String?>(categoryId))),
          );

  Future<int> setPaid(String id, {required bool isPaid}) =>
      update(id, isPaid: Value<bool>(isPaid));

  /// Throws [PeriodFrozen] in a frozen period.
  @override
  Future<int> softDelete(String id) async {
    final Payment? row = await byId(id);
    await _freeze.refuseIfFrozen(row?.budgetPeriodId);
    return super.softDelete(id);
  }

  /// When an expense that is added as already paid was paid: on its date, or
  /// now while that is still ahead.
  Future<DateTime> _paidAt(String spaceId, CalendarDate dueDate) async {
    final Space space = await (db.select(
      db.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).getSingle();
    final DateTime onDate = clock.inZone(space.timezone).startOfDayUtc(dueDate);
    final DateTime now = clock.nowUtc();
    return onDate.isBefore(now) ? onDate : now;
  }

  /// One row per occurrence, sharing a `group_recurring_id`. The first
  /// [paidCount] are paid; null pays them all. Throws [PeriodFrozen] when one
  /// of [dates] lies in a frozen period, and then saves none.
  Future<String> createSeries({
    required String spaceId,
    required String title,
    required Decimal amount,
    required List<CalendarDate> dates,
    required ExpenseType expenseType,
    String? categoryId,
    String? notes,
    int? paidCount = 0,
  }) async {
    for (final CalendarDate date in dates) {
      await _deadline.refuseIfBeyondDeadline(spaceId, date);
      await _freeze.refuseNewEntry(spaceId, date);
    }
    final List<int> sortOrders = <int>[
      for (final CalendarDate date in dates) await nextSortOrder(spaceId, date),
    ];
    final List<DateTime?> paidAt = <DateTime?>[
      for (final (int i, CalendarDate date) in dates.indexed)
        paidCount == null || i < paidCount
            ? await _paidAt(spaceId, date)
            : null,
    ];
    final String groupId = SyncedRepository.newId();
    final ({String author, DateTime editedAt}) s = stamp();

    await db.batch((Batch b) {
      b.insertAll(db.payments, <PaymentsCompanion>[
        for (final (int i, CalendarDate date) in dates.indexed)
          PaymentsCompanion.insert(
            id: SyncedRepository.newId(),
            spaceId: spaceId,
            title: title.trim(),
            amount: amount,
            dueDate: date,
            expenseType: expenseType,
            categoryId: Value<String?>(categoryId),
            groupRecurringId: Value<String>(groupId),
            notes: Value<String?>(notes),
            isPaid: Value<bool>(paidAt[i] != null),
            paidAt: Value<DateTime?>(paidAt[i]),
            sortOrder: Value<int>(sortOrders[i]),
            syncStatus: const Value<SyncStatus>(SyncStatus.pending),
            lastModifiedBy: Value<String?>(s.author),
            clientEditedAt: s.editedAt,
            createdAt: s.editedAt,
          ),
      ]);
    });

    return groupId;
  }

  /// Live occurrences in date order. A series has no rule row.
  Future<List<Payment>> seriesOf(String groupRecurringId) =>
      (selectAlive()
            ..where(
              ($PaymentsTable t) => t.groupRecurringId.equals(groupRecurringId),
            )
            ..orderBy(<OrderClauseGenerator<$PaymentsTable>>[
              ($PaymentsTable t) => OrderingTerm(expression: t.dueDate),
            ]))
          .get();

  /// Soft-deletes the unpaid occurrences, or those from [from] on. Paid and
  /// frozen rows stay.
  Future<int> deleteSeries(
    String groupRecurringId, {
    CalendarDate? from,
  }) async {
    final ({List<String> open, List<String> frozen}) ids = await _idsInSeries(
      groupRecurringId,
      from,
    );
    return _writeRows(
      ids.open,
      PaymentsCompanion(isDeleted: const Value<bool>(true)),
    );
  }

  /// Every unpaid occurrence, or from [from] on. Frozen rows take only the
  /// title and the category.
  Future<int> updateSeries(
    String groupRecurringId, {
    CalendarDate? from,
    Value<String> title = const Value<String>.absent(),
    Value<Decimal> amount = const Value<Decimal>.absent(),
    Value<ExpenseType> expenseType = const Value<ExpenseType>.absent(),
    Value<String?> categoryId = const Value<String?>.absent(),
    Value<String?> notes = const Value<String?>.absent(),
  }) async {
    final ({List<String> open, List<String> frozen}) ids = await _idsInSeries(
      groupRecurringId,
      from,
    );
    final PaymentsCompanion editable = PaymentsCompanion(
      title: title.present
          ? Value<String>(title.value.trim())
          : const Value<String>.absent(),
      categoryId: categoryId,
    );
    return await _writeRows(
          ids.open,
          editable.copyWith(
            amount: amount,
            expenseType: expenseType,
            notes: notes,
          ),
        ) +
        (title.present || categoryId.present
            ? await _writeRows(ids.frozen, editable)
            : 0);
  }

  Future<int> _writeRows(List<String> ids, PaymentsCompanion values) =>
      (db.update(
        db.payments,
      )..where(($PaymentsTable t) => t.id.isIn(ids))).write(stamped(values));

  /// The unpaid occurrences.
  Future<({List<String> open, List<String> frozen})> _idsInSeries(
    String groupRecurringId,
    CalendarDate? from,
  ) async {
    final List<Payment> rows =
        await (db.select(db.payments)..where(
              ($PaymentsTable t) =>
                  _seriesFilter(t, groupRecurringId, from) &
                  t.isPaid.equals(false),
            ))
            .get();
    final List<String> open = <String>[];
    final List<String> frozen = <String>[];
    for (final Payment row in rows) {
      (await _freeze.stateOf(row.budgetPeriodId) == FreezeState.frozen
              ? frozen
              : open)
          .add(row.id);
    }
    return (open: open, frozen: frozen);
  }

  Expression<bool> _seriesFilter(
    $PaymentsTable t,
    String groupRecurringId,
    CalendarDate? from,
  ) {
    final Expression<bool> base =
        t.groupRecurringId.equals(groupRecurringId) & t.isDeleted.equals(false);
    return from == null
        ? base
        : base & t.dueDate.isBiggerOrEqualValue(from.toIso());
  }

  /// Files the payment under the period a recompute gives it. Every device
  /// derives the same one, so this is no edit of the user's: it keeps the time
  /// of the last edit and never wins over another member's change.
  Future<int> rebind(
    String id,
    String? periodId, {
    PeriodAssignment assignment = PeriodAssignment.auto,
  }) => (db.update(db.payments)..where(($PaymentsTable t) => t.id.equals(id)))
      .write(
        PaymentsCompanion(
          budgetPeriodId: Value<String?>(periodId),
          periodAssignment: Value<PeriodAssignment>(assignment),
          syncStatus: const Value<SyncStatus>(SyncStatus.pending),
        ),
      );

  /// `auto` rows are rebound by date on recompute; `manual` rows keep their
  /// period. Throws [PeriodFrozen] when a row would leave or enter a frozen
  /// period.
  Future<int> setPeriod(
    String id,
    String? periodId, {
    PeriodAssignment? assignment,
  }) async {
    final Payment? row = await byId(id);
    if (row != null && row.budgetPeriodId != periodId) {
      await _freeze.refuseIfFrozen(row.budgetPeriodId);
      await _freeze.refuseIfFrozen(periodId);
    }
    return (db.update(
      db.payments,
    )..where(($PaymentsTable t) => t.id.equals(id))).write(
      stamped(
        PaymentsCompanion(
          budgetPeriodId: Value<String?>(periodId),
          periodAssignment: assignment == null
              ? const Value<PeriodAssignment>.absent()
              : Value<PeriodAssignment>(assignment),
        ),
      ),
    );
  }

  Future<List<Payment>> autoAssignedIn(String spaceId) =>
      (selectAliveInSpace(spaceId)..where(
            ($PaymentsTable t) =>
                t.periodAssignment.equalsValue(PeriodAssignment.auto),
          ))
          .get();

  /// Rows pinned to a period by hand.
  Future<List<Payment>> manuallyAssignedIn(String spaceId) =>
      (selectAliveInSpace(spaceId)..where(
            ($PaymentsTable t) =>
                t.periodAssignment.equalsValue(PeriodAssignment.manual),
          ))
          .get();

  Future<int> nextSortOrder(String spaceId, CalendarDate day) async {
    final List<Payment> rows = await onDay(spaceId, day);
    if (rows.isEmpty) return 0;
    return rows.last.sortOrder + sortOrderGap;
  }

  /// Titles used before in this Space that start with [prefix], one per
  /// `lower(trim(title))` key, most frequent spelling.
  Future<List<String>> titleSuggestions(
    String spaceId,
    String prefix, {
    int limit = 8,
  }) async {
    final String trimmed = prefix.trim();
    if (trimmed.isEmpty) return const <String>[];

    final List<QueryRow> rows = await db
        .customSelect(
          'SELECT title, count(*) AS uses FROM payments '
          'WHERE space_id = ?1 AND is_deleted = 0 '
          '  AND instr(lower(trim(title)), ?2) = 1 '
          'GROUP BY lower(trim(title)), title '
          'ORDER BY uses DESC, title ASC LIMIT ?3',
          variables: <Variable<Object>>[
            Variable<String>(spaceId),
            Variable<String>(trimmed.toLowerCase()),
            // Several spellings collapse into one below.
            Variable<int>(limit * 4),
          ],
          readsFrom: <ResultSetImplementation<HasResultSet, Object>>{
            db.payments,
          },
        )
        .get();

    final Map<String, String> best = <String, String>{};
    for (final QueryRow row in rows) {
      final String title = row.read<String>('title');
      best.putIfAbsent(title.trim().toLowerCase(), () => title);
      if (best.length == limit) break;
    }
    return best.values.toList();
  }

  /// Soft-deleted payments do not count.
  Future<bool> anyVisibleInCategory(String categoryId) async {
    final Payment? hit =
        await (selectAlive()
              ..where(($PaymentsTable t) => t.categoryId.equals(categoryId))
              ..limit(1))
            .getSingleOrNull();
    return hit != null;
  }
}

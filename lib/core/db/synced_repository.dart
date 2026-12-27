import 'package:drift/drift.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:uuid/uuid.dart';

/// Base for repositories over syncable tables. Reads exclude soft-deleted
/// rows; writes stamp `client_edited_at` and mark the row pending.
abstract class SyncedRepository<T extends Table, D extends DataClass> {
  SyncedRepository({
    required this.db,
    required this.clock,
    required this.userId,
  });

  static const Uuid _uuid = Uuid();

  final AppDatabase db;
  final SpaceClock clock;

  /// Local user id, generated at first install. Author of each edit.
  final String userId;

  TableInfo<T, D> get table;

  static String newId() => _uuid.v4();

  /// Edit time of rows the app fills in by itself, so any real edit wins.
  static final DateTime generated = DateTime.utc(2000);

  /// The same id on every device for the same [slot].
  static String slotId(String slot) =>
      _uuid.v5(Namespace.url.value, 'sielto:$slot');

  /// One income-driven period of a Space.
  static String periodSlotId(String spaceId, String slot) =>
      slotId('period:$spaceId:$slot');

  /// One schedule month of a regular income.
  static String incomeSlotId(String ruleId, String month) =>
      slotId('income:$ruleId:$month');

  // Every syncable table mixes in `SyncColumns`; schema_test checks it.
  GeneratedColumn<bool> get _isDeleted =>
      table.columnsByName['is_deleted']! as GeneratedColumn<bool>;

  GeneratedColumn<String> get _id =>
      table.columnsByName['id']! as GeneratedColumn<String>;

  GeneratedColumn<String> get _spaceId =>
      table.columnsByName['space_id']! as GeneratedColumn<String>;

  Expression<bool> get notDeleted => _isDeleted.equals(false);

  SimpleSelectStatement<T, D> selectAlive() =>
      db.select(table)..where((T _) => notDeleted);

  SimpleSelectStatement<T, D> selectAliveInSpace(String spaceId) =>
      db.select(table)..where((T _) => notDeleted & _spaceId.equals(spaceId));

  ({DateTime editedAt, String author}) stamp() =>
      (editedAt: clock.nowUtc(), author: userId);

  /// The time of an edit made at [now], as SQL for an update of the row.
  /// It is later than the edit it replaces even when this clock is behind:
  /// sync drops an edit stamped before the stored one.
  static Expression<DateTime> editTime(DateTime now) =>
      FunctionCallExpression<DateTime>('max', <Expression<Object>>[
        Variable<DateTime>(now),
        const CustomExpression<String>(editTimeAfterStored),
      ]);

  /// A millisecond after the stored edit; empty for a row without one.
  static const String editTimeAfterStored =
      "coalesce(strftime('%Y-%m-%dT%H:%M:%fZ', "
      "client_edited_at, '+0.001 seconds'), '')";

  /// [values] marked as this user's pending edit, made now.
  Insertable<R> stamped<R>(Insertable<R> values) {
    final ({String author, DateTime editedAt}) s = stamp();
    return RawValuesInsertable<R>(<String, Expression<Object>>{
      ...values.toColumns(true),
      'sync_status': const Constant<String>('pending'),
      'client_edited_at': editTime(s.editedAt),
      'last_modified_by': Variable<String>(s.author),
    });
  }

  /// Soft delete; the row stays so the deletion syncs.
  Future<int> softDelete(String id) => _setDeleted(id, deleted: true);

  Future<int> restore(String id) => _setDeleted(id, deleted: false);

  Future<int> _setDeleted(String id, {required bool deleted}) =>
      (db.update(table)..where((T _) => _id.equals(id))).write(
        stamped(
          RawValuesInsertable<D>(<String, Expression<Object>>{
            'is_deleted': Constant<bool>(deleted),
          }),
        ),
      );
}

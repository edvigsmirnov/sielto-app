import 'package:drift/drift.dart';
import 'package:sielto/core/backup/backup_file.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/holiday_repository.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/db/synced_repository.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/period/period_materializer.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:uuid/uuid.dart';

enum RestoreChoice { replace, copy, skip }

/// A decrypted backup.
class BackupContents {
  /// Throws [BackupFileException] for a schema newer than this build.
  BackupContents(this.json) {
    if ((json['schema_version']! as int) > AppDatabase.currentSchemaVersion) {
      throw const BackupFileException(BackupFileProblem.tooNew);
    }
  }

  final Map<String, Object?> json;

  DateTime get createdAt => DateTime.parse(json['created_at']! as String);

  String get userId => json['user_id']! as String;

  List<Map<String, Object?>> rows(String table) =>
      ((json['tables']! as Map<String, Object?>)[table] as List<Object?>? ??
              const <Object?>[])
          .cast<Map<String, Object?>>();

  List<({String id, String title})> get spaces => <({String id, String title})>[
    for (final Map<String, Object?> row in rows('spaces'))
      (id: row['id']! as String, title: row['title']! as String),
  ];

  /// Whether the Space was in the cloud. It comes back as a local, archived one.
  bool wasCloud(String spaceId) => rows('spaces').any(
    (Map<String, Object?> row) =>
        row['id'] == spaceId && row['storage_mode'] == 'cloud',
  );
}

/// Every Space-owned table, parents first.
const List<String> _spaceTables = <String>[
  'spaces',
  'space_members',
  'member_local_labels',
  'categories',
  'budget_periods',
  'income_recurrence_rules',
  'incomes',
  'payments',
];

const String _deviceTable = 'custom_non_working_days';

String _defaultCopyTitle(String title) => '$title (copy)';

/// Raw rows in and out, so a backup survives schema additions.
class BackupService {
  BackupService({required this.db, required this.clock, required this.userId});

  final AppDatabase db;
  final SpaceClock clock;
  final String userId;

  /// Every Space when [spaceId] is null.
  Future<Map<String, Object?>> export({String? spaceId}) async {
    final Map<String, Object?> tables = <String, Object?>{};
    for (final String table in _spaceTables) {
      final String column = table == 'spaces' ? 'id' : 'space_id';
      tables[table] = await _select(
        'SELECT * FROM $table'
        '${spaceId == null ? '' : ' WHERE $column = ?'}',
        <Object>[?spaceId],
      );
    }
    tables[_deviceTable] = await _select('SELECT * FROM $_deviceTable');
    return <String, Object?>{
      'schema_version': AppDatabase.currentSchemaVersion,
      'created_at': clock.nowUtc().toIso8601String(),
      'user_id': userId,
      'tables': tables,
    };
  }

  /// [export] as a `.finbackup` file.
  Future<Uint8List> sealed(String recoveryKey, {String? spaceId}) async =>
      BackupFile.seal(await export(spaceId: spaceId), recoveryKey);

  /// The choices for each Space in [backup] that already exists here, by id.
  /// A cloud Space here is never replaced: the server and the other members
  /// keep it, so this device would only drop out of it.
  Future<Map<String, List<RestoreChoice>>> conflicts(
    BackupContents backup,
  ) async {
    final Set<String> ids = backup.spaces
        .map((({String id, String title}) s) => s.id)
        .toSet();
    return <String, List<RestoreChoice>>{
      for (final Space s in await db.select(db.spaces).get())
        if (ids.contains(s.id))
          s.id: <RestoreChoice>[
            if (s.storageMode != StorageMode.cloud) RestoreChoice.replace,
            RestoreChoice.copy,
            RestoreChoice.skip,
          ],
    };
  }

  /// A Space in [conflicts] without an allowed choice in [choices] is skipped.
  /// Never merges. The days off come back only together with a Space.
  /// [copyTitle] names a Space imported as a copy.
  Future<void> restore(
    BackupContents backup,
    Map<String, RestoreChoice> choices, {
    String Function(String title) copyTitle = _defaultCopyTitle,
  }) async {
    final Map<String, List<RestoreChoice>> existing = await conflicts(backup);
    await db.transaction(() async {
      bool restoredAny = false;
      for (final ({String id, String title}) space in backup.spaces) {
        final List<RestoreChoice>? allowed = existing[space.id];
        final RestoreChoice? choice = choices[space.id];
        if (allowed != null &&
            (choice == RestoreChoice.skip || !allowed.contains(choice))) {
          continue;
        }
        if (allowed != null && choice == RestoreChoice.replace) {
          await SpaceRepository(db: db, clock: clock).deleteForever(space.id);
        }
        await _insertSpace(
          backup,
          space.id,
          copyTitle: allowed != null && choice == RestoreChoice.copy
              ? copyTitle
              : null,
        );
        restoredAny = true;
      }
      if (!restoredAny) return;
      final CustomNonWorkingDayRepository days = CustomNonWorkingDayRepository(
        db: db,
        clock: clock,
      );
      for (final Map<String, Object?> row in backup.rows(_deviceTable)) {
        await days.add(
          date: CalendarDate.parse(row['date']! as String),
          title: row['title'] as String?,
          countryCode: row['country_code'] as String?,
        );
      }
    });
  }

  /// A shared Space kept after it left the cloud becomes this user's own. It
  /// gets new ids, since the server may still hold the old ones for the other
  /// members. Returns the new Space id.
  Future<String> keepAsOwn(String spaceId) => db.transaction(() async {
    final BackupContents shared = BackupContents(
      await export(spaceId: spaceId),
    );
    final Map<String, String> ids = _copyIds(shared, spaceId);
    await _insertRows(shared, spaceId, ids);
    await SpaceRepository(db: db, clock: clock).deleteForever(spaceId);
    final String own = ids[spaceId]!;
    await (db.update(
      db.spaces,
    )..where(($SpacesTable t) => t.id.equals(own))).write(
      SpacesCompanion(
        ownerId: Value<String>(userId),
        isArchived: const Value<bool>(false),
      ),
    );
    return own;
  });

  /// A cloud Space comes back as this user's own local archive. It gets new
  /// ids, since the old ones belong to the Space on the server.
  Future<void> _insertSpace(
    BackupContents backup,
    String spaceId, {
    required String Function(String title)? copyTitle,
  }) {
    final Map<String, Object?> space = backup
        .rows('spaces')
        .firstWhere((Map<String, Object?> row) => row['id'] == spaceId);
    final bool cloud = space['storage_mode'] == 'cloud';
    return _insertRows(backup, spaceId, <String, String>{
      backup.userId: userId,
      if (cloud || copyTitle != null) ..._copyIds(backup, spaceId),
    }, copyTitle: copyTitle);
  }

  static bool _owned(String table, Map<String, Object?> row, String spaceId) =>
      (table == 'spaces' ? row['id'] : row['space_id']) == spaceId;

  /// New ids for a copy of the Space, by old id. An id made from a slot is
  /// made from the same slot of the copy; otherwise the app would fill in
  /// every period and regular income a second time.
  static Map<String, String> _copyIds(BackupContents backup, String spaceId) {
    final Map<String, String> ids = <String, String>{};
    final List<String> rules = <String>[];
    CalendarDate? first;
    CalendarDate? last;
    for (final String table in _spaceTables) {
      for (final Map<String, Object?> row in backup.rows(table)) {
        final Object? id = row['id'];
        if (!_owned(table, row, spaceId) || id is! String) continue;
        ids[id] = const Uuid().v4();
        if (table == 'income_recurrence_rules') rules.add(id);
        if (row['expected_date'] ?? row['start_date'] case final String date) {
          final CalendarDate day = CalendarDate.parse(date);
          if (first == null || day.isBefore(first)) first = day;
          if (last == null || day.isAfter(last)) last = day;
        }
      }
    }
    if (first == null || last == null) return ids;

    void move(String from, String Function() to) {
      if (ids.containsKey(from)) ids[from] = to();
    }

    // A date can be moved away from the month it was scheduled for.
    final CalendarDate end = last.addMonths(12);
    for (
      CalendarDate day = first.addMonths(-12);
      !day.isAfter(end);
      day = day.addMonths(1)
    ) {
      final String month = scheduleMonth(day.year, day.month);
      for (int i = 0; i < rules.length; i++) {
        final String rule = rules[i];
        move(
          SyncedRepository.incomeSlotId(rule, month),
          () => SyncedRepository.incomeSlotId(ids[rule]!, month),
        );
        move(
          SyncedRepository.periodSlotId(spaceId, '$month:$i'),
          () => SyncedRepository.periodSlotId(ids[spaceId]!, '$month:$i'),
        );
      }
    }
    return ids;
  }

  /// Ids are UUIDs, so any column holding one of [ids] is rewritten.
  Future<void> _insertRows(
    BackupContents backup,
    String spaceId,
    Map<String, String> ids, {
    String Function(String title)? copyTitle,
  }) async {
    for (final String table in _spaceTables) {
      for (final Map<String, Object?> row in backup.rows(table)) {
        if (!_owned(table, row, spaceId)) continue;
        final Map<String, Object?> mapped = row.map(
          (String k, Object? v) =>
              MapEntry<String, Object?>(k, v is String ? ids[v] ?? v : v),
        );
        if (table == 'spaces' && copyTitle != null) {
          mapped['title'] = copyTitle(mapped['title']! as String);
        }
        if (table == 'spaces' && mapped['storage_mode'] == 'cloud') {
          mapped['storage_mode'] = 'local';
          mapped['owner_id'] = userId;
          mapped['is_archived'] = 1;
        }
        await _insert(table, mapped);
      }
    }
  }

  Future<List<Map<String, Object?>>> _select(
    String sql, [
    List<Object> args = const <Object>[],
  ]) async => <Map<String, Object?>>[
    for (final QueryRow row
        in await db
            .customSelect(
              sql,
              variables: <Variable<Object>>[
                for (final Object a in args) Variable<Object>(a),
              ],
            )
            .get())
      row.data,
  ];

  static final RegExp _columnName = RegExp(r'^[a-z_]+$');

  Future<void> _insert(String table, Map<String, Object?> row) {
    if (!row.keys.every(_columnName.hasMatch)) {
      throw const BackupFileException(BackupFileProblem.notABackup);
    }
    return db.customInsert(
      'INSERT INTO $table (${row.keys.join(', ')}) '
      'VALUES (${List<String>.filled(row.length, '?').join(', ')})',
      variables: <Variable<Object>>[
        for (final Object? v in row.values) Variable<Object>(v),
      ],
      updates: db.allTables.toSet(),
    );
  }
}

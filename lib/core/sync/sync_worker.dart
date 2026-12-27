import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/synced_repository.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/period/freeze.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:supabase/supabase.dart';

enum ChangeKind { added, edited, paid, deleted }

/// How another member's later edit met this user's own, or how the server
/// refused it in a closed period.
enum ConflictKind {
  overwritten,
  deletedOverEdit,
  editOverDelete,
  refused,
  refusedDeletion,
}

/// A payment or income another member changed, as it arrived here.
typedef RemoteChange = ({
  String spaceId,
  bool income,
  ChangeKind kind,
  String title,
  Decimal? amount,
  CalendarDate date,
  String author,
  ConflictKind? conflict,
  DateTime? mine,
  DateTime theirs,
});

/// Uploads the pending rows of cloud Spaces, then downloads what changed on
/// the server. The later `client_edited_at` wins, here and on the server.
class SyncWorker {
  SyncWorker({
    required this.db,
    required this.client,
    this.deviceName,
    this.userId,
    this.onRemote,
    this.newStopwatch = Stopwatch.new,
  });

  final AppDatabase db;
  final SupabaseClient client;

  /// Changes by anyone else are collected in [changes].
  final String? userId;

  /// Fires before such a change is written.
  final void Function(String spaceId)? onRemote;

  /// Measures how long a download takes.
  final Stopwatch Function() newStopwatch;

  /// What other members changed during the last [syncAll].
  final List<RemoteChange> changes = <RemoteChange>[];

  /// Edit times of the rows this run uploaded.
  final Map<String, DateTime> _pushed = <String, DateTime>{};

  /// Names this device on the server if it has no name yet.
  final Future<String?>? deviceName;

  /// Parents first.
  static const List<String> records = <String>[
    'categories',
    'budget_periods',
    'income_recurrence_rules',
    'incomes',
    'payments',
  ];

  static const Set<String> _localOnly = <String>{
    'sync_status',
    'storage_mode',
    'is_archived',
    'synced_until',
  };

  /// The `spaces` columns that an update sends to the server.
  static const List<String> _spaceEditable = <String>[
    'title',
    'space_type',
    'country_code',
    'timezone',
    'currency_code',
    'max_members',
    'manual_balance',
    'manual_balance_updated_at',
    'feed_order_mode',
    'client_edited_at',
  ];

  static const int _page = 1000;

  /// Rows committed out of order carry an earlier receipt time.
  static const Duration _overlap = Duration(minutes: 1);

  /// A download longer than this is read again by the next one.
  static const Duration _shortDownload = Duration(seconds: 30);

  /// Ids in one request; more would make its address too long.
  static const int _idsPerRequest = 100;

  /// False when this device has been unlinked; nothing is synced then.
  Future<bool> syncAll() async {
    if (!await touch()) return false;
    changes.clear();
    _pushed.clear();
    final List<Map<String, dynamic>> remote = await client
        .from('spaces')
        .select();
    await _apply('spaces', remote);
    await _archiveVanished(<String>{
      for (final Map<String, dynamic> r in remote) r['id'] as String,
    });
    Exception? refusal;
    for (final Space space in await cloudSpaces()) {
      if (space.isArchived) continue;
      try {
        await syncSpace(space.id);
      } on PostgrestException catch (e) {
        // One refused Space must not hold back the rest.
        refusal ??= e;
      } on FormatException catch (e) {
        // Nor must one with a value this app cannot read.
        refusal ??= e;
      }
    }
    if (refusal != null) throw refusal;
    return true;
  }

  Future<List<Space>> cloudSpaces() =>
      (db.select(db.spaces)..where(
            ($SpacesTable t) => t.storageMode.equalsValue(StorageMode.cloud),
          ))
          .get();

  /// Cloud Spaces that have reached the server.
  Future<List<Space>> _uploaded() async => <Space>[
    for (final Space s in await cloudSpaces())
      if (s.serverReceivedAt != null) s,
  ];

  /// Off the cloud, with no sync state left.
  Future<void> makeLocal(String spaceId, {bool archived = false}) =>
      db.transaction(() async {
        await (db.update(
          db.spaces,
        )..where(($SpacesTable t) => t.id.equals(spaceId))).write(
          SpacesCompanion(
            storageMode: const Value<StorageMode>(StorageMode.local),
            isArchived: archived
                ? const Value<bool>(true)
                : const Value<bool>.absent(),
            syncStatus: const Value<SyncStatus>(SyncStatus.none),
            serverReceivedAt: const Value<DateTime?>(null),
            syncedUntil: const Value<DateTime?>(null),
          ),
        );
        // A refused edit has no server version left to be compared with.
        for (final String table in records) {
          await db.customUpdate(
            "UPDATE $table SET sync_status = 'none' "
            "WHERE space_id = ? AND sync_status = 'rejected'",
            variables: <Variable<Object>>[Variable<String>(spaceId)],
            updates: <TableInfo<Table, dynamic>>{_table(table)},
          );
        }
      });

  /// Into the cloud: the Space and every row of it go up with the next run.
  Future<void> markPending(String spaceId) => db.transaction(() async {
    await db.customUpdate(
      "UPDATE spaces SET storage_mode = 'cloud', sync_status = 'pending' "
      'WHERE id = ?',
      variables: <Variable<Object>>[Variable<String>(spaceId)],
      updates: <TableInfo<Table, dynamic>>{db.spaces},
    );
    for (final String table in records) {
      await db.customUpdate(
        "UPDATE $table SET sync_status = 'pending' "
        "WHERE space_id = ? AND sync_status <> 'rejected'",
        variables: <Variable<Object>>[Variable<String>(spaceId)],
        updates: <TableInfo<Table, dynamic>>{_table(table)},
      );
    }
  });

  /// The server deletes payments and incomes this long after their date.
  static const int _serverKeepsDays = 30;

  /// Uploads the entries of [spaceId] the server has deleted by age, for
  /// someone without a copy. The nightly clean-up deletes them again.
  Future<void> resendHistory(String spaceId) async {
    // Others' edits first: the server dates an old edit 30 days back, so an
    // outdated entry sent again would replace them.
    await syncSpace(spaceId);
    final Space space = await (db.select(
      db.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).getSingle();
    final CalendarDate keptFrom = SpaceClock(timezone: space.timezone)
        .today()
        .addDays(-_serverKeepsDays);
    await db.transaction(() async {
      for (final (String table, String date) in <(String, String)>[
        ('incomes', 'expected_date'),
        ('payments', 'due_date'),
      ]) {
        await db.customUpdate(
          "UPDATE $table SET sync_status = 'pending' "
          "WHERE space_id = ? AND $date < ? AND sync_status = 'synced'",
          variables: <Variable<Object>>[
            Variable<String>(spaceId),
            Variable<String>(keptFrom.toString()),
          ],
          updates: <TableInfo<Table, dynamic>>{_table(table)},
        );
      }
    });
    await syncSpace(spaceId);
  }

  /// Marks this device active; false once it has been unlinked.
  Future<bool> touch() async => client.rpc<bool>(
    'touch_device',
    params: <String, String?>{'p_display_name': await deviceName},
  );

  /// [onChange] fires for every server change to a row this user can read.
  RealtimeChannel watchRemote(void Function() onChange) {
    RealtimeChannel channel = client.channel('sync');
    for (final String table in <String>['spaces', ...records]) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (PostgresChangePayload _) => onChange(),
      );
    }
    return channel.subscribe();
  }

  /// True when a cloud Space here is gone from the server.
  Future<bool> anyVanished() async {
    final List<Map<String, dynamic>> remote = await client
        .from('spaces')
        .select('id');
    final Set<String> onServer = <String>{
      for (final Map<String, dynamic> r in remote) r['id'] as String,
    };
    return (await _uploaded()).any((Space s) => !onServer.contains(s.id));
  }

  /// Spaces the last [syncAll] archived.
  final List<String> vanished = <String>[];

  /// Cloud Spaces gone from the server become local archives.
  Future<void> _archiveVanished(Set<String> onServer) async {
    vanished.clear();
    for (final Space space in await _uploaded()) {
      if (onServer.contains(space.id)) continue;
      await makeLocal(space.id, archived: true);
      vanished.add(space.id);
    }
  }

  /// A Space a newer app has changed is left alone: its records may mean
  /// something this version cannot read.
  Future<void> syncSpace(String spaceId) async {
    final Space space = await (db.select(
      db.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).getSingle();
    if (space.needsNewerApp) return;
    await _pushSpace(spaceId);
    for (final String table in records) {
      await _push(table, spaceId);
    }
    await _pull(spaceId);
  }

  Future<void> _pushSpace(String spaceId) async {
    final List<QueryRow> rows = await _pending('spaces', 'id', spaceId);
    if (rows.isEmpty) return;
    final Map<String, Object?> json = _toServer('spaces', rows.single);
    json['client_edited_at'] ??= json['created_at'];

    final Map<String, Object?> edits = <String, Object?>{
      for (final String c in _spaceEditable) c: json[c],
    };
    Future<List<Map<String, dynamic>>> update() =>
        client.from('spaces').update(edits).eq('id', spaceId).select('id');
    List<Map<String, dynamic>> updated;
    try {
      updated = await update();
    } on PostgrestException catch (e) {
      if (e.message != 'below_members') rethrow;
      // Someone joined after the limit was lowered here: the server keeps its
      // limit, and the next run brings it back.
      edits.remove('max_members');
      updated = await update();
    }
    if (updated.isEmpty) {
      try {
        await client.from('spaces').insert(json);
      } on PostgrestException catch (e) {
        // The row exists and holds a later edit.
        if (e.code != '23505') rethrow;
      }
    }
    await _mark('spaces', rows, SyncStatus.synced);
    if (rows.single.data['server_received_at'] == null) {
      await _rememberReceipt(spaceId);
    }
  }

  /// From here on the Space counts as uploaded, so that a deletion on another
  /// device is noticed before this device has downloaded the Space.
  Future<void> _rememberReceipt(String spaceId) async {
    final Map<String, dynamic>? remote = await client
        .from('spaces')
        .select('server_received_at')
        .eq('id', spaceId)
        .maybeSingle();
    if (remote == null) return;
    await (db.update(
      db.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).write(
      SpacesCompanion(
        serverReceivedAt: Value<DateTime?>(
          DateTime.parse(remote['server_received_at'] as String),
        ),
      ),
    );
  }

  /// Rows the app filled in by itself are insert-only: they never overwrite.
  Future<void> _push(String table, String spaceId) async {
    final List<QueryRow> rows = await _pending(table, 'space_id', spaceId);
    final List<QueryRow> sent = <QueryRow>[];
    final List<QueryRow> rejected = <QueryRow>[];
    final Set<String> stored = <String>{};
    Future<void> upload(List<QueryRow> batch, {required bool generated}) async {
      final List<Map<String, dynamic>> written = await client
          .from(table)
          .upsert(<Map<String, Object?>>[
            for (final QueryRow r in batch) _toServer(table, r),
          ], ignoreDuplicates: generated)
          .select('id');
      stored.addAll(<String>[
        for (final Map<String, dynamic> r in written) r['id'] as String,
      ]);
      sent.addAll(batch);
    }

    for (final bool generated in <bool>[false, true]) {
      final List<QueryRow> group = <QueryRow>[
        for (final QueryRow r in rows)
          if (_isGenerated(r) == generated) r,
      ];
      for (int i = 0; i < group.length; i += _page) {
        final List<QueryRow> chunk = group.sublist(
          i,
          i + _page > group.length ? group.length : i + _page,
        );
        try {
          await upload(chunk, generated: generated);
        } on PostgrestException {
          // One refused row must not hold back the rest.
          for (final QueryRow r in chunk) {
            try {
              await upload(<QueryRow>[r], generated: generated);
            } on PostgrestException catch (e) {
              if (e.message == 'period_frozen') rejected.add(r);
            }
          }
        }
      }
    }
    for (final QueryRow r in sent) {
      if (_editedAt(r.data['client_edited_at']) case final DateTime at) {
        _pushed[r.data['id'] as String] = at;
      }
    }
    await _mark(table, sent, SyncStatus.synced);
    await _mark(table, rejected, SyncStatus.rejected);
    await _fetchLaterEdits(table, spaceId, <String>[
      for (final QueryRow r in sent)
        if (!_isGenerated(r) && !stored.contains(r.data['id']))
          r.data['id'] as String,
    ]);
    for (final QueryRow r in rejected) {
      if (table != 'payments' && table != 'incomes') {
        // No screen shows a refused edit of the other tables.
        await takeServer(table, r.data['id'] as String);
        continue;
      }
      final bool deletion = r.read<bool>('is_deleted');
      final DateTime? mine = _editedAt(r.data['client_edited_at']);
      changes.add(
        _change(
          table,
          r.data,
          kind: deletion ? ChangeKind.deleted : ChangeKind.edited,
          author: userId ?? '',
          conflict: deletion
              ? ConflictKind.refusedDeletion
              : ConflictKind.refused,
          mine: mine,
          theirs: mine ?? DateTime.now(),
        ),
      );
      // A deleted entry shows no row that could carry the mark.
      if (deletion) await takeServer(table, r.data['id'] as String);
    }
  }

  /// Downloads the rows the server kept because it holds a later edit.
  Future<void> _fetchLaterEdits(
    String table,
    String spaceId,
    List<String> ids,
  ) async {
    for (int i = 0; i < ids.length; i += _idsPerRequest) {
      final List<Map<String, dynamic>> rows = await client
          .from(table)
          .select()
          .eq('space_id', spaceId)
          .inFilter('id', ids.skip(i).take(_idsPerRequest).toList());
      await _apply(table, rows, notice: true);
    }
  }

  /// The payment or income in [row], as a change by [author].
  RemoteChange _change(
    String table,
    Map<String, dynamic> row, {
    required ChangeKind kind,
    required String author,
    required DateTime theirs,
    ConflictKind? conflict,
    DateTime? mine,
  }) {
    final bool income = table == 'incomes';
    final String? amount = row['amount'] as String?;
    return (
      spaceId: row['space_id'] as String,
      income: income,
      kind: kind,
      title: row['title'] as String,
      amount: amount == null ? null : Decimal.parse(amount),
      date: CalendarDate.parse(
        (income ? row['actual_date'] ?? row['expected_date'] : row['due_date'])
            as String,
      ),
      author: author,
      conflict: conflict,
      mine: mine,
      theirs: theirs,
    );
  }

  /// Replaces a refused row with the server's version. With [note], that text
  /// is appended to the server's note and uploaded. A row the server no longer
  /// keeps stays as it is here. Throws when unreachable.
  Future<void> takeServer(
    String table,
    String id, {
    String? note,
    CalendarDate? on,
  }) async {
    final QueryRow local = await db
        .customSelect(
          'SELECT space_id FROM $table WHERE id = ?',
          variables: <Variable<Object>>[Variable<String>(id)],
        )
        .getSingle();
    final Map<String, dynamic>? remote = await client
        .from(table)
        .select()
        .eq('id', id)
        .eq('space_id', local.read<String>('space_id'))
        .maybeSingle();
    if (remote == null) {
      await db.customUpdate(
        "UPDATE $table SET sync_status = 'synced' WHERE id = ?",
        variables: <Variable<Object>>[Variable<String>(id)],
        updates: <TableInfo<Table, dynamic>>{_table(table)},
      );
      return;
    }
    await db.transaction(() async {
      await db.customUpdate(
        "UPDATE $table SET sync_status = 'synced' WHERE id = ?",
        variables: <Variable<Object>>[Variable<String>(id)],
      );
      await _apply(table, <Map<String, dynamic>>[remote]);
    });
    if (note != null && on != null) {
      await db.customUpdate(
        'UPDATE $table SET notes = ?, '
        'client_edited_at = max(?, ${SyncedRepository.editTimeAfterStored}), '
        "sync_status = 'pending' WHERE id = ?",
        variables: <Variable<Object>>[
          Variable<String>(
            FreezeEvaluator.appendNote(remote['notes'] as String?, note, on),
          ),
          Variable<DateTime>(DateTime.now().toUtc()),
          Variable<String>(id),
        ],
        updates: <TableInfo<Table, dynamic>>{_table(table)},
      );
    }
  }

  bool _isGenerated(QueryRow row) =>
      _editedAt(row.data['client_edited_at']) == SyncedRepository.generated;

  DateTime? _editedAt(Object? raw) =>
      db.typeMapping.read(DriftSqlType.dateTime, raw);

  Future<void> _pull(String spaceId) async {
    final Space space = await (db.select(
      db.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).getSingle();
    final DateTime? since = space.syncedUntil?.subtract(_overlap);
    // The first download is everything, not news.
    final bool notice = since != null;
    DateTime? newest = space.syncedUntil;
    final Stopwatch took = newStopwatch()..start();

    for (final String table in records) {
      // Pages continue after the last row read, not at an offset: a row
      // edited during the download moves to the end and is read there,
      // while an offset would skip the row that moved into its place.
      Map<String, dynamic>? last;
      while (true) {
        PostgrestFilterBuilder<List<Map<String, dynamic>>> query = client
            .from(table)
            .select()
            .eq('space_id', spaceId);
        if (since != null) {
          query = query.gt(
            'server_received_at',
            since.toUtc().toIso8601String(),
          );
        }
        if (last != null) {
          final String at = last['server_received_at'] as String;
          query = query.or(
            'server_received_at.gt."$at",'
            'and(server_received_at.eq."$at",id.gt.${last['id']})',
          );
        }
        final List<Map<String, dynamic>> rows = await query
            .order('server_received_at', ascending: true)
            .order('id', ascending: true)
            .limit(_page);
        await _apply(table, rows, notice: notice);
        for (final Map<String, dynamic> r in rows) {
          final DateTime received = DateTime.parse(
            r['server_received_at'] as String,
          );
          if (newest == null || received.isAfter(newest)) newest = received;
        }
        if (rows.length < _page) break;
        last = rows.last;
      }
    }

    // A row changed after its table was read, but before the last row of the
    // others arrived, would fall between two downloads.
    if (newest != null && took.elapsed > _shortDownload) {
      newest = newest.subtract(took.elapsed);
      if (space.syncedUntil case final DateTime before
          when newest.isBefore(before)) {
        newest = before;
      }
    }

    if (newest != space.syncedUntil) {
      await (db.update(db.spaces)
            ..where(($SpacesTable t) => t.id.equals(spaceId)))
          .write(SpacesCompanion(syncedUntil: Value<DateTime?>(newest)));
    }
  }

  /// Writes [rows] unless the local row is pending with a later edit or
  /// belongs to another Space: the server accepts the same id once per Space.
  Future<void> _apply(
    String table,
    List<Map<String, dynamic>> rows, {
    bool notice = false,
  }) => db.transaction(() async {
    final TableInfo<Table, dynamic> info = _table(table);
    for (final Map<String, dynamic> remote in rows) {
      final QueryRow? local = await db
          .customSelect(
            'SELECT * FROM $table WHERE id = ?',
            variables: <Variable<Object>>[
              Variable<String>(remote['id'] as String),
            ],
          )
          .getSingleOrNull();
      if (local != null &&
          table != 'spaces' &&
          local.read<String>('space_id') != remote['space_id']) {
        continue;
      }
      if (local?.read<String>('sync_status') == 'rejected') continue;
      if (local != null && local.read<String>('sync_status') == 'pending') {
        final DateTime? mine = local.readNullable<DateTime>('client_edited_at');
        final DateTime theirs = DateTime.parse(
          remote['client_edited_at'] as String,
        );
        if (mine != null && mine.isAfter(theirs)) {
          if (table == 'spaces') await _keepSchemaVersion(remote);
          continue;
        }
      }
      if (notice && (table == 'payments' || table == 'incomes')) {
        if (_changeOf(table, remote, local) case final RemoteChange change) {
          onRemote?.call(change.spaceId);
          changes.add(change);
        }
      }

      final List<GeneratedColumn<Object>> columns = <GeneratedColumn<Object>>[
        for (final GeneratedColumn<Object> c in info.$columns)
          if (remote.containsKey(c.name) && !_localOnly.contains(c.name)) c,
      ];
      final List<String> names = <String>[
        for (final GeneratedColumn<Object> c in columns) c.name,
        'sync_status',
        if (table == 'spaces') 'storage_mode',
      ];
      await db.customInsert(
        'INSERT INTO $table (${names.join(', ')}) '
        'VALUES (${List<String>.filled(names.length, '?').join(', ')}) '
        'ON CONFLICT (id) DO UPDATE SET '
        '${names.where((String n) => n != 'storage_mode').map((String n) => '$n = excluded.$n').join(', ')}',
        variables: <Variable<Object>>[
          for (final GeneratedColumn<Object> c in columns)
            _decode(c, remote[c.name]),
          const Variable<String>('synced'),
          if (table == 'spaces') const Variable<String>('cloud'),
        ],
        updates: <TableInfo<Table, dynamic>>{info},
      );
    }
  });

  /// The version counts even while a local edit of the Space is waiting.
  Future<void> _keepSchemaVersion(Map<String, dynamic> remote) =>
      (db.update(
        db.spaces,
      )..where(($SpacesTable t) => t.id.equals(remote['id'] as String))).write(
        SpacesCompanion(
          minSchemaVersion: Value<int>(remote['min_schema_version'] as int),
        ),
      );

  /// Null for this user's own edits, rows the app filled in by itself and
  /// rows already here as they are.
  RemoteChange? _changeOf(
    String table,
    Map<String, dynamic> remote,
    QueryRow? local,
  ) {
    final String? author = remote['last_modified_by'] as String?;
    final DateTime theirs = DateTime.parse(
      remote['client_edited_at'] as String,
    );
    if (userId == null || author == null || author == userId) return null;
    if (theirs == SyncedRepository.generated) return null;
    final DateTime? before = _editedAt(local?.data['client_edited_at']);
    if (before == theirs) return null;
    if (local == null
        ? theirs.isBefore(DateTime.now().subtract(_historyAge))
        : _hasSameContent(table, remote, local)) {
      return null;
    }

    final bool gone = remote['is_deleted'] as bool;
    final bool wasGone = local != null && local.read<bool>('is_deleted');
    final bool paid = remote['is_paid'] as bool;
    final bool wasPaid = local != null && local.read<bool>('is_paid');
    if (gone && (local == null || wasGone)) return null;
    final ChangeKind kind = local == null || wasGone
        ? ChangeKind.added
        : gone
        ? ChangeKind.deleted
        : paid && !wasPaid
        ? ChangeKind.paid
        : ChangeKind.edited;

    final String id = remote['id'] as String;
    final DateTime? mine =
        _pushed[id] ??
        (local?.read<String>('sync_status') == 'pending' ? before : null);
    final bool clash = mine != null && theirs.isAfter(mine);
    return _change(
      table,
      remote,
      kind: kind,
      author: author,
      conflict: !clash
          ? null
          : gone
          ? ConflictKind.deletedOverEdit
          : wasGone
          ? ConflictKind.editOverDelete
          : ConflictKind.overwritten,
      mine: clash ? mine : null,
      theirs: theirs,
    );
  }

  /// An entry that arrives for the first time this long after its last edit is
  /// history sent again, not news. The server dates older edits 30 days back.
  static const Duration _historyAge = Duration(days: 29);

  /// The server stamps these anew with every upload.
  static const Set<String> _stamps = <String>{
    'created_at',
    'client_edited_at',
    'server_received_at',
    'last_modified_by',
  };

  bool _hasSameContent(
    String table,
    Map<String, dynamic> remote,
    QueryRow local,
  ) => _toServer(table, local).entries.every(
    (MapEntry<String, Object?> e) =>
        _stamps.contains(e.key) || remote[e.key] == e.value,
  );

  Future<List<QueryRow>> _pending(
    String table,
    String column,
    String spaceId,
  ) => db
      .customSelect(
        "SELECT * FROM $table WHERE $column = ? AND sync_status = 'pending'",
        variables: <Variable<Object>>[Variable<String>(spaceId)],
      )
      .get();

  /// Skips a row edited again since it was read.
  Future<void> _mark(
    String table,
    List<QueryRow> rows,
    SyncStatus status,
  ) => db.transaction(() async {
    for (final QueryRow r in rows) {
      await db.customUpdate(
        'UPDATE $table SET sync_status = ? '
        "WHERE id = ? AND client_edited_at IS ? AND sync_status = 'pending'",
        variables: <Variable<Object>>[
          Variable<String>(status.name),
          Variable<String>(r.data['id'] as String),
          Variable<Object>(r.data['client_edited_at']),
        ],
        updates: <TableInfo<Table, dynamic>>{_table(table)},
      );
    }
  });

  TableInfo<Table, dynamic> _table(String name) => db.allTables.firstWhere(
    (TableInfo<Table, dynamic> t) => t.actualTableName == name,
  );

  Map<String, Object?> _toServer(
    String table,
    QueryRow row,
  ) => <String, Object?>{
    for (final GeneratedColumn<Object> c in _table(table).$columns)
      if (!_localOnly.contains(c.name)) c.name: _encode(c, row.data[c.name]),
  };

  Object? _encode(GeneratedColumn<Object> column, Object? raw) {
    if (raw == null) return null;
    return switch (column.type) {
      DriftSqlType.bool => db.typeMapping.read(DriftSqlType.bool, raw),
      DriftSqlType.dateTime =>
        db.typeMapping
            .read(DriftSqlType.dateTime, raw)!
            .toUtc()
            .toIso8601String(),
      _ => raw,
    };
  }

  Variable<Object> _decode(GeneratedColumn<Object> column, Object? value) {
    if (value == null) return const Variable<Object>(null);
    return switch (column.type) {
      DriftSqlType.bool => Variable<bool>(value as bool),
      DriftSqlType.dateTime => Variable<DateTime>(
        DateTime.parse(value as String),
      ),
      _ => Variable<Object>(value),
    };
  }
}

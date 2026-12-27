import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/category_repository.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/sync/cloud_identity.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/core/ui/posted.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/devices/device_name.dart';
import 'package:sielto/features/sync/activity.dart';
import 'package:supabase/supabase.dart';

enum CloudResult { done, offlineMode, noNetwork, unlinked, notOwner }

enum JoinResult {
  joined,
  wrongCode,
  refused,
  notAnswered,
  tooManyAttempts,
  spaceFull,
  offlineMode,
  noNetwork,
  unlinked,
}

typedef SyncState = ({bool unlinked});

/// A member of a Space this user created who has not synced for 90 days.
typedef RetentionNotice = ({String spaceId, String spaceTitle, String? name});

/// Syncs at start, on resume, after cloud edits and on server changes.
/// Sends nothing while fully offline or before any cloud use.
class SyncController extends Notifier<SyncState> with WidgetsBindingObserver {
  static const Duration _settle = Duration(seconds: 3);
  static const Duration _linkCheck = Duration(seconds: 60);

  late SupabaseClient _client;
  late CloudIdentity _identity;
  late SyncWorker _worker;
  Future<void> _tail = Future<void>.value();
  bool _queued = false;

  /// The last run ended early; the next check that reaches the server syncs.
  bool _failed = false;
  Timer? _debounce;
  Timer? _tick;
  RealtimeChannel? _channel;

  AppDatabase get _db => ref.read(databaseProvider);

  @override
  SyncState build() {
    final AppDatabase db = ref.watch(databaseProvider);
    final Future<String?> name = deviceName();
    _client = SupabaseProject.client();
    _identity = CloudIdentity(
      db: db,
      client: _client,
      userId: ref.watch(userIdProvider),
      deviceName: name,
    );
    _worker = SyncWorker(
      db: db,
      client: _client,
      deviceName: name,
      userId: ref.watch(userIdProvider),
      onRemote: (String spaceId) =>
          ref.read(remoteEditProvider.notifier).mark(spaceId),
    );

    final StreamSubscription<int> edits = _pendingCount(db)
        .distinct()
        .where((int n) => n > 0)
        .listen((int _) => _soon());
    ref.listen(offlineModeProvider, (bool? _, bool offline) {
      if (offline) {
        _closeChannel();
      } else {
        unawaited(syncNow());
      }
    });
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      _debounce?.cancel();
      _tick?.cancel();
      unawaited(edits.cancel());
      _closeChannel();
      unawaited(_identity.dispose());
      _client.dispose();
    });
    Future<void>.microtask(syncNow);
    _startTick();
    return (unlinked: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(syncNow());
      _startTick();
    } else {
      _tick?.cancel();
    }
  }

  /// Notices an unlink while the app stays open.
  void _startTick() {
    _tick?.cancel();
    _tick = Timer.periodic(_linkCheck, (Timer _) => unawaited(_checkLink()));
  }

  Future<void> _checkLink() => _serial(() async {
    if (ref.read(offlineModeProvider) || !await _usesCloud()) return;
    try {
      if (await _identity.ensure() == CloudAccess.unlinked ||
          !await _worker.touch()) {
        await endLink();
        return;
      }
      if (_failed || await _worker.anyVanished()) _soon();
    } on Exception catch (e) {
      logFailure('sync', e);
    }
  });

  /// Network trouble is left for the next run.
  Future<void> syncNow() {
    if (_queued) return _tail;
    _queued = true;
    return _serial(() async {
      _queued = false;
      if (ref.read(offlineModeProvider) || !await _usesCloud()) return;
      try {
        if (await _identity.ensure() == CloudAccess.unlinked) {
          await endLink();
          return;
        }
        _channel ??= _worker.watchRemote(_soon);
        if (!await _worker.syncAll()) {
          await endLink();
          return;
        }
        // Still linked: a deletion with no answer never reached the server.
        await ref
            .read(localSettingsProvider)
            .setDeletingCloudData(value: false);
        if (_worker.vanished.isNotEmpty) {
          await ref.read(vanishedSpacesProvider.notifier).add(_worker.vanished);
        }
        await uploadProfile();
        await _postActivity();
        await _checkRetention();
        _failed = false;
        state = (unlinked: false);
      } on Exception catch (e) {
        logFailure('sync', e);
        _failed = true;
        // What arrived before the failure does not arrive again.
        await _postActivity();
      }
    });
  }

  /// Cloud Spaces leave this device. One that never reached the cloud, or an
  /// own one after a deletion of the cloud data, stays as a local Space: this
  /// device holds its only copy.
  Future<void> endLink() async {
    state = (unlinked: true);
    final LocalSettings settings = ref.read(localSettingsProvider);
    final bool deleted = settings.deletingCloudData;
    await _leaveCloud(
      (Space s) =>
          s.serverReceivedAt == null ||
          (deleted && s.ownerId == settings.userId),
    );
    await settings.setDeletingCloudData(value: false);
    // An empty device starts over, as a fresh install.
    if ((await _db.select(_db.spaces).get()).isEmpty) {
      await ref.read(localSettingsProvider).startOver();
      ref.invalidate(userIdProvider);
    }
  }

  void _soon() {
    _debounce?.cancel();
    _debounce = Timer(_settle, () => unawaited(syncNow()));
  }

  void _closeChannel() {
    if (_channel case final RealtimeChannel channel) {
      unawaited(_client.removeChannel(channel));
    }
    _channel = null;
  }

  Future<void> _postActivity() async {
    if (_worker.changes.isEmpty) return;
    final List<RemoteChange> changes = List<RemoteChange>.of(_worker.changes);
    _worker.changes.clear();
    final Map<String, String> names = await _namesOf(<String>{
      for (final RemoteChange c in changes) c.author,
    });
    ref.read(activityProvider.notifier).post(<Activity>[
      for (final RemoteChange c in changes) (change: c, who: names[c.author]),
    ]);
  }

  /// As this user labelled each person, else by their public name.
  Future<Map<String, String>> _namesOf(Set<String> userIds) async {
    final String me = ref.read(userIdProvider);
    final Map<String, String> names = <String, String>{};
    for (final MemberLocalLabel l in await (_db.select(
      _db.memberLocalLabels,
    )..where(($MemberLocalLabelsTable t) => t.viewerUserId.equals(me))).get()) {
      if (l.localName case final String name
          when userIds.contains(l.targetUserId)) {
        names[l.targetUserId] = name;
      }
    }
    final List<String> unnamed = <String>[
      for (final String id in userIds)
        if (!names.containsKey(id)) id,
    ];
    if (unnamed.isNotEmpty) {
      try {
        names.addAll(await publicNames(unnamed));
      } on Exception catch (e) {
        logFailure('load the names of members', e);
      }
    }
    return names;
  }

  /// The names [userIds] gave themselves.
  Future<Map<String, String>> publicNames(List<String> userIds) async =>
      <String, String>{
        for (final Map<String, dynamic> p
            in await _client
                .from('user_profiles')
                .select('user_id, nickname')
                .inFilter('user_id', userIds))
          p['user_id'] as String: p['nickname'] as String,
      };

  /// Empty when the server cannot say.
  Future<Map<String, DateTime?>> lastSeen(String spaceId) async {
    final List<dynamic> rows;
    try {
      rows = await _client.rpc<List<dynamic>>(
        'member_activity',
        params: <String, String>{'p_space_id': spaceId},
      );
    } on PostgrestException catch (e) {
      logFailure('load when members last synced', e);
      return const <String, DateTime?>{};
    }
    return <String, DateTime?>{
      for (final Map<String, dynamic> r in rows.cast<Map<String, dynamic>>())
        r['user_id'] as String: switch (r['last_seen']) {
          final String at => DateTime.parse(at),
          _ => null,
        },
    };
  }

  static const Duration _retentionWait = Duration(days: 90);
  DateTime? _retentionCheckedAt;

  /// Tells the creator once when a member's 90 days run out; a member who
  /// returns can trigger it again later. Checked at most twice a day.
  Future<void> _checkRetention() async {
    final DateTime now = DateTime.now();
    final DateTime? last = _retentionCheckedAt;
    if (last != null && now.difference(last) < const Duration(hours: 12)) {
      return;
    }
    _retentionCheckedAt = now;
    final String me = ref.read(userIdProvider);
    final LocalSettings settings = ref.read(localSettingsProvider);
    final Set<String> told = settings.retentionNoticed.toSet();
    final Set<String> stillAway = <String>{};
    final List<({String spaceId, String spaceTitle, String userId})> due =
        <({String spaceId, String spaceTitle, String userId})>[];
    for (final Space space in await _worker.cloudSpaces()) {
      if (space.ownerId != me || space.serverReceivedAt == null) continue;
      final Map<String, DateTime?> seen = await lastSeen(space.id);
      for (final MapEntry<String, DateTime?> m in seen.entries) {
        final DateTime? at = m.value;
        if (m.key == me || at == null || now.difference(at) < _retentionWait) {
          continue;
        }
        final String key = '${space.id}:${m.key}';
        stillAway.add(key);
        if (!told.contains(key)) {
          due.add((spaceId: space.id, spaceTitle: space.title, userId: m.key));
        }
      }
    }
    await settings.setRetentionNoticed(stillAway.toList());
    if (due.isEmpty) return;
    final Map<String, String> names = await _namesOf(<String>{
      for (final ({String spaceId, String spaceTitle, String userId}) d in due)
        d.userId,
    });
    ref.read(retentionNoticeProvider.notifier).post(<RetentionNotice>[
      for (final ({String spaceId, String spaceTitle, String userId}) d in due)
        (spaceId: d.spaceId, spaceTitle: d.spaceTitle, name: names[d.userId]),
    ]);
  }

  /// Drops a refused edit for the server's version; [note] keeps the edit in
  /// the entry's note. False with no network.
  Future<bool> resolveRefused(
    String table,
    String id, {
    required CalendarDate on,
    String? note,
  }) => trySignedIn(
    (SupabaseClient _) => _worker.takeServer(table, id, note: note, on: on),
  );

  /// Uploads the older entries of every cloud Space again, for a new device.
  Future<void> resendAllHistory() async {
    for (final Space space in await _worker.cloudSpaces()) {
      try {
        await resendHistory(space.id);
      } on PostgrestException catch (e) {
        // One refused Space must not hold back the new device.
        logFailure('upload older entries', e);
      }
    }
  }

  /// Uploads the older entries of [spaceId] again, for a member or a device
  /// that missed them.
  Future<CloudResult> syncAgain(String spaceId) =>
      runSignedIn((SupabaseClient _) async {
        await resendHistory(spaceId);
        return CloudResult.done;
      }, (CloudResult result) => result);

  Future<void> resendHistory(String spaceId) async {
    try {
      await _worker.resendHistory(spaceId);
    } finally {
      await _postActivity();
    }
  }

  /// Creates a Space and opens it. A cloud Space that cannot reach the cloud
  /// stays local, and the result says why.
  Future<CloudResult> createSpace({
    required String title,
    required BudgetMode budgetMode,
    required StorageMode storage,
    required String timezone,
    required String currencyCode,
    required List<StarterCategory> starters,
  }) async {
    final Space space = await ref
        .read(repositoriesProvider)
        .createSpace(
          title: title,
          budgetMode: budgetMode,
          ownerId: ref.read(userIdProvider),
          timezone: timezone,
          currencyCode: currencyCode,
          starters: starters,
        );
    final CloudResult result = storage == StorageMode.cloud
        ? await moveToCloud(space.id)
        : CloudResult.done;
    await ref.read(currentSpaceIdProvider.notifier).select(space.id);
    return result;
  }

  /// Uploads the Space and keeps it in step from now on.
  Future<CloudResult> moveToCloud(String spaceId) async {
    final CloudResult result = await _serial(() async {
      final CloudResult signedIn = await _signIn();
      if (signedIn != CloudResult.done) return signedIn;
      await _worker.markPending(spaceId);
      return CloudResult.done;
    });
    if (result == CloudResult.done) unawaited(syncNow());
    return result;
  }

  /// Deletes the Space on the server. This device keeps it as a local Space;
  /// other devices keep a read-only archive.
  Future<CloudResult> moveToLocal(String spaceId) => _serial(() async {
    final CloudResult removed = await _removeFromServer(spaceId);
    if (removed != CloudResult.done) return removed;
    await _worker.makeLocal(spaceId);
    return CloudResult.done;
  });

  /// Deletes everything the cloud holds for this user and unlinks every
  /// device. Here, own cloud Spaces stay as local ones.
  Future<CloudResult> deleteCloudData() => _serial(() async {
    final CloudResult signedIn = await _signIn();
    if (signedIn != CloudResult.done) return signedIn;
    final LocalSettings settings = ref.read(localSettingsProvider);
    await settings.setDeletingCloudData(value: true);
    try {
      await _client.rpc<void>('delete_cloud_data');
    } on Exception catch (e) {
      logFailure('delete the cloud data', e);
      return CloudResult.noNetwork;
    }
    final String me = ref.read(userIdProvider);
    await _leaveCloud((Space s) => s.ownerId == me);
    await settings.setDeletingCloudData(value: false);
    return CloudResult.done;
  });

  /// Cloud Spaces leave this device; those [keep] picks stay as local ones.
  Future<void> _leaveCloud(bool Function(Space space) keep) async {
    _closeChannel();
    await ref.read(localSettingsProvider).setUploadedName(null);
    for (final Space space in await _worker.cloudSpaces()) {
      if (keep(space)) {
        await _worker.makeLocal(space.id);
      } else {
        await ref.read(repositoriesProvider).spaces.deleteForever(space.id);
      }
    }
    await _identity.forget();
  }

  /// Makes the name visible to people who share a Space with this user, and
  /// takes it back once it is emptied.
  Future<void> uploadProfile() async {
    final String? name = ref.read(nameProvider)?.trim();
    final LocalSettings settings = ref.read(localSettingsProvider);
    final String me = ref.read(userIdProvider);
    if (name == null || name.isEmpty) {
      if (settings.uploadedName == null) return;
      await _client.from('user_profiles').delete().eq('user_id', me);
      await settings.setUploadedName(null);
      return;
    }
    // Not again at every start: another device may have changed it since.
    if (name == settings.uploadedName) return;
    await _client.from('user_profiles').upsert(<String, String>{
      'user_id': me,
      'nickname': name,
      'client_edited_at': DateTime.now().toUtc().toIso8601String(),
    });
    await settings.setUploadedName(name);
  }

  /// False with no network or no cloud access.
  Future<bool> trySignedIn(Future<void> Function(SupabaseClient client) call) =>
      runSignedIn((SupabaseClient client) async {
        await call(client);
        return true;
      }, (CloudResult _) => false);

  /// For linking a device: it waits for a person and would hold up every
  /// other call.
  Future<T> runOutsideQueue<T>(
    Future<T> Function(SupabaseClient client, CloudIdentity identity) run,
  ) => run(_client, _identity);

  Future<String> deviceId() => _identity.deviceId();

  /// [run] once signed in, in turn with every other cloud call. [failed]
  /// answers for a failed sign-in, and for [run] throwing as no network.
  Future<T> runSignedIn<T>(
    Future<T> Function(SupabaseClient client) run,
    T Function(CloudResult result) failed,
  ) => _serial(() async {
    final CloudResult signedIn = await _signIn();
    if (signedIn != CloudResult.done) return failed(signedIn);
    try {
      return await run(_client);
    } on Exception catch (e) {
      logFailure('use the cloud', e);
      return failed(CloudResult.noNetwork);
    }
  });

  /// The server copy goes first, or the next sync would bring it back.
  Future<CloudResult> deleteEverywhere(String spaceId) => _serial(() async {
    final CloudResult removed = await _removeFromServer(spaceId);
    if (removed != CloudResult.done) return removed;
    await ref.read(repositoriesProvider).spaces.deleteForever(spaceId);
    return CloudResult.done;
  });

  /// The server lets only the creator delete, and says nothing to others.
  Future<CloudResult> _removeFromServer(String spaceId) async {
    final CloudResult signedIn = await _signIn();
    if (signedIn != CloudResult.done) return signedIn;
    try {
      await _client.from('spaces').delete().eq('id', spaceId);
      final List<Map<String, dynamic>> left = await _client
          .from('spaces')
          .select('id')
          .eq('id', spaceId);
      if (left.isNotEmpty) {
        // Brings the new creator here.
        _soon();
        return CloudResult.notOwner;
      }
    } on Exception catch (e) {
      logFailure('delete a cloud Space', e);
      return CloudResult.noNetwork;
    }
    return CloudResult.done;
  }

  Future<CloudResult> _signIn() async {
    if (ref.read(offlineModeProvider)) return CloudResult.offlineMode;
    try {
      if (await _identity.ensure() == CloudAccess.ready) {
        return CloudResult.done;
      }
      // Now, or the next check would do it while this device is linked again
      // and end the new sign-in.
      if (await _usesCloud()) await endLink();
      return CloudResult.unlinked;
    } on Exception catch (e) {
      logFailure('sign in to the cloud', e);
      return CloudResult.noNetwork;
    }
  }

  Future<T> _serial<T>(Future<T> Function() run) {
    final Future<T> next = _tail.then((void _) => run());
    _tail = next.then((T _) {}, onError: (Object _) {});
    return next;
  }

  Future<bool> _usesCloud() async =>
      await (_db.select(_db.cloudIdentity)
            ..where(($CloudIdentityTable t) => t.registered.equals(true)))
          .getSingleOrNull() !=
      null;

  static const String _spacesPending =
      "SELECT count(*) AS n FROM spaces WHERE storage_mode = 'cloud' "
      "AND sync_status = 'pending'";

  static String _pendingIn(String table) =>
      'SELECT count(*) AS n FROM $table JOIN spaces s '
      "ON s.id = $table.space_id AND s.storage_mode = 'cloud' "
      "WHERE $table.sync_status = 'pending'";

  static Stream<int> _pendingCount(AppDatabase db) => db
      .customSelect(
        <String>[
          _spacesPending,
          for (final String table in SyncWorker.records) _pendingIn(table),
        ].join(' UNION ALL '),
        readsFrom: <ResultSetImplementation<dynamic, dynamic>>{
          db.spaces,
          db.categories,
          db.budgetPeriods,
          db.incomeRecurrenceRules,
          db.incomes,
          db.payments,
        },
      )
      .watch()
      .map(
        (List<QueryRow> rows) =>
            rows.fold<int>(0, (int sum, QueryRow r) => sum + r.read<int>('n')),
      );
}

final NotifierProvider<SyncController, SyncState> syncProvider =
    NotifierProvider<SyncController, SyncState>(SyncController.new);

/// Members whose 90 days ran out, for the creator.
final NotifierProvider<Posted<RetentionNotice>, List<RetentionNotice>>
retentionNoticeProvider =
    NotifierProvider<Posted<RetentionNotice>, List<RetentionNotice>>(
      Posted<RetentionNotice>.new,
    );

/// True once this device has registered with the cloud.
final StreamProvider<bool> usesCloudProvider = StreamProvider<bool>((Ref ref) {
  final AppDatabase db = ref.watch(databaseProvider);
  return (db.select(db.cloudIdentity)
        ..where(($CloudIdentityTable t) => t.registered.equals(true)))
      .watch()
      .map((List<CloudIdentityData> rows) => rows.isNotEmpty);
});

import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/category_repository.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/sync/cloud_identity.dart';
import 'package:sielto/core/sync/device_link.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/devices/device_name.dart';
import 'package:sielto/features/security/recovery_key.dart';
import 'package:sielto/features/sync/activity.dart';
import 'package:supabase/supabase.dart';

enum CloudResult { done, offlineMode, noNetwork, unlinked }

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

typedef SyncState = ({bool unlinked, DateTime? lastSync});

typedef Member = ({
  String userId,
  String? name,
  bool owner,
  bool me,

  /// Latest sync from any of their devices.
  DateTime? lastSeen,
});

/// A member of a Space this user created who has not synced for 90 days.
typedef RetentionNotice = ({String spaceId, String spaceTitle, String? name});

/// What this user calls another member; visible to no one else.
typedef MemberLabel = ({String? name, String? role});

typedef LinkedDevice = ({
  String id,
  String? name,
  DateTime lastSeen,
  bool current,
});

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
    return (unlinked: false, lastSync: null);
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
        await _unlinked();
        return;
      }
      if (await _worker.anyVanished()) _soon();
    } on Exception catch (e) {
      debugPrint('sync: $e');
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
          await _unlinked();
          return;
        }
        _channel ??= _worker.watchRemote(_soon);
        if (!await _worker.syncAll()) {
          await _unlinked();
          return;
        }
        // Still linked: a deletion with no answer never reached the server.
        await ref
            .read(localSettingsProvider)
            .setDeletingCloudData(value: false);
        if (_worker.vanished.isNotEmpty) {
          await ref.read(vanishedSpacesProvider.notifier).add(_worker.vanished);
        }
        await _uploadProfile();
        await _postActivity();
        await _checkRetention();
        state = (unlinked: false, lastSync: DateTime.now());
      } on Exception catch (e) {
        debugPrint('sync: $e');
        // What arrived before the failure does not arrive again.
        await _postActivity();
      }
    });
  }

  /// Cloud Spaces leave this device. One that never reached the cloud, or an
  /// own one after a deletion of the cloud data, stays as a local Space: this
  /// device holds its only copy.
  Future<void> _unlinked() async {
    state = (unlinked: true, lastSync: state.lastSync);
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
        names.addAll(await _publicNames(unnamed));
      } on Exception catch (e) {
        debugPrint('names: $e');
      }
    }
    return names;
  }

  /// The names [userIds] gave themselves.
  Future<Map<String, String>> _publicNames(List<String> userIds) async =>
      <String, String>{
        for (final Map<String, dynamic> p
            in await _client
                .from('user_profiles')
                .select('user_id, nickname')
                .inFilter('user_id', userIds))
          p['user_id'] as String: p['nickname'] as String,
      };

  /// Empty when the server cannot say.
  Future<Map<String, DateTime?>> _lastSeen(String spaceId) async {
    final List<dynamic> rows;
    try {
      rows = await _client.rpc<List<dynamic>>(
        'member_activity',
        params: <String, String>{'p_space_id': spaceId},
      );
    } on PostgrestException catch (e) {
      debugPrint('member_activity: $e');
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
      final Map<String, DateTime?> seen = await _lastSeen(space.id);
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
  }) => _online(() => _worker.takeServer(table, id, note: note, on: on));

  /// A one-time code for a new device; null with no network.
  Future<String?> newLinkCode() => _cloud(() async {
    for (final Space space in await _worker.cloudSpaces()) {
      try {
        await _resendHistory(space.id);
      } on PostgrestException catch (e) {
        // One refused Space must not hold back the new device.
        debugPrint('history: $e');
      }
    }
    return _client.rpc<String>('create_device_link_code');
  }, (CloudResult _) => null);

  /// Uploads the older entries of [spaceId] again, for a member or a device
  /// that missed them.
  Future<CloudResult> syncAgain(String spaceId) => _cloud(() async {
    await _resendHistory(spaceId);
    return CloudResult.done;
  }, (CloudResult result) => result);

  Future<void> _resendHistory(String spaceId) async {
    try {
      await _worker.resendHistory(spaceId);
    } finally {
      await _postActivity();
    }
  }

  /// Waits for someone to claim this device's code; null when nobody does in
  /// time or the network dropped.
  Future<LinkClaim?> waitForClaim({required bool Function() keepGoing}) async {
    try {
      return await DeviceLink.waitForClaim(_client, keepGoing: keepGoing);
    } on Exception {
      return null;
    }
  }

  /// Allowing adds the claiming device to the account and seals the Recovery
  /// Key to it. False when the answer came too late or the network dropped.
  Future<bool> answerClaim(LinkClaim claim, {required bool allow}) async {
    try {
      return await DeviceLink.answer(
        _client,
        claim,
        allow: allow,
        recoveryKey: await ref.read(keyManagerProvider).storedRecoveryKey(),
      );
    } on Exception {
      return false;
    }
  }

  /// Claims [code] and waits for the other device to allow it. The Recovery
  /// Key is null when that device has none.
  Future<({JoinResult result, String? recoveryKey})> join(
    String code, {
    required bool Function() keepGoing,
    VoidCallback? onClaimed,
  }) async {
    ({JoinResult result, String? recoveryKey}) failed(JoinResult result) =>
        (result: result, recoveryKey: null);
    if (ref.read(offlineModeProvider)) return failed(JoinResult.offlineMode);
    try {
      final SimpleKeyPair pair = await DeviceLink.newKeyPair();
      if (!await _identity.claim(code, await DeviceLink.publicKeyOf(pair))) {
        return failed(JoinResult.wrongCode);
      }
      onClaimed?.call();
      final LinkAnswer? answer = await DeviceLink.awaitAnswer(
        _client,
        pair,
        keepGoing: keepGoing,
      );
      if (answer == null) return failed(JoinResult.notAnswered);
      if (!answer.allowed) return failed(JoinResult.refused);
      // The account's user id first: cloud use under another one is refused.
      final LocalSettings settings = ref.read(localSettingsProvider);
      await ref
          .read(repositoriesProvider)
          .spaces
          .changeOwner(from: settings.userId, to: answer.userId!);
      await settings.adoptUserId(answer.userId!);
      await settings.setJoinedAccount();
      await _identity.joined();
      ref.invalidate(userIdProvider);
      return (result: JoinResult.joined, recoveryKey: answer.recoveryKey);
    } on PostgrestException catch (e) {
      return failed(
        e.message == 'too_many_attempts'
            ? JoinResult.tooManyAttempts
            : JoinResult.noNetwork,
      );
    } on Exception {
      return failed(JoinResult.noNetwork);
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
    } on Exception {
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

  /// Makes the name visible to people who share a Space with this user.
  Future<void> _uploadProfile() async {
    final String? name = ref.read(nameProvider)?.trim();
    final LocalSettings settings = ref.read(localSettingsProvider);
    // Not again at every start: another device may have changed it since.
    if (name == null || name.isEmpty || name == settings.uploadedName) return;
    await _client.from('user_profiles').upsert(<String, String>{
      'user_id': ref.read(userIdProvider),
      'nickname': name,
      'client_edited_at': DateTime.now().toUtc().toIso8601String(),
    });
    await settings.setUploadedName(name);
  }

  /// A 15-minute code for joining [spaceId]; null with [full] when there is
  /// no room, or with a failure result.
  Future<({CloudResult result, String? code, bool full})> createInvite(
    String spaceId,
  ) => _cloud(() async {
    await _uploadProfile();
    await _resendHistory(spaceId);
    try {
      final String code = await _client.rpc<String>(
        'create_space_invite',
        params: <String, String>{'p_space_id': spaceId},
      );
      return (result: CloudResult.done, code: code, full: false);
    } on PostgrestException catch (e) {
      if (e.message != 'space_full') rethrow;
      return (result: CloudResult.done, code: null, full: true);
    }
  }, (CloudResult result) => (result: result, code: null, full: false));

  /// Drops the unused code before anyone joins with it.
  Future<bool> revokeInvites(String spaceId) => _online(
    () => _client.from('space_invites').delete().eq('space_id', spaceId),
  );

  /// Joins someone else's Space and brings it here. Returns its id.
  Future<({JoinResult result, String? spaceId})> joinSpace(String code) async {
    final ({JoinResult result, String? spaceId}) joined = await _cloud(
      () async {
        await _uploadProfile();
        try {
          final String? spaceId = await _client.rpc<String?>(
            'join_space_by_token',
            params: <String, String>{'p_code': code.trim()},
          );
          return (
            result: spaceId == null ? JoinResult.wrongCode : JoinResult.joined,
            spaceId: spaceId,
          );
        } on PostgrestException catch (e) {
          return (
            result: switch (e.message) {
              'too_many_attempts' => JoinResult.tooManyAttempts,
              'space_full' => JoinResult.spaceFull,
              _ => JoinResult.noNetwork,
            },
            spaceId: null,
          );
        }
      },
      (CloudResult result) => (
        result: switch (result) {
          CloudResult.offlineMode => JoinResult.offlineMode,
          CloudResult.unlinked => JoinResult.unlinked,
          _ => JoinResult.noNetwork,
        },
        spaceId: null,
      ),
    );
    if (joined.result == JoinResult.joined) await syncNow();
    return joined;
  }

  /// Everyone in [spaceId], the owner first.
  Future<({CloudResult result, List<Member> members})> members(
    String spaceId,
  ) => _cloud(() async {
    final Map<String, dynamic> space = await _client
        .from('spaces')
        .select('owner_id')
        .eq('id', spaceId)
        .single();
    final List<Map<String, dynamic>> rows = await _client
        .from('space_members')
        .select('user_id')
        .eq('space_id', spaceId)
        .order('joined_at');
    final List<String> ids = <String>[
      for (final Map<String, dynamic> r in rows) r['user_id'] as String,
    ];
    final Map<String, DateTime?> seen = await _lastSeen(spaceId);
    final Map<String, String> names = await _publicNames(ids);
    final String me = ref.read(userIdProvider);
    final String ownerId = space['owner_id'] as String;
    Member member(String id) => (
      userId: id,
      name: names[id],
      owner: id == ownerId,
      me: id == me,
      lastSeen: seen[id],
    );
    return (
      result: CloudResult.done,
      members: <Member>[
        if (ids.contains(ownerId)) member(ownerId),
        for (final String id in ids)
          if (id != ownerId) member(id),
      ],
    );
  }, (CloudResult result) => (result: result, members: const <Member>[]));

  /// This user's private labels in [spaceId], by member. Pending local edits
  /// go up first; the later edit wins.
  Future<Map<String, MemberLabel>> labels(String spaceId) => _serial(() async {
    final String me = ref.read(userIdProvider);
    if (await _signIn() == CloudResult.done) {
      try {
        Future<List<MemberLocalLabel>> unsent() =>
            (_db.select(_db.memberLocalLabels)..where(
                  ($MemberLocalLabelsTable t) =>
                      t.spaceId.equals(spaceId) &
                      t.syncStatus.equalsValue(SyncStatus.pending),
                ))
                .get();
        final List<MemberLocalLabel> pending = await unsent();
        for (final MemberLocalLabel l in pending) {
          await _client.from('member_local_labels').upsert(_labelRow(l));
        }
        final List<Map<String, dynamic>> remote = await _client
            .from('member_local_labels')
            .select()
            .eq('space_id', spaceId)
            .eq('viewer_user_id', me);
        await _db.transaction(() async {
          // Edited here during the upload: goes up with the next call.
          final Set<String> newer = <String>{
            for (final MemberLocalLabel l in await unsent())
              if (!pending.contains(l)) l.targetUserId,
          };
          for (final Map<String, dynamic> r in remote) {
            final String target = r['target_user_id'] as String;
            if (newer.contains(target)) continue;
            await _db
                .into(_db.memberLocalLabels)
                .insert(
                  MemberLocalLabelsCompanion.insert(
                    spaceId: spaceId,
                    viewerUserId: me,
                    targetUserId: target,
                    localName: Value<String?>(r['local_name'] as String?),
                    localRole: Value<String?>(r['local_role'] as String?),
                    clientEditedAt: DateTime.parse(
                      r['client_edited_at'] as String,
                    ),
                    syncStatus: const Value<SyncStatus>(SyncStatus.synced),
                  ),
                  mode: InsertMode.insertOrReplace,
                );
          }
        });
      } on Exception catch (e) {
        debugPrint('labels: $e');
      }
    }
    final List<MemberLocalLabel> rows =
        await (_db.select(_db.memberLocalLabels)..where(
              ($MemberLocalLabelsTable t) =>
                  t.spaceId.equals(spaceId) & t.viewerUserId.equals(me),
            ))
            .get();
    return <String, MemberLabel>{
      for (final MemberLocalLabel l in rows)
        l.targetUserId: (name: l.localName, role: l.localRole),
    };
  });

  /// Saved here at once; uploaded when the cloud is reachable.
  Future<void> setLabel(
    String spaceId,
    String targetUserId,
    MemberLabel label,
  ) async {
    String? clean(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
    final MemberLocalLabelsCompanion row = MemberLocalLabelsCompanion.insert(
      spaceId: spaceId,
      viewerUserId: ref.read(userIdProvider),
      targetUserId: targetUserId,
      localName: Value<String?>(clean(label.name)),
      localRole: Value<String?>(clean(label.role)),
      clientEditedAt: DateTime.now().toUtc(),
      syncStatus: const Value<SyncStatus>(SyncStatus.pending),
    );
    await _db
        .into(_db.memberLocalLabels)
        .insert(row, mode: InsertMode.insertOrReplace);
    await labels(spaceId);
  }

  static Map<String, Object?> _labelRow(MemberLocalLabel l) =>
      <String, Object?>{
        'space_id': l.spaceId,
        'viewer_user_id': l.viewerUserId,
        'target_user_id': l.targetUserId,
        'local_name': l.localName,
        'local_role': l.localRole,
        'client_edited_at': l.clientEditedAt.toUtc().toIso8601String(),
      };

  Future<bool> removeMember(String spaceId, String userId) => _online(
    () => _client.rpc<void>(
      'remove_member',
      params: <String, String>{'p_space_id': spaceId, 'p_user_id': userId},
    ),
  );

  /// The new owner arrives here with the next sync.
  Future<bool> transferOwnership(String spaceId, String userId) async {
    final bool done = await _online(
      () => _client.rpc<void>(
        'transfer_ownership',
        params: <String, String>{'p_space_id': spaceId, 'p_user_id': userId},
      ),
    );
    if (done) await syncNow();
    return done;
  }

  /// Leaves someone else's Space; its copy here goes too.
  Future<bool> leaveSpace(String spaceId) => _cloud(() async {
    await _client.rpc<void>(
      'leave_space',
      params: <String, String>{'p_space_id': spaceId},
    );
    await ref.read(repositoriesProvider).spaces.deleteForever(spaceId);
    return true;
  }, (CloudResult _) => false);

  /// This account's devices, most recently seen first. A list without this
  /// device means that it has been unlinked.
  Future<({CloudResult result, List<LinkedDevice> devices})> devices() =>
      _cloud(
        () async {
          final String mine = await _identity.deviceId();
          final List<Map<String, dynamic>> rows = await _client
              .from('user_devices')
              .select('device_id, display_name, last_seen')
              .order('last_seen');
          final List<LinkedDevice> devices = <LinkedDevice>[
            for (final Map<String, dynamic> r in rows.reversed)
              (
                id: r['device_id'] as String,
                name: r['display_name'] as String?,
                lastSeen: DateTime.parse(r['last_seen'] as String),
                current: r['device_id'] == mine,
              ),
          ];
          if (!devices.any((LinkedDevice d) => d.current)) {
            await _unlinked();
            return (
              result: CloudResult.unlinked,
              devices: const <LinkedDevice>[],
            );
          }
          return (result: CloudResult.done, devices: devices);
        },
        (CloudResult result) =>
            (result: result, devices: const <LinkedDevice>[]),
      );

  Future<bool> renameDevice(String deviceId, String name) => _online(
    () => _client
        .from('user_devices')
        .update(<String, String>{'display_name': name})
        .eq('device_id', deviceId),
  );

  Future<bool> unlinkDevice(String deviceId) => _online(
    () => _client.rpc<void>(
      'unlink_device',
      params: <String, String>{'p_device_id': deviceId},
    ),
  );

  Future<bool> unlinkOtherDevices() =>
      _online(() => _client.rpc<void>('unlink_other_devices'));

  /// False with no network or no cloud access.
  Future<bool> _online(Future<void> Function() call) => _cloud(() async {
    await call();
    return true;
  }, (CloudResult _) => false);

  /// [run] once signed in, in turn with every other cloud call. [failed]
  /// answers for a failed sign-in, and for [run] throwing as no network.
  Future<T> _cloud<T>(
    Future<T> Function() run,
    T Function(CloudResult result) failed,
  ) => _serial(() async {
    final CloudResult signedIn = await _signIn();
    if (signedIn != CloudResult.done) return failed(signedIn);
    try {
      return await run();
    } on Exception catch (e) {
      debugPrint('cloud: $e');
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

  Future<CloudResult> _removeFromServer(String spaceId) async {
    final CloudResult signedIn = await _signIn();
    if (signedIn != CloudResult.done) return signedIn;
    try {
      await _client.from('spaces').delete().eq('id', spaceId);
    } on Exception {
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
      if (await _usesCloud()) await _unlinked();
      return CloudResult.unlinked;
    } on Exception {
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

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/sync/sync_controller.dart';
import 'package:supabase/supabase.dart';

typedef Member = ({
  String userId,
  String? name,
  bool owner,
  bool me,

  /// Latest sync from any of their devices.
  DateTime? lastSeen,
});

/// What this user calls another member; visible to no one else.
typedef MemberLabel = ({String? name, String? role});

/// The people of a cloud Space: inviting, joining, leaving and private labels.
class MemberActions extends Notifier<void> {
  @override
  void build() {}

  SyncController get _sync => ref.read(syncProvider.notifier);
  AppDatabase get _db => ref.read(databaseProvider);

  /// A 15-minute code for joining [spaceId]; null with [full] when there is
  /// no room, or with a failure result.
  Future<({CloudResult result, String? code, bool full})> createInvite(
    String spaceId,
  ) {
    final SyncController sync = _sync;
    return sync.runSignedIn((SupabaseClient client) async {
      await sync.uploadProfile();
      await sync.resendHistory(spaceId);
      try {
        final String code = await client.rpc<String>(
          'create_space_invite',
          params: <String, String>{'p_space_id': spaceId},
        );
        return (result: CloudResult.done, code: code, full: false);
      } on PostgrestException catch (e) {
        if (e.message != 'space_full') rethrow;
        return (result: CloudResult.done, code: null, full: true);
      }
    }, (CloudResult result) => (result: result, code: null, full: false));
  }

  /// Drops the unused code before anyone joins with it.
  Future<bool> revokeInvites(String spaceId) => _sync.trySignedIn(
    (SupabaseClient client) =>
        client.from('space_invites').delete().eq('space_id', spaceId),
  );

  /// Joins someone else's Space and brings it here. Returns its id.
  Future<({JoinResult result, String? spaceId})> joinSpace(String code) async {
    final SyncController sync = _sync;
    final ({JoinResult result, String? spaceId}) joined = await sync
        .runSignedIn(
          (SupabaseClient client) async {
            await sync.uploadProfile();
            try {
              final String? spaceId = await client.rpc<String?>(
                'join_space_by_token',
                params: <String, String>{'p_code': code.trim()},
              );
              return (
                result: spaceId == null
                    ? JoinResult.wrongCode
                    : JoinResult.joined,
                spaceId: spaceId,
              );
            } on PostgrestException catch (e) {
              logFailure('join a Space', e);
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
    if (joined.result == JoinResult.joined) await sync.syncNow();
    return joined;
  }

  /// Everyone in [spaceId], the owner first.
  Future<({CloudResult result, List<Member> members})> members(String spaceId) {
    final SyncController sync = _sync;
    return sync.runSignedIn((SupabaseClient client) async {
      final Map<String, dynamic> space = await client
          .from('spaces')
          .select('owner_id')
          .eq('id', spaceId)
          .single();
      final List<Map<String, dynamic>> rows = await client
          .from('space_members')
          .select('user_id')
          .eq('space_id', spaceId)
          .order('joined_at');
      final List<String> ids = <String>[
        for (final Map<String, dynamic> r in rows) r['user_id'] as String,
      ];
      final Map<String, DateTime?> seen = await sync.lastSeen(spaceId);
      final Map<String, String> names = await sync.publicNames(ids);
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
  }

  /// This user's private labels in [spaceId], by member. Pending local edits
  /// go up first; the later edit wins.
  Future<Map<String, MemberLabel>> labels(String spaceId) async {
    final String me = ref.read(userIdProvider);
    final SyncController sync = _sync;
    await sync.runSignedIn((SupabaseClient client) async {
      try {
        await _syncLabels(client, spaceId: spaceId, me: me);
      } on Exception catch (e) {
        logFailure('sync the names given to members', e);
      }
    }, (CloudResult _) {});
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
  }

  Future<void> _syncLabels(
    SupabaseClient client, {
    required String spaceId,
    required String me,
  }) async {
    Future<List<MemberLocalLabel>> unsent() =>
        (_db.select(_db.memberLocalLabels)..where(
              ($MemberLocalLabelsTable t) =>
                  t.spaceId.equals(spaceId) &
                  t.syncStatus.equalsValue(SyncStatus.pending),
            ))
            .get();
    final List<MemberLocalLabel> pending = await unsent();
    for (final MemberLocalLabel l in pending) {
      await client.from('member_local_labels').upsert(_labelRow(l));
    }
    final List<Map<String, dynamic>> remote = await client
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
                clientEditedAt: DateTime.parse(r['client_edited_at'] as String),
                syncStatus: const Value<SyncStatus>(SyncStatus.synced),
              ),
              mode: InsertMode.insertOrReplace,
            );
      }
    });
  }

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

  Future<bool> removeMember(String spaceId, String userId) => _sync.trySignedIn(
    (SupabaseClient client) => client.rpc<void>(
      'remove_member',
      params: <String, String>{'p_space_id': spaceId, 'p_user_id': userId},
    ),
  );

  /// The new owner arrives here with the next sync.
  Future<bool> transferOwnership(String spaceId, String userId) async {
    final SyncController sync = _sync;
    final bool done = await sync.trySignedIn(
      (SupabaseClient client) => client.rpc<void>(
        'transfer_ownership',
        params: <String, String>{'p_space_id': spaceId, 'p_user_id': userId},
      ),
    );
    if (done) await sync.syncNow();
    return done;
  }

  /// Leaves someone else's Space; its copy here goes too.
  Future<bool> leaveSpace(String spaceId) =>
      _sync.trySignedIn((SupabaseClient client) async {
        await client.rpc<void>(
          'leave_space',
          params: <String, String>{'p_space_id': spaceId},
        );
        await ref.read(repositoriesProvider).spaces.deleteForever(spaceId);
      });
}

final NotifierProvider<MemberActions, void> memberActionsProvider =
    NotifierProvider<MemberActions, void>(MemberActions.new);

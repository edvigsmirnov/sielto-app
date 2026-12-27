import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/sync/cloud_identity.dart';
import 'package:sielto/core/sync/device_link.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/sync/sync_controller.dart';
import 'package:supabase/supabase.dart';

typedef LinkedDevice = ({
  String id,
  String? name,
  DateTime lastSeen,
  bool current,
});

/// The devices of this account, and linking another one.
class DeviceActions extends Notifier<void> {
  @override
  void build() {}

  SyncController get _sync => ref.read(syncProvider.notifier);

  /// A one-time code for a new device; null with no network.
  Future<String?> newLinkCode() {
    final SyncController sync = _sync;
    return sync.runSignedIn((SupabaseClient client) async {
      await sync.resendAllHistory();
      return client.rpc<String>('create_device_link_code');
    }, (CloudResult _) => null);
  }

  /// Waits for someone to claim this device's code; null when nobody does in
  /// time or the network dropped.
  Future<LinkClaim?> waitForClaim({required bool Function() keepGoing}) async {
    try {
      return await _sync.runOutsideQueue(
        (SupabaseClient client, _) =>
            DeviceLink.waitForClaim(client, keepGoing: keepGoing),
      );
    } on Exception catch (e) {
      logFailure('wait for a new device', e);
      return null;
    }
  }

  /// Allowing adds the claiming device to the account and seals the Recovery
  /// Key to it. False when the answer came too late or the network dropped.
  Future<bool> answerClaim(LinkClaim claim, {required bool allow}) async {
    try {
      final String? recoveryKey = await ref
          .read(keyManagerProvider)
          .storedRecoveryKey();
      return await _sync.runOutsideQueue(
        (SupabaseClient client, _) => DeviceLink.answer(
          client,
          claim,
          allow: allow,
          recoveryKey: recoveryKey,
        ),
      );
    } on Exception catch (e) {
      logFailure('answer a new device', e);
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
      return await _sync.runOutsideQueue((
        SupabaseClient client,
        CloudIdentity identity,
      ) async {
        final SimpleKeyPair pair = await DeviceLink.newKeyPair();
        if (!await identity.claim(code, await DeviceLink.publicKeyOf(pair))) {
          return failed(JoinResult.wrongCode);
        }
        onClaimed?.call();
        final LinkAnswer? answer = await DeviceLink.awaitAnswer(
          client,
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
        await identity.joined();
        ref.invalidate(userIdProvider);
        return (result: JoinResult.joined, recoveryKey: answer.recoveryKey);
      });
    } on PostgrestException catch (e) {
      logFailure('link this device', e);
      return failed(
        e.message == 'too_many_attempts'
            ? JoinResult.tooManyAttempts
            : JoinResult.noNetwork,
      );
    } on Exception catch (e) {
      logFailure('link this device', e);
      return failed(JoinResult.noNetwork);
    }
  }

  /// This account's devices, most recently seen first. A list without this
  /// device means that it has been unlinked.
  Future<({CloudResult result, List<LinkedDevice> devices})> devices() {
    final SyncController sync = _sync;
    return sync.runSignedIn(
      (SupabaseClient client) async {
        final String mine = await sync.deviceId();
        final List<Map<String, dynamic>> rows = await client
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
          await sync.endLink();
          return (
            result: CloudResult.unlinked,
            devices: const <LinkedDevice>[],
          );
        }
        return (result: CloudResult.done, devices: devices);
      },
      (CloudResult result) => (result: result, devices: const <LinkedDevice>[]),
    );
  }

  Future<bool> rename(String deviceId, String name) => _sync.trySignedIn(
    (SupabaseClient client) => client
        .from('user_devices')
        .update(<String, String>{'display_name': name})
        .eq('device_id', deviceId),
  );

  Future<bool> unlink(String deviceId) => _sync.trySignedIn(
    (SupabaseClient client) => client.rpc<void>(
      'unlink_device',
      params: <String, String>{'p_device_id': deviceId},
    ),
  );

  Future<bool> unlinkOthers() => _sync.trySignedIn(
    (SupabaseClient client) => client.rpc<void>('unlink_other_devices'),
  );
}

final NotifierProvider<DeviceActions, void> deviceActionsProvider =
    NotifierProvider<DeviceActions, void>(DeviceActions.new);

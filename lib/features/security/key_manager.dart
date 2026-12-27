import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/core/crypto/envelope.dart';
import 'package:sielto/core/crypto/key_store.dart';

/// Overridden at startup alongside the database.
final Provider<DatabaseKeyManager> keyManagerProvider =
    Provider<DatabaseKeyManager>(
      (Ref ref) => throw StateError('keyManagerProvider was not overridden'),
    );

class RecoveryKeyController extends Notifier<bool> {
  @override
  bool build() => ref.watch(keyManagerProvider).hasRecoveryKey;

  /// Replaces an earlier key without asking for it.
  Future<void> set(String recoveryKey) async {
    await ref.read(keyManagerProvider).setRecoveryKey(recoveryKey);
    state = true;
  }

  /// Throws [EnvelopeException] when [current] is wrong.
  Future<void> change(String current, String next) =>
      ref.read(keyManagerProvider).changeRecoveryKey(current, next);
}

/// Whether envelope B exists on this device.
final NotifierProvider<RecoveryKeyController, bool> recoveryKeySetProvider =
    NotifierProvider<RecoveryKeyController, bool>(RecoveryKeyController.new);

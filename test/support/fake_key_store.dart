import 'dart:typed_data';

import 'package:sielto/core/crypto/key_store.dart';

/// Holds [recoveryKey] and no database key; writes change nothing.
class FakeKeyStore extends WrappingKeyStore {
  static const String recoveryKey = 'correct horse';

  @override
  Future<Uint8List?> read() async => null;
  @override
  Future<void> write(Uint8List key) async {}
  @override
  Future<String?> readRecoveryKey() async => recoveryKey;
  @override
  Future<void> writeRecoveryKey(String recoveryKey) async {}
  @override
  Future<void> delete() async {}
}

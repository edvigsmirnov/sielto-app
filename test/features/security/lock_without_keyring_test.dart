import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/key_manager.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  for (final (String guard, WrappingKeyStore store, bool locked)
      in <(String, WrappingKeyStore, bool)>[
        ('a keyring', const SecureStorageKeyStore(), true),
        (
          'a password at the start',
          PassphraseKeyStore(
            directory: Directory.systemTemp,
            passphrase: 'hunter22',
          ),
          false,
        ),
      ]) {
    test('with $guard the app lock is ${locked ? 'on' : 'off'}', () async {
      final LocalSettings settings = await freshSettings();
      await settings.setAppLockEnabled(value: true);
      final ProviderContainer container = ProviderContainer(
        overrides: [
          localSettingsProvider.overrideWithValue(settings),
          keyManagerProvider.overrideWithValue(
            DatabaseKeyManager(
              directory: Directory.systemTemp,
              keyStore: store,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(appLockProvider), locked);
    });
  }
}

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/features/backup/drive.dart';
import 'package:sielto/features/security/recovery_key.dart';

class _KeyStore extends WrappingKeyStore {
  @override
  Future<Uint8List?> read() async => null;
  @override
  Future<void> write(Uint8List key) async {}
  @override
  Future<String?> readRecoveryKey() async => 'correct horse';
  @override
  Future<void> writeRecoveryKey(String recoveryKey) async {}
  @override
  Future<void> delete() async {}
}

/// A keyring that can be read but takes no new entries.
class _ReadOnlyKeyring extends MapView<String, String> {
  _ReadOnlyKeyring(super.entries);

  @override
  void operator []=(String key, String value) =>
      throw PlatformException(code: 'locked');
}

/// Drive backups with a stored desktop sign-in.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    SpaceClock.initialize();
    Kdf.cheap = true;
  });
  tearDownAll(() => Kdf.cheap = false);

  Future<ProviderContainer> signedIn({
    bool expired = false,
    bool readOnlyKeyring = false,
  }) async {
    final DateTime now = DateTime.now().toUtc();
    final Map<String, String> keyring = <String, String>{
      'drive_credentials': jsonEncode(
        AccessCredentials(
          AccessToken(
            'Bearer',
            't',
            now.add(Duration(hours: expired ? -1 : 1)),
          ),
          'refresh',
          const <String>[],
        ).toJson(),
      ),
    };
    FlutterSecureStorage.setMockInitialValues(
      readOnlyKeyring ? _ReadOnlyKeyring(keyring) : keyring,
    );
    // A refused sign-in stays in memory.
    addTearDown(const DriveAuth().disconnect);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'drive_email': 'edvig@example.com',
      // A backup just made keeps the daily one away.
      'drive_last_backup': now.toIso8601String(),
    });
    final AppDatabase db = inMemoryDatabase();
    addTearDown(db.close);
    final ProviderContainer container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localSettingsProvider.overrideWithValue(await LocalSettings.load()),
        keyManagerProvider.overrideWithValue(
          DatabaseKeyManager(
            directory: Directory.systemTemp,
            keyStore: _KeyStore(),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('two backups started together upload once', () async {
    int uploads = 0;
    final List<bool> results = await http.runWithClient(
      () async {
        final DriveController drive = (await signedIn()).read(
          driveProvider.notifier,
        );
        return Future.wait(<Future<bool>>[
          drive.backUp(interactive: false),
          drive.backUp(interactive: false),
        ]);
      },
      () => MockClient((http.Request request) async {
        if (request.method == 'POST') uploads++;
        return http.Response('{"files":[]}', 200);
      }),
    );

    expect(results, <bool>[true, false]);
    expect(uploads, 1);
  });

  for (final (String name, bool expired, int status) in <(String, bool, int)>[
    ('a refused upload', false, 403),
    ('a withdrawn sign-in', true, 400),
  ]) {
    test('$name shows until a backup gets through', () async {
      int answer = status;
      late DriveState refused;
      late DriveState done;
      await http.runWithClient(
        () async {
          final ProviderContainer container = await signedIn(expired: expired);
          final DriveController drive = container.read(driveProvider.notifier);
          await drive.backUp(interactive: false);
          refused = container.read(driveProvider);
          answer = 200;
          await drive.backUp(interactive: false);
          done = container.read(driveProvider);
        },
        () => MockClient(
          (http.Request request) async => http.Response(
            '{"files":[],"access_token":"t","token_type":"Bearer",'
            '"expires_in":3600}',
            answer,
            headers: <String, String>{'content-type': 'application/json'},
          ),
        ),
      );

      expect((refused.failed, refused.busy), (true, false));
      expect((done.failed, done.busy), (false, false));
    });
  }

  group('a renewed sign-in the keyring refuses to store', () {
    late int renewals;

    MockClient google() => MockClient((http.Request request) async {
      if (request.url.path.endsWith('/token')) renewals++;
      return http.Response(
        '{"files":[],"access_token":"new","token_type":"Bearer",'
        '"expires_in":3600}',
        200,
        headers: <String, String>{'content-type': 'application/json'},
      );
    });

    setUp(() => renewals = 0);

    test('serves later backups', () async {
      final List<bool> backups = await http.runWithClient(() async {
        final DriveController drive = (await signedIn(
          expired: true,
          readOnlyKeyring: true,
        )).read(driveProvider.notifier);
        return <bool>[
          await drive.backUp(interactive: false),
          await drive.backUp(interactive: false),
        ];
      }, google);

      expect(backups, <bool>[true, true]);
      expect(renewals, 1);
    });

    test('is gone after Drive backup is turned off', () async {
      final http.Client? client = await http.runWithClient(() async {
        final DriveController drive = (await signedIn(
          expired: true,
          readOnlyKeyring: true,
        )).read(driveProvider.notifier);
        await drive.backUp(interactive: false);
        await drive.disconnect();
        return const DriveAuth().client(interactive: false);
      }, google);

      expect(renewals, 1);
      expect(client, isNull);
    });
  });
}

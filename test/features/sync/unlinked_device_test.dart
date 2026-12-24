import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/sync/sync_controller.dart';

import '../../support/test_app.dart';

const Map<String, String> _json = <String, String>{
  'content-type': 'application/json',
};

/// A signed-in anonymous user, as the auth server answers.
String _session() {
  final int expiresAt =
      DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
      1000;
  String part(Map<String, Object> claims) =>
      base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');
  return jsonEncode(<String, Object>{
    'access_token':
        '${part(<String, Object>{'alg': 'HS256'})}.'
        '${part(<String, Object>{'sub': 'u', 'exp': expiresAt})}.c2ln',
    'token_type': 'bearer',
    'expires_in': 3600,
    'expires_at': expiresAt,
    'refresh_token': 'r',
    'user': <String, Object>{
      'id': 'u',
      'aud': 'authenticated',
      'role': 'authenticated',
      'created_at': '2026-12-01T00:00:00Z',
      'app_metadata': <String, Object>{},
      'user_metadata': <String, Object>{},
    },
  });
}

/// The device list of a device whose sign-in still counts on the server.
void main() {
  setUpAll(initializeTestApp);

  for (final (String name, bool listsThisDevice, CloudResult result)
      in <(String, bool, CloudResult)>[
        ('with this device means linked', true, CloudResult.done),
        ('without this device means unlinked', false, CloudResult.unlinked),
      ]) {
    test('a device list $name', () async {
      String deviceId = '';
      final AppDatabase db = inMemoryDatabase();
      addTearDown(db.close);
      // A device without Spaces would start over as a fresh install.
      await SpaceRepository(
        db: db,
        clock: SpaceClock(timezone: 'UTC'),
      ).create(
        title: 'Mine',
        spaceType: SpaceType.personal,
        budgetMode: BudgetMode.flow,
        ownerId: 'owner',
        timezone: 'UTC',
        currencyCode: 'EUR',
        storageMode: StorageMode.local,
      );

      final (CloudResult, bool) seen = await http.runWithClient(
        () async {
          final ProviderContainer container = ProviderContainer(
            overrides: [
              databaseProvider.overrideWithValue(db),
              localSettingsProvider.overrideWithValue(await freshSettings()),
            ],
          );
          addTearDown(container.dispose);
          final CloudResult answer =
              (await container.read(syncProvider.notifier).devices()).result;
          return (answer, container.read(syncProvider).unlinked);
        },
        () => MockClient((http.Request request) async {
          final String path = request.url.path;
          if (path.endsWith('/signup')) {
            return http.Response(_session(), 200, headers: _json);
          }
          if (path.endsWith('/register_new_user')) {
            deviceId =
                (jsonDecode(request.body)
                        as Map<String, dynamic>)['p_device_id']
                    as String;
            return http.Response('', 204, request: request);
          }
          if (path.endsWith('/user_devices')) {
            return http.Response(
              jsonEncode(<Map<String, String?>>[
                if (listsThisDevice)
                  <String, String?>{
                    'device_id': deviceId,
                    'display_name': null,
                    'last_seen': '2026-12-01T00:00:00Z',
                  },
              ]),
              200,
              headers: _json,
              request: request,
            );
          }
          return http.Response('', 204, request: request);
        }),
      );

      expect(seen, (result, !listsThisDevice));
    });
  }
}

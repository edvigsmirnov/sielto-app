import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/devices/device_actions.dart';
import 'package:sielto/features/members/member_actions.dart';
import 'package:sielto/features/sync/sync_controller.dart';

import '../../support/test_app.dart';

const Map<String, String> _json = <String, String>{
  'content-type': 'application/json',
};

/// A signed-in anonymous user, as the auth server answers.
String _session({Duration validFor = const Duration(hours: 1)}) {
  final int expiresAt =
      DateTime.now().add(validFor).millisecondsSinceEpoch ~/ 1000;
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

http.Response _answer(http.Request request, Object? body, {int status = 200}) =>
    http.Response(jsonEncode(body), status, headers: _json, request: request);

/// Runs [body] with the app's providers against a server that signs everyone
/// in and answers the other calls with [server], or with nothing for null.
Future<T> _withServer<T>(
  AppDatabase db,
  LocalSettings settings, {
  required http.Response? Function(String call, http.Request request) server,
  required Future<T> Function(ProviderContainer container) body,
}) => http.runWithClient(
  () async {
    final ProviderContainer container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localSettingsProvider.overrideWithValue(settings),
      ],
    );
    addTearDown(container.dispose);
    return body(container);
  },
  () => MockClient((http.Request request) async {
    final String call = request.url.pathSegments.last;
    if (call == 'signup') {
      return http.Response(_session(), 200, headers: _json);
    }
    return server(call, request) ?? http.Response('', 204, request: request);
  }),
);

/// What a device does once the server no longer knows it.
void main() {
  late AppDatabase db;
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
  });

  tearDown(() => db.close());

  Future<Space> createSpace(StorageMode storage) =>
      SpaceRepository(
        db: db,
        clock: SpaceClock(timezone: 'UTC'),
      ).create(
        title: storage.name,
        spaceType: SpaceType.personal,
        budgetMode: BudgetMode.flow,
        ownerId: settings.userId,
        timezone: 'UTC',
        currencyCode: 'EUR',
        storageMode: storage,
      );

  for (final (String name, bool listsThisDevice, CloudResult result)
      in <(String, bool, CloudResult)>[
        ('with this device means linked', true, CloudResult.done),
        ('without this device means unlinked', false, CloudResult.unlinked),
      ]) {
    test('a device list $name', () async {
      String deviceId = '';
      // A device without Spaces would start over as a fresh install.
      await createSpace(StorageMode.local);

      final (CloudResult, bool) seen = await _withServer(
        db,
        settings,
        server: (String call, http.Request request) {
          switch (call) {
            case 'register_new_user':
              deviceId =
                  (jsonDecode(request.body)
                          as Map<String, dynamic>)['p_device_id']
                      as String;
            case 'user_devices':
              return _answer(request, <Map<String, String?>>[
                if (listsThisDevice)
                  <String, String?>{
                    'device_id': deviceId,
                    'display_name': null,
                    'last_seen': '2026-12-01T00:00:00Z',
                  },
              ]);
          }
          return null;
        },
        body: (ProviderContainer container) async => (
          (await container.read(deviceActionsProvider.notifier).devices())
              .result,
          container.read(syncProvider).unlinked,
        ),
      );

      expect(seen, (result, !listsThisDevice));
    });
  }

  test(
    'a refused sign-in removes the cloud Spaces before the answer, but keeps '
    'one that never reached the cloud',
    () async {
      final Space local = await createSpace(StorageMode.local);
      final Space neverUploaded = await createSpace(StorageMode.cloud);
      final Space cloud = await createSpace(StorageMode.cloud);
      await (db.update(
        db.spaces,
      )..where(($SpacesTable t) => t.id.equals(cloud.id))).write(
        SpacesCompanion(
          syncStatus: const Value<SyncStatus>(SyncStatus.synced),
          serverReceivedAt: Value<DateTime?>(DateTime.utc(2026, 12)),
        ),
      );

      final (CloudResult, Map<String, StorageMode>) seen = await _withServer(
        db,
        settings,
        server: (String call, http.Request request) => call == 'token'
            ? _answer(request, <String, Object>{
                'error_code': 'refresh_token_not_found',
                'msg': 'Invalid Refresh Token',
              }, status: 400)
            : null,
        body: (ProviderContainer container) async {
          final SyncController sync = container.read(syncProvider.notifier);
          // The sync at start finds no cloud use yet and stays out of the way.
          await sync.syncNow();
          await db
              .into(db.cloudIdentity)
              .insert(
                CloudIdentityData(
                  deviceId: 'device',
                  registered: true,
                  session: _session(validFor: const Duration(hours: -1)),
                ),
              );
          final CloudResult answer =
              (await container.read(deviceActionsProvider.notifier).devices())
                  .result;
          return (
            answer,
            <String, StorageMode>{
              for (final Space s in await db.select(db.spaces).get())
                s.id: s.storageMode,
            },
          );
        },
      );

      expect(seen.$1, CloudResult.unlinked);
      expect(seen.$2, <String, StorageMode>{
        local.id: StorageMode.local,
        neverUploaded.id: StorageMode.local,
      });
    },
  );

  test('a member keeps the name given on this device', () async {
    final Space space = await createSpace(StorageMode.local);

    final Map<String, MemberLabel> labels = await _withServer(
      db,
      settings,
      server: (String call, http.Request request) =>
          request.method == 'GET' ? _answer(request, <Object>[]) : null,
      body: (ProviderContainer container) async {
        final MemberActions members = container.read(
          memberActionsProvider.notifier,
        );
        await members.setLabel(space.id, 'tatiana', (
          name: ' Tatiana ',
          role: ' ',
        ));
        return members.labels(space.id);
      },
    );

    expect(labels, <String, MemberLabel>{
      'tatiana': (name: 'Tatiana', role: null),
    });
  });

  test('a member is reported as away after 90 days', () async {
    final Space space = await createSpace(StorageMode.cloud);
    String daysAgo(int days) =>
        DateTime.now().toUtc().subtract(Duration(days: days)).toIso8601String();
    Map<String, dynamic> uploaded = <String, dynamic>{};

    final List<RetentionNotice> notices = await _withServer(
      db,
      settings,
      server: (String call, http.Request request) {
        switch (call) {
          case 'register_new_user':
            return null;
          case 'touch_device':
            return _answer(request, true);
          case 'spaces' when request.method == 'POST':
            uploaded = <String, dynamic>{
              ...jsonDecode(request.body) as Map<String, dynamic>,
              'server_received_at': daysAgo(0),
            };
            return null;
          case 'spaces' when request.method == 'GET':
            return _answer(request, <Object>[uploaded]);
          case 'member_activity':
            return _answer(request, <Object>[
              <String, String>{'user_id': 'tatiana', 'last_seen': daysAgo(91)},
              <String, String>{'user_id': 'max', 'last_seen': daysAgo(89)},
            ]);
          case 'user_profiles' when request.method == 'GET':
            return _answer(request, <Object>[
              <String, String>{'user_id': 'tatiana', 'nickname': 'Tatiana'},
            ]);
        }
        return _answer(request, <Object>[]);
      },
      body: (ProviderContainer container) async {
        final SyncController sync = container.read(syncProvider.notifier);
        // Only a cloud action registers the device, and only a registered
        // device syncs.
        await sync.syncAgain(space.id);
        await sync.syncNow();
        return container.read(retentionNoticeProvider);
      },
    );

    expect(notices, <RetentionNotice>[
      (spaceId: space.id, spaceTitle: 'cloud', name: 'Tatiana'),
    ]);
  });

  test('a device linked to an account hands its own Spaces to it', () async {
    final Space own = await createSpace(StorageMode.local);

    final JoinResult result = await _withServer(
      db,
      settings,
      server: (String call, http.Request request) => switch (call) {
        'link_device_by_code' => _answer(request, true),
        'device_link_claim' => _answer(request, <Map<String, String?>>[
          <String, String?>{
            'status': 'allowed',
            'user_id': 'account',
            'encrypted_payload': null,
          },
        ]),
        _ => null,
      },
      body: (ProviderContainer container) async =>
          (await container
                  .read(deviceActionsProvider.notifier)
                  .join('ABCD2345', keepGoing: () => true))
              .result,
    );

    expect(result, JoinResult.joined);
    expect(settings.userId, 'account');
    final Space stored = await (db.select(
      db.spaces,
    )..where(($SpacesTable t) => t.id.equals(own.id))).getSingle();
    expect(stored.ownerId, 'account');
  });
}

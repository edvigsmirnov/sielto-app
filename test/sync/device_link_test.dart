import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/sync/cloud_identity.dart';
import 'package:sielto/core/sync/device_link.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:supabase/supabase.dart';
import 'package:uuid/uuid.dart';

import 'live_stack.dart';

void main() {
  final String? skip = liveSkip();

  setUpAll(() {
    SpaceClock.initialize();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  test('a sealed key opens only with the recipient key pair', () async {
    final SimpleKeyPair recipient = await DeviceLink.newKeyPair();
    final String sealed = await DeviceLink.seal(
      'ABCD-EFGH',
      await DeviceLink.publicKeyOf(recipient),
    );

    expect(await DeviceLink.open(sealed, recipient), 'ABCD-EFGH');
    await expectLater(
      DeviceLink.open(sealed, await DeviceLink.newKeyPair()),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('a refused device is sent no Recovery Key', () async {
    final List<Object?> bodies = <Object?>[];
    final SupabaseClient client = SupabaseClient(
      'https://example.invalid',
      'key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((http.Request request) async {
        bodies.add(jsonDecode(request.body));
        return http.Response(
          'true',
          200,
          headers: <String, String>{'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    addTearDown(client.dispose);
    final SimpleKeyPair pair = await DeviceLink.newKeyPair();

    await DeviceLink.answer(
      client,
      (
        id: 'link',
        publicKey: await DeviceLink.publicKeyOf(pair),
        name: 'Tablet',
      ),
      allow: false,
      recoveryKey: 'RK-1234',
    );

    expect(bodies, <Map<String, Object?>>[
      <String, Object?>{'p_link': 'link', 'p_allow': false, 'p_payload': null},
    ]);
  });

  test('a new device joins with a code, receives the Recovery Key and can be unlinked', () async {
    const SupabaseClient Function() client = liveClient;
    final String userId = const Uuid().v4();
    final AppDatabase a = inMemoryDatabase();
    final AppDatabase b = inMemoryDatabase();
    final SupabaseClient clientA = client();
    final SupabaseClient clientB = client();
    final CloudIdentity identityA = CloudIdentity(
      db: a,
      client: clientA,
      userId: userId,
    );
    final CloudIdentity identityB = CloudIdentity(
      db: b,
      client: clientB,
      userId: const Uuid().v4(),
      deviceName: Future<String?>.value('Tablet'),
    );
    addTearDown(() async {
      await identityA.dispose();
      await identityB.dispose();
      await a.close();
      await b.close();
    });

    await identityA.ensure();
    final String spaceId =
        (await SpaceRepository(
              db: a,
              clock: SpaceClock(timezone: 'UTC'),
            ).create(
              title: 'Home',
              spaceType: SpaceType.personal,
              budgetMode: BudgetMode.flow,
              ownerId: userId,
              timezone: 'UTC',
              currencyCode: 'EUR',
              storageMode: StorageMode.cloud,
            ))
            .id;
    await SyncWorker(db: a, client: clientA).syncAll();

    final String code = await clientA.rpc<String>('create_device_link_code');
    final SimpleKeyPair pair = await DeviceLink.newKeyPair();
    expect(await identityB.claim('WRONG234', 'x'), isFalse);
    expect(
      await identityB.claim(code, await DeviceLink.publicKeyOf(pair)),
      isTrue,
    );

    final LinkClaim? claim = await DeviceLink.waitForClaim(clientA);
    expect(claim?.name, 'Tablet');
    expect(
      await DeviceLink.answer(
        clientA,
        claim!,
        allow: true,
        recoveryKey: 'RK-1234',
      ),
      isTrue,
    );
    final LinkAnswer? answer = await DeviceLink.awaitAnswer(clientB, pair);
    expect(answer?.userId, userId);
    expect(answer?.recoveryKey, 'RK-1234');
    await identityB.joined();

    await SyncWorker(db: b, client: clientB).syncAll();
    final Space space = await (b.select(
      b.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).getSingle();
    expect(space.title, 'Home');

    final String deviceB = await identityB.deviceId();
    expect(
      await clientA
          .from('user_devices')
          .select('display_name')
          .eq('device_id', deviceB)
          .single(),
      <String, String>{'display_name': 'Tablet'},
    );
    await clientA.rpc<void>(
      'unlink_device',
      params: <String, String>{'p_device_id': deviceB},
    );
    expect(await SyncWorker(db: b, client: clientB).syncAll(), isFalse);
    expect(await SyncWorker(db: a, client: clientA).syncAll(), isTrue);

    await clientA.rpc<void>('delete_cloud_data');
    expect(await clientA.from('spaces').select(), isEmpty);
    expect(await SyncWorker(db: a, client: clientA).syncAll(), isFalse);
  }, skip: skip);

  test('an unlinked device joins the same account again', () async {
    final AppDatabase a = inMemoryDatabase();
    final AppDatabase b = inMemoryDatabase();
    final SupabaseClient clientA = liveClient();
    final SupabaseClient clientB = liveClient();
    final CloudIdentity identityA = CloudIdentity(
      db: a,
      client: clientA,
      userId: const Uuid().v4(),
    );
    final CloudIdentity identityB = CloudIdentity(
      db: b,
      client: clientB,
      userId: const Uuid().v4(),
    );
    addTearDown(() async {
      await identityA.dispose();
      await identityB.dispose();
      await a.close();
      await b.close();
    });
    await identityA.ensure();
    await _link(clientA, clientB, identityB);
    await clientA.rpc<void>(
      'unlink_device',
      params: <String, String>{'p_device_id': await identityB.deviceId()},
    );
    expect(await SyncWorker(db: b, client: clientB).syncAll(), isFalse);
    await identityB.forget();

    await _link(clientA, clientB, identityB);

    expect(await identityB.ensure(), CloudAccess.ready);
    expect(await SyncWorker(db: b, client: clientB).syncAll(), isTrue);
  }, skip: skip);
}

/// Links the device of [identityB] with a code from [clientA], which allows it.
Future<void> _link(
  SupabaseClient clientA,
  SupabaseClient clientB,
  CloudIdentity identityB,
) async {
  final String code = await clientA.rpc<String>('create_device_link_code');
  final SimpleKeyPair pair = await DeviceLink.newKeyPair();
  final bool claimed = await identityB.claim(
    code,
    await DeviceLink.publicKeyOf(pair),
  );
  expect(claimed, isTrue, reason: 'the code was refused');
  final LinkClaim? claim = await DeviceLink.waitForClaim(clientA);
  expect(claim, isNotNull, reason: 'the claim did not arrive');
  await DeviceLink.answer(clientA, claim!, allow: true);
  final LinkAnswer? answer = await DeviceLink.awaitAnswer(clientB, pair);
  expect(answer?.allowed, isTrue, reason: 'the link was not allowed');
  await identityB.joined();
}

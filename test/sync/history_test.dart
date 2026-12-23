import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/payment_repository.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/sync/cloud_identity.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:supabase/supabase.dart';
import 'package:uuid/uuid.dart';

/// Entries older than the server keeps, on two devices of one user. Runs
/// against `npx supabase start`, as sync_worker_test does.
void main() {
  final String? url = Platform.environment['SIELTO_SUPABASE_TEST_URL'];
  final String? key = Platform.environment['SIELTO_SUPABASE_TEST_KEY'];
  final String? secret = Platform.environment['SIELTO_SUPABASE_TEST_SECRET'];
  final String? skip = url == null || key == null || secret == null
      ? 'no local Supabase configured'
      : null;

  SupabaseClient client() => SupabaseClient(
    url!,
    key!,
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );

  late AppDatabase a;
  late AppDatabase b;
  late SyncWorker syncA;

  /// Knows no author, so every change by someone else is news to it.
  late SyncWorker watcherB;
  late SupabaseClient admin;
  late String flightsId;

  setUpAll(() {
    SpaceClock.initialize();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  Future<void> setEdited(AppDatabase db, String change, Duration ago) =>
      db.customUpdate(
        "UPDATE payments SET $change, sync_status = 'pending', "
        'client_edited_at = ? WHERE id = ?',
        variables: <Variable<Object>>[
          Variable<DateTime>(DateTime.now().toUtc().subtract(ago)),
          Variable<String>(flightsId),
        ],
      );

  setUp(() async {
    if (skip != null) return;
    a = inMemoryDatabase();
    b = inMemoryDatabase();
    admin = SupabaseClient(url!, secret!);
    final String userId = const Uuid().v4();
    final SupabaseClient clientA = client();
    final CloudIdentity identity = CloudIdentity(
      db: a,
      client: clientA,
      userId: userId,
    );
    await identity.ensure();
    final SupabaseClient clientB = client();
    await clientB.auth.signInAnonymously();
    await admin.from('user_devices').insert(<String, String>{
      'auth_uid': clientB.auth.currentUser!.id,
      'user_id': userId,
      'device_id': const Uuid().v4(),
    });
    addTearDown(() async {
      await identity.dispose();
      await a.close();
      await b.close();
    });
    syncA = SyncWorker(db: a, client: clientA);
    watcherB = SyncWorker(db: b, client: clientB, userId: const Uuid().v4());

    final SpaceClock clock = SpaceClock(timezone: 'UTC');
    final String spaceId = (await SpaceRepository(db: a, clock: clock).create(
      title: 'Trip',
      spaceType: SpaceType.trip,
      budgetMode: BudgetMode.flow,
      ownerId: userId,
      timezone: 'UTC',
      currencyCode: 'EUR',
      storageMode: StorageMode.cloud,
    )).id;
    flightsId =
        (await PaymentRepository(db: a, clock: clock, userId: userId).create(
          spaceId: spaceId,
          title: 'Flights',
          amount: Decimal.parse('600'),
          dueDate: clock.today().addDays(-60),
          expenseType: ExpenseType.mandatory,
        )).id;
    await setEdited(a, "amount = '600'", const Duration(days: 60));
    await syncA.syncAll();
  });

  Future<void> cleanUpServer() =>
      admin.from('payments').delete().eq('id', flightsId);

  Future<void> resend() async =>
      syncA.resendHistory((await a.select(a.spaces).getSingle()).id);

  Future<List<Decimal>> amounts(AppDatabase db) async => <Decimal>[
    for (final Payment p in await db.select(db.payments).get()) p.amount,
  ];

  test('an entry the server has deleted reaches a later device', () async {
    await cleanUpServer();
    await resend();
    await watcherB.syncAll();

    expect(await amounts(b), <Decimal>[Decimal.parse('600')]);
  }, skip: skip);

  test('an entry sent again is no news where it already is', () async {
    await watcherB.syncAll();
    await cleanUpServer();
    await resend();
    await watcherB.syncAll();

    expect(watcherB.changes, isEmpty);
    expect(await amounts(b), <Decimal>[Decimal.parse('600')]);
  }, skip: skip);

  test('an old entry that was missed arrives without news', () async {
    await watcherB.syncAll();
    await b.delete(b.payments).go();
    await cleanUpServer();
    await resend();
    await watcherB.syncAll();

    expect(watcherB.changes, isEmpty);
    expect(await amounts(b), <Decimal>[Decimal.parse('600')]);
  }, skip: skip);

  test('an edit that has not arrived here survives sending again', () async {
    await watcherB.syncAll();
    await setEdited(b, "amount = '650'", const Duration(days: 40));
    await watcherB.syncAll();
    await resend();
    await watcherB.syncAll();

    expect(await amounts(a), <Decimal>[Decimal.parse('650')]);
    expect(await amounts(b), <Decimal>[Decimal.parse('650')]);
  }, skip: skip);
}

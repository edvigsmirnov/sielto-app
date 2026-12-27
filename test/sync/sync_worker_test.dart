import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/budget_period_repository.dart';
import 'package:sielto/core/db/repositories/income_repository.dart';
import 'package:sielto/core/db/repositories/payment_repository.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/sync/cloud_identity.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/period_service.dart';
import 'package:supabase/supabase.dart';
import 'package:uuid/uuid.dart';

import 'live_stack.dart';

class _FixedStopwatch extends Stopwatch {
  _FixedStopwatch(this.elapsed);

  @override
  final Duration elapsed;
}

/// Two devices of one user against the local stack.
void main() {
  final String? skip = liveSkip(needsSecret: true);
  SupabaseClient client() => liveClient();

  late String userId;
  late AppDatabase a;
  late AppDatabase b;
  late SyncWorker syncA;
  late SyncWorker syncB;
  late String spaceId;
  late String paymentId;
  late SupabaseClient clientA;

  setUpAll(() {
    SpaceClock.initialize();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    if (skip != null) return;
    userId = const Uuid().v4();
    a = inMemoryDatabase();
    b = inMemoryDatabase();

    clientA = client();
    final CloudIdentity identity = CloudIdentity(
      db: a,
      client: clientA,
      userId: userId,
    );
    await identity.ensure();

    // Registered directly: linking a device has a test of its own.
    final SupabaseClient clientB = client();
    await clientB.auth.signInAnonymously();
    await SupabaseClient(liveUrl!, liveSecret!).from('user_devices').insert(
      <String, String>{
        'auth_uid': clientB.auth.currentUser!.id,
        'user_id': userId,
        'device_id': const Uuid().v4(),
      },
    );

    syncA = SyncWorker(db: a, client: clientA);
    syncB = SyncWorker(db: b, client: clientB);

    final SpaceClock clock = SpaceClock(timezone: 'UTC');
    spaceId = (await SpaceRepository(db: a, clock: clock).create(
      title: 'Home',
      spaceType: SpaceType.personal,
      budgetMode: BudgetMode.flow,
      ownerId: userId,
      timezone: 'Europe/Berlin',
      currencyCode: 'EUR',
      storageMode: StorageMode.cloud,
    )).id;
    paymentId =
        (await PaymentRepository(db: a, clock: clock, userId: userId).create(
          spaceId: spaceId,
          title: 'Rent',
          amount: Decimal.parse('1200.00'),
          dueDate: const CalendarDate(2026, 10, 1),
          expenseType: ExpenseType.mandatory,
        )).id;
    await a.customUpdate(
      'UPDATE payments SET client_edited_at = ?',
      variables: <Variable<Object>>[
        Variable<DateTime>(
          DateTime.now().toUtc().subtract(const Duration(hours: 1)),
        ),
      ],
    );

    await syncA.syncAll();
    await syncB.syncAll();
    addTearDown(() async {
      await identity.dispose();
      await a.close();
      await b.close();
    });
  });

  Future<Payment> payment(AppDatabase db) => (db.select(
    db.payments,
  )..where(($PaymentsTable t) => t.id.equals(paymentId))).getSingle();

  Future<void> editOffline(AppDatabase db, String change, Duration ago) =>
      db.customUpdate(
        "UPDATE payments SET $change, sync_status = 'pending', "
        'client_edited_at = ? WHERE id = ?',
        variables: <Variable<Object>>[
          Variable<DateTime>(DateTime.now().toUtc().subtract(ago)),
          Variable<String>(paymentId),
        ],
      );

  test('a Space and its payment reach the other device', () async {
    final Space space = await (b.select(
      b.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).getSingle();
    expect(space.title, 'Home');
    expect(space.storageMode, StorageMode.cloud);
    expect((await payment(b)).amount, Decimal.parse('1200.00'));
    expect((await payment(b)).syncStatus, SyncStatus.synced);
  }, skip: skip);

  for (final bool newerFirst in <bool>[true, false]) {
    test('an offline conflict settles on the later edit '
        '(${newerFirst ? 'newer' : 'older'} edit syncs first)', () async {
      await editOffline(a, "amount = '1300'", const Duration(minutes: 10));
      await editOffline(b, "amount = '1350'", const Duration(minutes: 5));

      final List<SyncWorker> order = newerFirst
          ? <SyncWorker>[syncB, syncA]
          : <SyncWorker>[syncA, syncB];
      for (final SyncWorker w in <SyncWorker>[...order, ...order]) {
        await w.syncAll();
      }

      expect((await payment(a)).amount, Decimal.parse('1350'));
      expect((await payment(b)).amount, Decimal.parse('1350'));
      expect((await payment(a)).syncStatus, SyncStatus.synced);
    }, skip: skip);
  }

  test('a later deletion beats an earlier edit', () async {
    await editOffline(b, "amount = '999'", const Duration(minutes: 5));
    await editOffline(a, 'is_deleted = 1', const Duration(minutes: 1));

    for (final SyncWorker w in <SyncWorker>[syncB, syncA, syncB, syncA]) {
      await w.syncAll();
    }

    expect((await payment(a)).isDeleted, isTrue);
    expect((await payment(b)).isDeleted, isTrue);
  }, skip: skip);

  for (final bool generatedFirst in <bool>[true, false]) {
    test(
      'a date both devices fill in becomes one row and keeps the edit '
      '(${generatedFirst ? 'untouched' : 'edited'} copy syncs first)',
      () async {
        final SpaceClock clock = SpaceClock(timezone: 'UTC');
        final String ruleId =
            (await IncomeRuleRepository(
                  db: a,
                  clock: clock,
                  userId: userId,
                ).create(
                  spaceId: spaceId,
                  title: 'Salary',
                  schedule: FixedDateSchedule(1),
                  amount: Decimal.parse('3000'),
                ))
                .id;
        await syncA.syncAll();
        await syncB.syncAll();

        Future<Income> fillIn(AppDatabase db) =>
            IncomeRepository(db: db, clock: clock, userId: userId).create(
              spaceId: spaceId,
              title: 'Salary',
              expectedDate: const CalendarDate(2026, 11, 1),
              amount: Decimal.parse('3000'),
              recurrenceRuleId: ruleId,
              id: incomeSlotId(ruleId, 2026, 11),
              generated: true,
            );
        final Income onA = await fillIn(a);
        await IncomeRepository(
          db: a,
          clock: clock,
          userId: userId,
        ).update(onA.id, amount: Value<Decimal?>(Decimal.parse('3100')));
        await fillIn(b);

        final List<SyncWorker> order = generatedFirst
            ? <SyncWorker>[syncB, syncA]
            : <SyncWorker>[syncA, syncB];
        for (final SyncWorker w in <SyncWorker>[...order, ...order]) {
          await w.syncAll();
        }

        for (final AppDatabase db in <AppDatabase>[a, b]) {
          final List<Income> rows = await db.select(db.incomes).get();
          expect(rows.single.id, onA.id);
          expect(rows.single.amount, Decimal.parse('3100'));
        }
      },
      skip: skip,
    );
  }

  test('periods and income dates both devices work out are not '
      'duplicated', () async {
    final DateTime now = DateTime.now().toUtc();
    final CalendarDate today = CalendarDate(now.year, now.month, now.day);
    final SpaceClock clock = SpaceClock(timezone: 'UTC');
    Repositories repos(AppDatabase db) =>
        Repositories(db: db, clock: clock, userId: userId);
    PeriodService service(AppDatabase db) => PeriodService(
      repos: repos(db),
      calendar: WorkingDayCalendar.weekendsOnly(),
    );

    final Space space = await repos(a).spaces.create(
      title: 'Salary',
      spaceType: SpaceType.personal,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: userId,
      timezone: 'UTC',
      currencyCode: 'EUR',
      storageMode: StorageMode.cloud,
    );
    await repos(a).incomeRules.create(
      spaceId: space.id,
      title: 'Salary',
      schedule: FixedDateSchedule(26),
      amount: Decimal.parse('3000'),
      isAnchor: true,
    );
    await syncA.syncAll();
    await syncB.syncAll();

    Future<Set<String>> ids(AppDatabase db, String table) async => <String>{
      for (final QueryRow r
          in await db
              .customSelect(
                'SELECT id FROM $table WHERE space_id = ? AND is_deleted = 0',
                variables: <Variable<Object>>[Variable<String>(space.id)],
              )
              .get())
        r.read<String>('id'),
    };
    await service(a).refresh(space, today);
    final Map<String, Set<String>> alone = <String, Set<String>>{
      for (final String table in <String>['budget_periods', 'incomes'])
        table: await ids(a, table),
    };
    await service(b).refresh(space, today);
    for (final SyncWorker w in <SyncWorker>[syncA, syncB, syncA, syncB]) {
      await w.syncAll();
    }

    for (final String table in <String>['budget_periods', 'incomes']) {
      expect(alone[table], isNotEmpty);
      expect(await ids(a, table), alone[table], reason: table);
      expect(await ids(b, table), alone[table], reason: table);
    }
  }, skip: skip);

  test('filing a payment by date loses to an earlier edit', () async {
    final DateTime now = DateTime.now().toUtc();
    Repositories repos(AppDatabase db, {required int minutesAgo}) =>
        Repositories(
          db: db,
          clock: SpaceClock(
            timezone: 'UTC',
            now: () => now.subtract(Duration(minutes: minutesAgo)),
          ),
          userId: userId,
        );
    final CalendarDate today = CalendarDate.fromDateTime(now);
    final Repositories first = repos(a, minutesAgo: 20);
    final Space space = await first.spaces.create(
      title: 'Salary',
      spaceType: SpaceType.personal,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: userId,
      timezone: 'UTC',
      currencyCode: 'EUR',
      storageMode: StorageMode.cloud,
    );
    final Payment food = await first.payments.create(
      spaceId: space.id,
      title: 'Food',
      amount: Decimal.fromInt(10),
      dueDate: today,
      expenseType: ExpenseType.variable,
    );
    await syncA.syncAll();
    await syncB.syncAll();

    await repos(
      a,
      minutesAgo: 10,
    ).payments.update(food.id, amount: Value<Decimal>(Decimal.fromInt(12)));
    final Repositories other = repos(b, minutesAgo: 5);
    await other.incomeRules.create(
      spaceId: space.id,
      title: 'Salary',
      schedule: const FixedDateSchedule(1),
      amount: Decimal.fromInt(3000),
      isAnchor: true,
    );
    await PeriodService(
      repos: other,
      calendar: WorkingDayCalendar.weekendsOnly(),
    ).refresh(space, today);
    for (final SyncWorker w in <SyncWorker>[syncB, syncA, syncB]) {
      await w.syncAll();
    }

    for (final AppDatabase db in <AppDatabase>[a, b]) {
      final Payment row = await (db.select(
        db.payments,
      )..where(($PaymentsTable t) => t.id.equals(food.id))).getSingle();
      expect(row.amount, Decimal.fromInt(12));
    }
  }, skip: skip);

  test('an edit the server refuses as frozen is kept and not resent', () async {
    final SpaceClock clock = SpaceClock(timezone: 'UTC');
    final PaymentRepository payments = PaymentRepository(
      db: a,
      clock: clock,
      userId: userId,
    );
    final String frozenId = (await payments.create(
      spaceId: spaceId,
      title: 'Groceries',
      amount: Decimal.parse('80'),
      dueDate: const CalendarDate(2026, 1, 20),
      expenseType: ExpenseType.variable,
    )).id;
    final BudgetPeriod closed =
        await BudgetPeriodRepository(
          db: a,
          clock: clock,
          userId: userId,
        ).createIncomeDriven(
          spaceId: spaceId,
          startDate: const CalendarDate(2026, 1, 1),
          endDate: const CalendarDate(2026, 1, 31),
          anchorDate: const CalendarDate(2026, 1, 1),
        );
    await payments.rebind(frozenId, closed.id);
    await syncA.syncAll();
    await syncB.syncAll();

    await a.customUpdate(
      "UPDATE payments SET amount = '95', sync_status = 'pending', "
      'client_edited_at = ? WHERE id = ?',
      variables: <Variable<Object>>[
        Variable<DateTime>(DateTime.now().toUtc()),
        Variable<String>(frozenId),
      ],
    );
    await syncA.syncAll();
    expect(syncA.changes.single.conflict, ConflictKind.refused);
    await syncA.syncAll();
    await syncB.syncAll();

    Future<Payment> row(AppDatabase db) => (db.select(
      db.payments,
    )..where(($PaymentsTable t) => t.id.equals(frozenId))).getSingle();
    expect((await row(a)).syncStatus, SyncStatus.rejected);
    expect((await row(a)).amount, Decimal.parse('95'));
    expect((await row(b)).amount, Decimal.parse('80'));

    // Kept as a note: the shared amount returns and the note reaches B.
    await syncA.takeServer(
      'payments',
      frozenId,
      note: 'was 95',
      on: const CalendarDate(2026, 10, 11),
    );
    await syncA.syncAll();
    await syncB.syncAll();
    expect((await row(a)).amount, Decimal.parse('80'));
    expect((await row(a)).syncStatus, SyncStatus.synced);
    expect((await row(b)).notes, contains('was 95'));

    // A refused deletion is undone at once.
    await a.customUpdate(
      "UPDATE payments SET is_deleted = 1, sync_status = 'pending', "
      'client_edited_at = ? WHERE id = ?',
      variables: <Variable<Object>>[
        Variable<DateTime>(DateTime.now().toUtc()),
        Variable<String>(frozenId),
      ],
    );
    await syncA.syncAll();
    expect(syncA.changes.single.conflict, ConflictKind.refusedDeletion);
    expect((await row(a)).isDeleted, isFalse);
    expect((await row(a)).syncStatus, SyncStatus.synced);
  }, skip: skip);

  /// A clock [behind] the real one.
  SpaceClock late(Duration behind) => SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.now().toUtc().subtract(behind),
  );

  test(
    'dates of a closed period the server refuses come back from it',
    () async {
      final CalendarDate today = SpaceClock(timezone: 'UTC').today();
      final CalendarDate start = today.addDays(-60);
      final BudgetPeriod period =
          await BudgetPeriodRepository(
            db: a,
            clock: SpaceClock(timezone: 'UTC'),
            userId: userId,
          ).createIncomeDriven(
            spaceId: spaceId,
            startDate: start,
            endDate: today.addDays(-30),
            anchorDate: start,
            generated: true,
          );
      await syncA.syncAll();
      // Changed while the period was open, on a device offline until today.
      await BudgetPeriodRepository(
        db: a,
        clock: late(const Duration(days: 40)),
        userId: userId,
      ).updateBoundaries(
        period.id,
        startDate: start,
        endDate: today.addDays(-33),
        anchorDate: start,
        windowStart: start,
        windowEnd: start,
      );

      await syncA.syncAll();

      final BudgetPeriod kept = await (a.select(
        a.budgetPeriods,
      )..where(($BudgetPeriodsTable t) => t.id.equals(period.id))).getSingle();
      expect(kept.endDate, today.addDays(-30));
      expect(kept.syncStatus, SyncStatus.synced);
    },
    skip: skip,
  );

  group('an edit from a device with a clock behind', () {
    Future<void> edit(AppDatabase db, SpaceClock clock, String amount) =>
        PaymentRepository(
          db: db,
          clock: clock,
          userId: userId,
        ).update(paymentId, amount: Value<Decimal>(Decimal.parse(amount)));
    final SpaceClock behind = late(const Duration(minutes: 10));

    test('replaces the edit it was made on', () async {
      await edit(a, SpaceClock(timezone: 'UTC'), '1300');
      await syncA.syncAll();
      await syncB.syncAll();

      await edit(b, behind, '1400');
      await syncB.syncAll();
      await syncA.syncAll();

      expect((await payment(a)).amount, Decimal.parse('1400'));
      expect((await payment(b)).amount, Decimal.parse('1400'));
    }, skip: skip);

    test('gives way to a later edit it had not seen', () async {
      await edit(a, SpaceClock(timezone: 'UTC'), '1300');
      await syncA.syncAll();
      await edit(b, behind, '1400');
      // As if the edit on A had arrived long before the last download here.
      await b.customUpdate(
        'UPDATE spaces SET synced_until = ?',
        variables: <Variable<Object>>[
          Variable<DateTime>(
            DateTime.now().toUtc().add(const Duration(hours: 1)),
          ),
        ],
      );

      await syncB.syncAll();

      expect((await payment(b)).amount, Decimal.parse('1300'));
      expect((await payment(b)).syncStatus, SyncStatus.synced);
    }, skip: skip);
  });

  test('a slow download is read again from its start', () async {
    Future<DateTime> until() async =>
        (await b.select(b.spaces).getSingle()).syncedUntil!;
    final DateTime before = await until();
    await PaymentRepository(
      db: a,
      clock: SpaceClock(timezone: 'UTC'),
      userId: userId,
    ).update(paymentId, amount: Value<Decimal>(Decimal.parse('1300')));
    await syncA.syncAll();
    await b.customUpdate(
      'UPDATE spaces SET synced_until = ?',
      variables: <Variable<Object>>[
        Variable<DateTime>(before.subtract(const Duration(hours: 1))),
      ],
    );

    await SyncWorker(
      db: b,
      client: syncB.client,
      newStopwatch: () => _FixedStopwatch(const Duration(minutes: 5)),
    ).syncAll();
    final DateTime slow = await until();
    await syncB.syncAll();

    expect((await payment(b)).amount, Decimal.parse('1300'));
    expect((await until()).difference(slow), const Duration(minutes: 5));
  }, skip: skip);

  test('an entry with a known id in another Space leaves this one', () async {
    final String shared =
        (await SpaceRepository(
              db: a,
              clock: SpaceClock(timezone: 'UTC'),
            ).create(
              title: 'Shared',
              spaceType: SpaceType.family,
              budgetMode: BudgetMode.flow,
              ownerId: userId,
              timezone: 'UTC',
              currencyCode: 'EUR',
              storageMode: StorageMode.cloud,
            ))
            .id;
    await syncA.syncAll();
    await syncB.client.from('payments').insert(<String, Object?>{
      'id': paymentId,
      'space_id': shared,
      'title': 'Taken',
      'amount': '1',
      'due_date': '2026-10-01',
      'expense_type': 'variable',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'client_edited_at': DateTime.now().toUtc().toIso8601String(),
    });

    await syncA.syncAll();

    expect((await payment(a)).spaceId, spaceId);
    expect((await payment(a)).title, 'Rent');
  }, skip: skip);

  test(
    'a Space deleted elsewhere after its first upload is archived',
    () async {
      final String trip =
          (await SpaceRepository(
                db: a,
                clock: SpaceClock(timezone: 'UTC'),
              ).create(
                title: 'Trip',
                spaceType: SpaceType.personal,
                budgetMode: BudgetMode.flow,
                ownerId: userId,
                timezone: 'UTC',
                currencyCode: 'EUR',
                storageMode: StorageMode.cloud,
              ))
              .id;
      await syncA.syncAll();
      await syncB.client.from('spaces').delete().eq('id', trip);

      await syncA.syncAll();

      final Space space = await (a.select(
        a.spaces,
      )..where(($SpacesTable t) => t.id.equals(trip))).getSingle();
      expect(space.storageMode, StorageMode.local);
      expect(space.isArchived, isTrue);
      expect(syncA.vanished, <String>[trip]);
    },
    skip: skip,
  );

  test('a Space taken off the server becomes an archive elsewhere', () async {
    await clientA.from('spaces').delete().eq('id', spaceId);
    await a.customUpdate(
      "UPDATE spaces SET storage_mode = 'local', sync_status = 'none', "
      'server_received_at = NULL, synced_until = NULL WHERE id = ?',
      variables: <Variable<Object>>[Variable<String>(spaceId)],
    );

    await syncA.syncAll();
    await syncB.syncAll();

    final Space onB = await (b.select(
      b.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).getSingle();
    expect(onB.isArchived, isTrue);
    expect(onB.storageMode, StorageMode.local);
    expect(await clientA.from('spaces').select('id'), isEmpty);
  }, skip: skip);

  test('the other device hears about a change at once', () async {
    final Completer<void> heard = Completer<void>();
    final RealtimeChannel channel = syncB.watchRemote(() {
      if (!heard.isCompleted) heard.complete();
    });
    addTearDown(() => syncB.client.removeChannel(channel));

    // Edits until heard: the subscription joins on its own time.
    for (int i = 0; i < 10 && !heard.isCompleted; i++) {
      await editOffline(a, "amount = '${1250 + i}'", Duration.zero);
      await syncA.syncAll();
      await Future.any(<Future<void>>[
        heard.future,
        Future<void>.delayed(const Duration(seconds: 1)),
      ]);
    }
    expect(heard.isCompleted, isTrue);
  }, skip: skip);

  test('a Space edit reaches the other device', () async {
    await SpaceRepository(
      db: b,
      clock: SpaceClock(timezone: 'UTC'),
    ).setManualBalance(spaceId, Decimal.parse('500'));

    await syncB.syncAll();
    await syncA.syncAll();

    final Space space = await (a.select(
      a.spaces,
    )..where(($SpacesTable t) => t.id.equals(spaceId))).getSingle();
    expect(space.manualBalance, Decimal.parse('500'));
  }, skip: skip);

  test('a Space that a newer app has changed is left alone', () async {
    await clientA
        .from('spaces')
        .update(<String, Object?>{
          'min_schema_version': 999,
          'client_edited_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', spaceId);
    await editOffline(a, "amount = '1300'", Duration.zero);

    await syncA.syncAll();

    expect((await payment(a)).syncStatus, SyncStatus.pending);
    expect(
      await clientA.from('payments').select('amount').eq('id', paymentId),
      <Map<String, String>>[
        <String, String>{'amount': '1200'},
      ],
    );
  }, skip: skip);

  test('an archived Space is synced only after it is open again', () async {
    final SpaceRepository spaces = SpaceRepository(
      db: a,
      clock: SpaceClock(timezone: 'UTC'),
    );
    await spaces.setArchived(spaceId, isArchived: true);
    await editOffline(a, "amount = '1300'", Duration.zero);

    await syncA.syncAll();
    expect((await payment(a)).syncStatus, SyncStatus.pending);

    await spaces.setArchived(spaceId, isArchived: false);
    await syncA.syncAll();
    expect((await payment(a)).syncStatus, SyncStatus.synced);
  }, skip: skip);

  test('a member limit the server refuses does not hold back '
      'the other changes', () async {
    await SupabaseClient(liveUrl!, liveSecret!).from('space_members').insert(
      <String, String>{'space_id': spaceId, 'user_id': const Uuid().v4()},
    );
    final SpaceRepository spaces = SpaceRepository(
      db: a,
      clock: SpaceClock(timezone: 'UTC'),
    );
    await spaces.setTitle(spaceId, 'Flat');
    await spaces.setMaxMembers(spaceId, 1);

    await syncA.syncAll();
    expect(
      await clientA.from('spaces').select('title, max_members'),
      <Map<String, Object?>>[
        <String, Object?>{'title': 'Flat', 'max_members': 0},
      ],
    );

    await syncA.syncAll();
    expect((await a.select(a.spaces).getSingle()).maxMembers, 0);
  }, skip: skip);

  group('changes by someone else', () {
    // Device B's edits carry an author this worker does not know.
    late SyncWorker watcher;
    setUp(() {
      if (skip != null) return;
      watcher = SyncWorker(db: a, client: clientA, userId: const Uuid().v4());
    });

    test('are no news on a device that has just joined', () async {
      final AppDatabase c = inMemoryDatabase();
      addTearDown(c.close);
      final SyncWorker joined = SyncWorker(
        db: c,
        client: clientA,
        userId: const Uuid().v4(),
      );

      await joined.syncAll();

      expect((await payment(c)).title, 'Rent');
      expect(joined.changes, isEmpty);
    }, skip: skip);

    test('are reported once, with what changed', () async {
      await editOffline(b, "amount = '900'", Duration.zero);
      await syncB.syncAll();
      await watcher.syncAll();

      final RemoteChange change = watcher.changes.single;
      expect(change.kind, ChangeKind.edited);
      expect(change.title, 'Rent');
      expect(change.amount, Decimal.parse('900'));
      expect(change.author, userId);
      expect(change.conflict, isNull);

      await watcher.syncAll();
      expect(watcher.changes, isEmpty);
    }, skip: skip);

    test('a later edit over this one is a conflict', () async {
      await editOffline(a, "amount = '1300'", const Duration(minutes: 10));
      await editOffline(b, "amount = '1350'", const Duration(minutes: 5));
      await syncB.syncAll();
      await watcher.syncAll();

      final RemoteChange change = watcher.changes.single;
      expect(change.conflict, ConflictKind.overwritten);
      expect(change.mine!.isBefore(change.theirs), isTrue);
    }, skip: skip);

    test('a later deletion over this edit says so', () async {
      await editOffline(a, "amount = '1300'", const Duration(minutes: 10));
      await editOffline(b, 'is_deleted = 1', const Duration(minutes: 5));
      await syncB.syncAll();
      await watcher.syncAll();

      expect(watcher.changes.single.kind, ChangeKind.deleted);
      expect(watcher.changes.single.conflict, ConflictKind.deletedOverEdit);
    }, skip: skip);
  });
}

import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/backup/backup_file.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/category_repository.dart';
import 'package:sielto/core/db/repositories/holiday_repository.dart';
import 'package:sielto/core/db/repositories/income_repository.dart';
import 'package:sielto/core/db/repositories/payment_repository.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/db/synced_repository.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';

void main() {
  late AppDatabase source;
  late AppDatabase target;
  late SpaceClock clock;
  late Space space;

  setUpAll(() {
    SpaceClock.initialize();
    Kdf.cheap = true;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    source = inMemoryDatabase();
    target = inMemoryDatabase();
    clock = SpaceClock(
      timezone: 'Europe/Berlin',
      now: () => DateTime.utc(2026, 9, 30, 12),
    );
    space = await SpaceRepository(db: source, clock: clock).create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'old-user',
      timezone: 'Europe/Berlin',
      currencyCode: 'EUR',
    );
    final PaymentRepository payments = PaymentRepository(
      db: source,
      clock: clock,
      userId: 'old-user',
    );
    final Category food = await CategoryRepository(
      db: source,
      clock: clock,
      userId: 'old-user',
      payments: payments,
    ).create(spaceId: space.id, title: 'Groceries');
    await payments.create(
      spaceId: space.id,
      title: 'Rewe',
      amount: Decimal.parse('12.50'),
      dueDate: const CalendarDate(2026, 9, 29),
      expenseType: ExpenseType.variable,
      categoryId: food.id,
    );
  });

  tearDown(() async {
    await source.close();
    await target.close();
  });

  BackupService service(AppDatabase db) =>
      BackupService(db: db, clock: clock, userId: 'new-user');

  Future<BackupContents> roundTrip() async {
    final Uint8List file = await BackupFile.seal(
      await BackupService(
        db: source,
        clock: clock,
        userId: 'old-user',
      ).export(),
      'correct horse',
    );
    expect(BackupFile.looksLikeBackup(file), isTrue);
    return BackupContents(await BackupFile.open(file, 'correct horse'));
  }

  test('a wrong key and a stranger file are told apart', () async {
    final Uint8List file = await BackupFile.seal(
      await service(source).export(),
      'correct horse',
    );
    await expectLater(
      BackupFile.open(file, 'wrong horse'),
      throwsA(
        isA<BackupFileException>().having(
          (BackupFileException e) => e.problem,
          'problem',
          BackupFileProblem.wrongKey,
        ),
      ),
    );
    await expectLater(
      BackupFile.open(Uint8List(200), 'correct horse'),
      throwsA(
        isA<BackupFileException>().having(
          (BackupFileException e) => e.problem,
          'problem',
          BackupFileProblem.notABackup,
        ),
      ),
    );
  });

  test('a file from a newer format says that the app is too old', () async {
    final Uint8List file = await BackupFile.seal(
      await service(source).export(),
      'correct horse',
    );
    file[BackupFile.signature.length] = BackupFile.format + 1;

    await expectLater(
      BackupFile.open(file, 'correct horse'),
      throwsA(
        isA<BackupFileException>().having(
          (BackupFileException e) => e.problem,
          'problem',
          BackupFileProblem.tooNew,
        ),
      ),
    );
  });

  test('restores every row on an empty device, owned by its user', () async {
    final BackupContents backup = await roundTrip();
    await service(target).restore(backup, const <String, RestoreChoice>{});

    final List<Space> spaces = await target.select(target.spaces).get();
    expect(spaces.single.id, space.id);
    expect(spaces.single.ownerId, 'new-user');
    final Payment payment = await target.select(target.payments).getSingle();
    expect(payment.amount, Decimal.parse('12.50'));
    expect(payment.lastModifiedBy, 'new-user');
    expect(
      payment.categoryId,
      (await target.select(target.categories).getSingle()).id,
    );
  });

  test('a day off marked on both devices stays one day', () async {
    const CalendarDate day = CalendarDate(2026, 10, 2);
    CustomNonWorkingDayRepository days(AppDatabase db) =>
        CustomNonWorkingDayRepository(db: db, clock: clock);
    await days(source).add(date: day, title: 'Day off');
    final CustomNonWorkingDay here = await days(target).add(date: day);

    await service(target)
        .restore(await roundTrip(), const <String, RestoreChoice>{});

    expect(await days(target).all(), <CustomNonWorkingDay>[here]);
  });

  test('days off stay out when every Space is skipped', () async {
    await service(target)
        .restore(await roundTrip(), const <String, RestoreChoice>{});
    await CustomNonWorkingDayRepository(
      db: source,
      clock: clock,
    ).add(date: const CalendarDate(2026, 10, 2));

    await service(target).restore(await roundTrip(), <String, RestoreChoice>{
      space.id: RestoreChoice.skip,
    });

    expect(
      await CustomNonWorkingDayRepository(db: target, clock: clock).all(),
      isEmpty,
    );
  });

  test('replace, copy and skip for a Space that already exists', () async {
    final BackupContents backup = await roundTrip();
    await service(target).restore(backup, const <String, RestoreChoice>{});
    expect(await service(target).conflicts(backup), <String, Object>{
      space.id: RestoreChoice.values,
    });

    await service(target).restore(backup, const <String, RestoreChoice>{});
    expect(await target.select(target.payments).get(), hasLength(1));

    await service(
      target,
    ).restore(backup, <String, RestoreChoice>{space.id: RestoreChoice.replace});
    expect(await target.select(target.spaces).get(), hasLength(1));
    expect(await target.select(target.payments).get(), hasLength(1));

    await service(target)
        .restore(backup, <String, RestoreChoice>{space.id: RestoreChoice.copy});
    final List<Space> spaces = await target.select(target.spaces).get();
    expect(spaces, hasLength(2));
    final Space copy = spaces.firstWhere((Space s) => s.id != space.id);
    expect(copy.title, 'Household (copy)');
    final String copyId = copy.id;
    final List<Payment> payments = await target.select(target.payments).get();
    expect(payments, hasLength(2));
    final Payment copied = payments.firstWhere(
      (Payment p) => p.spaceId == copyId,
    );
    final Category copiedCategory = await (target.select(
      target.categories,
    )..where(($CategoriesTable c) => c.spaceId.equals(copyId))).getSingle();
    expect(copied.categoryId, copiedCategory.id);
  });

  group('a shared Space kept as an own one', () {
    test('replaces the shared one', () async {
      final String own = await service(source).keepAsOwn(space.id);

      final Space kept = await source.select(source.spaces).getSingle();
      expect(
        (kept.id, kept.title, kept.ownerId),
        (own, 'Household', 'new-user'),
      );
      expect(own, isNot(space.id));
      final Payment payment = await source.select(source.payments).getSingle();
      expect((payment.spaceId, payment.title), (own, 'Rewe'));
    });

    test('keeps the ids that stand for a date of a regular income', () async {
      final IncomeRecurrenceRule salary =
          await IncomeRuleRepository(
            db: source,
            clock: clock,
            userId: 'old-user',
          ).create(
            spaceId: space.id,
            title: 'Salary',
            schedule: FixedDateSchedule(1),
            amount: Decimal.parse('3000'),
          );
      await IncomeRepository(
        db: source,
        clock: clock,
        userId: 'old-user',
      ).create(
        spaceId: space.id,
        title: 'Salary',
        expectedDate: const CalendarDate(2026, 10, 1),
        amount: Decimal.parse('3000'),
        recurrenceRuleId: salary.id,
        id: SyncedRepository.incomeSlotId(salary.id, '2026-10'),
        generated: true,
      );

      await service(source).keepAsOwn(space.id);

      final IncomeRecurrenceRule rule = await source
          .select(source.incomeRecurrenceRules)
          .getSingle();
      final Income income = await source.select(source.incomes).getSingle();
      expect(rule.id, isNot(salary.id));
      expect(income.id, SyncedRepository.incomeSlotId(rule.id, '2026-10'));
    });
  });

  group('a cloud Space', () {
    Future<void> toCloud(AppDatabase db) =>
        (db.update(
          db.spaces,
        )..where(($SpacesTable s) => s.id.equals(space.id))).write(
          const SpacesCompanion(
            storageMode: Value<StorageMode>(StorageMode.cloud),
          ),
        );

    test('comes back as an own local archive under new ids', () async {
      await (source.update(source.spaces))
          .write(const SpacesCompanion(ownerId: Value<String>('partner')));
      await toCloud(source);
      await service(target)
          .restore(await roundTrip(), const <String, RestoreChoice>{});

      final Space restored = await target.select(target.spaces).getSingle();
      expect(
        (restored.storageMode, restored.isArchived, restored.ownerId),
        (StorageMode.local, true, 'new-user'),
      );
      expect(restored.title, 'Household');
      expect(restored.id, isNot(space.id));
      final Payment payment = await target.select(target.payments).getSingle();
      expect(payment.spaceId, restored.id);
    });

    test('that is here is never replaced', () async {
      final BackupContents backup = await roundTrip();
      await service(target).restore(backup, const <String, RestoreChoice>{});
      await toCloud(target);

      expect(await service(target).conflicts(backup), <String, Object>{
        space.id: <RestoreChoice>[RestoreChoice.copy, RestoreChoice.skip],
      });
      await service(target).restore(backup, <String, RestoreChoice>{
        space.id: RestoreChoice.replace,
      });

      final Space kept = await target.select(target.spaces).getSingle();
      expect((kept.id, kept.storageMode), (space.id, StorageMode.cloud));
    });
  });
}

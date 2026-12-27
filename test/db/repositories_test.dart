import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/freeze_guard.dart';
import 'package:sielto/core/db/repositories/budget_period_repository.dart';
import 'package:sielto/core/db/repositories/category_repository.dart';
import 'package:sielto/core/db/repositories/deadline_guard.dart';
import 'package:sielto/core/db/repositories/income_repository.dart';
import 'package:sielto/core/db/repositories/payment_repository.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';

/// Invariants enforced by the repositories.
const CalendarDate today = CalendarDate(2026, 6, 15);

void main() {
  late AppDatabase db;
  late SpaceClock clock;
  late SpaceRepository spaces;
  late PaymentRepository payments;
  late CategoryRepository categories;
  late IncomeRepository incomes;
  late IncomeRuleRepository rules;
  late BudgetPeriodRepository periods;

  setUpAll(SpaceClock.initialize);

  setUp(() {
    db = inMemoryDatabase();
    clock = SpaceClock(
      timezone: 'Europe/Berlin',
      now: () => DateTime.utc(2026, 3, 10, 12),
    );
    spaces = SpaceRepository(db: db, clock: clock);
    payments = PaymentRepository(db: db, clock: clock, userId: 'user-1');
    categories = CategoryRepository(
      db: db,
      clock: clock,
      userId: 'user-1',
      payments: payments,
    );
    incomes = IncomeRepository(db: db, clock: clock, userId: 'user-1');
    rules = IncomeRuleRepository(db: db, clock: clock, userId: 'user-1');
    periods = BudgetPeriodRepository(db: db, clock: clock, userId: 'user-1');
  });

  tearDown(() => db.close());

  /// Files [row] in [period] as a recalculation does before the period closes.
  Future<void> fileIn(BudgetPeriod period, Payment row) =>
      (db.update(db.payments)..where(($PaymentsTable t) => t.id.equals(row.id)))
          .write(PaymentsCompanion(budgetPeriodId: Value<String?>(period.id)));

  Future<Space> makeSpace({BudgetMode mode = BudgetMode.incomeDriven}) =>
      spaces.create(
        title: 'Household',
        spaceType: SpaceType.family,
        budgetMode: mode,
        ownerId: 'user-1',
        timezone: 'Europe/Berlin',
        currencyCode: 'EUR',
      );

  group('spaces', () {
    test('an unknown timezone is refused at creation', () {
      expect(
        () => spaces.create(
          title: 'X',
          spaceType: SpaceType.personal,
          budgetMode: BudgetMode.flow,
          ownerId: 'user-1',
          timezone: 'Mars/Olympus',
          currencyCode: 'EUR',
        ),
        throwsArgumentError,
      );
    });

    test('currency changes after records, amounts untouched', () async {
      final Space space = await makeSpace();
      final Payment p = await payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.fromInt(1200),
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
      );
      await spaces.setCurrency(space.id, 'USD');
      expect((await spaces.byId(space.id))!.currencyCode, 'USD');
      expect((await payments.byId(p.id))!.amount, Decimal.fromInt(1200));
    });

    test('deleting a Space removes its rows and nothing else', () async {
      final Space gone = await makeSpace();
      final Space kept = await makeSpace();
      for (final Space s in <Space>[gone, kept]) {
        final Category c = await categories.create(
          spaceId: s.id,
          title: 'Food',
        );
        await payments.create(
          spaceId: s.id,
          title: 'Lunch',
          amount: Decimal.fromInt(12),
          dueDate: const CalendarDate(2026, 3, 1),
          expenseType: ExpenseType.variable,
          categoryId: c.id,
        );
        await incomes.create(
          spaceId: s.id,
          title: 'Salary',
          expectedDate: const CalendarDate(2026, 3, 26),
        );
      }

      await spaces.deleteForever(gone.id);

      expect(await spaces.byId(gone.id), isNull);
      expect(await spaces.byId(kept.id), isNotNull);
      final List<Payment> left = await db.select(db.payments).get();
      expect(left.map((Payment p) => p.spaceId), <String>[kept.id]);
      final List<Income> incomesLeft = await db.select(db.incomes).get();
      expect(incomesLeft.map((Income i) => i.spaceId), <String>[kept.id]);
      final List<Category> categoriesLeft = await db
          .select(db.categories)
          .get();
      expect(categoriesLeft.map((Category c) => c.spaceId), <String>[kept.id]);
    });

    test('a new owner takes over only the Spaces of the old one', () async {
      final Space own = await makeSpace();
      final Space archived = await makeSpace();
      await spaces.setArchived(archived.id, isArchived: true);
      final Space other = await spaces.create(
        title: 'Shared',
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.flow,
        ownerId: 'user-2',
        timezone: 'Europe/Berlin',
        currencyCode: 'EUR',
      );

      await spaces.changeOwner(from: 'user-1', to: 'user-3');

      expect(
        <String?>[
          for (final Space s in <Space>[own, archived, other])
            (await spaces.byId(s.id))?.ownerId,
        ],
        <String>['user-3', 'user-3', 'user-2'],
      );
    });

    test('setting the manual balance stamps when it was true', () async {
      final Space space = await makeSpace(mode: BudgetMode.flow);
      await spaces.setManualBalance(space.id, Decimal.fromInt(842));

      final Space updated = (await spaces.byId(space.id))!;
      expect(updated.manualBalance, Decimal.fromInt(842));
      expect(updated.manualBalanceUpdatedAt, DateTime.utc(2026, 3, 10, 12));
    });
  });

  group('payments', () {
    test('new rows land at the end of their day, spaced apart', () async {
      final Space space = await makeSpace();
      const CalendarDate day = CalendarDate(2026, 3, 1);
      for (final String title in <String>['Rent', 'Internet', 'Gym']) {
        await payments.create(
          spaceId: space.id,
          title: title,
          amount: Decimal.one,
          dueDate: day,
          expenseType: ExpenseType.mandatory,
        );
      }

      final List<Payment> rows = await payments.onDay(space.id, day);
      expect(rows.map((Payment p) => p.title), <String>[
        'Rent',
        'Internet',
        'Gym',
      ]);
      expect(rows.map((Payment p) => p.sortOrder), <int>[0, 1024, 2048]);
    });

    test('a series lands at the end of each day', () async {
      final Space space = await makeSpace();
      const CalendarDate day = CalendarDate(2026, 3, 1);
      await payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.one,
        dueDate: day,
        expenseType: ExpenseType.mandatory,
      );
      await payments.createSeries(
        spaceId: space.id,
        title: 'Gym',
        amount: Decimal.one,
        dates: const <CalendarDate>[day, CalendarDate(2026, 4, 1)],
        expenseType: ExpenseType.mandatory,
      );

      final List<Payment> rows = await payments.onDay(space.id, day);
      expect(rows.map((Payment p) => p.title), <String>['Rent', 'Gym']);
      expect(rows.last.sortOrder, greaterThan(rows.first.sortOrder));
    });

    test('a series paid on creation marks only its first payment', () async {
      final Space space = await makeSpace();
      await payments.createSeries(
        spaceId: space.id,
        title: 'Gym',
        amount: Decimal.one,
        dates: const <CalendarDate>[
          CalendarDate(2026, 3, 1),
          CalendarDate(2026, 4, 1),
          CalendarDate(2026, 5, 1),
        ],
        expenseType: ExpenseType.mandatory,
        paidCount: 1,
      );
      final List<Payment> rows = await payments.inSpace(space.id);
      rows.sort((Payment a, Payment b) => a.dueDate.compareTo(b.dueDate));
      expect(rows.map((Payment p) => p.isPaid), <bool>[true, false, false]);
      expect(rows.map((Payment p) => p.paidAt?.toUtc()), <DateTime?>[
        // Midnight of 1 March in Berlin.
        DateTime.utc(2026, 2, 28, 23),
        null,
        null,
      ]);
    });

    for (final (String scope, CalendarDate? from) in <(String, CalendarDate?)>[
      ('all of it', null),
      ('from its first date on', const CalendarDate(2026, 3, 1)),
    ]) {
      test('deleting a series, $scope, keeps its paid payments', () async {
        final Space space = await makeSpace();
        final String group = await payments.createSeries(
          spaceId: space.id,
          title: 'Gym',
          amount: Decimal.one,
          dates: const <CalendarDate>[
            CalendarDate(2026, 3, 1),
            CalendarDate(2026, 4, 1),
            CalendarDate(2026, 5, 1),
          ],
          expenseType: ExpenseType.mandatory,
          paidCount: 2,
        );

        await payments.deleteSeries(group, from: from);

        expect(
          (await payments.seriesOf(group)).map((Payment p) => p.dueDate),
          const <CalendarDate>[
            CalendarDate(2026, 3, 1),
            CalendarDate(2026, 4, 1),
          ],
        );
      });
    }

    test('a series cannot pass a hard deadline', () async {
      final Space space = await makeSpace(mode: BudgetMode.budget);
      final BudgetPeriod period = await periods.ensureContinuous(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 3, 1),
      );
      await periods.setDeadline(
        period.id,
        date: const CalendarDate(2026, 3, 31),
        isHard: true,
      );

      await expectLater(
        payments.createSeries(
          spaceId: space.id,
          title: 'Gym',
          amount: Decimal.one,
          dates: const <CalendarDate>[
            CalendarDate(2026, 3, 1),
            CalendarDate(2026, 4, 1),
          ],
          expenseType: ExpenseType.mandatory,
        ),
        throwsA(isA<BeyondHardDeadline>()),
      );
      expect(await payments.inSpace(space.id), isEmpty);
    });

    test('records behind a deadline moved back stay editable', () async {
      final Space space = await makeSpace(mode: BudgetMode.budget);
      final BudgetPeriod period = await periods.ensureContinuous(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 3, 1),
      );
      const CalendarDate day = CalendarDate(2026, 3, 20);
      final Payment hotel = await payments.create(
        spaceId: space.id,
        title: 'Hotel',
        amount: Decimal.fromInt(400),
        dueDate: day,
        expenseType: ExpenseType.variable,
      );
      final Income refund = await incomes.create(
        spaceId: space.id,
        title: 'Refund',
        amount: Decimal.fromInt(50),
        expectedDate: day,
      );
      await periods.setDeadline(
        period.id,
        date: const CalendarDate(2026, 3, 15),
        isHard: true,
      );

      await payments.update(
        hotel.id,
        amount: Value<Decimal>(Decimal.fromInt(380)),
        dueDate: const Value<CalendarDate>(day),
      );
      await incomes.update(
        refund.id,
        amount: Value<Decimal?>(Decimal.fromInt(60)),
        expectedDate: const Value<CalendarDate>(day),
      );

      expect((await payments.byId(hotel.id))!.amount, Decimal.fromInt(380));
      expect((await incomes.byId(refund.id))!.amount, Decimal.fromInt(60));
      await expectLater(
        payments.update(
          hotel.id,
          dueDate: const Value<CalendarDate>(CalendarDate(2026, 3, 21)),
        ),
        throwsA(isA<BeyondHardDeadline>()),
      );
    });

    test('series writes leave frozen occurrences alone', () async {
      final Space space = await makeSpace();
      final String group = await payments.createSeries(
        spaceId: space.id,
        title: 'Gym',
        amount: Decimal.one,
        dates: const <CalendarDate>[
          CalendarDate(2026, 1, 15),
          CalendarDate(2026, 3, 15),
        ],
        expenseType: ExpenseType.mandatory,
      );
      final BudgetPeriod closed = await periods.createIncomeDriven(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 1, 1),
        endDate: const CalendarDate(2026, 1, 31),
        anchorDate: const CalendarDate(2026, 1, 1),
      );
      final Payment january = (await payments.seriesOf(group)).first;
      await fileIn(closed, january);

      await payments.updateSeries(
        group,
        title: const Value<String>('Pool'),
        amount: Value<Decimal>(Decimal.ten),
        notes: const Value<String?>('lane 3'),
      );
      final List<Payment> rows = await payments.seriesOf(group);
      expect(rows.map((Payment p) => p.amount), <Decimal>[
        Decimal.one,
        Decimal.ten,
      ]);
      expect(rows.map((Payment p) => p.title), <String>['Pool', 'Pool']);
      expect(rows.map((Payment p) => p.notes), <String?>[null, 'lane 3']);

      await payments.deleteSeries(group);
      expect((await payments.seriesOf(group)).single.id, january.id);
    });

    test('a frozen note may only grow', () async {
      final Space space = await makeSpace();
      final Payment row = await payments.create(
        spaceId: space.id,
        title: 'Gym',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 1, 15),
        expenseType: ExpenseType.mandatory,
        notes: 'card',
      );
      final BudgetPeriod closed = await periods.createIncomeDriven(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 1, 1),
        endDate: const CalendarDate(2026, 1, 31),
        anchorDate: const CalendarDate(2026, 1, 1),
      );
      await fileIn(closed, row);

      await payments.update(row.id, notes: const Value<String?>('card, cash'));
      await expectLater(
        payments.update(row.id, notes: const Value<String?>('cash')),
        throwsA(isA<PeriodFrozen>()),
      );
      expect((await payments.byId(row.id))!.notes, 'card, cash');
    });

    test('a duplicate sort_order still orders deterministically', () async {
      // `sort_order` is not unique; id breaks the tie.
      final Space space = await makeSpace();
      const CalendarDate day = CalendarDate(2026, 3, 1);
      final Payment a = await payments.create(
        spaceId: space.id,
        title: 'A',
        amount: Decimal.one,
        dueDate: day,
        expenseType: ExpenseType.variable,
      );
      final Payment b = await payments.create(
        spaceId: space.id,
        title: 'B',
        amount: Decimal.one,
        dueDate: day,
        expenseType: ExpenseType.variable,
      );
      await payments.update(b.id, sortOrder: const Value<int>(0));

      final List<String> first = (await payments.onDay(
        space.id,
        day,
      )).map((Payment p) => p.id).toList();
      final List<String> second = (await payments.onDay(
        space.id,
        day,
      )).map((Payment p) => p.id).toList();
      expect(first, second);
      expect(first, <String>[a.id, b.id]..sort());
    });

    test('titles are trimmed on the way in and on update', () async {
      final Space space = await makeSpace();
      final Payment p = await payments.create(
        spaceId: space.id,
        title: '  Rent  ',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
      );
      expect(p.title, 'Rent');

      await payments.update(p.id, title: const Value<String>('  Flat  '));
      expect((await payments.byId(p.id))!.title, 'Flat');
    });

    test('the time of payment stays until the expense is unpaid', () async {
      final Space space = await makeSpace();
      final Payment p = await payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 3, 20),
        expenseType: ExpenseType.mandatory,
      );
      Future<DateTime?> paidAt() async =>
          (await payments.byId(p.id))!.paidAt?.toUtc();
      final PaymentRepository later = PaymentRepository(
        db: db,
        clock: SpaceClock(
          timezone: 'UTC',
          now: () => DateTime.utc(2026, 3, 15),
        ),
        userId: 'user-1',
      );
      expect(await paidAt(), isNull);

      await payments.setPaid(p.id, isPaid: true);
      expect(await paidAt(), DateTime.utc(2026, 3, 10, 12));

      await later.setPaid(p.id, isPaid: true);
      await later.update(p.id, title: const Value<String>('Flat'));
      expect(await paidAt(), DateTime.utc(2026, 3, 10, 12));

      await later.setPaid(p.id, isPaid: false);
      expect(await paidAt(), isNull);
    });

    test('an update re-stamps the row', () async {
      final Space space = await makeSpace();
      final Payment p = await payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
      );
      await payments.setPaid(p.id, isPaid: true);

      final Payment updated = (await payments.byId(p.id))!;
      expect(updated.isPaid, isTrue);
      expect(updated.syncStatus, SyncStatus.pending);
      expect(updated.lastModifiedBy, 'user-1');
    });

    test('an edit is stamped after the one it replaces when the clock is set '
        'back', () async {
      final Space space = await makeSpace();
      final Payment before = await payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
      );
      final SpaceClock behind = SpaceClock(
        timezone: 'UTC',
        now: () => before.clientEditedAt.subtract(const Duration(hours: 1)),
      );

      await PaymentRepository(
        db: db,
        clock: behind,
        userId: 'user-1',
      ).setPaid(before.id, isPaid: true);

      final DateTime after = (await payments.byId(before.id))!.clientEditedAt;
      expect(
        after.difference(before.clientEditedAt).inMilliseconds,
        inInclusiveRange(0, 1),
      );
      expect(after.isAfter(before.clientEditedAt), isTrue);
    });
  });

  group('categories', () {
    test('the title is editable while nothing visible is bound', () async {
      final Space space = await makeSpace();
      final Category c = await categories.create(
        spaceId: space.id,
        title: 'Rnet',
      );

      expect(await categories.canRename(c.id), isTrue);
      await categories.rename(c.id, 'Rent');
      expect((await categories.inSpace(space.id)).single.title, 'Rent');
    });

    test('a title taken in another case is refused', () async {
      final Space space = await makeSpace();
      await categories.create(spaceId: space.id, title: 'Еда');
      final Category other = await categories.create(
        spaceId: space.id,
        title: 'Кафе',
      );

      await expectLater(
        categories.create(spaceId: space.id, title: ' еда '),
        throwsA(isA<CategoryTitleTaken>()),
      );
      await expectLater(
        categories.rename(other.id, 'ЕДА'),
        throwsA(isA<CategoryTitleTaken>()),
      );
      await categories.rename(other.id, 'кафе');
    });

    test('a deleted category whose title is taken stays deleted', () async {
      final Space space = await makeSpace();
      final Category old = await categories.create(
        spaceId: space.id,
        title: 'Food',
      );
      await categories.softDelete(old.id);
      final Category current = await categories.create(
        spaceId: space.id,
        title: 'food',
      );

      await expectLater(
        categories.setDeleted(<String>[old.id], deleted: false),
        throwsA(isA<CategoryTitleTaken>()),
      );
      expect((await categories.inSpace(space.id)).single.id, current.id);
    });

    test('a visible payment freezes the title forever', () async {
      final Space space = await makeSpace();
      final Category c = await categories.create(
        spaceId: space.id,
        title: 'Rent',
      );
      await payments.create(
        spaceId: space.id,
        title: 'March rent',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
        categoryId: c.id,
      );

      expect(await categories.canRename(c.id), isFalse);
      expect(
        () => categories.rename(c.id, 'Housing'),
        throwsA(isA<CategoryTitleFrozen>()),
      );
    });

    test('a soft-deleted payment does not freeze it', () async {
      final Space space = await makeSpace();
      final Category c = await categories.create(
        spaceId: space.id,
        title: 'Rent',
      );
      final Payment p = await payments.create(
        spaceId: space.id,
        title: 'March rent',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
        categoryId: c.id,
      );
      await payments.softDelete(p.id);

      expect(await categories.canRename(c.id), isTrue);
    });

    test('appearance stays editable once the title is frozen', () async {
      final Space space = await makeSpace();
      final Category c = await categories.create(
        spaceId: space.id,
        title: 'Rent',
      );
      await payments.create(
        spaceId: space.id,
        title: 'March rent',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
        categoryId: c.id,
      );

      await categories.updateAppearance(
        c.id,
        color: const Value<String?>('#8FB996'),
        expenseType: const Value<ExpenseType>(ExpenseType.mandatory),
      );
      final Category updated = (await categories.inSpace(space.id)).single;
      expect(updated.color, '#8FB996');
      expect(updated.expenseType, ExpenseType.mandatory);
      expect(updated.title, 'Rent');
    });

    test('moving records re-files live payments only', () async {
      final Space space = await makeSpace();
      final Category from = await categories.create(
        spaceId: space.id,
        title: 'Shop',
      );
      final Category to = await categories.create(
        spaceId: space.id,
        title: 'Food',
      );
      Future<Payment> pay(String title) => payments.create(
        spaceId: space.id,
        title: title,
        amount: Decimal.fromInt(10),
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.variable,
        categoryId: from.id,
      );
      final Payment live = await pay('Lidl');
      final Payment deleted = await pay('Aldi');
      await payments.softDelete(deleted.id);

      final List<Payment> moved = await payments.recategorize(<String>[
        from.id,
      ], to.id);
      expect(moved.map((Payment p) => p.id), <String>[live.id]);
      expect((await payments.byId(live.id))!.categoryId, to.id);
      final Payment deletedRow = await (db.select(
        db.payments,
      )..where(($PaymentsTable t) => t.id.equals(deleted.id))).getSingle();
      expect(deletedRow.categoryId, from.id);
    });

    test('a deleted category keeps its payments intact', () async {
      final Space space = await makeSpace();
      final Category c = await categories.create(
        spaceId: space.id,
        title: 'Rent',
      );
      final Payment p = await payments.create(
        spaceId: space.id,
        title: 'March rent',
        amount: Decimal.one,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.mandatory,
        categoryId: c.id,
      );
      await categories.softDelete(c.id);

      expect(await categories.inSpace(space.id), isEmpty);
      expect((await payments.byId(p.id))!.categoryId, c.id);
      expect(
        await categories.watchAllEverInSpace(space.id).first,
        hasLength(1),
      );
    });

    test('the starter set lands in order, dressed', () async {
      final Space space = await makeSpace();
      await categories.createStarterSet(space.id, <
        ({
          String key,
          String title,
          String? icon,
          String? color,
          ExpenseType type,
        })
      >[
        (
          key: 'rent',
          title: 'Rent',
          icon: '🏠',
          color: '#8FB996',
          type: ExpenseType.mandatory,
        ),
        (
          key: 'utilities',
          title: 'Utilities',
          icon: '💡',
          color: '#CBB98F',
          type: ExpenseType.mandatory,
        ),
        (
          key: 'flexible',
          title: 'Groceries',
          icon: '🛒',
          color: '#E29A5C',
          type: ExpenseType.variable,
        ),
      ]);

      final List<Category> rows = await categories.inSpace(space.id);
      expect(rows.map((Category c) => c.title), <String>[
        'Rent',
        'Utilities',
        'Groceries',
      ]);
      expect(rows.first.icon, '🏠');
      expect(rows.first.color, '#8FB996');
      expect(rows.first.expenseType, ExpenseType.mandatory);
      expect(rows.last.expenseType, ExpenseType.variable);
      expect(rows.first.starterKey, 'rent');
    });

    test('a rename makes a starter category the user\'s', () async {
      final Space space = await makeSpace();
      await categories.createStarterSet(space.id, <
        ({
          String key,
          String title,
          String? icon,
          String? color,
          ExpenseType type,
        })
      >[
        (
          key: 'rent',
          title: 'Rent',
          icon: null,
          color: null,
          type: ExpenseType.mandatory,
        ),
      ]);
      final Category rent = (await categories.inSpace(space.id)).single;
      await categories.rename(rent.id, 'Flat');

      final Category after = (await categories.inSpace(space.id)).single;
      expect(after.title, 'Flat');
      expect(after.starterKey, isNull);
    });
  });

  group('income anchors', () {
    Future<IncomeRecurrenceRule> addRule(
      Space space, {
      required bool anchor,
      String title = 'Salary',
    }) => rules.create(
      spaceId: space.id,
      title: title,
      schedule: FixedDateSchedule(26),
      isAnchor: anchor,
    );

    test('the first regular income becomes the anchor', () async {
      final Space space = await makeSpace();
      final IncomeRecurrenceRule rule = await rules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.incomeDriven,
        title: 'Salary',
        schedule: FixedDateSchedule(26),
      );
      expect(rule.isAnchor, isTrue);
    });

    test('the second one does not', () async {
      final Space space = await makeSpace();
      await rules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.incomeDriven,
        title: 'Salary',
        schedule: FixedDateSchedule(26),
      );
      final IncomeRecurrenceRule second = await rules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.incomeDriven,
        title: 'Freelance',
        schedule: FixedDateSchedule(10),
      );
      expect(second.isAnchor, isFalse);
    });

    test('Flow never anchors, since it has no periods', () async {
      final Space space = await makeSpace(mode: BudgetMode.flow);
      final IncomeRecurrenceRule rule = await rules.createFirstAsAnchor(
        spaceId: space.id,
        mode: BudgetMode.flow,
        title: 'Salary',
        schedule: FixedDateSchedule(26),
      );
      expect(rule.isAnchor, isFalse);
    });

    test('the last anchor cannot be demoted', () async {
      final Space space = await makeSpace();
      final IncomeRecurrenceRule only = await addRule(space, anchor: true);

      expect(
        () => rules.setAnchor(
          only.id,
          isAnchor: false,
          mode: BudgetMode.incomeDriven,
        ),
        throwsA(isA<LastAnchorRequired>()),
      );
    });

    test('the last anchor cannot be deleted', () async {
      final Space space = await makeSpace();
      final IncomeRecurrenceRule only = await addRule(space, anchor: true);

      expect(
        () => rules.deleteRule(
          only.id,
          mode: BudgetMode.incomeDriven,
          today: today,
        ),
        throwsA(isA<LastAnchorRequired>()),
      );
    });

    test('one of two anchors can go', () async {
      final Space space = await makeSpace();
      final IncomeRecurrenceRule first = await addRule(space, anchor: true);
      await addRule(space, anchor: true, title: 'Partner salary');

      await rules.deleteRule(
        first.id,
        mode: BudgetMode.incomeDriven,
        today: today,
      );
      expect(await rules.anchorsInSpace(space.id), hasLength(1));
    });

    test('a non-anchor rule deletes freely', () async {
      final Space space = await makeSpace();
      await addRule(space, anchor: true);
      final IncomeRecurrenceRule extra = await addRule(
        space,
        anchor: false,
        title: 'Bonus',
      );

      await rules.deleteRule(
        extra.id,
        mode: BudgetMode.incomeDriven,
        today: today,
      );
      expect(await rules.inSpace(space.id), hasLength(1));
    });

    test('a deleted rule takes its unreceived dates from today', () async {
      final Space space = await makeSpace(mode: BudgetMode.flow);
      final IncomeRecurrenceRule rule = await addRule(space, anchor: false);
      Future<Income> date(CalendarDate on, {bool paid = false}) =>
          incomes.create(
            spaceId: space.id,
            title: 'Salary',
            expectedDate: on,
            amount: Decimal.fromInt(100),
            recurrenceRuleId: rule.id,
            isPaid: paid,
          );
      final Income past = await date(today.addDays(-3));
      final Income received = await date(today.addDays(1), paid: true);
      await date(today);
      await date(today.addDays(30));

      await rules.deleteRule(rule.id, mode: BudgetMode.flow, today: today);
      expect(
        (await incomes.inSpace(space.id)).map((Income i) => i.id),
        unorderedEquals(<String>[past.id, received.id]),
      );
    });

    test('Flow ignores the anchor rule entirely', () async {
      final Space space = await makeSpace(mode: BudgetMode.flow);
      final IncomeRecurrenceRule rule = await addRule(space, anchor: true);
      await rules.deleteRule(rule.id, mode: BudgetMode.flow, today: today);
      expect(await rules.inSpace(space.id), isEmpty);
    });
  });

  group('incomes', () {
    test('an income with no amount needs one to be received', () async {
      final Space space = await makeSpace();
      final Income row = await incomes.create(
        spaceId: space.id,
        title: 'Salary',
        expectedDate: const CalendarDate(2026, 3, 26),
      );

      expect(() => incomes.markReceived(row.id), throwsArgumentError);

      await incomes.markReceived(row.id, amount: Decimal.fromInt(3120));
      final Income updated = (await incomes.inSpace(space.id)).single;
      expect(updated.isPaid, isTrue);
      expect(updated.amount, Decimal.fromInt(3120));
    });

    test('a known amount receives without repeating it', () async {
      final Space space = await makeSpace();
      final Income row = await incomes.create(
        spaceId: space.id,
        title: 'Salary',
        expectedDate: const CalendarDate(2026, 3, 26),
        amount: Decimal.fromInt(3000),
      );

      await incomes.markReceived(
        row.id,
        actualDate: const CalendarDate(2026, 3, 25),
      );
      final Income updated = (await incomes.inSpace(space.id)).single;
      expect(updated.isPaid, isTrue);
      expect(updated.amount, Decimal.fromInt(3000));
      expect(updated.expectedDate, const CalendarDate(2026, 3, 26));
      expect(updated.actualDate, const CalendarDate(2026, 3, 25));
    });
  });

  test('a rule amount reaches only future, unfrozen occurrences', () async {
    final Space space = await makeSpace();
    final IncomeRecurrenceRule rule = await rules.create(
      spaceId: space.id,
      title: 'Salary',
      schedule: FixedDateSchedule(20),
      amount: Decimal.fromInt(3000),
      isAnchor: true,
    );
    final BudgetPeriod closed = await periods.createIncomeDriven(
      spaceId: space.id,
      startDate: const CalendarDate(2026, 1, 1),
      endDate: const CalendarDate(2026, 1, 31),
      anchorDate: const CalendarDate(2026, 1, 1),
    );
    Future<Income> occurrence(CalendarDate date) => incomes.create(
      spaceId: space.id,
      title: 'Salary',
      expectedDate: date,
      amount: Decimal.fromInt(3000),
      recurrenceRuleId: rule.id,
    );
    await occurrence(const CalendarDate(2026, 3, 1));
    final Income frozen = await occurrence(const CalendarDate(2026, 4, 20));
    await incomes.rebind(frozen.id, closed.id);
    await occurrence(const CalendarDate(2026, 3, 20));

    await incomes.updateFutureAmounts(
      rule.id,
      Decimal.fromInt(3500),
      from: const CalendarDate(2026, 3, 10),
    );

    final List<Income> rows = (await incomes.inSpace(space.id))
      ..sort((Income a, Income b) => a.expectedDate.compareTo(b.expectedDate));
    expect(rows.map((Income i) => i.amount), <Decimal>[
      Decimal.fromInt(3000),
      Decimal.fromInt(3500),
      Decimal.fromInt(3000),
    ]);
  });

  group('budget periods', () {
    test('the continuous row is created once', () async {
      final Space space = await makeSpace(mode: BudgetMode.flow);
      final BudgetPeriod first = await periods.ensureContinuous(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 1, 1),
      );
      final BudgetPeriod second = await periods.ensureContinuous(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 2, 1),
      );

      expect(second.id, first.id);
      expect(await periods.inSpace(space.id), hasLength(1));
      expect(first.endDate, isNull);
    });

    test('a continuous period contains every later date', () async {
      final Space space = await makeSpace(mode: BudgetMode.flow);
      await periods.ensureContinuous(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 1, 1),
      );

      final List<BudgetPeriod> rows = await periods.inSpace(space.id);
      expect(periodOn(rows, const CalendarDate(2030, 6, 1)), rows.single);
      expect(periodOn(rows, const CalendarDate(2025, 12, 31)), isNull);
    });

    test('income-driven bounds are inclusive at both ends', () async {
      final Space space = await makeSpace();
      await periods.createIncomeDriven(
        spaceId: space.id,
        startDate: const CalendarDate(2026, 3, 10),
        endDate: const CalendarDate(2026, 4, 9),
        anchorDate: const CalendarDate(2026, 3, 10),
      );

      final List<BudgetPeriod> rows = await periods.inSpace(space.id);
      for (final CalendarDate inside in <CalendarDate>[
        const CalendarDate(2026, 3, 10),
        const CalendarDate(2026, 3, 25),
        const CalendarDate(2026, 4, 9),
      ]) {
        expect(
          periodOn(rows, inside),
          rows.single,
          reason: '$inside should be inside',
        );
      }
      expect(
        periodOn(rows, const CalendarDate(2026, 4, 10)),
        isNull,
        reason: 'the next anchor day belongs to the next period',
      );
    });
  });
}

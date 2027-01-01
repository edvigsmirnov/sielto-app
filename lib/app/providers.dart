import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/analytics_repository.dart';
import 'package:sielto/core/db/repositories/budget_period_repository.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/db/repositories/category_repository.dart';
import 'package:sielto/core/db/repositories/holiday_repository.dart';
import 'package:sielto/core/db/repositories/income_repository.dart';
import 'package:sielto/core/db/repositories/payment_repository.dart';
import 'package:sielto/core/db/repositories/space_repository.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';

/// Overridden at startup once the database is open.
final Provider<AppDatabase> databaseProvider = Provider<AppDatabase>(
  (Ref ref) => throw StateError('databaseProvider was not overridden'),
);

/// Every repository. The clock is UTC: repositories only stamp writes. "Today"
/// comes from [spaceClockProvider].
class Repositories {
  Repositories({
    required this.db,
    required SpaceClock clock,
    required String userId,
  }) : spaces = SpaceRepository(db: db, clock: clock),
       payments = PaymentRepository(db: db, clock: clock, userId: userId),
       incomes = IncomeRepository(db: db, clock: clock, userId: userId),
       incomeRules = IncomeRuleRepository(db: db, clock: clock, userId: userId),
       periods = BudgetPeriodRepository(db: db, clock: clock, userId: userId),
       holidays = HolidayRepository(db: db, clock: clock),
       customDays = CustomNonWorkingDayRepository(db: db, clock: clock),
       calendar = CalendarRepository(db: db),
       analytics = AnalyticsRepository(db: db),
       backup = BackupService(db: db, clock: clock, userId: userId) {
    categories = CategoryRepository(
      db: db,
      clock: clock,
      userId: userId,
      payments: payments,
    );
  }

  final AppDatabase db;
  final SpaceRepository spaces;
  final PaymentRepository payments;
  final IncomeRepository incomes;
  final IncomeRuleRepository incomeRules;
  final BudgetPeriodRepository periods;

  final HolidayRepository holidays;
  final CustomNonWorkingDayRepository customDays;

  final CalendarRepository calendar;
  final AnalyticsRepository analytics;
  final BackupService backup;

  late final CategoryRepository categories;

  /// A Space with its starter categories and, outside income-driven mode,
  /// its one continuous period.
  Future<Space> createSpace({
    required String title,
    required BudgetMode budgetMode,
    required String ownerId,
    required String timezone,
    required String currencyCode,
    required List<StarterCategory> starters,
  }) => db.transaction(() async {
    final Space space = await spaces.create(
      title: title,
      spaceType: SpaceType.personal,
      budgetMode: budgetMode,
      ownerId: ownerId,
      timezone: timezone,
      currencyCode: currencyCode,
    );
    await categories.createStarterSet(space.id, starters);
    if (budgetMode != BudgetMode.incomeDriven) {
      await periods.ensureContinuous(
        spaceId: space.id,
        startDate: spaces.clockFor(space).today(),
      );
    }
    return space;
  });
}

final Provider<Repositories> repositoriesProvider = Provider<Repositories>(
  (Ref ref) => Repositories(
    db: ref.watch(databaseProvider),
    clock: SpaceClock(timezone: 'UTC'),
    userId: ref.watch(userIdProvider),
  ),
);

final StreamProvider<List<Space>> spaceListProvider =
    StreamProvider<List<Space>>(
      (Ref ref) => ref.watch(repositoriesProvider).spaces.watchAll(),
    );

final StreamProvider<List<Space>> archivedSpacesProvider =
    StreamProvider<List<Space>>(
      (Ref ref) => ref.watch(repositoriesProvider).spaces.watchArchived(),
    );

/// Persisted across launches.
class CurrentSpaceIdController extends Notifier<String?> {
  @override
  String? build() => ref.watch(localSettingsProvider).currentSpaceId;

  Future<void> select(String? spaceId) async {
    await ref.read(localSettingsProvider).setCurrentSpaceId(spaceId);
    state = spaceId;
  }
}

final NotifierProvider<CurrentSpaceIdController, String?>
currentSpaceIdProvider = NotifierProvider<CurrentSpaceIdController, String?>(
  CurrentSpaceIdController.new,
);

/// An unarchived Space by id, or null.
final spaceByIdProvider = Provider.family<Space?, String>(
  (Ref ref, String id) => ref
      .watch(spaceListProvider)
      .value
      ?.where((Space s) => s.id == id)
      .firstOrNull,
);

/// The stored selection, else the only Space, else null: onboarding without
/// Spaces, the chooser with several.
final Provider<AsyncValue<Space?>> resolvedSpaceProvider =
    Provider<AsyncValue<Space?>>((Ref ref) {
      final String? selected = ref.watch(currentSpaceIdProvider);
      return ref.watch(spaceListProvider).whenData((List<Space> spaces) {
        for (final Space space in spaces) {
          if (space.id == selected) return space;
        }
        return spaces.length == 1 ? spaces.single : null;
      });
    });

/// The open Space, or null. Root-level: never scope it with an override.
final Provider<Space?> currentSpaceProvider = Provider<Space?>(
  (Ref ref) => ref.watch(resolvedSpaceProvider).value,
);

/// UTC before a Space exists. Rebuilds when the Space's day turns, so every
/// "today" read through a watch follows it.
final Provider<SpaceClock> spaceClockProvider = Provider<SpaceClock>((Ref ref) {
  final String? timezone = ref.watch(
    currentSpaceProvider.select((Space? s) => s?.timezone),
  );
  final SpaceClock clock = SpaceClock(timezone: timezone ?? 'UTC');
  final CalendarDate today = clock.today();

  final Timer midnight = Timer(
    clock.endOfDayUtc(today).difference(clock.nowUtc()),
    ref.invalidateSelf,
  );
  // The timer does not run while the device sleeps.
  final AppLifecycleListener resume = AppLifecycleListener(
    onResume: () {
      if (clock.today() != today) ref.invalidateSelf();
    },
  );
  ref.onDispose(() {
    midnight.cancel();
    resume.dispose();
  });
  return clock;
});

/// Today in the open Space's timezone.
final Provider<CalendarDate> todayProvider = Provider<CalendarDate>(
  (Ref ref) => ref.watch(spaceClockProvider).today(),
);

/// Live rows of the open Space. Loading after a switch: one stream per Space
/// keeps the rows of the Space left behind out of the new one's figures.
Provider<AsyncValue<T>> openSpaceRows<T>(
  Stream<T> Function(Repositories repos, String spaceId) watchRows,
) {
  final rowsBySpaceId = StreamProvider.autoDispose.family<T, String>(
    (Ref ref, String spaceId) =>
        watchRows(ref.watch(repositoriesProvider), spaceId),
  );
  return Provider<AsyncValue<T>>((Ref ref) {
    final String? spaceId = ref.watch(
      currentSpaceProvider.select((Space? s) => s?.id),
    );
    if (spaceId == null) return AsyncValue<T>.loading();
    return ref.watch(rowsBySpaceId(spaceId));
  });
}

final Provider<AsyncValue<List<BudgetPeriod>>> spacePeriodsProvider =
    openSpaceRows(
      (Repositories repos, String spaceId) =>
          repos.periods.watchInSpace(spaceId),
    );

/// The open Space. Throws when none is open.
extension CurrentSpaceX on WidgetRef {
  Space get space =>
      watch(currentSpaceProvider) ?? (throw StateError('no Space is open'));
}

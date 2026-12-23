import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/space/period_ledger.dart';

void main() {
  test('a chosen period is shown, else the one of today', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SpaceClock.initialize();
    final AppDatabase db = inMemoryDatabase();
    addTearDown(db.close);
    final SpaceClock clock = SpaceClock(
      timezone: 'UTC',
      now: () => DateTime.utc(2026, 3, 10, 12),
    );
    final Repositories repos = Repositories(
      db: db,
      clock: clock,
      userId: 'user-1',
    );
    final Space space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    final List<BudgetPeriod> periods = <BudgetPeriod>[
      for (final int month in <int>[2, 3, 4])
        await repos.periods.createIncomeDriven(
          spaceId: space.id,
          startDate: CalendarDate(2026, month, 1),
          endDate: CalendarDate(2026, month + 1, 1).addDays(-1),
          anchorDate: CalendarDate(2026, month, 1),
        ),
    ];
    final ProviderContainer container = ProviderContainer(
      overrides: [
        localSettingsProvider.overrideWithValue(await LocalSettings.load()),
        spaceClockProvider.overrideWithValue(clock),
        incomePeriodsProvider.overrideWithValue(periods),
      ],
    );
    addTearDown(container.dispose);
    container.listen(selectedPeriodProvider, (_, _) {});
    expect(container.read(selectedPeriodProvider)?.id, periods[1].id);

    container.read(selectedPeriodIdProvider.notifier).select(periods[2].id);

    expect(container.read(selectedPeriodProvider)?.id, periods[2].id);
  });
}

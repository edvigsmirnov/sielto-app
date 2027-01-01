import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/period_providers.dart';
import 'package:sielto/features/periods/period_service.dart';

void main() {
  SpaceClock.initialize();

  test('a day off added while the app is open moves a salary whose amount '
      'changed', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final AppDatabase db = inMemoryDatabase();
    addTearDown(db.close);
    final SpaceClock clock = SpaceClock(
      timezone: 'UTC',
      now: () => DateTime.utc(2026, 3, 10, 12),
    );
    final Repositories repos = Repositories(
      db: db,
      clock: clock,
      userId: 'tester',
    );
    final Space space = await repos.spaces.create(
      title: 'Freelance',
      spaceType: SpaceType.personal,
      budgetMode: BudgetMode.flow,
      ownerId: 'tester',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    final IncomeRecurrenceRule rule = await repos.incomeRules.create(
      spaceId: space.id,
      title: 'Salary',
      schedule: const FixedDateSchedule(6),
      amount: Decimal.fromInt(3000),
      isAnchor: false,
    );
    final ProviderContainer container = ProviderContainer(
      overrides: [
        localSettingsProvider.overrideWithValue(await LocalSettings.load()),
        repositoriesProvider.overrideWithValue(repos),
        currentSpaceProvider.overrideWithValue(space),
        spaceClockProvider.overrideWithValue(clock),
      ],
    );
    addTearDown(container.dispose);
    container.listen(periodRefreshProvider, (_, _) {});
    await container.read(customNonWorkingDaysProvider.future);
    await container.read(periodRefreshProvider.future);
    await repos.incomes.updateFutureAmounts(
      rule.id,
      Decimal.fromInt(3500),
      from: clock.today(),
    );

    final Completer<void> dayOffArrived = Completer<void>();
    container.listen(customNonWorkingDaysProvider, (_, next) {
      if (next.value?.isNotEmpty ?? false) dayOffArrived.complete();
    });
    await repos.customDays.add(date: const CalendarDate(2026, 4, 6));
    await dayOffArrived.future;
    await container.read(periodRefreshProvider.future);

    final Income salary = (await repos.incomes.byId(
      incomeSlotId(rule.id, 2026, 4),
    ))!;
    expect(salary.expectedDate, const CalendarDate(2026, 4, 7));
  });
}

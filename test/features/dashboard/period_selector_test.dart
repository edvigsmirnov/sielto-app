import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/period_selector.dart';
import 'package:sielto/features/help/figure_info.dart';
import 'package:sielto/features/periods/period_providers.dart';
import 'package:sielto/features/space/period_ledger.dart';

import '../../support/test_app.dart';

/// The selector as a bottom bar.
void main() {
  setUpAll(() async {
    await initializeTestApp();
    await initializeDateFormatting();
  });

  BudgetPeriod periodOf(
    String id,
    CalendarDate start, {
    bool holidayDataIncomplete = false,
  }) => BudgetPeriod(
    id: id,
    spaceId: 's1',
    periodType: PeriodType.incomeDriven,
    startDate: start,
    endDate: start.addMonths(1).addDays(-1),
    holidayDataIncomplete: holidayDataIncomplete,
    deadlineIsHard: false,
    isDeleted: false,
    syncStatus: SyncStatus.values.first,
    clientEditedAt: DateTime.utc(2026),
    createdAt: DateTime.utc(2026),
  );

  Future<void> pumpSelector(
    WidgetTester tester, {
    required List<BudgetPeriod> periods,
    required BudgetPeriod selected,
  }) async {
    await tester.pumpWidget(
      testApp(
        overrides: [
          incomePeriodsProvider.overrideWithValue(periods),
          selectedPeriodProvider.overrideWithValue(selected),
          periodReachProvider.overrideWith(_NoReach.new),
          todayProvider.overrideWithValue(const CalendarDate(2026, 9, 22)),
        ],
        home: Scaffold(
          body: const SizedBox.expand(key: ValueKey<String>('body')),
          bottomNavigationBar: const SafeArea(
            top: false,
            child: PeriodSelector(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (String side, double dx, String expected)
      in <(String, double, String)>[
        ('left', -200, 'next'),
        ('right', 200, 'previous'),
      ]) {
    testWidgets('a swipe to the $side goes to the $expected period', (
      WidgetTester tester,
    ) async {
      final BudgetPeriod current = periodOf(
        'current',
        const CalendarDate(2026, 9, 5),
      );
      await pumpSelector(
        tester,
        periods: <BudgetPeriod>[
          periodOf('previous', const CalendarDate(2026, 8, 5)),
          current,
          periodOf('next', const CalendarDate(2026, 10, 5)),
        ],
        selected: current,
      );

      await tester.fling(find.byType(PeriodSelector), Offset(dx, 0), 1000);
      await tester.pumpAndSettle();

      expect(
        ProviderScope.containerOf(tester.element(find.byType(PeriodSelector)))
            .read(selectedPeriodIdProvider),
        expected,
      );
    });
  }

  testWidgets('the label shows the first and the last day of the period', (
    WidgetTester tester,
  ) async {
    final BudgetPeriod period = periodOf('p1', const CalendarDate(2026, 9, 5));
    await pumpSelector(
      tester,
      periods: <BudgetPeriod>[period],
      selected: period,
    );

    expect(find.text('September 5 – October 4'), findsOneWidget);
  });

  testWidgets('a tap explains that dates may still shift', (
    WidgetTester tester,
  ) async {
    final BudgetPeriod period = periodOf(
      'p1',
      const CalendarDate(2026, 9, 5),
      holidayDataIncomplete: true,
    );
    await pumpSelector(
      tester,
      periods: <BudgetPeriod>[period],
      selected: period,
    );

    await tester.tap(find.byType(InfoButton));
    await tester.pumpAndSettle();

    expect(find.textContaining('holidays aren’t loaded yet'), findsOneWidget);
  });

  testWidgets('as a bottom bar it stays short and leaves the body its room', (
    WidgetTester tester,
  ) async {
    final BudgetPeriod period = periodOf('p1', const CalendarDate(2026, 9, 5));
    await pumpSelector(
      tester,
      periods: <BudgetPeriod>[period],
      selected: period,
    );
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Next period'), findsOneWidget);

    final double screen = tester.getSize(find.byType(Scaffold)).height;
    expect(tester.getSize(find.byType(PeriodSelector)).height, lessThan(100));
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('body'))).height,
      greaterThan(screen / 2),
    );
  });
}

/// Without the Space dependency; this test has no Space.
class _NoReach extends PeriodReachController {
  @override
  CalendarDate? build() => null;
}

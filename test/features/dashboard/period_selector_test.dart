import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/period_selector.dart';
import 'package:sielto/features/space/period_ledger.dart';

import '../../support/test_app.dart';

/// The selector as a bottom bar takes its own height.
void main() {
  setUpAll(() async {
    await initializeTestApp();
    await initializeDateFormatting();
  });

  testWidgets('as a bottom bar it stays short and leaves the body its room', (
    WidgetTester tester,
  ) async {
    final BudgetPeriod period = BudgetPeriod(
      id: 'p1',
      spaceId: 's1',
      periodType: PeriodType.incomeDriven,
      startDate: const CalendarDate(2026, 9, 5),
      endDate: const CalendarDate(2026, 10, 4),
      holidayDataIncomplete: false,
      deadlineIsHard: false,
      isDeleted: false,
      syncStatus: SyncStatus.values.first,
      clientEditedAt: DateTime.utc(2026),
      createdAt: DateTime.utc(2026),
    );

    await tester.pumpWidget(
      testApp(
        overrides: [
          incomePeriodsProvider.overrideWithValue(<BudgetPeriod>[period]),
          selectedPeriodProvider.overrideWithValue(period),
          periodReachProvider.overrideWith(_NoReach.new),
          todayProvider.overrideWithValue(const CalendarDate(2026, 9, 22)),
        ],
        home: const Scaffold(
          body: SizedBox.expand(key: ValueKey<String>('body')),
          bottomNavigationBar: SafeArea(top: false, child: PeriodSelector()),
        ),
      ),
    );
    await tester.pumpAndSettle();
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

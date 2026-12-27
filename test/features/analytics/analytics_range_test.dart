import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/analytics/analytics_parts.dart';
import 'package:sielto/features/analytics/analytics_range.dart';

/// Analytics calendar ranges.
void main() {
  setUpAll(initializeDateFormatting);

  AnalyticsRange range(RangeUnit unit, CalendarDate anchor) =>
      AnalyticsRange(unit: unit, anchor: anchor);

  BudgetPeriod period(CalendarDate start, CalendarDate end) => BudgetPeriod(
    id: start.toString(),
    spaceId: 'space',
    periodType: PeriodType.incomeDriven,
    startDate: start,
    endDate: end,
    holidayDataIncomplete: false,
    deadlineIsHard: false,
    isDeleted: false,
    syncStatus: SyncStatus.synced,
    clientEditedAt: DateTime.utc(2026),
    createdAt: DateTime.utc(2026),
  );

  group('periods', () {
    const CalendarDate today = CalendarDate(2026, 3, 10);
    final BudgetPeriod first = period(
      const CalendarDate(2026, 3, 5),
      const CalendarDate(2026, 4, 4),
    );
    final BudgetPeriod second = period(
      const CalendarDate(2026, 4, 5),
      const CalendarDate(2026, 5, 4),
    );
    final List<BudgetPeriod> periods = <BudgetPeriod>[first, second];

    AnalyticsRange? stepped(BudgetPeriod from, int by) => steppedRange(
      periodRange(from, today),
      by,
      periods: periods,
      today: today,
    );

    test('the arrows move to the neighbouring period and stop at the ends', () {
      expect(stepped(first, 1), periodRange(second, today));
      expect(stepped(second, -1), periodRange(first, today));
      expect(stepped(first, -1), isNull);
      expect(stepped(second, 1), isNull);
    });

    for (final (String shown, CalendarDate anchor, BudgetPeriod expected)
        in <(String, CalendarDate, BudgetPeriod)>[
          (
            'a month that starts before the first period',
            const CalendarDate(2026, 3, 1),
            first,
          ),
          (
            'a month inside the periods',
            const CalendarDate(2026, 5, 1),
            second,
          ),
          ('a month after the last', const CalendarDate(2026, 8, 1), second),
        ]) {
      test('from $shown the unit goes to a period', () {
        expect(
          rangeInUnit(
            range(RangeUnit.month, anchor),
            RangeUnit.period,
            periods: periods,
            today: today,
          ),
          periodRange(expected, today),
        );
      });
    }

    test('from the last day of a period the unit goes to that period', () {
      final AnalyticsRange lastDay = AnalyticsRange.between(
        RangeUnit.custom,
        first.endDate!,
        const CalendarDate(2026, 4, 10),
      );

      expect(
        rangeInUnit(lastDay, RangeUnit.period, periods: periods, today: today),
        periodRange(first, today),
      );
    });
  });

  test('the label names the year unless it is this year', () {
    const CalendarDate today = CalendarDate(2026, 12, 22);
    String label(CalendarDate anchor) => rangeLabel(
      range(RangeUnit.quarter, anchor),
      DateLabels('en'),
      today: today,
    );
    expect(label(const CalendarDate(2026, 10, 1)), 'October 1 – December 31');
    expect(
      label(const CalendarDate(2025, 10, 1)),
      'October 1, 2025 – December 31, 2025',
    );
  });

  group('month', () {
    test('spans the whole calendar month', () {
      final AnalyticsRange r = range(
        RangeUnit.month,
        const CalendarDate(2026, 8, 14),
      );
      expect(r.from, const CalendarDate(2026, 8, 1));
      expect(r.to, const CalendarDate(2026, 8, 31));
    });

    test('February knows its own length', () {
      expect(
        range(RangeUnit.month, const CalendarDate(2028, 2, 14)).to,
        const CalendarDate(2028, 2, 29),
      );
    });

    test('stepping from the 31st does not skip a month', () {
      // addMonths on the 31st clamps; stepping normalises to the first.
      AnalyticsRange r = range(
        RangeUnit.month,
        const CalendarDate(2026, 1, 31),
      );
      final List<int> months = <int>[];
      for (int i = 0; i < 4; i++) {
        r = r.step(1);
        months.add(r.from.month);
      }
      expect(months, <int>[2, 3, 4, 5]);
    });

    test('stepping back crosses a year boundary', () {
      final AnalyticsRange r = range(
        RangeUnit.month,
        const CalendarDate(2026, 1, 15),
      ).step(-1);
      expect(r.from, const CalendarDate(2025, 12, 1));
      expect(r.to, const CalendarDate(2025, 12, 31));
    });
  });

  group('quarter', () {
    test('snaps to the quarter the anchor falls in', () {
      for (final (int month, int first) in const <(int, int)>[
        (1, 1),
        (3, 1),
        (4, 4),
        (6, 4),
        (7, 7),
        (9, 7),
        (10, 10),
        (12, 10),
      ]) {
        final AnalyticsRange r = range(
          RangeUnit.quarter,
          CalendarDate(2026, month, 15),
        );
        expect(r.from.month, first, reason: 'month $month');
      }
    });

    test('runs three whole months', () {
      final AnalyticsRange r = range(
        RangeUnit.quarter,
        const CalendarDate(2026, 8, 14),
      );
      expect(r.from, const CalendarDate(2026, 7, 1));
      expect(r.to, const CalendarDate(2026, 9, 30));
    });

    test('stepping moves a quarter, not a month', () {
      final AnalyticsRange r = range(
        RangeUnit.quarter,
        const CalendarDate(2026, 8, 14),
      ).step(1);
      expect(r.from, const CalendarDate(2026, 10, 1));
      expect(r.to, const CalendarDate(2026, 12, 31));
    });

    test('four steps make a year', () {
      AnalyticsRange r = range(
        RangeUnit.quarter,
        const CalendarDate(2026, 2, 3),
      );
      for (int i = 0; i < 4; i++) {
        r = r.step(1);
      }
      expect(r.from, const CalendarDate(2027, 1, 1));
    });
  });

  group('year', () {
    test('spans January to December', () {
      final AnalyticsRange r = range(
        RangeUnit.year,
        const CalendarDate(2026, 8, 14),
      );
      expect(r.from, const CalendarDate(2026, 1, 1));
      expect(r.to, const CalendarDate(2026, 12, 31));
    });

    test('stepping moves a whole year', () {
      expect(
        range(RangeUnit.year, const CalendarDate(2026, 8, 14)).step(-2).from,
        const CalendarDate(2024, 1, 1),
      );
    });
  });

  group('another unit', () {
    final AnalyticsRange shown = AnalyticsRange.between(
      RangeUnit.period,
      const CalendarDate(2026, 11, 25),
      const CalendarDate(2026, 12, 24),
    );
    AnalyticsRange month(CalendarDate today) => rangeInUnit(
      shown,
      RangeUnit.month,
      periods: const <BudgetPeriod>[],
      today: today,
    );

    test('is the one around today while the range holds today', () {
      final AnalyticsRange december = month(const CalendarDate(2026, 12, 10));
      expect(december.from, const CalendarDate(2026, 12, 1));
      expect(december.to, const CalendarDate(2026, 12, 31));
    });

    test('is the one around the first day of any other range', () {
      final AnalyticsRange november = month(const CalendarDate(2027, 2, 10));
      expect(november.from, const CalendarDate(2026, 11, 1));
      expect(november.to, const CalendarDate(2026, 11, 30));
    });
  });

  group('custom', () {
    test('steps by its own length', () {
      final AnalyticsRange r = AnalyticsRange.between(
        RangeUnit.custom,
        const CalendarDate(2026, 9, 14),
        const CalendarDate(2026, 9, 23),
      );
      expect(r.step(1).from, const CalendarDate(2026, 9, 24));
      expect(r.step(1).to, const CalendarDate(2026, 10, 3));
      expect(r.step(-1).from, const CalendarDate(2026, 9, 4));
    });

    test('switching to a month keeps the first day\'s month', () {
      final AnalyticsRange r = rangeInUnit(
        AnalyticsRange.between(
          RangeUnit.custom,
          const CalendarDate(2026, 9, 14),
          const CalendarDate(2026, 10, 3),
        ),
        RangeUnit.month,
        periods: const <BudgetPeriod>[],
        today: const CalendarDate(2026, 12, 22),
      );
      expect(r.from, const CalendarDate(2026, 9, 1));
      expect(r.to, const CalendarDate(2026, 9, 30));
    });
  });

  test('ranges are equal when unit and dates are', () {
    AnalyticsRange september(RangeUnit unit) => AnalyticsRange.between(
      unit,
      const CalendarDate(2026, 9, 1),
      const CalendarDate(2026, 9, 30),
    );
    expect(september(RangeUnit.period), september(RangeUnit.period));
    expect(september(RangeUnit.period), isNot(september(RangeUnit.custom)));
  });
}

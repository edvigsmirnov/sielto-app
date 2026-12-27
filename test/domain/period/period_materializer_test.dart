import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/domain/period/period_materializer.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/schedule/working_days.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';

CalendarDate d(String iso) => CalendarDate.parse(iso);

int lengthOf(MaterializedPeriod p) => p.startDate.daysUntil(p.endDate!) + 1;

List<String> rulesOf(MaterializedPeriod p) => <String>[
  for (final ({String ruleId, String month}) anchor in p.anchors) anchor.ruleId,
];

void main() {
  final WorkingDayCalendar weekends = WorkingDayCalendar.weekendsOnly();

  List<MaterializedPeriod> run(
    List<AnchorSchedule> anchors, {
    String from = '2026-03-10',
    WorkingDayCalendar? calendar,
    int count = 6,
  }) => PeriodMaterializer.materialize(
    anchors: anchors,
    from: d(from),
    calendar: calendar ?? weekends,
    count: count,
  );

  AnchorSchedule fixed(String id, int day) =>
      AnchorSchedule(ruleId: id, schedule: FixedDateSchedule(day));

  group('single anchor', () {
    test('produces the horizon of periods', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('salary', 26),
      ]);
      expect(periods, hasLength(6));
    });

    test('boundaries are inclusive and abut without gaps', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('salary', 15),
      ]);
      for (int i = 0; i < periods.length - 1; i++) {
        expect(periods[i].endDate!.addDays(1), periods[i + 1].startDate);
      }
    });

    test('the first period is the one containing the start date', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('salary', 26),
      ], from: '2026-03-10');
      expect(periods.first.startDate, d('2026-02-26'));
      expect(periods.first.endDate, d('2026-03-25'));
    });

    test('every period is at least one day long', () {
      for (final int day in <int>[1, 15, 28, 31]) {
        final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
          fixed('salary', day),
        ]);
        for (final MaterializedPeriod p in periods) {
          expect(lengthOf(p), greaterThanOrEqualTo(1), reason: 'day $day: $p');
        }
      }
    });

    test('the last period ten years ahead has its end', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('salary', 7),
      ], count: 121);
      expect(
        (periods.last.startDate, periods.last.endDate),
        (d('2036-03-07'), d('2036-04-06')),
      );
    });

    test('a year boundary inside the horizon is crossed cleanly', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('salary', 26),
      ], from: '2026-10-01');
      final Set<int> years = periods
          .map((MaterializedPeriod p) => p.startDate.year)
          .toSet();
      expect(years, containsAll(<int>[2026, 2027]));
      for (int i = 0; i < periods.length - 1; i++) {
        expect(periods[i].endDate!.addDays(1), periods[i + 1].startDate);
      }
    });

    test('a February anchor survives a leap year', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('salary', 31),
      ], from: '2028-01-15');
      final List<String> anchors = periods
          .map((MaterializedPeriod p) => p.anchorDate.toIso())
          .toList();
      // 31 clamps to 29 in a leap February; 2028-02-29 is a Tuesday.
      expect(anchors, contains('2028-02-29'));
    });

    test('the window is carried onto the period', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        AnchorSchedule(
          ruleId: 'salary',
          schedule: const DateRangeSchedule(23, 25),
        ),
      ]);
      for (final MaterializedPeriod p in periods) {
        expect(p.windowEnd, p.anchorDate);
        expect(p.windowStart.isAfter(p.anchorDate), isFalse);
      }
    });
  });

  group('two anchors', () {
    test('the period splits between them', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('mine', 10),
        fixed('partner', 25),
      ], from: '2026-03-01');
      final List<String> anchors = periods
          .take(3)
          .map((MaterializedPeriod p) => p.anchorDate.toIso())
          .toList();
      expect(anchors, <String>['2026-02-25', '2026-03-10', '2026-03-25']);
    });

    test('coincident anchors merge instead of making a zero-length period', () {
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('mine', 15),
        fixed('partner', 15),
      ]);
      for (final MaterializedPeriod p in periods) {
        expect(p.anchors, hasLength(2));
        expect(rulesOf(p), containsAll(<String>['mine', 'partner']));
        expect(lengthOf(p), greaterThanOrEqualTo(1));
      }
    });

    test('a merged period keeps the widest window', () {
      // 31 Oct 2026 is a Saturday: the range may land on Monday 2 Nov, but
      // anchors on Friday the 30th, inside its month.
      final List<MaterializedPeriod> periods = run(<AnchorSchedule>[
        fixed('bonus', 30),
        const AnchorSchedule(
          ruleId: 'salary',
          schedule: DateRangeSchedule(29, 31),
        ),
      ], from: '2026-10-31');
      final MaterializedPeriod merged = periods.first;
      expect(merged.anchorDate, d('2026-10-30'));
      expect(merged.windowEnd, d('2026-11-02'));
    });

    test('anchors that only sometimes coincide merge only then', () {
      final List<MaterializedPeriod> periods = run(
        <AnchorSchedule>[fixed('a', 28), fixed('b', 30)],
        from: '2026-02-01',
        count: 4,
      );
      // 28 February is a Saturday at the end of the month: both move back to
      // Friday. 28 March moves on to Monday the 30th. April has no overlap.
      expect(
        <String, List<String>>{
          for (final MaterializedPeriod p in periods)
            p.startDate.toIso(): rulesOf(p),
        },
        <String, List<String>>{
          '2026-01-30': <String>['b'],
          '2026-02-27': <String>['a', 'b'],
          '2026-03-30': <String>['a', 'b'],
          '2026-04-28': <String>['a'],
        },
      );
    });

    test('every period has an end, however many anchors fall before from', () {
      final List<MaterializedPeriod> periods = run(
        <AnchorSchedule>[fixed('advance', 5), fixed('salary', 20)],
        from: '2026-03-25',
        count: 5,
      );
      expect(periods, hasLength(5));
      expect(
        periods.every((MaterializedPeriod p) => p.endDate != null),
        isTrue,
      );
    });

    test('back-to-back anchors give a one-day period, not a broken one', () {
      final List<MaterializedPeriod> periods = run(
        <AnchorSchedule>[fixed('a', 14), fixed('b', 15)],
        from: '2026-06-01',
        count: 4,
      );
      final Iterable<int?> lengths = periods.map(
        (MaterializedPeriod p) => lengthOf(p),
      );
      expect(lengths, everyElement(greaterThanOrEqualTo(1)));
      expect(lengths, contains(1));
    });
  });

  group('edge cases', () {
    test('no anchors means no periods, which is a valid state', () {
      expect(run(const <AnchorSchedule>[]), isEmpty);
    });

    test('holidays move the anchor and the boundary with it', () {
      final WorkingDayCalendar calendar = WorkingDayCalendar(
        holidays: <CalendarDate>{d('2026-05-01')},
      );
      final List<MaterializedPeriod> periods = run(
        <AnchorSchedule>[fixed('salary', 1)],
        from: '2026-04-15',
        calendar: calendar,
        count: 2,
      );
      final MaterializedPeriod may = periods.firstWhere(
        (MaterializedPeriod p) => p.anchorDate.month == 5,
      );
      // 1 May is a Friday and a holiday: the anchor moves to Monday.
      expect(may.anchorDate, d('2026-05-04'));
      expect(may.windowStart, d('2026-04-30'));
    });

    test('a weekday rule anchors every month of a year', () {
      final List<MaterializedPeriod> periods = run(
        <AnchorSchedule>[
          AnchorSchedule(
            ruleId: 'salary',
            schedule: const WeekdayRuleSchedule(
              WeekdayOrdinal.last,
              Weekday.friday,
            ),
          ),
        ],
        from: '2026-01-01',
        count: 12,
      );
      expect(periods, hasLength(12));
      for (final MaterializedPeriod p in periods) {
        expect(p.anchorDate.weekday, DateTime.friday);
      }
    });
  });
}

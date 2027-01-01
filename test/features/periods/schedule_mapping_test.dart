import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/schedule_mapping.dart';

import '../../support/test_app.dart';

IncomeRecurrenceRule weekdayRule(WeekdayOrdinal ordinal, Weekday weekday) {
  final DateTime created = DateTime.utc(2026, 3, 10);
  return IncomeRecurrenceRule(
    isDeleted: false,
    syncStatus: SyncStatus.pending,
    clientEditedAt: created,
    id: 'rule',
    spaceId: 'space',
    title: 'Salary',
    isAnchor: true,
    scheduleType: ScheduleType.weekdayRule,
    weekdayOrdinal: ordinal,
    weekdayDay: weekday,
    createdAt: created,
  );
}

IncomeRecurrenceRule boundaryRule(BoundaryAnchor anchor, int count) {
  final DateTime created = DateTime.utc(2026, 3, 10);
  return IncomeRecurrenceRule(
    isDeleted: false,
    syncStatus: SyncStatus.pending,
    clientEditedAt: created,
    id: 'rule',
    spaceId: 'space',
    title: 'Salary',
    isAnchor: true,
    scheduleType: ScheduleType.boundaryDays,
    boundaryAnchor: anchor,
    boundaryCount: count,
    createdAt: created,
  );
}

IncomeRecurrenceRule rangeRule(int? start, int? end) {
  final DateTime created = DateTime.utc(2026, 3, 10);
  return IncomeRecurrenceRule(
    isDeleted: false,
    syncStatus: SyncStatus.pending,
    clientEditedAt: created,
    id: 'rule',
    spaceId: 'space',
    title: 'Salary',
    isAnchor: true,
    scheduleType: ScheduleType.dateRange,
    dateRangeStart: start,
    dateRangeEnd: end,
    createdAt: created,
  );
}

void main() {
  setUpAll(initializeTestApp);

  Future<List<String>> summariesIn(
    WidgetTester tester,
    Locale locale,
    List<IncomeRecurrenceRule> rules,
  ) async {
    late List<String> summaries;
    await tester.pumpWidget(
      testApp(
        locale: locale,
        home: Builder(
          builder: (BuildContext context) {
            summaries = rules.map(scheduleSummary).toList();
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return summaries;
  }

  for (final (Locale locale, List<String> texts) in <(Locale, List<String>)>[
    (
      AppLocales.en,
      <String>[
        'First day of the month',
        'First 2 days of the month',
        'Last day of the month',
        'Last 5 days of the month',
      ],
    ),
    (
      AppLocales.ru,
      <String>[
        'Первый день месяца',
        'Первые 2 дня месяца',
        'Последний день месяца',
        'Последние 5 дней месяца',
      ],
    ),
  ]) {
    testWidgets('one day at an end of the month has no number, '
        '${locale.languageCode}', (WidgetTester tester) async {
      expect(
        await summariesIn(tester, locale, <IncomeRecurrenceRule>[
          boundaryRule(BoundaryAnchor.start, 1),
          boundaryRule(BoundaryAnchor.start, 2),
          boundaryRule(BoundaryAnchor.end, 1),
          boundaryRule(BoundaryAnchor.end, 5),
        ]),
        texts,
      );
    });
  }

  testWidgets('a Russian weekday rule agrees in gender with the weekday', (
    WidgetTester tester,
  ) async {
    expect(
      await summariesIn(tester, AppLocales.ru, <IncomeRecurrenceRule>[
        weekdayRule(WeekdayOrdinal.first, Weekday.monday),
        weekdayRule(WeekdayOrdinal.first, Weekday.wednesday),
        weekdayRule(WeekdayOrdinal.second, Weekday.sunday),
        weekdayRule(WeekdayOrdinal.third, Weekday.saturday),
        weekdayRule(WeekdayOrdinal.last, Weekday.friday),
      ]),
      <String>[
        'Первый понедельник',
        'Первая среда',
        'Второе воскресенье',
        'Третья суббота',
        'Последняя пятница',
      ],
    );
  });

  for (final (int? start, int? end) in <(int?, int?)>[
    (25, 23),
    (null, 23),
    (25, null),
  ]) {
    test('a stored range from $start to $end gives no schedule', () {
      expect(scheduleOf(rangeRule(start, end)), isNull);
    });
  }

  testWidgets('every pair of ordinal and weekday has an English text', (
    WidgetTester tester,
  ) async {
    String capitalised(String name) =>
        name[0].toUpperCase() + name.substring(1);

    expect(
      await summariesIn(tester, AppLocales.en, <IncomeRecurrenceRule>[
        for (final WeekdayOrdinal ordinal in WeekdayOrdinal.values)
          for (final Weekday weekday in Weekday.values)
            weekdayRule(ordinal, weekday),
      ]),
      <String>[
        for (final WeekdayOrdinal ordinal in WeekdayOrdinal.values)
          for (final Weekday weekday in Weekday.values)
            '${capitalised(ordinal.name)} ${capitalised(weekday.name)}',
      ],
    );
  });
}

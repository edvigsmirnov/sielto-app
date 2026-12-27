import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/holidays/holiday_source.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/payments/recurrence.dart';

/// Bundled holidays, read through the real asset bundle.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const HolidayBundle bundle = HolidayBundle();

  List<String> bundledCodes() {
    final Object? parsed = jsonDecode(
      File('assets/holidays/index.json').readAsStringSync(),
    );
    return <String>[
      for (final Object? c in parsed! as List<dynamic>) c! as String,
    ];
  }

  test('index.json lists a file for every code, and no extras', () {
    final List<String> codes = bundledCodes();
    expect(codes, isNotEmpty);
    for (final String code in codes) {
      expect(
        File('assets/holidays/$code.json').existsSync(),
        isTrue,
        reason: '$code is in index.json but has no dictionary file',
      );
    }

    final Set<String> onDisk = Directory('assets/holidays')
        .listSync()
        .map((FileSystemEntity e) => e.uri.pathSegments.last)
        .where((String n) => n.endsWith('.json'))
        .map((String n) => n.substring(0, n.length - 5))
        // Manifest and name files, not holiday data.
        .where(
          (String n) =>
              n != 'index' &&
              !n.startsWith('countries') &&
              !n.startsWith('regions'),
        )
        .toSet();
    expect(onDisk, codes.toSet(), reason: 'index.json and the files disagree');
  });

  test('every bundled holiday has a name', () async {
    for (final String code in bundledCodes()) {
      final Map<CalendarDate, List<String>> names = await bundle.namesFor(code);
      final List<CalendarDate> dates = (await bundle.datesFor(code, 2026))!;
      for (final CalendarDate d in dates) {
        expect(names[d], isNotEmpty, reason: '$code $d has no name');
      }
    }
  });

  for (final (String country, String language, List<String> newYear)
      in <(String, String, List<String>)>[
        ('DE', 'en', <String>["New Year's Day", 'Neujahr']),
        ('DE', 'ru', <String>["New Year's Day", 'Neujahr']),
        ('DE', 'de', <String>['Neujahr']),
        ('CH', 'de', <String>['Neujahr']),
        ('RU', 'ru', <String>['Новый год']),
        ('RU', 'de', <String>["New Year's Day", 'Новый год']),
      ]) {
    test('holidays of $country for a reader of "$language"', () async {
      final Map<CalendarDate, List<String>> names = await bundle.namesFor(
        country,
        language: language,
      );
      expect(names[const CalendarDate(2026, 1, 1)], newYear);
    });
  }

  test('the days are those of the year asked for', () async {
    final List<CalendarDate> germany = (await bundle.datesFor('DE', 2026))!;
    expect(germany.map((CalendarDate d) => d.year).toSet(), <int>{2026});
    // Easter Monday.
    expect(germany, contains(const CalendarDate(2026, 4, 6)));
  });

  test(
    'a day that only authorities or schools have off is not bundled',
    () async {
      final List<CalendarDate> netherlands = (await const HolidayBundle()
          .datesFor('NL', 2026))!;

      expect(netherlands, contains(const CalendarDate(2026, 4, 27)));
      // Good Friday and Liberation Day.
      expect(netherlands, isNot(contains(const CalendarDate(2026, 4, 3))));
      expect(netherlands, isNot(contains(const CalendarDate(2026, 5, 5))));
    },
  );

  test('a region adds its own days to the nationwide ones', () async {
    final List<CalendarDate> germany = (await bundle.datesFor('DE', 2026))!;
    final List<CalendarDate> bavaria = (await bundle.datesFor(
      'DE',
      2026,
      region: 'DE-BY',
    ))!;
    const CalendarDate epiphany = CalendarDate(2026, 1, 6);
    expect(germany, isNot(contains(epiphany)));
    expect(bavaria, containsAll(<Object>[...germany, epiphany]));
  });

  test('every region has a name and every regional day too', () async {
    final Map<String, dynamic> english = jsonDecode(
      File('assets/holidays/regions.en.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    for (final String code in bundledCodes()) {
      final Map<String, Map<String, dynamic>> regions = await bundle.regionsOf(
        code,
      );
      final Map<CalendarDate, List<String>> names = await bundle.namesFor(code);
      for (final MapEntry<String, Map<String, dynamic>> r in regions.entries) {
        expect(english[r.key], isNotNull, reason: '${r.key} has no name');
        for (final Object? d
            in r.value['2026'] as List<dynamic>? ?? <Object>[]) {
          expect(
            names[CalendarDate.parse(d! as String)],
            isNotEmpty,
            reason: '${r.key} $d has no name',
          );
        }
      }
    }
  });

  test('every bundled country loads through the asset bundle', () async {
    for (final String code in bundledCodes()) {
      final List<CalendarDate>? dates = await bundle.datesFor(code, 2026);
      expect(dates, isNotNull, reason: '$code did not load from assets');
      expect(dates, isNotEmpty, reason: '$code loaded but is empty');
    }
  });

  test(
    'a country outside the bundle returns null, not an empty list',
    () async {
      // Null, not empty: the caller then tries the network.
      expect(await bundle.datesFor('ZZ', 2026), isNull);
      expect(await bundle.datesFor('QQ', 2026), isNull);
    },
  );

  test('the bundled span stays ahead of the recurrence horizon', () async {
    // Bundled years must cover the recurrence horizon.
    final int needed =
        DateTime.now().year + (recurrenceHorizonMonths / 12).ceil();
    final List<CalendarDate>? dates = await bundle.datesFor('DE', needed);
    expect(
      dates,
      isNotNull,
      reason:
          'the bundle stops before $needed; regenerate it with '
          'tools/fetch_holidays.py --years',
    );
  });

  test('countries.json is a superset of the bundled codes', () async {
    final Object? parsed = jsonDecode(
      await rootBundle.loadString('assets/holidays/countries.json'),
    );
    final Set<String> offered = <String>{
      for (final Object? row in parsed! as List<dynamic>)
        (row! as Map<String, dynamic>)['code']! as String,
    };
    expect(offered, containsAll(bundledCodes()));
  });
}

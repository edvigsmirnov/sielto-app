import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sielto/core/holidays/holiday_source.dart';
import 'package:sielto/domain/value/calendar_date.dart';

Map<String, Object?> day(
  String date,
  List<String> types, {
  List<String>? counties,
}) => <String, Object?>{
  'date': date,
  'global': counties == null,
  'counties': counties,
  'types': types,
};

void main() {
  /// The days the app takes from an answer with [days].
  Future<List<String>?> datesOf(
    List<Map<String, Object?>> days, {
    String? region,
  }) async {
    final List<CalendarDate>? dates = await NagerHolidayApi(
      client: MockClient(
        (http.Request _) async => http.Response(jsonEncode(days), 200),
      ),
    ).fetch('NL', 2026, region: region);
    return dates?.map((CalendarDate d) => d.toString()).toList();
  }

  test('only public and bank holidays count as days off', () async {
    expect(
      await datesOf(<Map<String, Object?>>[
        day('2026-01-01', <String>['Public']),
        day('2026-04-03', <String>['School', 'Authorities', 'Observance']),
        day('2026-05-05', <String>['Optional', 'Bank']),
        day('2026-12-05', <String>['Observance']),
      ]),
      <String>['2026-01-01', '2026-05-05'],
    );
  });

  test('a region adds its own public holidays, not its school days', () async {
    expect(
      await datesOf(<Map<String, Object?>>[
        day('2026-01-06', <String>['Public'], counties: <String>['NL-A']),
        day('2026-02-02', <String>['School'], counties: <String>['NL-A']),
        day('2026-03-03', <String>['Public'], counties: <String>['NL-B']),
      ], region: 'nl-a'),
      <String>['2026-01-06'],
    );
  });
}

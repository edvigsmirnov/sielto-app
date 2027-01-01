import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/analytics/range_dialog.dart';

import '../../support/test_app.dart';

typedef _Range = (CalendarDate, CalendarDate);

void main() {
  setUpAll(initializeTestApp);

  /// Opens the dialog for March 10 to 20, picks [day] in the field that shows
  /// [field] and answers with [button].
  Future<_Range?> choose(
    WidgetTester tester, {
    required String field,
    required int day,
    String button = 'Show',
  }) async {
    _Range? answer;
    await tester.pumpWidget(
      testApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () async => answer = await askDateRange(
                context,
                from: const CalendarDate(2026, 3, 10),
                to: const CalendarDate(2026, 3, 20),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(field));
    await tester.pumpAndSettle();
    await tester.tap(find.text('$day').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
    return answer;
  }

  CalendarDate march(int day) => CalendarDate(2026, 3, day);

  for (final (String field, int day, int from, int to)
      in <(String, int, int, int)>[
        ('March 10', 12, 12, 20),
        ('March 10', 25, 25, 25),
        ('March 20', 15, 10, 15),
        ('March 20', 5, 5, 5),
      ]) {
    testWidgets('$field changed to $day gives March $from to $to', (
      WidgetTester tester,
    ) async {
      expect(await choose(tester, field: field, day: day), (
        march(from),
        march(to),
      ));
    });
  }

  testWidgets('Cancel gives no range', (WidgetTester tester) async {
    expect(
      await choose(tester, field: 'March 10', day: 12, button: 'Cancel'),
      isNull,
    );
  });
}

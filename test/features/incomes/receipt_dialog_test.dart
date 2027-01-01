import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/incomes/receipt_dialog.dart';

import '../../support/test_app.dart';

void main() {
  const String note = 'This date doesn’t change the numbers.';
  late LocalSettings settings;

  setUpAll(initializeTestApp);
  setUp(() async => settings = await freshSettings());

  testWidgets('another date of receipt says what it changes', (
    WidgetTester tester,
  ) async {
    CalendarDate? answer;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        testApp(
          overrides: [localSettingsProvider.overrideWithValue(settings)],
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () async => answer = await askReceiptDate(
                context,
                expected: const CalendarDate(2026, 3, 20),
                isAnchor: false,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await pumpUntilIdle(tester);
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(note), findsNothing);

    await tester.tap(find.byIcon(Icons.calendar_today_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text(note), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(answer, const CalendarDate(2026, 3, 18));
    await unmount(tester);
  });
}

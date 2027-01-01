import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/features/help/help_page.dart';

import '../../support/test_app.dart';

/// The topic on gestures follows the way the device is used.
void main() {
  setUpAll(initializeTestApp);

  for (final (
        TargetPlatform platform,
        String title,
        String line,
        String otherTitle,
      )
      in <(TargetPlatform, String, String, String)>[
        (
          TargetPlatform.android,
          'Gestures',
          'Swipe right: delete.',
          'Keyboard and mouse',
        ),
        (
          TargetPlatform.linux,
          'Keyboard and mouse',
          'Ctrl+N: new expense.',
          'Gestures',
        ),
      ]) {
    testWidgets('Help on ${platform.name} explains "$title"', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(testApp(home: const HelpPage()));
      await tester.pumpAndSettle();
      expect(find.text(otherTitle), findsNothing);

      await tester.tap(find.text(title));
      await tester.pumpAndSettle();

      expect(find.text(line), findsOneWidget);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('headings inside a Help section are smaller than its title', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(testApp(home: const HelpPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gestures'));
    await tester.pumpAndSettle();

    double sizeOf(String text) =>
        tester.widget<Text>(find.text(text)).style!.fontSize!;

    expect(sizeOf('Expenses and incomes'), lessThan(sizeOf('Gestures')));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

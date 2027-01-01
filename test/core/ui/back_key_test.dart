import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/ui/action_sheet.dart';

/// Keys on a page that has somewhere to go back to, on desktop.
void main() {
  for (final (LogicalKeyboardKey key, String shown)
      in <(LogicalKeyboardKey, String)>[
        (LogicalKeyboardKey.backspace, 'first'),
        (LogicalKeyboardKey.keyA, 'second'),
      ]) {
    testWidgets('${key.debugName} leaves the $shown page on screen', (
      WidgetTester tester,
    ) async {
      // The test framework drops key handlers after each test.
      trackPointer();
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const Text('first')),
      );
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Focus(autofocus: true, child: Text('second')),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();

      debugDefaultTargetPlatformOverride = null;
      expect(find.text(shown), findsOneWidget);
    });
  }
}

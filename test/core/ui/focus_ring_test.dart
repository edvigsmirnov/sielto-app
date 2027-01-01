import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/focus_ring.dart';

/// Paints what [FocusRing] draws over the app at the time of the call.
void Function(Canvas) ringPainter(WidgetTester tester) {
  final Finder layer = find
      .descendant(
        of: find.byType(FocusRing),
        matching: find.byType(CustomPaint),
      )
      .first;
  return (Canvas canvas) => tester
      .widget<CustomPaint>(layer)
      .foregroundPainter!
      .paint(canvas, const Size(800, 600));
}

Widget ringedApp(Widget body) => MaterialApp(
  theme: SageTheme.light,
  builder: (BuildContext context, Widget? child) => FocusRing(child: child!),
  home: Scaffold(body: body),
);

PaintPattern paintsRingAround(WidgetTester tester, String label) =>
    paints..something((Symbol method, List<dynamic> arguments) {
      if (method != #drawRRect) return false;
      return (arguments.first as RRect).outerRect.contains(
        tester.getCenter(find.text(label)),
      );
    });

void main() {
  testWidgets('rings the focused control only under the keyboard', (
    WidgetTester tester,
  ) async {
    trackPointer();
    await tester.pumpWidget(
      ringedApp(
        Center(
          child: TextButton(onPressed: () {}, child: const Text('Go')),
        ),
      ),
    );
    final void Function(Canvas) ring = ringPainter(tester);
    expect(ring, isNot(paints..rrect()));

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(ring, paints..rrect());

    await tester.tap(find.text('Go'));
    await tester.pump();
    expect(ring, isNot(paints..rrect()));
  });

  for (final (String wrap, String from, String to, bool back)
      in const <(String, String, String, bool)>[
        ('back from the first control', 'First', 'Last', true),
        ('on from the last control', 'Last', 'First', false),
      ]) {
    testWidgets('Tab $wrap scrolls to the $to one and rings it', (
      WidgetTester tester,
    ) async {
      trackPointer();
      await tester.pumpWidget(
        ringedApp(
          SingleChildScrollView(
            child: Column(
              children: <Widget>[
                TextButton(onPressed: () {}, child: const Text('First')),
                const SizedBox(height: 2000),
                TextButton(onPressed: () {}, child: const Text('Last')),
              ],
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text(from));
      Focus.of(tester.element(find.text(from))).requestFocus();
      await tester.pump();
      expect(find.text(to).hitTestable(), findsNothing);

      if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(find.text(to).hitTestable(), findsOneWidget);
      expect(ringPainter(tester), paintsRingAround(tester, to));
    });
  }

  testWidgets('Tab from a text field to a control out of view rings it', (
    WidgetTester tester,
  ) async {
    trackPointer();
    // A ListView moves its children only in the frame after the scroll.
    await tester.pumpWidget(
      ringedApp(
        ListView(
          children: <Widget>[
            const TextField(autofocus: true),
            const SizedBox(height: 650),
            TextButton(onPressed: () {}, child: const Text('Last')),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Last').hitTestable(), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    expect(ringPainter(tester), paintsRingAround(tester, 'Last'));
  });
}

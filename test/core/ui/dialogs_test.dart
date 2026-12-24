import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';

void main() {
  late BuildContext context;

  Future<void> pumpHost(
    WidgetTester tester, {
    Size size = const Size(360, 640),
    double textScale = 1,
    double keyboard = 0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      MaterialApp(
        theme: SageTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (BuildContext inner) {
              context = inner;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
  }

  for (final (MandatoryChange change, String label)
      in <(MandatoryChange, String)>[
        (MandatoryChange.move, 'common.move'),
        (MandatoryChange.unpay, 'feed.bulk.unmark.paid'),
        (MandatoryChange.delete, 'common.delete'),
      ]) {
    testWidgets('a mandatory payment is confirmed with $label', (
      WidgetTester tester,
    ) async {
      await pumpHost(tester);
      bool? confirmed;
      confirmMandatory(
        context,
        change,
      ).then((bool answer) => confirmed = answer).ignore();
      await tester.pumpAndSettle();

      await tester.tap(find.text(label));
      await tester.pumpAndSettle();

      expect(confirmed, isTrue);
    });
  }

  for (final (MandatoryChange change, String label, Color color)
      in <(MandatoryChange, String, Color)>[
        (MandatoryChange.move, 'common.move', SageColors.light.accentOn),
        (
          MandatoryChange.unpay,
          'feed.bulk.unmark.paid',
          SageColors.light.accentOn,
        ),
        (MandatoryChange.delete, 'common.delete', SageColors.light.danger),
      ]) {
    testWidgets('$label has its colour in the mandatory question', (
      WidgetTester tester,
    ) async {
      await pumpHost(tester);

      confirmMandatory(context, change).ignore();
      await tester.pumpAndSettle();

      expect(
        DefaultTextStyle.of(tester.element(find.text(label))).style.color,
        color,
      );
    });
  }

  testWidgets('a long title wraps instead of widening the question', (
    WidgetTester tester,
  ) async {
    await pumpHost(tester, size: const Size(1600, 1000));

    confirmDialog(
      context,
      title: List<String>.filled(12, 'title').join(' '),
      body: 'Body',
      confirmLabel: 'Confirm',
    ).ignore();
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(ChoiceGrid)).width, 400);
    expect(
      tester.getCenter(find.byType(ChoiceGrid)).dx,
      tester.getCenter(find.text('Body')).dx,
    );
    expect(tester.getCenter(find.byType(ChoiceGrid)).dx, 800);
  });

  final String longBody = List<String>.filled(
    40,
    'Some words to read.',
  ).join(' ');

  group('a question with a long text fits and can be confirmed', () {
    for (final (Size size, double textScale) in <(Size, double)>[
      (const Size(360, 640), 1),
      (const Size(360, 640), 2),
      (const Size(640, 360), 1),
      (const Size(640, 360), 2),
      (const Size(412, 915), 2),
    ]) {
      testWidgets('$size, text x$textScale', (WidgetTester tester) async {
        await pumpHost(tester, size: size, textScale: textScale);
        bool? confirmed;
        confirmDialog(
          context,
          title: 'Delete everything?',
          body: longBody,
          confirmLabel: 'Confirm',
        ).then((bool answer) => confirmed = answer).ignore();
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Confirm'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();

        expect(confirmed, isTrue);
      });
    }
  });

  testWidgets('the buttons stay in view above a long text', (
    WidgetTester tester,
  ) async {
    await pumpHost(tester);
    confirmDialog(
      context,
      title: 'Delete everything?',
      body: longBody,
      confirmLabel: 'Confirm',
    ).ignore();
    await tester.pumpAndSettle();

    expect(find.text('Confirm').hitTestable(), findsOne);
  });

  group('the action of a sheet can be pressed with the keyboard open', () {
    for (final (Size size, double textScale, double keyboard)
        in <(Size, double, double)>[
          (const Size(360, 640), 1, 260),
          (const Size(360, 640), 2, 260),
          (const Size(640, 360), 1, 180),
          (const Size(640, 360), 1.3, 180),
        ]) {
      testWidgets('$size, text x$textScale', (WidgetTester tester) async {
        await pumpHost(
          tester,
          size: size,
          textScale: textScale,
          keyboard: keyboard,
        );
        int presses = 0;
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (BuildContext _) => FormSheet(
            title: 'Set a budget',
            body: 'How much the plan may cost. Leave it empty to only track.',
            action: FilledButton(
              onPressed: () => presses++,
              child: const Text('Save'),
            ),
            children: const <Widget>[TextField(autofocus: true)],
          ),
        ).ignore();
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Save'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));

        expect(presses, 1);
      });
    }
  });

  group('the message with Undo', () {
    Future<void> showUndo(WidgetTester tester, {VoidCallback? onUndo}) async {
      showUndoSnackbar(
        context,
        message: 'Entry deleted',
        onUndo: onUndo ?? () {},
      );
      await tester.pumpAndSettle();
      await tester.pump(undoWindow * 2);
      await tester.pumpAndSettle();
    }

    testWidgets('closes by itself', (WidgetTester tester) async {
      await pumpHost(tester);
      await showUndo(tester);
      expect(find.text('Entry deleted'), findsNothing);
    });

    testWidgets('stays with a screen reader until Undo is pressed', (
      WidgetTester tester,
    ) async {
      await pumpHost(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      await tester.pump();
      int undone = 0;
      await showUndo(tester, onUndo: () => undone++);
      expect(find.text('Entry deleted'), findsOne);

      await tester.tap(find.text('common.undo'));
      await tester.pumpAndSettle();

      expect(undone, 1);
      expect(find.text('Entry deleted'), findsNothing);
    });
  });
}

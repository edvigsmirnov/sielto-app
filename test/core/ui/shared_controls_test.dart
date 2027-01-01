import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/choice_field.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';

import '../../support/test_app.dart';
import '../theme/sage_contrast.dart';

void main() {
  late BuildContext context;

  setUpAll(initializeTestApp);

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(420, 900),
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (BuildContext inner) {
              context = inner;
              return child;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  group('coverage', () {
    testWidgets('each state has its own sign', (WidgetTester tester) async {
      final List<IconData?> signs = <IconData?>[];
      for (final Coverage coverage in Coverage.values) {
        await pump(tester, Center(child: CoverageDot(coverage)));
        signs.add(tester.widget<Icon>(find.byType(Icon)).icon);
      }
      expect(signs.toSet(), hasLength(Coverage.values.length));
    });

    testWidgets('a long press tells what the sign means', (
      WidgetTester tester,
    ) async {
      await pump(tester, const Center(child: CoverageDot(Coverage.short)));
      await tester.longPress(find.byType(CoverageDot));
      await tester.pumpAndSettle();
      expect(find.text('Runs short before your next income'), findsOne);
    });

    for (final (String name, ThemeData theme) in <(String, ThemeData)>[
      ('light', SageTheme.light),
      ('dark', SageTheme.dark),
    ]) {
      testWidgets('every colour stands out from a card, $name', (
        WidgetTester tester,
      ) async {
        await pump(tester, const SizedBox.shrink(), theme: theme);
        for (final Coverage coverage in Coverage.values) {
          expect(
            contrastRatio(
              CoverageDot.colorOf(context, coverage),
              context.sage.card,
            ),
            greaterThanOrEqualTo(3),
            reason: coverage.name,
          );
        }
      });
    }
  });

  group('a screen reader hears a button', () {
    testWidgets('for a dashed button', (WidgetTester tester) async {
      await pump(tester, DashedButton(label: 'Add one', onTap: () {}));
      expect(
        tester.getSemantics(find.text('Add one')),
        isSemantics(isButton: true, hasTapAction: true, label: 'Add one'),
      );
    });

    testWidgets('for an action of a sheet', (WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await pump(tester, const SizedBox.shrink());
      showActionSheet<int>(
        context,
        title: 'Entry',
        groups: const <List<SheetAction<int>>>[
          <SheetAction<int>>[SheetAction<int>(Icons.add, 'Copy', 1)],
        ],
      ).ignore();
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Copy')),
        isSemantics(isButton: true, hasTapAction: true, label: 'Copy'),
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('for a day in a grid', (WidgetTester tester) async {
      await pump(tester, const SizedBox.shrink());
      pickChoice<int>(
        context,
        title: 'Day',
        options: <int>[for (int day = 1; day <= 28; day++) day],
        value: 3,
        labelOf: (int day) => '$day',
        columns: 7,
      ).ignore();
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('5')),
        isSemantics(isButton: true, hasTapAction: true, label: '5'),
      );
    });
  });

  group('segments', () {
    SegmentedChoice<String> choice(
      List<String> labels, {
      bool enabled = true,
    }) => SegmentedChoice<String>(
      values: labels,
      selected: labels.first,
      labelOf: (String label) => label,
      onChanged: (_) {},
      enabled: enabled,
    );

    testWidgets('with short labels sit in one row', (
      WidgetTester tester,
    ) async {
      await pump(tester, choice(<String>['One', 'Two', 'Three']));
      expect(
        tester.getTopLeft(find.text('One')).dy,
        tester.getTopLeft(find.text('Two')).dy,
      );
    });

    testWidgets('with labels too long for a row stack', (
      WidgetTester tester,
    ) async {
      await pump(
        tester,
        choice(<String>['По дате', 'Текущий период', 'Следующий период']),
        size: const Size(360, 640),
      );
      expect(
        tester.getTopLeft(find.text('Следующий период')).dy,
        greaterThan(tester.getTopLeft(find.text('Текущий период')).dy),
      );
    });

    for (final (bool enabled, String state) in <(bool, String)>[
      (true, 'on'),
      (false, 'off'),
    ]) {
      testWidgets('tell a screen reader that they are $state', (
        WidgetTester tester,
      ) async {
        await pump(tester, choice(<String>['One', 'Two'], enabled: enabled));
        for (final (String label, bool isSelected) in <(String, bool)>[
          ('One', true),
          ('Two', false),
        ]) {
          expect(
            tester.getSemantics(find.text(label)),
            isSemantics(
              label: label,
              isButton: true,
              isSelected: isSelected,
              hasEnabledState: true,
              isEnabled: enabled,
              hasTapAction: enabled,
            ),
          );
        }
      });
    }

    testWidgets('that are off are grey', (WidgetTester tester) async {
      await pump(tester, choice(<String>['One', 'Two'], enabled: false));
      expect(
        <Color?>[
          for (final String label in <String>['One', 'Two'])
            tester.widget<Text>(find.text(label)).style?.color,
        ],
        <Color>[SageColors.light.inkDisabled, SageColors.light.inkDisabled],
      );
    });
  });

  group('a date field', () {
    for (final (bool enabled, String state, Color ink)
        in <(bool, String, Color)>[
          (true, 'on', SageColors.light.ink),
          (false, 'off', SageColors.light.inkDisabled),
        ]) {
      testWidgets('that is $state looks and sounds so', (
        WidgetTester tester,
      ) async {
        await pump(
          tester,
          DateField(label: 'August 14', onTap: enabled ? () {} : null),
        );
        expect(
          tester.getSemantics(find.text('August 14')),
          isSemantics(
            label: 'August 14',
            isButton: true,
            hasEnabledState: true,
            isEnabled: enabled,
            hasTapAction: enabled,
          ),
        );
        expect(tester.widget<Text>(find.text('August 14')).style?.color, ink);
      });
    }
  });

  testWidgets('an error of two lines under a field is shown whole', (
    WidgetTester tester,
  ) async {
    const String error = 'This backup needs a newer version of the app.';
    await pump(
      tester,
      const TextField(decoration: InputDecoration(errorText: error)),
      size: const Size(360, 640),
    );
    final RenderParagraph text = tester.renderObject<RenderParagraph>(
      find.text(error),
    );
    expect(text.didExceedMaxLines, isFalse);
    expect(
      text.getMaxIntrinsicWidth(double.infinity),
      greaterThan(text.size.width),
      reason: 'the error must need more than one line',
    );
  });

  for (final (TargetPlatform platform, bool typesAtOnce, String name)
      in <(TargetPlatform, bool, String)>[
        (TargetPlatform.linux, true, 'on a computer the search has the cursor'),
        (TargetPlatform.android, false, 'on a phone the keyboard stays closed'),
      ]) {
    testWidgets('$name when a list opens', (WidgetTester tester) async {
      await pump(tester, const SizedBox.shrink());
      pickChoice<String>(
        context,
        title: 'Currency',
        options: <String>['Euro', 'Yen'],
        value: 'Euro',
        labelOf: (String currency) => currency,
        search: (hint: 'Search', noneFound: 'None'),
      ).ignore();
      await tester.pumpAndSettle();
      expect(tester.testTextInput.hasAnyClients, typesAtOnce);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('a screen reader hears that the app is loading', (
    WidgetTester tester,
  ) async {
    await pump(tester, const Center(child: LeafLoader()));
    expect(
      tester.getSemantics(find.byType(LeafLoader)),
      isSemantics(label: 'Loading'),
    );
  });

  group('a panel for a control wider than it', () {
    late BuildContext wide;

    // The test binding drops key handlers after each test.
    setUp(trackPointer);

    Future<void> pumpControls(WidgetTester tester) => pump(
      tester,
      Stack(
        children: <Widget>[
          Positioned(
            left: 40,
            top: 40,
            child: TextButton(onPressed: () {}, child: const Text('Far')),
          ),
          Positioned.fill(
            child: Builder(
              builder: (BuildContext inner) {
                wide = inner;
                return const IgnorePointer(child: SizedBox.expand());
              },
            ),
          ),
          Positioned(
            left: 1100,
            top: 400,
            child: TextButton(
              onPressed: () => showPopover<void>(
                wide,
                builder: (BuildContext _) =>
                    const SizedBox(height: 80, child: Text('Panel')),
              ),
              child: const Text('Open'),
            ),
          ),
        ],
      ),
      size: const Size(1400, 900),
    );

    testWidgets('opens below the focused control after a key press', (
      WidgetTester tester,
    ) async {
      await pumpControls(tester);
      await tester.tap(find.text('Far'));
      Focus.of(tester.element(find.text('Open'))).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      final Rect control = tester.getRect(find.byType(TextButton).last);
      final Rect panel = tester.getRect(find.text('Panel'));
      expect(panel.top, inInclusiveRange(control.bottom, control.bottom + 40));
    });

    testWidgets('opens below the click after a click', (
      WidgetTester tester,
    ) async {
      await pumpControls(tester);
      final Offset click = tester.getCenter(find.text('Open'));

      await tester.tapAt(click);
      await tester.pumpAndSettle();

      final Rect panel = tester.getRect(find.text('Panel'));
      expect(panel.top, inInclusiveRange(click.dy, click.dy + 60));
    });
  });
}

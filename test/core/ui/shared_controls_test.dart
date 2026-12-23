import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/choice_field.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

double contrast(Color a, Color b) {
  final double la = a.computeLuminance() + 0.05;
  final double lb = b.computeLuminance() + 0.05;
  return math.max(la, lb) / math.min(la, lb);
}

void main() {
  late BuildContext context;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
  });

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
      EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        startLocale: AppLocales.en,
        saveLocale: false,
        ignorePluralRules: false,
        assetLoader: const _FileAssetLoader(),
        child: Builder(
          builder: (BuildContext outer) => MaterialApp(
            theme: theme ?? SageTheme.light,
            locale: outer.locale,
            supportedLocales: outer.supportedLocales,
            localizationsDelegates: outer.localizationDelegates,
            home: Scaffold(
              body: Builder(
                builder: (BuildContext inner) {
                  context = inner;
                  return child;
                },
              ),
            ),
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
            contrast(CoverageDot.colorOf(context, coverage), context.sage.card),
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

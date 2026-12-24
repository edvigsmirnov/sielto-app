import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/incomes/schedule_editor.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  testWidgets('a screen reader hears which schedule type is chosen', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await tester.pumpWidget(
      testApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScheduleEditor(
              draft: const ScheduleDraft(type: ScheduleType.dateRange),
              onChanged: (ScheduleDraft _) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final ScheduleType type in ScheduleType.values) {
      expect(
        tester.getSemantics(
          find.bySemanticsLabel(tr('schedule.${type.name}.name')),
        ),
        isSemantics(
          isButton: true,
          isSelected: type == ScheduleType.dateRange,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
        reason: type.name,
      );
    }
    handle.dispose();
  });

  testWidgets('the (i) says where an income goes from the end of a month', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      testApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScheduleEditor(
              draft: const ScheduleDraft(),
              onChanged: (ScheduleDraft _) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Weekends and holidays'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'If the date falls on a weekend or holiday, the income moves to the '
        'next working day, or to the one before if the next is in another '
        'month.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a schedule type has room for all its lines at 200 % text size', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(360, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        locale: AppLocales.de,
        textScale: 2,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScheduleEditor(
              draft: const ScheduleDraft(type: ScheduleType.weekdayRule),
              onChanged: (ScheduleDraft _) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final String name in <String>[
      'Ein festes Datum',
      'Ein Wochentag',
      'Mehrere mögliche Tage',
      'Anfang oder Ende des Monats',
    ]) {
      final RenderParagraph shown = paragraphOf(tester, find.text(name));
      expect(
        shown.size.height,
        shown.getMinIntrinsicHeight(shown.size.width),
        reason: name,
      );
    }
  });
}

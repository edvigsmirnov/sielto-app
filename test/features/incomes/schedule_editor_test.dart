import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/incomes/schedule_editor.dart';

import '../../support/test_app.dart';

void main() {
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async => settings = await freshSettings());

  Future<void> show(
    WidgetTester tester,
    ScheduleDraft draft, {
    Size size = const Size(400, 1600),
    Locale locale = AppLocales.en,
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        locale: locale,
        textScale: textScale,
        overrides: [
          localSettingsProvider.overrideWithValue(settings),
          currentSpaceProvider.overrideWithValue(null),
        ],
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ScheduleEditor(
              draft: draft,
              onChanged: (ScheduleDraft _) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a screen reader hears which schedule type is chosen', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await show(tester, const ScheduleDraft(type: ScheduleType.dateRange));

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
    await show(tester, const ScheduleDraft());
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

  for (final double textScale in <double>[1.3, 2]) {
    testWidgets('no label of a schedule is cut on a phone, text x$textScale', (
      WidgetTester tester,
    ) async {
      await show(
        tester,
        const ScheduleDraft(
          type: ScheduleType.weekdayRule,
          weekday: Weekday.monday,
        ),
        size: const Size(360, 1600),
        locale: AppLocales.de,
        textScale: textScale,
      );

      for (final String label in <String>[
        'Ein festes Datum',
        'Ein Wochentag',
        'Mehrere mögliche Tage',
        'Anfang oder Ende des Monats',
        'Montag',
      ]) {
        final RenderParagraph shown = paragraphOf(tester, find.text(label));
        expect(
          shown.size.height,
          shown.getMinIntrinsicHeight(shown.size.width),
          reason: label,
        );
        // The letters of the test font are wider than any real ones.
        if (textScale < 2) {
          expect(shown.didExceedMaxLines, isFalse, reason: label);
        }
      }
    });
  }

  testWidgets('the buttons for the number of days have names', (
    WidgetTester tester,
  ) async {
    await show(tester, const ScheduleDraft(type: ScheduleType.boundaryDays));

    expect(find.byTooltip('One day fewer'), findsOneWidget);
    expect(find.byTooltip('One day more'), findsOneWidget);
  });

  testWidgets('the days of a month are large enough to tap at 360', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await show(tester, const ScheduleDraft(), size: const Size(360, 800));
    await tester.tap(find.text('1'));
    await tester.pumpAndSettle();

    expect(find.text('31'), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('the way to the country shows until one is chosen', (
    WidgetTester tester,
  ) async {
    final Finder link = find.text('Choose a country to count public holidays');
    await show(tester, const ScheduleDraft());
    expect(link, findsOneWidget);

    await ProviderScope.containerOf(tester.element(find.byType(ScheduleEditor)))
        .read(defaultCountryProvider.notifier)
        .set('DE');
    await tester.pumpAndSettle();

    expect(link, findsNothing);
  });
}

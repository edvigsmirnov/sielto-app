import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/l10n/pseudolocalize.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/features/dev/token_gallery_page.dart';

import '../../support/test_app.dart';

void main() {
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
  });

  Widget harness({
    ThemeMode mode = ThemeMode.light,
    Locale locale = AppLocales.en,
  }) {
    return testApp(
      locale: locale,
      darkTheme: SageTheme.dark,
      themeMode: mode,
      disableAnimations: true,
      overrides: [localSettingsProvider.overrideWithValue(settings)],
      home: const TokenGalleryPage(),
    );
  }

  /// Tall surface, so the lazy list builds everything.
  Future<void> pump(WidgetTester tester, Widget widget) async {
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(widget);
    await tester.pumpAndSettle();
  }

  testWidgets('renders in light without overflow', (WidgetTester tester) async {
    await pump(tester, harness());
    expect(find.text('Sage tokens'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders in dark without overflow', (WidgetTester tester) async {
    await pump(tester, harness(mode: ThemeMode.dark));
    expect(find.text('Sage tokens'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders the pseudolocale without overflow', (
    WidgetTester tester,
  ) async {
    await pump(tester, harness(locale: AppLocales.pseudo));
    expect(find.text(pseudolocalize('Add expense')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('theme toggle cycles system to light to dark and back', (
    WidgetTester tester,
  ) async {
    await pump(tester, harness(mode: ThemeMode.system));

    expect(find.text('System'), findsOneWidget);

    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(find.text('Light'), findsOneWidget);

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(find.text('Dark'), findsOneWidget);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(find.text('System'), findsOneWidget);
  });

  testWidgets('locale toggle cycles through every offered locale', (
    WidgetTester tester,
  ) async {
    await pump(tester, harness());
    expect(find.text('Add expense'), findsOneWidget);

    await tester.tap(find.text('en'));
    await tester.pumpAndSettle();
    expect(find.text('Ausgabe hinzufügen'), findsOneWidget);

    await tester.tap(find.text('de'));
    await tester.pumpAndSettle();
    expect(find.text('Добавить расход'), findsOneWidget);

    await tester.tap(find.text('ru'));
    await tester.pumpAndSettle();
    expect(find.text(pseudolocalize('Add expense')), findsOneWidget);
  });

  testWidgets('plurals resolve per locale', (WidgetTester tester) async {
    await pump(tester, harness());
    expect(find.text('1 paid expense already included'), findsOneWidget);
    expect(find.text('2 paid expenses already included'), findsOneWidget);

    await tester.tap(find.text('en'));
    await tester.pumpAndSettle();
    expect(
      find.text('1 bezahlte Ausgabe schon berücksichtigt'),
      findsOneWidget,
    );
    expect(
      find.text('2 bezahlte Ausgaben schon berücksichtigt'),
      findsOneWidget,
    );

    await tester.tap(find.text('de'));
    await tester.pumpAndSettle();
    // Russian: 2 is "few", 5 is "many".
    expect(find.text('1 оплаченный расход уже учтён'), findsOneWidget);
    expect(find.text('2 оплаченных расхода уже учтены'), findsOneWidget);
    expect(find.text('5 оплаченных расходов уже учтены'), findsOneWidget);
  });
}

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/settings/settings_page.dart';
import 'package:sielto/main.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  testWidgets('a const widget on screen follows a change of the language', (
    WidgetTester tester,
  ) async {
    final LocalSettings settings = await LocalSettings.load();
    await tester.pumpWidget(
      withTranslations(
        child: ProviderScope(
          overrides: [localSettingsProvider.overrideWithValue(settings)],
          child: const BudgetApp(
            lockable: false,
            home: Scaffold(body: ThemeField()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('THEME'), findsOneWidget);

    // From the app root: the context that asks also listens to the language.
    await tester.element(find.byType(BudgetApp)).setLocale(AppLocales.de);
    await tester.pumpAndSettle();

    expect(find.text('DESIGN'), findsOneWidget);
    expect(find.text('THEME'), findsNothing);
  });
}

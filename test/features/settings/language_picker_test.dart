import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/features/settings/language_picker.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  testWidgets('a language chosen by its own name becomes the app language', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      testApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => showLanguagePicker(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Русский'), findsOneWidget);

    await tester.tap(find.text('Deutsch'));
    await tester.pumpAndSettle();

    expect(tester.element(find.text('open')).locale, AppLocales.de);
  });
}

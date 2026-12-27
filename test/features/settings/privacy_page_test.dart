import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/features/settings/privacy_page.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  for (final (Locale locale, String text) in <(Locale, String)>[
    (AppLocales.en, 'Last updated:'),
    (AppLocales.de, 'Stand:'),
    (AppLocales.ru, 'Обновлено:'),
  ]) {
    testWidgets('the policy opens in ${locale.languageCode}', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          testApp(locale: locale, home: const PrivacyPage()),
        );
        await pumpUntil(
          tester,
          () => find.textContaining('Supabase').evaluate().isNotEmpty,
          awaited: 'the policy',
        );
      });

      expect(find.textContaining(text), findsWidgets);
    });
  }
}

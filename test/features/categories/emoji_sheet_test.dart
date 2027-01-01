import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/features/categories/emoji_sheet.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  test('a typed icon is offered only when it is all emoji', () {
    for (final String s in <String>[
      '☕',
      '☕🍰',
      '🇩🇪✈️',
      '✈',
      '👨‍👩‍👧',
      '👍🏽',
    ]) {
      expect(isEmojiOnly(s), isTrue, reason: s);
    }
    for (final String s in <String>['a', '1', '☕a', '#']) {
      expect(isEmojiOnly(s), isFalse, reason: s);
    }
  });

  for (final (Locale locale, String query, String emoji)
      in <(Locale, String, String)>[
        (AppLocales.en, 'kitten', '🐈'),
        (AppLocales.en, 'KITTEN', '🐈'),
        (AppLocales.en, 'andorra', '🇦🇩'),
        (AppLocales.ru, 'питомец кот', '🐈'),
        (AppLocales.de, 'miau', '🐈'),
      ]) {
    testWidgets(
      'in "$locale", "$query" finds $emoji once, and a tap picks it',
      (WidgetTester tester) async {
        await freshSettings();
        String? picked;
        await tester.runAsync(() async {
          await tester.pumpWidget(
            testApp(
              locale: locale,
              home: Scaffold(
                body: Builder(
                  builder: (BuildContext context) => TextButton(
                    onPressed: () async => picked = await pickEmoji(context),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          );
        });
        await tester.pumpAndSettle();
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), query);
        await tester.pumpAndSettle();
        expect(find.text(emoji), findsOneWidget);

        await tester.tap(find.text(emoji));
        await tester.pumpAndSettle();
        expect(picked, emoji);
      },
    );
  }
}

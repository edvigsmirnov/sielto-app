import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:emoji_picker_flutter/locales/default_emoji_set_locale.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/features/categories/emoji_sheet.dart';

void main() {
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

  group('the search', () {
    const Emoji cat = Emoji('🐈', 'Cat | pet | animal');
    const Emoji catFace = Emoji('🐱', 'Cat Face | pet | face');
    const Emoji dog = Emoji('🐕', 'Dog | pet | animal');
    const List<CategoryEmoji> groups = <CategoryEmoji>[
      CategoryEmoji(Category.SMILEYS, <Emoji>[catFace]),
      CategoryEmoji(Category.ANIMALS, <Emoji>[cat, dog]),
    ];

    for (final (String query, List<Emoji> expected) in <(String, List<Emoji>)>[
      ('cat', <Emoji>[catFace, cat]),
      ('CAT', <Emoji>[catFace, cat]),
      ('pet an', <Emoji>[cat, dog]),
      ('at', <Emoji>[]),
      ('  ', <Emoji>[]),
    ]) {
      test('"$query" matches the starts of keywords', () {
        expect(findEmoji(groups, query), expected);
      });
    }

    test('finds each emoji once, in the language of the given set', () {
      List<String> found(String language, String query) => <String>[
        for (final Emoji e in findEmoji(
          getDefaultEmojiLocale(Locale(language)),
          query,
        ))
          e.emoji,
      ];

      final List<String> english = found('en', 'cat');
      expect(english, contains('🐈'));
      expect(english.toSet(), hasLength(english.length));
      expect(found('ru', 'кот'), contains('🐈'));
    });
  });
}

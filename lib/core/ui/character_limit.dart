import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Characters as the server counts them: one emoji can be several.
int characterCount(String text) => text.runes.length;

/// The start of [text] within [max] characters, without a halved emoji.
String cutToCharacters(String text, int max) {
  final StringBuffer kept = StringBuffer();
  int count = 0;
  for (final String sign in text.characters) {
    count += characterCount(sign);
    if (count > max) break;
    kept.write(sign);
  }
  return kept.toString();
}

/// Caps a field at [max] characters, counted by [characterCount].
class CharacterLimit extends TextInputFormatter {
  const CharacterLimit(this.max);

  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (characterCount(newValue.text) <= max) return newValue;
    // Flutter's limit counts visible signs, so it gets the number that fits.
    final int signs = cutToCharacters(newValue.text, max).characters.length;
    return LengthLimitingTextInputFormatter(math.max(1, signs))
        .formatEditUpdate(oldValue, newValue);
  }
}

/// The counter for a field with a [CharacterLimit]; Flutter's own counts
/// visible signs.
InputCounterWidgetBuilder characterCounter(TextEditingController controller) =>
    (
      BuildContext context, {
      required int currentLength,
      required int? maxLength,
      required bool isFocused,
    }) {
      if (maxLength == null) return null;
      final int count = characterCount(controller.text);
      return Text(
        '$count/$maxLength',
        style: Theme.of(context).textTheme.bodySmall,
        semanticsLabel: MaterialLocalizations.of(context)
            .remainingTextFieldCharacterCount(math.max(0, maxLength - count)),
      );
    };

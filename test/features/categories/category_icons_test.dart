import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/features/categories/category_icons.dart';

void main() {
  for (final (String stored, String? drawn) in <(String, String?)>[
    ('☕', '☕'),
    (' ☕🍰 ', '☕🍰'),
    ('☕🍰🐾', null),
    ('coffee', null),
    (' ', null),
  ]) {
    test('the stored icon "$stored" is drawn as $drawn', () {
      expect(sanitiseCategoryIcon(stored), drawn);
    });
  }
}

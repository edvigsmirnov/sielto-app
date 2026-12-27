import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/features/categories/category_colors.dart';

void main() {
  for (final (String? stored, Color? read) in <(String?, Color?)>[
    ('#8FB996', const Color(0xFF8FB996)),
    ('8FB996', const Color(0xFF8FB996)),
    ('#8FB99', null),
    ('#8FB9961', null),
    ('#8FB99G', null),
    (null, null),
  ]) {
    test('the stored colour $stored reads as $read', () {
      expect(parseCategoryColor(stored), read);
    });
  }
}

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/format/money_input.dart';

void main() {
  Decimal? parse(String input) => parseMoney(input);

  test('plain digits parse', () {
    expect(parse('1200'), Decimal.fromInt(1200));
  });

  test('both decimal separators mean the same thing', () {
    expect(parse('12.50'), parse('12,50'));
    expect(parse('12,50'), Decimal.parse('12.5'));
  });

  test('group separators are stripped', () {
    expect(parse('1 200,50'), Decimal.parse('1200.5'));
    // Includes intl's non-breaking space.
    expect(parse('1 200.50'), Decimal.parse('1200.5'));
  });

  test('grouped amounts parse in any locale', () {
    expect(parse('1,234.56'), Decimal.parse('1234.56'));
    expect(parse('1.234,56'), Decimal.parse('1234.56'));
    expect(parse('1.234'), Decimal.fromInt(1234));
    expect(parse('1,234,567'), Decimal.fromInt(1234567));
    expect(parse('1’234.50'), Decimal.parse('1234.5'));
  });

  for (final (String input, String amount) in <(String, String)>[
    ('0.125', '0.13'),
    (',125', '0.13'),
    ('-0.125', '-0.13'),
    ('1234.567', '1234.57'),
    ('1.234,567', '1234.57'),
    ('9.9999', '10'),
    ('0.000', '0'),
    ('1.234', '1234'),
    ('1,23,456', '123456'),
    ('1,234,567.891', '1234567.89'),
  ]) {
    test('$input reads as $amount', () {
      expect(parse(input), Decimal.parse(amount));
    });
  }

  test('zero parses', () {
    // Zero is a dated to-do.
    expect(parse('0'), Decimal.zero);
  });

  test('exactness survives the classic float case', () {
    expect(parse('0.1')! + parse('0.2')!, Decimal.parse('0.3'));
  });

  test('empty and non-numeric text produce null', () {
    expect(parse(''), isNull);
    expect(parse('   '), isNull);
    expect(parse('abc'), isNull);
    expect(parse('12,,50'), isNull);
  });

  test('a negative value parses', () {
    expect(parse('-5'), Decimal.fromInt(-5));
  });

  for (final (String input, bool allowZero, String? amount)
      in <(String, bool, String?)>[
        ('-5', true, null),
        ('0', true, '0'),
        ('0', false, null),
        ('0.01', false, '0.01'),
      ]) {
    test('an amount of $input, zero allowed: $allowZero, reads as $amount', () {
      expect(
        parseAmount(input, allowZero: allowZero),
        amount == null ? null : Decimal.parse(amount),
      );
    });
  }
}

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/format/money_format.dart';

void main() {
  final MoneyFormat money = MoneyFormat(locale: 'en', currencyCode: 'EUR');

  for (final (String amount, String shown) in <(String, String)>[
    ('12.40', '+€12'),
    ('0', '€0'),
    ('-12.40', '−€12'),
  ]) {
    test('$amount in whole units with its sign reads $shown', () {
      expect(money.shortSigned(Decimal.parse(amount)), shown);
    });
  }

  for (final (String language, String region, String shown)
      in <(String, String, String)>[
        ('en', 'en_US', '1.23M'),
        ('en', 'de_DE', '1,23M'),
        ('en', 'ru_RU', '1,23M'),
        ('en', 'ja_JP', '1.23M'),
        ('de', 'en_US', '1.23 Mio.'),
        ('ru', 'ru_RU', '1,23 млн'),
      ]) {
    test('a large amount in $language with the numbers of $region is short '
        'in the words of $language', () {
      final MoneyFormat money = MoneyFormat(
        locale: region,
        currencyCode: 'EUR',
        language: language,
      );

      expect(
        money
            .bareCompact(Decimal.fromInt(1230000))
            .replaceAll(RegExp(r'\s'), ' '),
        shown,
      );
    });
  }
}

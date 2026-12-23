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
}

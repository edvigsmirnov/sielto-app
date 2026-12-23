import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/format/currencies.dart';
import 'package:sielto/core/format/money_format.dart';

void main() {
  String money(String currency, String amount) => MoneyFormat(
    locale: 'en',
    currencyCode: currency,
  ).format(Decimal.parse(amount));

  test('a currency without cents is written in whole units', () {
    expect(money('JPY', '1234.567'), '¥1,235');
    expect(money('KRW', '1234.567'), '₩1,235');
  });

  test('a currency whose prices have cents keeps them', () {
    expect(money('EUR', '1234.5'), '€1,234.50');
    expect(money('RSD', '199.99'), contains('199.99'));
  });

  test('the current currency comes first, then the common ones', () {
    final List<String> offered = Currencies.offered('THB');
    expect(offered.take(3), <String>['THB', 'EUR', 'USD']);
  });

  test('every national currency is offered once', () {
    final List<String> offered = Currencies.offered('EUR');
    expect(offered, containsAll(<String>['THB', 'HUF', 'PEN', 'NAD']));
    expect(offered.toSet(), hasLength(offered.length));
  });

  test('a locale intl does not know falls back', () {
    expect(Currencies.forLocale('xx'), 'EUR');
    expect(Currencies.label('EUR', 'xx'), 'EUR €');
  });
}

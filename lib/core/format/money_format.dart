import 'package:decimal/decimal.dart';
import 'package:intl/intl.dart';
import 'package:sielto/core/format/currencies.dart';

/// Amounts as text. Each is rounded before it becomes a double for intl.
class MoneyFormat {
  /// [locale] sets the marks of a number, [language] the words of a shortened
  /// one; without it they come from [locale] too.
  MoneyFormat({
    required this.locale,
    required this.currencyCode,
    String? language,
  }) : _format = _currency(locale, currencyCode, _digitsOf(currencyCode)),
       _whole = _currency(locale, currencyCode, 0),
       _bare = NumberFormat.decimalPattern(locale)..maximumFractionDigits = 0,
       _compact = NumberFormat.compact(locale: language ?? locale);

  static int _digitsOf(String code) => Currencies.hasCents(code) ? 2 : 0;

  static NumberFormat _currency(String locale, String code, int digits) {
    final String? symbol = Currencies.symbols[code];
    return symbol == null
        ? NumberFormat.simpleCurrency(
            locale: locale,
            name: code,
            decimalDigits: digits,
          )
        : NumberFormat.currency(
            locale: locale,
            name: code,
            symbol: symbol,
            decimalDigits: digits,
          );
  }

  final String locale;
  final String currencyCode;
  final NumberFormat _format;

  final NumberFormat _whole;
  final NumberFormat _bare;
  final NumberFormat _compact;

  String get symbol => _format.currencySymbol;

  /// A true minus sign, as the rest of the UI writes it.
  String format(Decimal amount) => _format
      .format(amount.round(scale: _digitsOf(currencyCode)).toDouble())
      .replaceFirst('-', '−');

  /// Explicit `+` on positive values.
  String formatSigned(Decimal amount) {
    final String base = format(amount);
    return amount > Decimal.zero ? '+$base' : base;
  }

  /// Whole units.
  String short(Decimal amount) =>
      _whole.format(amount.round().toDouble()).replaceFirst('-', '−');

  /// [short] with an explicit sign.
  String shortSigned(Decimal amount) {
    if (amount == Decimal.zero) return _whole.format(0);
    final String base = short(amount.abs());
    return amount > Decimal.zero ? '+$base' : '−$base';
  }

  /// Whole units of the size, no symbol and no sign.
  String bare(Decimal amount) => _bare.format(amount.abs().round().toDouble());

  /// [bare] shortened the language's way: `12.3K`, `1,23 млн`.
  String bareCompact(Decimal amount) => _compact
      .format(amount.abs().round().toDouble())
      .replaceFirst(_compact.symbols.DECIMAL_SEP, _bare.symbols.DECIMAL_SEP);
}

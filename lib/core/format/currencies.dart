import 'package:intl/intl.dart';
import 'package:sielto/core/format/region_data.dart';

/// Currency choices for a Space, by ISO 4217 code.
abstract final class Currencies {
  /// Offered first.
  static const List<String> common = <String>[
    'EUR',
    'USD',
    'GBP',
    'RUB',
    'CHF',
    'PLN',
    'CZK',
    'SEK',
    'NOK',
    'DKK',
    'TRY',
    'GEL',
    'RSD',
    'UAH',
    'KZT',
    'AMD',
    'AED',
    'CAD',
    'AUD',
    'JPY',
    'CNY',
    'INR',
    'BRL',
    'ILS',
  ];

  /// National currencies beside the one [regionDefaults] names.
  static const List<String> _secondNational = <String>['BTN', 'LSL', 'NAD'];

  /// By ISO 4217. The table in intl also lists currencies whose prices have
  /// cents, such as RSD.
  static const Set<String> _withoutCents = <String>{
    'BIF',
    'CLP',
    'DJF',
    'GNF',
    'ISK',
    'JPY',
    'KMF',
    'KRW',
    'PYG',
    'RWF',
    'UGX',
    'VND',
    'VUV',
    'XAF',
    'XOF',
    'XPF',
  };

  static bool hasCents(String code) => !_withoutCents.contains(code);

  /// Symbols intl lacks or spells out.
  static const Map<String, String> symbols = <String, String>{
    'GEL': '₾',
    'AMD': '֏',
  };

  /// EUR when intl has no data for the locale.
  static String forLocale(String locale) {
    final String? known = _verified(locale);
    if (known == null) return 'EUR';
    return NumberFormat.simpleCurrency(locale: known).currencyName ?? 'EUR';
  }

  /// "EUR €"; the code alone without a symbol of its own.
  static String label(String code, String locale) {
    if (symbols[code] case final String symbol) return '$code $symbol';
    final String symbol = NumberFormat.simpleCurrency(
      locale: _verified(locale) ?? 'en',
      name: code,
    ).currencySymbol;
    return symbol == code ? code : '$code $symbol';
  }

  /// Null when intl knows neither the locale nor its language.
  static String? _verified(String locale) => Intl.verifiedLocale(
    locale,
    NumberFormat.localeExists,
    onFailure: (String _) => null,
  );

  /// [current] first, then [common], then all others by code.
  static List<String> offered(String current) {
    final List<String> others = <String>{
      for (final (String _, String code) in regionDefaults.values) code,
      ..._secondNational,
    }.toList()..sort();
    return <String>{current, ...common, ...others}.toList();
  }
}

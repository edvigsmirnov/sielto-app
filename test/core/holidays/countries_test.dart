import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/holidays/countries.dart';
import 'package:sielto/core/l10n/app_locales.dart';

/// Country and region names, read through the real asset bundle.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  setUp(() => container = ProviderContainer());
  tearDown(() => container.dispose());

  Future<List<String>> countries(String language) async {
    final List<HolidayCountry> found = await container.read(
      holidayCountriesProvider(language).future,
    );
    return <String>[for (final HolidayCountry c in found) c.name];
  }

  test('countries sort by their name in the reading language', () async {
    const Set<String> around = <String>{
      'Nördliche Marianen',
      'Norwegen',
      'Österreich',
      'Palau',
      'Zypern',
    };
    final List<String> german = await countries('de');
    expect(german.where(around.contains), <String>[
      'Nördliche Marianen',
      'Norwegen',
      'Österreich',
      'Palau',
      'Zypern',
    ]);
  });

  for (final (String language, String bavaria, String austria)
      in <(String, String, String)>[
        ('en', 'Bavaria', 'Austria'),
        ('ru', 'Бавария', 'Австрия'),
        ('de', 'Bayern', 'Österreich'),
      ]) {
    test('countries and regions have names in "$language"', () async {
      final List<HolidayCountry> regions = await container.read(
        holidayRegionsProvider((country: 'DE', language: language)).future,
      );
      expect(regions.nameOf('DE-BY'), bavaria);
      expect(await countries(language), contains(austria));
    });
  }

  test('every shipped language has its own country names', () async {
    final List<String> english = await countries('en');
    for (final AppLocale shipped in AppLocales.shipped) {
      if (shipped.locale == AppLocales.en) continue;
      expect(
        await countries(shipped.locale.languageCode),
        isNot(english),
        reason: shipped.name,
      );
    }
  });
}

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

  for (final (String language, String query, String found)
      in <(String, String, String)>[
        ('en', 'cote', 'Côte d’Ivoire'),
        ('en', ' Curacao ', 'Curaçao'),
        ('en', 'turkey', 'Türkiye'),
        ('en', 'tr', 'Türkiye'),
        ('de', 'osterreich', 'Österreich'),
        ('de', 'Öster', 'Österreich'),
        ('ru', 'турция', 'Турция'),
      ]) {
    test('"$query" finds $found in "$language"', () async {
      final List<HolidayCountry> all = await container.read(
        holidayCountriesProvider(language).future,
      );

      expect(
        all.matching(query).map((HolidayCountry c) => c.name),
        contains(found),
      );
    });
  }

  test('an empty query finds every country', () async {
    final List<HolidayCountry> all = await container.read(
      holidayCountriesProvider('en').future,
    );

    expect(all.matching(' '), all);
  });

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

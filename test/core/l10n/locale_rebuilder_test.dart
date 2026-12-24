import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/settings/settings_page.dart';
import 'package:sielto/main.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('a const widget on screen follows a change of the language', (
    WidgetTester tester,
  ) async {
    final LocalSettings settings = await LocalSettings.load();
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        startLocale: AppLocales.en,
        saveLocale: false,
        ignorePluralRules: false,
        assetLoader: const _FileAssetLoader(),
        child: ProviderScope(
          overrides: [localSettingsProvider.overrideWithValue(settings)],
          child: const BudgetApp(
            lockable: false,
            home: Scaffold(body: ThemeField()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('THEME'), findsOneWidget);

    // From the app root: the context that asks also listens to the language.
    await tester.element(find.byType(BudgetApp)).setLocale(AppLocales.de);
    await tester.pumpAndSettle();

    expect(find.text('DESIGN'), findsOneWidget);
    expect(find.text('THEME'), findsNothing);
  });
}

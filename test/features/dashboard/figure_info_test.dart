import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/features/dashboard/figure_info.dart';
import 'package:sielto/features/help/help_page.dart';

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
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('a small phone with large text reaches the end of a figure\'s '
      'explanation', (WidgetTester tester) async {
    const Size phone = Size(360, 640);
    tester.view.physicalSize = phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        startLocale: AppLocales.en,
        saveLocale: false,
        assetLoader: const _FileAssetLoader(),
        child: Builder(
          builder: (BuildContext context) => MaterialApp(
            theme: SageTheme.light,
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            builder: (BuildContext context, Widget? child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(
              body: InfoButton(
                FigureInfo(
                  title: 'Free money',
                  what: tr('info.leftFlow'),
                  topic: HelpTopic.figures,
                  sum: const <SumLine>[
                    SumLine('', r'$1,000.00', 'you have now'),
                    SumLine('+', r'$200.00', 'more coming in'),
                    SumLine('−', r'$1,500.00', 'planned'),
                    SumLine('=', r'$300.00', 'short'),
                  ],
                  note: tr('info.balanceNote'),
                  advice: tr('info.lastsAdvice'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InfoButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final Finder help = find.text('More in Help');
    await tester.ensureVisible(help);
    await tester.pumpAndSettle();
    expect(tester.getRect(help).bottom, lessThanOrEqualTo(phone.height));
  });
}

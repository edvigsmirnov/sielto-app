import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/settings/space_settings_page.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

void main() {
  const MethodChannel timezoneChannel = MethodChannel('flutter_timezone');
  late AppDatabase db;
  late LocalSettings settings;
  late Space space;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
    SpaceClock.initialize();
    settings = await LocalSettings.load();
    db = inMemoryDatabase();
    space =
        await Repositories(
          db: db,
          clock: SpaceClock(timezone: 'UTC'),
          userId: settings.userId,
        ).spaces.create(
          title: 'Household',
          spaceType: SpaceType.personal,
          budgetMode: BudgetMode.flow,
          ownerId: settings.userId,
          timezone: 'Europe/Berlin',
          currencyCode: 'EUR',
        );
  });

  tearDown(() => db.close());

  Future<void> openSettings(
    WidgetTester t, {
    required String deviceTimezone,
  }) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      timezoneChannel,
      (MethodCall _) async => deviceTimezone,
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        timezoneChannel,
        null,
      ),
    );
    await t.pumpWidget(
      EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        startLocale: AppLocales.en,
        saveLocale: false,
        assetLoader: const _FileAssetLoader(),
        child: ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            localSettingsProvider.overrideWithValue(settings),
          ],
          child: Builder(
            builder: (BuildContext context) => MaterialApp(
              theme: SageTheme.light,
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: SpaceSettingsPage(space: space),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> closePage(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('after a move the Space takes the timezone of the device', (
    WidgetTester t,
  ) async {
    await openSettings(t, deviceTimezone: 'Asia/Tokyo');

    await t.tap(find.text('Moved? Change to Asia/Tokyo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Change'));
    await t.pumpAndSettle();

    expect(find.text('Asia/Tokyo'), findsOneWidget);
    expect(find.text('Moved? Change to Asia/Tokyo'), findsNothing);
    await closePage(t);
  });

  testWidgets('no change is offered in the timezone of the Space', (
    WidgetTester t,
  ) async {
    await openSettings(t, deviceTimezone: 'Europe/Berlin');

    expect(find.text('Europe/Berlin'), findsOneWidget);
    expect(find.textContaining('Moved?'), findsNothing);
    await closePage(t);
  });
}

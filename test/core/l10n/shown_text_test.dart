import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/device_region.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/categories/category_title.dart';
import 'package:sielto/features/periods/freeze_ui.dart';

/// Reads the translations from disk: rootBundle loads never complete after the
/// first widget test in a file.
class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

/// Texts that depend on the app's language, the region or the state of a
/// record.
void main() {
  late AppDatabase db;
  late Repositories repos;
  late Space space;
  final SpaceClock clock = SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.utc(2026, 3, 10, 12),
  );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
    SpaceClock.initialize();
  });

  setUp(() async {
    db = inMemoryDatabase();
    repos = Repositories(db: db, clock: clock, userId: 'user-1');
    space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
  });

  tearDown(() => db.close());

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    Locale locale = AppLocales.en,
    List<Override> overrides = const <Override>[],
  }) async {
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        startLocale: locale,
        saveLocale: false,
        ignorePluralRules: false,
        assetLoader: const _FileAssetLoader(),
        child: ProviderScope(
          overrides: overrides,
          child: Builder(
            builder: (BuildContext context) => MaterialApp(
              theme: SageTheme.light,
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: Material(child: child),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a starter category is named in the language of the app, '
      'an own one as written', (WidgetTester tester) async {
    final Category own = await repos.categories.create(
      spaceId: space.id,
      title: 'Rent',
    );
    final Category starter = own.copyWith(
      starterKey: const Value<String?>('rent'),
    );

    await show(
      tester,
      Builder(
        builder: (_) => Column(
          children: <Widget>[Text(own.shownTitle), Text(starter.shownTitle)],
        ),
      ),
      locale: AppLocales.ru,
    );

    expect(
      tester.widgetList<Text>(find.byType(Text)).map((Text t) => t.data),
      <String>['Rent', 'Аренда'],
    );
  });

  testWidgets('an amount follows the region of the device', (
    WidgetTester tester,
  ) async {
    DeviceRegion.locale = const Locale('en', 'DE');
    addTearDown(() => DeviceRegion.locale = null);

    await show(
      tester,
      Builder(
        builder: (BuildContext context) =>
            Text(context.moneyIn('EUR').format(Decimal.parse('1234.56'))),
      ),
    );

    expect(find.text('1.234,56\u00a0€'), findsOneWidget);
  });

  testWidgets('a reopened period says why it is open', (
    WidgetTester tester,
  ) async {
    final BudgetPeriod created = await repos.periods.createIncomeDriven(
      spaceId: space.id,
      startDate: const CalendarDate(2026, 1, 1),
      endDate: const CalendarDate(2026, 1, 31),
      anchorDate: const CalendarDate(2026, 1, 1),
    );
    await repos.periods.unfreeze(
      created.id,
      DateTime.utc(2026, 3, 11, 12),
      'Forgot the rent',
    );
    final BudgetPeriod reopened = (await repos.periods.anyById(created.id))!;

    await show(
      tester,
      FreezeBanner(period: reopened),
      overrides: <Override>[
        spaceClockProvider.overrideWithValue(clock),
        currentSpaceProvider.overrideWithValue(space),
        spacePeriodsProvider.overrideWithValue(
          AsyncData<List<BudgetPeriod>>(<BudgetPeriod>[reopened]),
        ),
      ],
    );

    expect(find.text('Reason: Forgot the rent'), findsOneWidget);
    expect(find.byIcon(Icons.lock_open_outlined), findsOneWidget);
  });
}

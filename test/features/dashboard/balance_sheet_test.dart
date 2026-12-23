import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/choice_field.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/balance_sheet.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

/// The amount sheet and the currency choice.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Space space;
  late String? pickedCurrency;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
    SpaceClock.initialize();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    settings = await LocalSettings.load();
    db = inMemoryDatabase();
    pickedCurrency = null;
    space =
        await Repositories(
          db: db,
          clock: SpaceClock(timezone: 'UTC'),
          userId: 'user-1',
        ).spaces.create(
          title: 'Home',
          spaceType: SpaceType.family,
          budgetMode: BudgetMode.flow,
          ownerId: 'user-1',
          timezone: 'UTC',
          currencyCode: 'JPY',
        );
  });

  tearDown(() => db.close());

  Widget page() => Scaffold(
    body: Consumer(
      builder: (BuildContext context, WidgetRef ref, Widget? _) => Column(
        children: <Widget>[
          TextButton(
            onPressed: () => showBalanceSheet(
              context,
              ref,
              space: space,
              money: context.moneyIn('JPY'),
            ),
            child: const Text('Set balance'),
          ),
          CurrencyField(
            value: 'EUR',
            onChanged: (String code) => pickedCurrency = code,
          ),
        ],
      ),
    ),
  );

  Widget harness() => EasyLocalization(
    supportedLocales: AppLocales.supported,
    path: AppLocales.path,
    fallbackLocale: AppLocales.fallback,
    startLocale: AppLocales.en,
    saveLocale: false,
    ignorePluralRules: false,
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
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (BuildContext _) => page()),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) => tester.runAsync(() async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });

  /// Closes the database streams, whose timers would outlive the test.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settle(tester);
  }

  Future<void> openPage(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(420, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(() => tester.pumpWidget(harness()));
    await settle(tester);
    await tapText(tester, 'Open');
  }

  Future<Decimal?> storedBalance(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.spaces).getSingle()))!
          .manualBalance;

  testWidgets('two taps on Save close only the sheet', (
    WidgetTester tester,
  ) async {
    await openPage(tester);
    await tapText(tester, 'Set balance');
    await tester.enterText(find.byType(TextField), '500');
    await settle(tester);
    // The open transaction keeps the save waiting until the second tap.
    final Completer<void> gate = Completer<void>();
    final Future<void> blocked = db.transaction(() => gate.future);
    await settle(tester);
    await tapText(tester, 'Save');
    await tapText(tester, 'Save');
    gate.complete();
    await tester.runAsync(() => blocked);
    await settle(tester);

    expect(find.byType(CurrencyField), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Set balance'), findsOneWidget);
    expect(await storedBalance(tester), Decimal.fromInt(500));
    await unmount(tester);
  });

  testWidgets('an amount in yen takes no decimal separator', (
    WidgetTester tester,
  ) async {
    await openPage(tester);
    await tapText(tester, 'Set balance');
    await tester.enterText(find.byType(TextField), '500');
    await tester.enterText(find.byType(TextField), '500.');

    expect(find.text('500'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a search finds a currency beyond the common ones', (
    WidgetTester tester,
  ) async {
    await openPage(tester);
    await tester.tap(find.byType(CurrencyField));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'zzz');
    await settle(tester);
    expect(find.text('No currency with that code or symbol.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'thb');
    await settle(tester);
    await tester.tap(find.textContaining('THB'));
    await settle(tester);
    expect(pickedCurrency, 'THB');
    await unmount(tester);
  });
}

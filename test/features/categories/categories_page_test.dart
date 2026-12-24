import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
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
import 'package:sielto/core/ui/bulk_button.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/categories/categories_page.dart';

/// Selecting on the categories page over a real database.
class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Category food;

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
    repos = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC'),
      userId: 'user-1',
    );
    final Space space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    food = await repos.categories.create(spaceId: space.id, title: 'Food');
    await repos.categories.create(spaceId: space.id, title: 'Fun');
  });

  tearDown(() => db.close());

  Widget harness() => EasyLocalization(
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
          home: Consumer(
            builder: (BuildContext context, WidgetRef ref, Widget? _) =>
                ref.watch(currentSpaceProvider) == null
                ? const SizedBox.shrink()
                : const CategoriesPage(),
          ),
        ),
      ),
    ),
  );

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  Future<void> settle(WidgetTester tester, {bool pumpWidget = false}) {
    // After a failed expectation too, else closing the database hangs.
    if (pumpWidget) addTearDown(() => unmount(tester));
    return tester.runAsync(() async {
      if (pumpWidget) await tester.pumpWidget(harness());
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    });
  }

  Future<void> selectFood(WidgetTester tester) async {
    await settle(tester, pumpWidget: true);
    await tester.tap(find.byTooltip('Select'));
    await settle(tester);
    await tester.tap(find.text('Food'));
    await settle(tester);
  }

  testWidgets('a screen reader hears which categories are selected', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    Tristate selected(String title) => tester
        .getSemantics(find.text(title))
        .getSemanticsData()
        .flagsCollection
        .isSelected;

    await selectFood(tester);
    expect(selected('Food'), Tristate.isTrue);
    expect(selected('Fun'), Tristate.isFalse);

    handle.dispose();
    await unmount(tester);
  });

  testWidgets('no actions are left for a selected category that is gone', (
    WidgetTester tester,
  ) async {
    await selectFood(tester);
    expect(find.byTooltip('Actions'), findsOneWidget);

    await tester.runAsync(() => repos.categories.softDelete(food.id));
    await settle(tester);

    expect(find.text('Food'), findsNothing);
    expect(find.byTooltip('Actions'), findsNothing);
    await unmount(tester);
  });

  bool canPress(WidgetTester tester, String tooltip) =>
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip(tooltip),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed !=
      null;

  bool foodIsFirst(WidgetTester tester) =>
      tester.getTopLeft(find.text('Food')).dy <
      tester.getTopLeft(find.text('Fun')).dy;

  testWidgets('the arrows move the selected category and stop at the ends', (
    WidgetTester tester,
  ) async {
    await selectFood(tester);
    expect(foodIsFirst(tester), isTrue);
    expect(canPress(tester, 'Move up'), isFalse);

    await tester.tap(find.byTooltip('Move down'));
    await settle(tester);

    expect(foodIsFirst(tester), isFalse);
    expect(canPress(tester, 'Move down'), isFalse);
    expect(canPress(tester, 'Move up'), isTrue);
    await unmount(tester);
  });

  testWidgets('two selected categories have no arrows', (
    WidgetTester tester,
  ) async {
    await selectFood(tester);
    expect(find.byType(MoveButtons), findsOneWidget);

    await tester.tap(find.text('Fun'));
    await settle(tester);

    expect(find.byType(MoveButtons), findsNothing);
    await unmount(tester);
  });

  testWidgets(
    'a right-click opens the menu of that category without selecting it',
    (WidgetTester tester) async {
      await settle(tester, pumpWidget: true);

      await tester.tap(find.text('Food'), buttons: kSecondaryButton);
      await settle(tester);

      expect(find.text('Delete'), findsOneWidget);
      expect(find.byType(MoveButtons), findsNothing);
      await unmount(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('the Menu key opens the menu of the focused category', (
    WidgetTester tester,
  ) async {
    await settle(tester, pumpWidget: true);
    Focus.of(tester.element(find.text('Food'))).requestFocus();
    await settle(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(tester);

    expect(find.text('Move expenses to…'), findsOneWidget);
    expect(find.text('Food'), findsNWidgets(2), reason: 'the row and title');
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a Ctrl-click selects a category', (WidgetTester tester) async {
    await settle(tester, pumpWidget: true);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('Food'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);

    expect(find.byType(MoveButtons), findsOneWidget);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}

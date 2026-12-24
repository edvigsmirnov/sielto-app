import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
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
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/calendar/calendar_picker.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/payments/category_picker.dart';
import 'package:sielto/features/spaces/space_form_page.dart';
import 'package:sielto/features/spaces/space_switcher_sheet.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

/// How lists of choices read to a screen reader, and the search for a Space.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;

  const CalendarDate today = CalendarDate(2026, 8, 14);
  final SpaceClock clock = SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.utc(2026, 8, 14, 12),
  );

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
    repos = Repositories(db: db, clock: clock, userId: 'user-1');
    for (final String title in <String>['Home', 'Trip']) {
      final Space space = await repos.spaces.create(
        title: title,
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.flow,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      if (title != 'Home') continue;
      await settings.setCurrentSpaceId(space.id);
      await repos.categories.create(spaceId: space.id, title: 'Groceries');
    }
  });

  tearDown(() => db.close());

  Widget harness(Widget page) => EasyLocalization(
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
        spaceClockProvider.overrideWithValue(clock),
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
                : page,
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

  Future<void> open(
    WidgetTester tester,
    Widget page, {
    double height = 1800,
  }) async {
    tester.view
      ..physicalSize = Size(412, height)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(() => tester.pumpWidget(harness(page)));
    await settle(tester);
  }

  /// A button under the page's text "Open" that runs [onPressed].
  Widget opener(void Function(BuildContext) onPressed) => Scaffold(
    body: Builder(
      builder: (BuildContext context) => TextButton(
        onPressed: () => onPressed(context),
        child: const Text('Open'),
      ),
    ),
  );

  final Map<String, (Widget, String, String)> choices =
      <String, (Widget, String, String)>{
        'the open Space': (const SpacesPage(), 'Home', 'Trip'),
        'the budget mode': (const SpaceFormPage(), 'Flow', 'Regular income'),
        'the month': (
          opener(
            (BuildContext context) => pickCalendarDate(
              context,
              view: CalendarView.month,
              selected: today,
              today: today,
            ),
          ),
          'Aug',
          'Sep',
        ),
        'the category': (
          opener(
            (BuildContext context) => pickCategory(context, selectedId: null),
          ),
          'No category',
          'Groceries',
        ),
      };
  for (final MapEntry<String, (Widget, String, String)> choice
      in choices.entries) {
    testWidgets('a screen reader tells ${choice.key} from the other choices', (
      WidgetTester tester,
    ) async {
      final (Widget page, String chosen, String other) = choice.value;
      await open(tester, page);
      if (find.text('Open').evaluate().isNotEmpty) {
        await tester.tap(find.text('Open'));
        await settle(tester);
      }

      expect(
        tester.getSemantics(find.text(chosen).last),
        isSemantics(isButton: true, isSelected: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(find.text(other).last),
        isSemantics(isButton: true, isSelected: false, hasTapAction: true),
      );
      await unmount(tester);
    });
  }

  testWidgets('a drag on a Space scrolls the page of a newer Space', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      for (int i = 1; i <= 15; i++) {
        await repos.spaces.create(
          title: 'Space $i',
          spaceType: SpaceType.family,
          budgetMode: BudgetMode.flow,
          ownerId: 'user-1',
          timezone: 'UTC',
          currencyCode: 'EUR',
        );
      }
    });
    await open(tester, const NewerSpacePage(), height: 800);
    final Finder create = find.text('+ New Space');
    final double top = tester.getTopLeft(create).dy;
    expect(top, greaterThan(800), reason: 'below the window');

    await tester.drag(find.text('Space 1'), const Offset(0, -300));
    await settle(tester);

    // A drag starts to scroll after a few pixels.
    expect(
      tester.getTopLeft(create).dy,
      moreOrLessEquals(top - 300, epsilon: kDragSlopDefault),
    );
    await unmount(tester);
  });

  testWidgets('a search without a match says so instead of an empty list', (
    WidgetTester tester,
  ) async {
    await open(tester, const SpacesPage());
    await tester.enterText(find.byType(TextField), 'zzz');
    await settle(tester);
    expect(find.text('No Space by that name.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'tri');
    await settle(tester);
    expect(find.text('No Space by that name.'), findsNothing);
    expect(find.text('Trip'), findsOneWidget);
    await unmount(tester);
  });
}

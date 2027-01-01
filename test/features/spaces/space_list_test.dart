import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/spaces/space_avatar.dart';
import 'package:sielto/features/spaces/space_form_page.dart';
import 'package:sielto/features/spaces/space_switcher_sheet.dart';

import '../../support/test_app.dart';

/// The list of Spaces on small screens, and what it leads to.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  final SpaceClock clock = SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.utc(2026, 8, 14, 12),
  );

  setUpAll(initializeTestApp);

  Future<Space> addSpace(String title, {bool isArchived = false}) async {
    final Space space = await repos.spaces.create(
      title: title,
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: 'user-1',
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    if (isArchived) await repos.spaces.setArchived(space.id, isArchived: true);
    return space;
  }

  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'Sielto',
      packageName: 'dev.edvig.sielto',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    settings = await freshSettings();
    db = inMemoryDatabase();
    repos = Repositories(db: db, clock: clock, userId: 'user-1');
    await settings.setCurrentSpaceId((await addSpace('Home')).id);
  });

  tearDown(() => db.close());

  /// Call inside `runAsync`.
  Future<void> show(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(360, 740),
    Locale locale = AppLocales.en,
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          spaceClockProvider.overrideWithValue(clock),
        ],
        locale: locale,
        textScale: textScale,
        home: WithSpace(page),
      ),
    );
    await pumpUntilIdle(tester);
  }

  /// A page whose button opens the sheet.
  Widget sheetOpener({VoidCallback? onSettings}) => Scaffold(
    body: Builder(
      builder: (BuildContext context) => TextButton(
        onPressed: () => showSpaceSwitcher(context, onSettings: onSettings),
        child: const Text('Open'),
      ),
    ),
  );

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('Open'));
    await pumpUntilIdle(tester);
  }

  testWidgets('on a phone the search and its result stay above the keyboard', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      for (final String title in <String>['Trip', 'Work', 'Garden', 'Car']) {
        await addSpace(title);
      }
      await show(tester, sheetOpener());
      await openSheet(tester);

      const double keyboard = 320;
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      await tester.enterText(find.byType(TextField), 'tri');
      await pumpUntilIdle(tester);

      expect(
        tester.getBottomLeft(find.text('Trip')).dy,
        lessThan(740 - keyboard),
      );
      expect(find.text('Trip').hitTestable(), findsOneWidget);
    });
    await unmount(tester);
  });

  testWidgets('archived Spaces leave the open ones and every button in reach', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      for (int i = 1; i <= 7; i++) {
        await addSpace('Old $i', isArchived: true);
      }
      bool isOpened = false;
      await show(tester, sheetOpener(onSettings: () => isOpened = true));
      await openSheet(tester);
      await tester.tap(find.text('Archived (7)'));
      await pumpUntilIdle(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Home').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('General settings'));
      await pumpUntilIdle(tester);
      await tester.tap(find.text('General settings'));
      await pumpUntilIdle(tester);
      expect(isOpened, isTrue);
      expect(find.byType(BottomSheet), findsNothing);
    });
    await unmount(tester);
  });

  testWidgets('opened from the settings, the list does not lead back to them', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await show(tester, sheetOpener());
      await openSheet(tester);

      expect(find.text('Home'), findsOneWidget);
      expect(find.text('General settings'), findsNothing);
    });
    await unmount(tester);
  });

  testWidgets('the name of an archived Space stays readable beside its button '
      'in German', (WidgetTester tester) async {
    await tester.runAsync(() async {
      await addSpace('Old flat', isArchived: true);
      await show(tester, const SpacesPage(), locale: AppLocales.de);
      await tester.tap(find.text('Archiviert (1)'));
      await pumpUntilIdle(tester);

      final Finder name = find.text('Old flat');
      expect(
        paragraphOf(tester, name).size.width,
        greaterThanOrEqualTo(
          paragraphOf(tester, name).getMaxIntrinsicWidth(double.infinity),
        ),
      );
    });
    await unmount(tester);
  });

  testWidgets('a Space says that it is only on this device', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await show(tester, const SpacesPage());

      expect(findTooltip('Local'), findsOneWidget);
      expect(tester.getSemantics(find.text('Home')).label, contains('Local'));
    });
    await unmount(tester);
  });

  testWidgets('a Space that needs a newer app offers the update', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await show(tester, const NewerSpacePage());

      expect(find.text('Check now').hitTestable(), findsOneWidget);
    });
    await unmount(tester);
  });

  testWidgets('at double text size the letter fits its circle', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await show(tester, const SpacesPage(), textScale: 2);

      final Finder circle = find.byType(SpaceAvatar);
      final Rect letter = tester.getRect(
        find.descendant(of: circle, matching: find.byType(Text)),
      );
      final Rect disc = tester.getRect(circle);
      expect(disc.contains(letter.topLeft), isTrue, reason: '$letter in $disc');
      expect(disc.contains(letter.bottomRight), isTrue);
      final RenderParagraph line = paragraphOf(
        tester,
        find.descendant(of: circle, matching: find.byType(Text)),
      );
      expect(line.size.height, line.getMaxIntrinsicHeight(line.size.width));
    });
    await unmount(tester);
  });

  testWidgets('a cloud Space made without the cloud says that it exists here', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await settings.setFullyOffline(value: true);
      await show(tester, const SpaceFormPage(), size: const Size(412, 1800));
      await tester.enterText(find.byType(TextField).first, 'Shared');
      await tester.pump();
      await tester.tap(find.text('Cloud'));
      await tester.pump();
      await tester.tap(find.text('Create Space'));
      await pumpUntil(
        tester,
        () => find.byType(SnackBar).evaluate().isNotEmpty,
        awaited: 'the message',
      );

      expect(
        find.text(
          'The Space was created on this device only. You can move it to the '
          'cloud in its Space settings. Fully offline is on. Turn it off in '
          'Settings to use the cloud.',
        ),
        findsOneWidget,
      );
      final List<Space> spaces = await repos.spaces.watchAll().first;
      expect(
        spaces.singleWhere((Space s) => s.title == 'Shared').storageMode,
        StorageMode.local,
      );
    });
    await unmount(tester);
  });
}

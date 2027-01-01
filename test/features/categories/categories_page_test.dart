import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:decimal/decimal.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/bulk_button.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/categories/categories_page.dart';
import 'package:sielto/features/categories/category_form_page.dart';

import '../../support/test_app.dart';

/// Selecting on the categories page over a real database.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Category food;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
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

  Widget harness() => testApp(
    // The button for the selected entries pulses without end.
    disableAnimations: true,
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: WithSpace(const CategoriesPage()),
  );

  Future<void> settle(WidgetTester tester, {bool pumpWidget = false}) {
    // After a failed expectation too, else closing the database hangs.
    if (pumpWidget) addTearDown(() => unmount(tester));
    return tester.runAsync(() async {
      if (pumpWidget) await tester.pumpWidget(harness());
      await pumpUntilIdle(tester);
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

  testWidgets('Undo takes moved expenses back with their category', (
    WidgetTester tester,
  ) async {
    final Payment lunch = (await tester.runAsync(
      () => repos.payments.create(
        spaceId: food.spaceId,
        title: 'Lunch',
        amount: Decimal.ten,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.variable,
        categoryId: food.id,
      ),
    ))!;
    Future<String?> categoryOfLunch() async =>
        (await tester.runAsync(() => repos.payments.byId(lunch.id)))!
            .categoryId;
    await settle(tester, pumpWidget: true);
    await tester.tap(find.text('Food'), buttons: kSecondaryButton);
    await settle(tester);
    await tester.tap(find.text('Move expenses to…'));
    await settle(tester);
    await tester.tap(find.text('Fun').last);
    await settle(tester);
    expect(await categoryOfLunch(), isNot(food.id));
    await tester.tap(find.text('Delete').last);
    await settle(tester);

    await tester.tap(find.text('Undo'));
    await settle(tester);

    expect(await categoryOfLunch(), food.id);
    expect(find.text('Food'), findsOneWidget);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a category with expenses can move them before it goes', (
    WidgetTester tester,
  ) async {
    final Payment lunch = (await tester.runAsync(
      () => repos.payments.create(
        spaceId: food.spaceId,
        title: 'Lunch',
        amount: Decimal.ten,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.variable,
        categoryId: food.id,
      ),
    ))!;
    await settle(tester, pumpWidget: true);
    await tester.tap(find.text('Food'), buttons: kSecondaryButton);
    await settle(tester);
    await tester.tap(find.text('Delete'));
    await settle(tester);

    await tester.tap(find.text('Move expenses first'));
    await settle(tester);
    await tester.tap(find.text('Fun').last);
    await settle(tester);

    final (Payment moved, List<Category> left) = (await tester.runAsync(
      () async => (
        (await repos.payments.byId(lunch.id))!,
        await repos.categories.inSpace(food.spaceId),
      ),
    ))!;
    expect(left.map((Category c) => c.title), <String>['Fun']);
    expect(moved.categoryId, left.single.id);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a category without expenses offers nothing to move', (
    WidgetTester tester,
  ) async {
    await settle(tester, pumpWidget: true);
    await tester.tap(find.text('Food'), buttons: kSecondaryButton);
    await settle(tester);

    await tester.tap(find.text('Delete'));
    await settle(tester);

    expect(find.text('Delete this category?'), findsOneWidget);
    expect(find.text('Move expenses first'), findsNothing);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('categories moved into one of them keep that one', (
    WidgetTester tester,
  ) async {
    await selectFood(tester);
    await tester.tap(find.text('Fun'));
    await settle(tester);
    await tester.tap(find.byTooltip('Actions'));
    await settle(tester);
    await tester.tap(find.text('Move expenses to…'));
    await settle(tester);
    await tester.tap(find.text('Fun').last);
    await settle(tester);
    await tester.tap(find.text('Delete').last);
    await settle(tester);

    final List<Category> left = (await tester.runAsync(
      () => repos.categories.inSpace(food.spaceId),
    ))!;
    expect(left.map((Category c) => c.title), <String>['Fun']);
    await unmount(tester);
  });

  testWidgets('two taps on Save close only the form', (
    WidgetTester tester,
  ) async {
    await settle(tester, pumpWidget: true);
    await tester.tap(find.text('Food'));
    await settle(tester);
    // The open transaction keeps the save waiting until the second tap.
    final Completer<void> gate = Completer<void>();
    final Future<void> blocked = db.transaction(() => gate.future);
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    gate.complete();
    await tester.runAsync(() => blocked);
    await settle(tester);

    expect(find.byType(CategoryFormPage), findsNothing);
    expect(find.byType(CategoriesPage), findsOneWidget);
    await unmount(tester);
  });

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

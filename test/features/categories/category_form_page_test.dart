import 'dart:ui' show Tristate;

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/categories/categories_page.dart';
import 'package:sielto/features/categories/category_form_page.dart';
import 'package:sielto/features/categories/category_icons.dart';

import '../../support/test_app.dart';

/// The category form over a real database.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Category fun;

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
    await repos.categories.create(spaceId: space.id, title: 'Food');
    fun = await repos.categories.create(
      spaceId: space.id,
      title: 'Fun',
      color: '#8FB996',
    );
  });

  tearDown(() => db.close());

  Widget harness() => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: WithSpace(
      CategoryFormPage.edit(
        fun,
        onMoveRecords: moveRecords,
        onDelete: deleteCategories,
      ),
    ),
  );

  Future<void> settle(WidgetTester tester, {bool pumpWidget = false}) =>
      tester.runAsync(() async {
        if (pumpWidget) await tester.pumpWidget(harness());
        await pumpUntilIdle(tester);
      });

  testWidgets('a name used since the form opened goes back and says so', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await settle(tester, pumpWidget: true);
    await tester.enterText(find.byType(TextField), 'Games');
    await tester.runAsync(
      () => repos.payments.create(
        spaceId: fun.spaceId,
        title: 'Cinema',
        amount: Decimal.ten,
        dueDate: const CalendarDate(2026, 3, 1),
        expenseType: ExpenseType.variable,
        categoryId: fun.id,
      ),
    );
    await settle(tester);

    await tester.tap(find.text('Save'));
    await settle(tester);

    expect(find.widgetWithText(TextField, 'Fun'), findsOneWidget);
    expect(find.textContaining('so it can’t be changed'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('a name shown in translation is already taken', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final Category rent = await repos.categories.create(
        spaceId: fun.spaceId,
        title: 'Miete',
      );
      await (db.update(db.categories)
            ..where(($CategoriesTable t) => t.id.equals(rent.id)))
          .write(const CategoriesCompanion(starterKey: Value<String?>('rent')));
    });

    await settle(tester, pumpWidget: true);
    await tester.enterText(find.byType(TextField), 'rent');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);

    expect(
      find.text('A category with this name already exists.'),
      findsOneWidget,
    );
    final List<Category> stored = (await tester.runAsync(
      () => repos.categories.inSpace(fun.spaceId),
    ))!;
    expect(stored.map((Category c) => c.title), <String>[
      'Food',
      'Fun',
      'Miete',
    ]);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('a title already taken saves nothing else either', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await settle(tester, pumpWidget: true);
    await tester.tap(find.bySemanticsLabel('Colour 3'));
    await tester.enterText(find.byType(TextField), 'Food');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);

    expect(
      find.text('A category with this name already exists.'),
      findsOneWidget,
    );
    final List<Category>? stored = await tester.runAsync(
      () => repos.categories.inSpace(fun.spaceId),
    );
    expect(stored, contains(fun));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('a screen reader hears which icon is chosen', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final SemanticsHandle handle = tester.ensureSemantics();
    await settle(tester, pumpWidget: true);
    final String chosen = categoryIconChoices[2];

    await tester.tap(find.bySemanticsLabel(chosen));
    await tester.pump();

    final List<String> selected = <String>[
      for (final String icon in categoryIconChoices)
        if (tester
                .getSemantics(find.bySemanticsLabel(icon))
                .flagsCollection
                .isSelected ==
            Tristate.isTrue)
          icon,
    ];
    handle.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    expect(selected, <String>[chosen]);
  });
}

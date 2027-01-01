import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/incomes/income_rules_page.dart';

import '../../support/test_app.dart';

void main() {
  late AppDatabase db;
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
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
      currencyCode: 'EUR',
    );
  });

  tearDown(() => db.close());

  testWidgets('without regular incomes the button opens a regular income', (
    WidgetTester tester,
  ) async {
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(() async {
      await tester.pumpWidget(
        testApp(
          overrides: <Override>[
            databaseProvider.overrideWithValue(db),
            localSettingsProvider.overrideWithValue(settings),
          ],
          home: const WithSpace(IncomeRulesPage()),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Add income').evaluate().isNotEmpty,
        awaited: 'the button of the empty screen',
      );
      await tester.tap(find.text('Add income'));
      await pumpUntil(
        tester,
        () => find.byType(IncomeFormPage).evaluate().isNotEmpty,
        awaited: 'the income form',
      );
      await pumpUntilIdle(tester);
    });

    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await unmount(tester);
  });
}

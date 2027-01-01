import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/choice_field.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/balance_sheet.dart';

import '../../support/test_app.dart';

/// The amount sheet and the currency choice.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Space space;
  late String? pickedCurrency;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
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

  /// The balance on the page behind the sheet.
  Decimal? shown;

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
              shown: shown,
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

  Widget harness() => testApp(
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
    ],
    home: Builder(
      builder: (BuildContext context) => TextButton(
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (BuildContext _) => page())),
        child: const Text('Open'),
      ),
    ),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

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

  testWidgets('saving the shown balance unchanged keeps what was stored', (
    WidgetTester tester,
  ) async {
    final DateTime setAt = DateTime.utc(2026, 3, 10);
    await tester.runAsync(
      () => db
          .update(db.spaces)
          .write(
            SpacesCompanion(
              manualBalance: Value<Decimal?>(Decimal.fromInt(1000)),
              manualBalanceUpdatedAt: Value<DateTime?>(setAt),
            ),
          ),
    );
    space = (await tester.runAsync(() => db.select(db.spaces).getSingle()))!;
    shown = Decimal.fromInt(1500);
    await openPage(tester);
    await tapText(tester, 'Set balance');
    expect(find.widgetWithText(TextField, '1,500'), findsOneWidget);

    await tapText(tester, 'Save');

    final Space stored = (await tester.runAsync(
      () => db.select(db.spaces).getSingle(),
    ))!;
    expect(stored.manualBalance, Decimal.fromInt(1000));
    expect(stored.manualBalanceUpdatedAt!.isAtSameMomentAs(setAt), isTrue);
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

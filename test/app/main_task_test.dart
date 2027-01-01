import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/spaces/space_form_page.dart';
import 'package:sielto/main.dart';

import '../support/test_app.dart';

/// The whole app, from the first setup to a figure on the Dashboard.
void main() {
  testWidgets('an expense of the first Space lowers what is left of its '
      'budget', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'fully_offline': true,
      'update_checks': false,
    });
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    PackageInfo.setMockInitialValues(
      appName: 'Sielto',
      packageName: 'dev.edvig.sielto',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    SpaceClock.initialize();
    tester.view
      ..physicalSize = const Size(412, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final Directory folder = Directory.systemTemp.createTempSync('sielto_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final AppDatabase db = inMemoryDatabase();

    Future<void> tap(Finder target) async {
      await pumpUntil(
        tester,
        () => target.hitTestable().evaluate().isNotEmpty,
        awaited: '$target',
      );
      await tester.tap(target.hitTestable().last);
      await pumpUntilIdle(tester);
    }

    Future<void> enter(Type page, int field, String text) async {
      await tester.enterText(
        find
            .descendant(of: find.byType(page), matching: find.byType(TextField))
            .at(field),
        text,
      );
      await pumpUntilIdle(tester);
    }

    await tester.runAsync(() async {
      await EasyLocalization.ensureInitialized();
      final LocalSettings settings = await LocalSettings.load();
      await tester.pumpWidget(
        BudgetAppRoot(
          startup: StartupReady(db, DatabaseKeyManager(directory: folder)),
          settings: settings,
        ),
      );
      await pumpUntilIdle(tester);
      await tester.tapAt(const Offset(5, 5));

      await tap(find.text('Create a Space'));
      await tap(find.text('Next'));
      await tap(find.text('Skip'));
      await tap(find.text('Skip for now'));
      await enter(SpaceFormPage, 0, 'Trip');
      await tap(find.text('Budget'));
      await tap(find.text('Create Space'));

      await tap(find.text('Set a budget'));
      await enter(MaterialApp, 0, '500');
      await tap(find.text('Save'));

      await tap(find.text('Feed').last);
      await tap(find.text('Add an entry'));
      await tap(find.text('Add expense'));
      await enter(PaymentFormPage, 0, 'Tickets');
      await enter(PaymentFormPage, 1, '40');
      await tap(find.text('Save'));
      await tap(find.text('Dashboard'));
    });

    expect(find.textContaining('460.00'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
    await tester.runAsync(db.close);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/update/update_ui.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(() async {
    await initializeTestApp();
    PackageInfo.setMockInitialValues(
      appName: 'Sielto',
      packageName: 'dev.edvig.sielto',
      version: '0.9.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  /// Shows the update rows after a start with the update check on. Returns the
  /// addresses asked.
  Future<List<Uri>> start(WidgetTester tester, {required bool offline}) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update_checks': true,
      'fully_offline': offline,
    });
    final LocalSettings settings = await LocalSettings.load();
    final List<Uri> requests = <Uri>[];
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          testApp(
            overrides: [localSettingsProvider.overrideWithValue(settings)],
            home: const Scaffold(body: UpdateSection()),
          ),
        );
        await pumpUntilIdle(tester);
      },
      () => MockClient((http.Request request) async {
        requests.add(request.url);
        return http.Response('[]', 200);
      }),
    );
    return requests;
  }

  bool canCheck(WidgetTester tester) => tester
      .widget<TextButton>(find.widgetWithText(TextButton, 'Check now'))
      .enabled;

  testWidgets('the app checks for updates once at its start', (
    WidgetTester tester,
  ) async {
    late List<Uri> requests;
    await tester.runAsync(() async {
      requests = await start(tester, offline: false);
    });

    expect(requests.map((Uri u) => u.host), <String>['api.github.com']);
    expect(canCheck(tester), isTrue);
  });

  testWidgets('fully offline mode asks for no update and offers no check', (
    WidgetTester tester,
  ) async {
    late List<Uri> requests;
    await tester.runAsync(() async {
      requests = await start(tester, offline: true);
    });

    expect(requests, isEmpty);
    expect(canCheck(tester), isFalse);
  });
}

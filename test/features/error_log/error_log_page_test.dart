import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/error_log/error_log_page.dart';

import '../../support/test_app.dart';

void main() {
  late Directory folder;
  late LocalSettings settings;

  setUpAll(initializeTestApp);
  setUp(() async {
    settings = await freshSettings();
    PackageInfo.setMockInitialValues(
      appName: 'Sielto',
      packageName: 'dev.edvig.sielto',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );
    folder = Directory.systemTemp.createTempSync('sielto_log');
    await openErrorLog(directory: folder);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      testApp(
        home: const ErrorLogPage(),
        overrides: [localSettingsProvider.overrideWithValue(settings)],
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Copy hands over the version and the last failure first', (
    WidgetTester tester,
  ) async {
    logFailure('save', const FormatException());
    logFailure('sync', const FormatException());
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text']! as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpPage(tester);

    await tester.tap(find.byTooltip('Copy the log'));
    await tester.pump();

    final List<String> lines = copied!.split('\n');
    expect(lines, <Matcher>[
      equals('Sielto 1.2.3 (45), ${Platform.operatingSystem}'),
      endsWith(' sync: FormatException'),
      endsWith(' save: FormatException'),
    ]);
    expect(find.text(copied!), findsOne, reason: 'the page shows the same');
  });

  testWidgets('without failures the page says so and offers no copy', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    expect(find.text('No errors recorded on this device.'), findsOne);
    expect(find.byTooltip('Copy the log'), findsNothing);
  });
}

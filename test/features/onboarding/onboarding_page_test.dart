import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/features/help/help_page.dart';
import 'package:sielto/features/onboarding/onboarding_page.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/spaces/space_form_page.dart';

import '../../support/test_app.dart';

/// Answers every request with [connect].
class _Server extends HttpOverrides {
  _Server(this.connect);

  _Server.refusing()
    : this(() async => throw const SocketException('no server'));

  final Future<ConnectionTask<Socket>> Function() connect;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (Uri _, String? _, int? _) => connect();
}

void main() {
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    PackageInfo.setMockInitialValues(
      appName: 'Sielto',
      packageName: 'dev.edvig.sielto',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final HttpOverrides? overrides = HttpOverrides.current;
    HttpOverrides.global = _Server.refusing();
    addTearDown(() => HttpOverrides.global = overrides);
  });

  Widget harness() => testApp(
    overrides: [
      localSettingsProvider.overrideWithValue(settings),
      keyManagerProvider.overrideWithValue(
        DatabaseKeyManager(directory: Directory.systemTemp),
      ),
      recoveryKeySetProvider.overrideWithBuild((_, _) => false),
    ],
    home: const OnboardingPage(),
  );

  /// Lets the settings answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

  /// The welcome screen with its intro over.
  Future<void> openWelcome(WidgetTester tester, Size size) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => tester.pumpWidget(harness()));
    await settle(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
  }

  Future<void> openFirstStep(WidgetTester tester) async {
    await openWelcome(tester, const Size(412, 2000));
    await tester.tap(find.text('Create a Space'));
    // The welcome screen scatters before the step takes taps.
    for (int i = 0; i < 3; i++) {
      await settle(tester);
    }
    expect(find.text('A little about you'), findsOneWidget);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settle(tester);
  }

  Future<void> goBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  testWidgets('Next opens the next step while the update check still waits for '
      'the server', (WidgetTester tester) async {
    final Completer<ConnectionTask<Socket>> connection =
        Completer<ConnectionTask<Socket>>();
    HttpOverrides.global = _Server(() => connection.future);
    await openFirstStep(tester);
    await tester.tap(find.byType(Switch));
    await tapText(tester, 'Next');

    expect(find.text('Protect the app?'), findsOneWidget);
    expect(settings.updateChecks, isTrue);

    // Ends the check, whose time limit would outlive the test.
    connection.completeError(const SocketException('no server'));
    await settle(tester);
  });

  testWidgets('a second tap on Next does not skip the step with the PIN', (
    WidgetTester tester,
  ) async {
    await openFirstStep(tester);
    await tester.tap(find.text('Next'));
    await tapText(tester, 'Next');

    expect(find.text('Protect the app?'), findsOneWidget);
  });

  testWidgets('update checks stay on after Back and Next', (
    WidgetTester tester,
  ) async {
    await openFirstStep(tester);
    await tester.tap(find.byType(Switch));
    await tapText(tester, 'Next');
    await goBack(tester);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tapText(tester, 'Next');

    expect(settings.updateChecks, isTrue);
  });

  testWidgets(
    'a recovery key that cannot be saved says so and can be skipped',
    (WidgetTester tester) async {
      await openFirstStep(tester);
      await tapText(tester, 'Next');
      await tapText(tester, 'Skip');
      await tester.enterText(find.byType(TextField).first, 'correct horse');
      await tester.enterText(find.byType(TextField).last, 'correct horse');
      await settle(tester);

      // No data here yet, so there is nothing the key could open.
      await tapText(tester, 'Save and continue');

      expect(find.textContaining('Couldn’t save.'), findsOneWidget);
      await tapText(tester, 'Skip for now');
      expect(find.byType(SpaceFormPage), findsOneWidget);
    },
  );

  testWidgets('the Back button leads from each step to the one before and to '
      'the welcome screen', (WidgetTester tester) async {
    await openFirstStep(tester);
    await tapText(tester, 'Next');
    expect(find.text('Protect the app?'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.text('A little about you'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.text('I already use Sielto'), findsOneWidget);
    expect(find.text('A little about you'), findsNothing);
  });

  testWidgets('"I already use Sielto" offers to restore a backup', (
    WidgetTester tester,
  ) async {
    await openWelcome(tester, const Size(412, 900));

    await tapText(tester, 'I already use Sielto');

    expect(find.text('Restore from a backup').hitTestable(), findsOneWidget);
  });

  testWidgets('a recovery key is saved only once it is repeated', (
    WidgetTester tester,
  ) async {
    bool canSave() => tester
        .widget<FilledButton>(
          find.ancestor(
            of: find.text('Save and continue'),
            matching: find.byType(FilledButton),
          ),
        )
        .enabled;
    await openFirstStep(tester);
    await tapText(tester, 'Next');
    await tapText(tester, 'Skip');
    expect(canSave(), isFalse);

    await tester.enterText(find.byType(TextField).first, 'garden77');
    await tester.pump();
    expect(canSave(), isFalse);

    await tester.enterText(find.byType(TextField).last, 'garden77');
    await tester.pump();
    expect(canSave(), isTrue);
  });

  testWidgets('the first Space keeps its name and mode after Back', (
    WidgetTester tester,
  ) async {
    await openFirstStep(tester);
    await tapText(tester, 'Next');
    await tapText(tester, 'Skip');
    await tapText(tester, 'Skip for now');
    await tester.enterText(find.byType(TextField), 'Household');
    await tapText(tester, 'Regular income');
    await goBack(tester);
    expect(find.text('Household'), findsNothing);
    await tapText(tester, 'Skip for now');

    expect(find.text('Household'), findsOneWidget);
    final SageCard mode = tester.widget(
      find.ancestor(
        of: find.text('Regular income'),
        matching: find.byType(SageCard),
      ),
    );
    expect(mode.selected, isTrue);
  });

  testWidgets('Help opened from the first Space leads back to its form', (
    WidgetTester tester,
  ) async {
    await openFirstStep(tester);
    await tapText(tester, 'Next');
    await tapText(tester, 'Skip');
    await tapText(tester, 'Skip for now');
    await tester.enterText(find.byType(TextField), 'Household');
    final Finder info = find.byTooltip('Space types');
    await tester.ensureVisible(info);
    await tester.tap(info);
    await settle(tester);
    expect(find.text('Each type works out money its own way.'), findsOneWidget);
    await tapText(tester, 'More in Help');
    expect(find.byType(HelpPage), findsOneWidget);
    await tester.pageBack();
    await settle(tester);

    expect(find.byType(HelpPage), findsNothing);
    expect(find.text('Household'), findsOneWidget);
  });

  for (final (Size, double) window in <(Size, double)>[
    (const Size(412, 915), 1),
    (const Size(412, 915), 2),
    (const Size(640, 360), 1),
    (const Size(915, 412), 1),
    (const Size(1280, 640), 1.5),
  ]) {
    testWidgets('the welcome screen shows every part apart from the others in '
        '$window', (WidgetTester tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = window.$2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openWelcome(tester, window.$1);

      final double logoBottom = tester.getRect(find.byType(Image)).bottom;
      final Rect motto = tester.getRect(find.textContaining('A simple space'));
      final double startTop = tester
          .getRect(find.widgetWithText(FilledButton, 'Create a Space'))
          .top;
      expect(motto.top, greaterThanOrEqualTo(logoBottom));
      expect(startTop, greaterThanOrEqualTo(motto.bottom));

      final Finder privacy = find.byType(TextButton).last;
      await tester.ensureVisible(privacy);
      await tester.pump();
      expect(
        tester.getRect(privacy).bottom,
        lessThanOrEqualTo(window.$1.height),
      );
    });
  }
}

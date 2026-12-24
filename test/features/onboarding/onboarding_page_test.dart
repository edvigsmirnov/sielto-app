import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/features/help/help_page.dart';
import 'package:sielto/features/onboarding/onboarding_page.dart';
import 'package:sielto/features/security/recovery_key.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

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

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    settings = await LocalSettings.load();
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

  Widget harness() => EasyLocalization(
    supportedLocales: AppLocales.supported,
    path: AppLocales.path,
    fallbackLocale: AppLocales.fallback,
    startLocale: AppLocales.en,
    saveLocale: false,
    ignorePluralRules: false,
    assetLoader: const _FileAssetLoader(),
    child: ProviderScope(
      overrides: [
        localSettingsProvider.overrideWithValue(settings),
        keyManagerProvider.overrideWithValue(
          DatabaseKeyManager(directory: Directory.systemTemp),
        ),
        recoveryKeySetProvider.overrideWithBuild((_, _) => false),
      ],
      child: Builder(
        builder: (BuildContext context) => MaterialApp(
          theme: SageTheme.light,
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: context.localizationDelegates,
          home: const OnboardingPage(),
        ),
      ),
    ),
  );

  /// Lets the settings answer in real time.
  Future<void> settle(WidgetTester tester) => tester.runAsync(() async {
    for (int i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  });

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

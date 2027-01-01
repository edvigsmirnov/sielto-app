import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/l10n/pseudo_asset_loader.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/leaf_loader.dart';

/// Reads the translations from disk: rootBundle loads never complete after the
/// first widget test in a file.
class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

/// Tooltips with [message], also those hidden from screen readers.
/// `find.byTooltip` misses the hidden ones of material_ui: it knows only the
/// [Tooltip] of Flutter's own Material library.
Finder findTooltip(String message) => find.byWidgetPredicate(
  (Widget widget) => widget is Tooltip && widget.message == message,
  description: 'tooltip "$message"',
);

/// The app's texts in [locale] by their English text. Where one English text
/// has several keys, the first key's translation.
Map<String, String> translationsOfEnglish(Locale locale) {
  Map<String, dynamic> read(Locale of) => json.decode(
    File('${AppLocales.path}/${of.languageCode}.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  final Map<String, String> out = <String, String>{};
  void pair(Map<String, dynamic> english, Map<String, dynamic> translated) {
    for (final MapEntry<String, dynamic> entry in english.entries) {
      final Object? other = translated[entry.key];
      if (entry.value is String && other is String) {
        out.putIfAbsent(entry.value as String, () => other);
      } else if (entry.value is Map && other is Map) {
        pair(
          entry.value as Map<String, dynamic>,
          other as Map<String, dynamic>,
        );
      }
    }
  }

  pair(read(AppLocales.en), read(locale));
  return out;
}

/// What the app's start prepares before the first widget. For `setUpAll`.
Future<void> initializeTestApp() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  await EasyLocalization.ensureInitialized();
  SpaceClock.initialize();
}

/// The settings of a fresh install. For `setUp`.
Future<LocalSettings> freshSettings() {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  return LocalSettings.load();
}

/// [child] inside the app's translations. Another [locale] starts it anew.
Widget withTranslations({
  required Widget child,
  Locale locale = AppLocales.en,
}) => EasyLocalization(
  key: ValueKey<Locale>(locale),
  supportedLocales: AppLocales.supported,
  path: AppLocales.path,
  fallbackLocale: AppLocales.fallback,
  startLocale: locale,
  saveLocale: false,
  ignorePluralRules: false,
  assetLoader: const PseudoAssetLoader(base: _FileAssetLoader()),
  child: child,
);

/// [home] inside the app's translations, providers and theme. With
/// [disableAnimations] the loader stands still, so `pumpAndSettle` can settle.
/// [above] wraps the navigator, as the lock screen does in the app.
Widget testApp({
  required Widget home,
  List<Override> overrides = const <Override>[],
  Locale locale = AppLocales.en,
  ThemeData? theme,
  ThemeData? darkTheme,
  ThemeMode themeMode = ThemeMode.light,
  double textScale = 1,
  bool disableAnimations = false,
  Widget Function(Widget navigator)? above,
}) => withTranslations(
  locale: locale,
  child: ProviderScope(
    overrides: overrides,
    child: Builder(
      builder: (BuildContext context) => MaterialApp(
        theme: theme ?? SageTheme.light,
        darkTheme: darkTheme,
        themeMode: themeMode,
        locale: context.locale,
        supportedLocales: context.supportedLocales,
        localizationsDelegates: <LocalizationsDelegate<dynamic>>[
          ...context.localizationDelegates,
          ...GlobalMaterialLocalizations.delegates,
        ],
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: above == null ? child! : above(child!),
        ),
        home: home,
      ),
    ),
  ),
);

/// Shows [page] once the database has answered with a Space; `ref.space`
/// throws without one.
class WithSpace extends ConsumerWidget {
  const WithSpace(this.page, {super.key});

  final Widget page;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(currentSpaceProvider) == null ? const SizedBox.shrink() : page;
}

/// Pumps until [isReady] holds and fails, naming [awaited], when it never
/// does. Call inside `runAsync`: the database answers in real time.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() isReady, {
  required String awaited,
}) async {
  final Stopwatch waited = Stopwatch()..start();
  while (!isReady()) {
    if (waited.elapsed > const Duration(seconds: 10)) {
      fail('Waited in vain for $awaited.');
    }
    await tester.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// Pumps until nothing moves or loads. Several quiet rounds in a row, since a
/// database answer schedules its frame only when it arrives.
Future<void> pumpUntilIdle(WidgetTester tester) {
  int quietRounds = -1;
  return pumpUntil(tester, () {
    final bool isBusy =
        tester.binding.hasScheduledFrame ||
        find.byType(LeafLoader).evaluate().isNotEmpty;
    quietRounds = isBusy ? 0 : quietRounds + 1;
    return quietRounds == 8;
  }, awaited: 'a screen at rest');
}

/// What a screen reader says a hold on [target] does, as in "hold to select";
/// null without a hint.
String? holdHintOf(WidgetTester tester, Finder target) {
  final List<int> ids =
      tester.getSemantics(target).getSemanticsData().customSemanticsActionIds ??
      const <int>[];
  return ids
      .map((int id) => CustomSemanticsAction.getAction(id)!)
      .where((CustomSemanticsAction a) => a.action == SemanticsAction.longPress)
      .map((CustomSemanticsAction a) => a.hint)
      .firstOrNull;
}

/// The drawn paragraph of the one text at [text].
RenderParagraph paragraphOf(WidgetTester tester, Finder text) =>
    tester.renderObject<RenderParagraph>(
      find.descendant(of: text, matching: find.byType(RichText)),
    );

/// Ends a test that shows database streams. Disposing the scope posts drift's
/// cancellation timers; the last pump lets them fire before the timer check.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(Duration.zero);
}

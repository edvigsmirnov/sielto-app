import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/ui/character_limit.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/features/backup/backup_page.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

/// Five characters for the server, one sign for the reader.
const String family = '👨‍👩‍👧';

/// Two characters for the server.
const String flag = '🇩🇪';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
  });

  Future<BuildContext> pump(WidgetTester tester, Widget child) async {
    late BuildContext context;
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        startLocale: AppLocales.en,
        saveLocale: false,
        ignorePluralRules: false,
        assetLoader: const _FileAssetLoader(),
        child: Builder(
          builder: (BuildContext outer) => MaterialApp(
            theme: SageTheme.light,
            locale: outer.locale,
            supportedLocales: outer.supportedLocales,
            localizationsDelegates: outer.localizationDelegates,
            home: Scaffold(
              body: Builder(
                builder: (BuildContext inner) {
                  context = inner;
                  return child;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return context;
  }

  group('a title field keeps what the server accepts', () {
    for (final (String name, String typed, String kept)
        in <(String, String, String)>[
          ('100 letters', 'a' * 100, 'a' * 100),
          ('101 letters', 'a' * 101, 'a' * 100),
          ('51 flags', flag * 51, flag * 50),
          ('21 families', family * 21, family * 20),
          ('99 letters and a flag', 'a' * 99 + flag, 'a' * 99),
        ]) {
      testWidgets(name, (WidgetTester tester) async {
        final TextEditingController controller = TextEditingController();
        addTearDown(controller.dispose);
        await pump(
          tester,
          TextField(controller: controller, inputFormatters: titleLimit),
        );

        await tester.enterText(find.byType(TextField), typed);

        expect(controller.text, kept);
      });
    }
  });

  testWidgets('typing in the middle of a full title changes nothing', (
    WidgetTester tester,
  ) async {
    final String full = '${'a' * 98}$flag';
    final TextEditingController controller = TextEditingController(text: full);
    addTearDown(controller.dispose);
    await pump(
      tester,
      TextField(controller: controller, inputFormatters: titleLimit),
    );
    await tester.showKeyboard(find.byType(TextField));
    controller.selection = const TextSelection.collapsed(offset: 3);

    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: full.replaceRange(3, 3, 'x'),
        selection: const TextSelection.collapsed(offset: 4),
      ),
    );
    await tester.pump();

    expect(controller.text, full);
  });

  testWidgets('the counter of a note counts as the server does', (
    WidgetTester tester,
  ) async {
    final TextEditingController note = TextEditingController();
    final TextEditingController added = TextEditingController();
    addTearDown(note.dispose);
    addTearDown(added.dispose);
    await pump(
      tester,
      NotesField(label: 'Note', controller: note, added: added, frozen: false),
    );

    await tester.enterText(find.byType(TextField), 'Trip $flag');
    await tester.pump();

    expect(find.text('7/${TextLimits.note}'), findsOne);
  });

  testWidgets('a stamp with an impossible date is shown as typed', (
    WidgetTester tester,
  ) async {
    final BuildContext context = await pump(tester, const SizedBox.shrink());
    expect(
      shownNote(
        context,
        '[added 2026-02-30]: typed\n[added 2026-02-03]: stamped',
      ),
      '[added 2026-02-30]: typed\nAdded February 3: stamped',
    );
  });

  group('a restored copy', () {
    testWidgets('keeps a short name', (WidgetTester tester) async {
      await pump(tester, const SizedBox.shrink());
      expect(titleOfCopy('Home', 'Dec 23'), 'Home (copy, Dec 23)');
    });

    testWidgets('loses the end of a long name, not the addition', (
      WidgetTester tester,
    ) async {
      await pump(tester, const SizedBox.shrink());
      const String addition = ' (copy, Dec 23)';
      final String title = titleOfCopy(family * 20, 'Dec 23');
      expect(title, '${family * 17}$addition');
      expect(characterCount(title), 100);
    });
  });
}

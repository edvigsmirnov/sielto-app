import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/theme_mode_controller.dart';

void main() {
  test('a chosen theme is there again after a restart', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalSettings settings = await LocalSettings.load();
    ProviderContainer start() {
      final ProviderContainer app = ProviderContainer(
        overrides: [localSettingsProvider.overrideWithValue(settings)],
      );
      addTearDown(app.dispose);
      return app;
    }

    final ProviderContainer first = start();
    await first.read(themeModeProvider.notifier).set(ThemeMode.dark);

    expect(first.read(themeModeProvider), ThemeMode.dark);
    expect(start().read(themeModeProvider), ThemeMode.dark);
  });

  test(
    'the theme button goes from system over light to dark and back',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final ProviderContainer app = ProviderContainer(
        overrides: [
          localSettingsProvider.overrideWithValue(await LocalSettings.load()),
        ],
      );
      addTearDown(app.dispose);
      final List<ThemeMode> seen = <ThemeMode>[app.read(themeModeProvider)];

      for (int press = 0; press < 3; press++) {
        await app.read(themeModeProvider.notifier).cycle();
        seen.add(app.read(themeModeProvider));
      }

      expect(seen, <ThemeMode>[
        ThemeMode.system,
        ThemeMode.light,
        ThemeMode.dark,
        ThemeMode.system,
      ]);
    },
  );
}

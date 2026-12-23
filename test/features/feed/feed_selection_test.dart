import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/feed/feed_selection.dart';

void main() {
  test('opening another Space ends the selection', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final ProviderContainer container = ProviderContainer(
      overrides: [
        localSettingsProvider.overrideWithValue(await LocalSettings.load()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(feedSelectionProvider, (_, _) {});
    container.read(feedSelectionProvider.notifier).toggle('rent');
    expect(container.read(feedSelectionProvider).ids, <String>{'rent'});

    await container.read(currentSpaceIdProvider.notifier).select('other');

    expect(container.read(feedSelectionProvider).ids, isEmpty);
    expect(container.read(feedSelectionProvider).isActive, isFalse);
  });
}

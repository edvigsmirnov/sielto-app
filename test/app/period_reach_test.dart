import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/periods/period_providers.dart';

void main() {
  test('the periods asked for only reach further ahead', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final ProviderContainer container = ProviderContainer(
      overrides: [
        localSettingsProvider.overrideWithValue(await LocalSettings.load()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(periodReachProvider, (_, _) {});
    CalendarDate? reachAfter(CalendarDate asked) {
      container.read(periodReachProvider.notifier).reach(asked);
      return container.read(periodReachProvider);
    }

    const CalendarDate june = CalendarDate(2026, 6, 1);
    const CalendarDate august = CalendarDate(2026, 8, 1);
    expect(reachAfter(june), june);
    expect(reachAfter(const CalendarDate(2026, 4, 1)), june);
    expect(reachAfter(august), august);
  });
}

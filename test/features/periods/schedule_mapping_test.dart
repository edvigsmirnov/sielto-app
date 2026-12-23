import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/periods/schedule_mapping.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

IncomeRecurrenceRule weekdayRule(WeekdayOrdinal ordinal, Weekday weekday) {
  final DateTime created = DateTime.utc(2026, 3, 10);
  return IncomeRecurrenceRule(
    isDeleted: false,
    syncStatus: SyncStatus.pending,
    clientEditedAt: created,
    id: 'rule',
    spaceId: 'space',
    title: 'Salary',
    isAnchor: true,
    scheduleType: ScheduleType.weekdayRule,
    weekdayOrdinal: ordinal,
    weekdayDay: weekday,
    createdAt: created,
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
  });

  Future<List<String>> summariesIn(
    WidgetTester tester,
    Locale locale,
    List<IncomeRecurrenceRule> rules,
  ) async {
    late List<String> summaries;
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        startLocale: locale,
        saveLocale: false,
        ignorePluralRules: false,
        assetLoader: const _FileAssetLoader(),
        child: Builder(
          builder: (BuildContext context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: Builder(
              builder: (BuildContext context) {
                summaries = rules.map(scheduleSummary).toList();
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return summaries;
  }

  testWidgets('a Russian weekday rule agrees in gender with the weekday', (
    WidgetTester tester,
  ) async {
    expect(
      await summariesIn(tester, AppLocales.ru, <IncomeRecurrenceRule>[
        weekdayRule(WeekdayOrdinal.first, Weekday.monday),
        weekdayRule(WeekdayOrdinal.first, Weekday.wednesday),
        weekdayRule(WeekdayOrdinal.second, Weekday.sunday),
        weekdayRule(WeekdayOrdinal.third, Weekday.saturday),
        weekdayRule(WeekdayOrdinal.last, Weekday.friday),
      ]),
      <String>[
        'Первый понедельник',
        'Первая среда',
        'Второе воскресенье',
        'Третья суббота',
        'Последняя пятница',
      ],
    );
  });

  testWidgets('every pair of ordinal and weekday has an English text', (
    WidgetTester tester,
  ) async {
    String capitalised(String name) =>
        name[0].toUpperCase() + name.substring(1);

    expect(
      await summariesIn(tester, AppLocales.en, <IncomeRecurrenceRule>[
        for (final WeekdayOrdinal ordinal in WeekdayOrdinal.values)
          for (final Weekday weekday in Weekday.values)
            weekdayRule(ordinal, weekday),
      ]),
      <String>[
        for (final WeekdayOrdinal ordinal in WeekdayOrdinal.values)
          for (final Weekday weekday in Weekday.values)
            '${capitalised(ordinal.name)} ${capitalised(weekday.name)}',
      ],
    );
  });
}

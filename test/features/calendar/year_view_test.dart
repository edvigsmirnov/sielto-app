import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/calendar/year_view.dart';

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  testWidgets('the year shows its twelve months in order', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: SageTheme.light,
        home: Material(
          child: YearView(
            year: 2026,
            totals: const <CalendarDate, DayTotals>{},
            today: const CalendarDate(2026, 3, 10),
            selected: const CalendarDate(2026, 3, 10),
            money: MoneyFormat(locale: 'en', currencyCode: 'EUR'),
            dates: DateLabels('en'),
            onOpenMonth: (_) {},
          ),
        ),
      ),
    );

    expect(<String?>[
      for (final Text t in tester.widgetList<Text>(find.byType(Text)))
        // The dash of a month without entries.
        if (t.data != '—') t.data,
    ], 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' '));
  });
}

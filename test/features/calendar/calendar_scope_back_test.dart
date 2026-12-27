import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';

void main() {
  test(
    'Back zooms out the way a tap zoomed in, and the switcher clears it',
    () {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final CalendarViewController views = c.read(
        calendarViewProvider.notifier,
      );

      views.select(CalendarView.year);
      views.open(CalendarView.month);
      views.open(CalendarView.day);
      expect(views.back(), isTrue);
      expect(c.read(calendarViewProvider), CalendarView.month);
      expect(views.back(), isTrue);
      expect(c.read(calendarViewProvider), CalendarView.year);
      expect(views.back(), isFalse);

      views.open(CalendarView.month);
      views.select(CalendarView.week);
      expect(views.canGoBack(), isFalse);
    },
  );
}

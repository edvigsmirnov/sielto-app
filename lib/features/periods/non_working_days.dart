import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/holiday_repository.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/periods/period_providers.dart';

/// The user's own non-working days. Every change computes the periods again.
class NonWorkingDays extends Notifier<void> {
  @override
  void build() {}

  /// Counts in the country whose holidays the open Space follows.
  Future<void> add(CalendarDate date, {String? title}) => _add(
    date,
    title: title,
    countryCode: ref.read(holidayPlaceProvider).country,
  );

  Future<void> remove(CustomNonWorkingDay day) async {
    await _days.remove(day.id);
    ref.invalidate(periodRefreshProvider);
  }

  /// Adds a removed [day] again.
  Future<void> restore(CustomNonWorkingDay day) =>
      _add(day.date, title: day.title, countryCode: day.countryCode);

  CustomNonWorkingDayRepository get _days =>
      ref.read(repositoriesProvider).customDays;

  Future<void> _add(
    CalendarDate date, {
    required String? title,
    required String? countryCode,
  }) async {
    await _days.add(date: date, title: title, countryCode: countryCode);
    ref.invalidate(periodRefreshProvider);
  }
}

final NotifierProvider<NonWorkingDays, void> nonWorkingDaysProvider =
    NotifierProvider<NonWorkingDays, void>(NonWorkingDays.new);

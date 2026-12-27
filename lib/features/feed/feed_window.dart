import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';

/// The date range the Feed renders: three months either side of today,
/// widened at the ends.
@immutable
class FeedWindow {
  const FeedWindow({required this.from, required this.to});

  /// Months added per widening.
  static const int stepMonths = 3;

  final CalendarDate from;
  final CalendarDate to;

  bool contains(CalendarDate date) => !date.isBefore(from) && !date.isAfter(to);

  FeedWindow earlier() => FeedWindow(from: from.addMonths(-stepMonths), to: to);

  FeedWindow later() => FeedWindow(from: from, to: to.addMonths(stepMonths));

  /// The smallest range that holds this one and [other].
  FeedWindow including(FeedWindow other) => FeedWindow(
    from: other.from.isBefore(from) ? other.from : from,
    to: other.to.isAfter(to) ? other.to : to,
  );

  static FeedWindow around(CalendarDate today) => FeedWindow(
    from: today.addMonths(-stepMonths),
    to: today.addMonths(stepMonths),
  );
}

class FeedWindowController extends Notifier<FeedWindow> {
  @override
  FeedWindow build() {
    ref.watch(currentSpaceIdProvider);
    // A new day only widens the range: rows dropped above the open place
    // would move the list.
    ref.listen(
      spaceClockProvider,
      (_, SpaceClock clock) =>
          state = state.including(FeedWindow.around(clock.today())),
    );
    return FeedWindow.around(ref.read(spaceClockProvider).today());
  }

  void extendBackwards() => state = state.earlier();

  void extendForwards() => state = state.later();
}

final NotifierProvider<FeedWindowController, FeedWindow> feedWindowProvider =
    NotifierProvider<FeedWindowController, FeedWindow>(
      FeedWindowController.new,
    );

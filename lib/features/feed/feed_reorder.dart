import 'package:meta/meta.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_model.dart';

sealed class ReorderOutcome {
  const ReorderOutcome();
}

/// New order within the day; the whole day is renumbered.
@immutable
class ReorderWithinDay extends ReorderOutcome {
  const ReorderWithinDay(this.orderedIds);

  final List<String> orderedIds;
}

/// Dropped on another day. The date picker opens with [suggestedDate].
@immutable
class ReorderToOtherDay extends ReorderOutcome {
  const ReorderToOtherDay(this.recordId, this.suggestedDate);

  final String recordId;
  final CalendarDate suggestedDate;
}

/// In `grouped` mode a row cannot leave its type block.
class ReorderRejected extends ReorderOutcome {
  const ReorderRejected();
}

/// [insertAt] is the index after removal, as `onReorderItem` reports it.
ReorderOutcome resolveReorder({
  required List<FeedItem> items,
  required int oldIndex,
  required int insertAt,
  required FeedOrderMode orderMode,
}) {
  final FeedItem dragged = items[oldIndex];
  if (dragged is! FeedRow) return const ReorderRejected();
  final FeedRecord record = dragged.record;

  final List<FeedItem> without = List<FeedItem>.of(items)..removeAt(oldIndex);

  final FeedRow? previous = _nearestRow(without, insertAt - 1, step: -1);
  final FeedRow? next = _nearestRow(without, insertAt, step: 1);
  final CalendarDate? dropDay = _dayAt(without, insertAt);

  if (dropDay == null || dropDay != record.date) {
    return ReorderToOtherDay(
      record.id,
      _suggestDate(
        previous: previous?.record.date,
        next: next?.record.date,
        fallback: dropDay ?? record.date,
      ),
    );
  }

  if (orderMode == FeedOrderMode.grouped &&
      !_fitsItsGroup(record, previous: previous, next: next)) {
    return const ReorderRejected();
  }

  final List<String> ordered = <String>[];
  for (final FeedItem item in without) {
    if (item is FeedRow && item.record.date == record.date) {
      ordered.add(item.record.id);
    }
  }
  final int position = _positionWithinDay(without, insertAt, record.date);
  ordered.insert(position, record.id);
  return ReorderWithinDay(ordered);
}

/// The day's order once [recordId] trades places with the row above it
/// ([step] -1) or below it ([step] 1). Null when the day, or the type block in
/// `grouped` mode, has no such row.
ReorderWithinDay? moveWithinDay({
  required List<FeedItem> items,
  required String recordId,
  required int step,
  required FeedOrderMode orderMode,
}) {
  final int from = items.indexWhere(
    (FeedItem i) => i is FeedRow && i.record.id == recordId,
  );
  if (from < 0) return null;
  final FeedRow? neighbour = _nearestRow(items, from + step, step: step);
  if (neighbour == null) return null;
  // Removing the row shifts a neighbour below it up by one, so its old index
  // is the place after it.
  final ReorderOutcome outcome = resolveReorder(
    items: items,
    oldIndex: from,
    insertAt: items.indexOf(neighbour),
    orderMode: orderMode,
  );
  return outcome is ReorderWithinDay ? outcome : null;
}

/// Null above the first header.
CalendarDate? _dayAt(List<FeedItem> items, int insertAt) {
  for (int i = insertAt - 1; i >= 0; i--) {
    final FeedItem item = items[i];
    if (item is FeedHeader) return item.date;
  }
  return null;
}

FeedRow? _nearestRow(List<FeedItem> items, int from, {required int step}) {
  for (int i = from; i >= 0 && i < items.length; i += step) {
    final FeedItem item = items[i];
    if (item is FeedRow) return item;
    if (item is FeedHeader) return null;
  }
  return null;
}

/// The neighbouring day, or the later one when between two.
CalendarDate _suggestDate({
  required CalendarDate? previous,
  required CalendarDate? next,
  required CalendarDate fallback,
}) {
  if (previous != null && next != null) {
    return previous.isAfter(next) ? previous : next;
  }
  return previous ?? next ?? fallback;
}

/// Incomes, then mandatory, then variable. A row may sit between blocks.
bool _fitsItsGroup(
  FeedRecord record, {
  required FeedRow? previous,
  required FeedRow? next,
}) {
  final int rank = record.groupRank;
  if (previous != null &&
      previous.record.date == record.date &&
      previous.record.groupRank > rank) {
    return false;
  }
  if (next != null &&
      next.record.date == record.date &&
      next.record.groupRank < rank) {
    return false;
  }
  return true;
}

int _positionWithinDay(List<FeedItem> items, int insertAt, CalendarDate day) {
  int position = 0;
  for (int i = 0; i < insertAt && i < items.length; i++) {
    final FeedItem item = items[i];
    if (item is FeedRow && item.record.date == day) position++;
  }
  return position;
}

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/space/budget_ledger.dart';

enum RecordAction {
  addBefore(-1),
  addAfter(1),
  duplicateBefore(-1, isCopy: true),
  duplicateAfter(1, isCopy: true);

  const RecordAction(this.dayShift, {this.isCopy = false});

  /// Days from the entry to the added one.
  final int dayShift;
  final bool isCopy;
}

/// Add or duplicate on a neighbouring day; none after [lastDate].
List<SheetAction<Object>> recordActions(
  FeedRecord record, {
  CalendarDate? lastDate,
}) {
  final bool after = lastDate == null || record.date.isBefore(lastDate);
  return <SheetAction<Object>>[
    SheetAction<Object>(
      Icons.arrow_upward,
      tr('feed.addBefore'),
      RecordAction.addBefore,
    ),
    if (after)
      SheetAction<Object>(
        Icons.arrow_downward,
        tr('feed.addAfter'),
        RecordAction.addAfter,
      ),
    if (!record.isIncome) ...<SheetAction<Object>>[
      SheetAction<Object>(
        Icons.content_copy_outlined,
        tr('feed.duplicateBefore'),
        RecordAction.duplicateBefore,
      ),
      if (after)
        SheetAction<Object>(
          Icons.content_copy,
          tr('feed.duplicateAfter'),
          RecordAction.duplicateAfter,
        ),
    ],
  ];
}

/// The More menu of an edit form; null when dismissed.
Future<RecordAction?> askRecordAction(
  BuildContext context,
  WidgetRef ref,
  FeedRecord record,
) async => await showActionSheet<Object>(
  context,
  title: record.title,
  groups: <List<SheetAction<Object>>>[
    recordActions(record, lastDate: ref.read(hardDeadlineProvider)),
  ],
) as RecordAction?;

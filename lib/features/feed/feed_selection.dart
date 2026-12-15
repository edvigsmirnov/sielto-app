import 'package:drift/drift.dart' show Value;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/deadline_guard.dart';
import 'package:sielto/core/db/freeze_guard.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/features/feed/feed_menu.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/record_writes.dart';
import 'package:sielto/features/payments/category_picker.dart';
import 'package:sielto/features/periods/freeze_providers.dart';
import 'package:sielto/features/space/budget_ledger.dart';

/// The Feed's selection mode and its selected record ids. The mode can be
/// on with nothing selected yet, after the Select button.
@immutable
class FeedSelection {
  const FeedSelection({this.ids = const <String>{}, this.isActive = false});

  final Set<String> ids;
  final bool isActive;
}

/// Cleared when the Space changes.
class FeedSelectionController extends Notifier<FeedSelection> {
  @override
  FeedSelection build() {
    ref.watch(currentSpaceIdProvider);
    return const FeedSelection();
  }

  /// Turns the mode on with nothing selected.
  void start() => state = const FeedSelection(isActive: true);

  /// Deselecting the last record ends the mode.
  void toggle(String id) {
    final Set<String> ids = state.ids.contains(id)
        ? (Set<String>.of(state.ids)..remove(id))
        : <String>{...state.ids, id};
    state = FeedSelection(ids: ids, isActive: ids.isNotEmpty);
  }

  void clear() => state = const FeedSelection();
}

final NotifierProvider<FeedSelectionController, FeedSelection>
feedSelectionProvider =
    NotifierProvider<FeedSelectionController, FeedSelection>(
      FeedSelectionController.new,
    );

enum _Bulk { done, notDone, category, delete }

/// Actions over [records]; one record also gets the long-press menu items.
Future<void> showBulkActions(
  BuildContext context,
  WidgetRef ref, {
  required List<FeedRecord> records,
}) async {
  if (records.isEmpty) return;
  final bool anyPayment = records.any((FeedRecord r) => !r.isIncome);
  final bool anyIncome = records.any((FeedRecord r) => r.isIncome);
  final String kind = !anyIncome ? 'paid' : (!anyPayment ? 'received' : 'done');
  final Object? choice = await showActionSheet<Object>(
    context,
    title: records.length == 1
        ? records.single.title
        : tr(
            'feed.bulk.selected',
            namedArgs: <String, String>{'count': '${records.length}'},
          ),
    groups: <List<SheetAction<Object>>>[
      if (records.length == 1)
        recordActions(records.single, lastDate: ref.read(hardDeadlineProvider)),
      <SheetAction<Object>>[
        if (records.any((FeedRecord r) => !r.isPaid))
          SheetAction<Object>(
            Icons.check_circle_outline,
            tr('feed.bulk.mark.$kind'),
            _Bulk.done,
          ),
        if (records.any((FeedRecord r) => r.isPaid))
          SheetAction<Object>(
            Icons.radio_button_unchecked,
            tr('feed.bulk.unmark.$kind'),
            _Bulk.notDone,
          ),
        if (anyPayment)
          SheetAction<Object>(
            Icons.label_outline,
            tr('feed.bulk.category'),
            _Bulk.category,
          ),
      ],
      <SheetAction<Object>>[
        SheetAction<Object>(
          Icons.delete_outline,
          tr('common.delete'),
          _Bulk.delete,
          destructive: true,
        ),
      ],
    ],
  );
  if (choice is RecordAction) {
    ref.read(feedSelectionProvider.notifier).clear();
    if (context.mounted) {
      await runRecordAction(context, ref, records.single, choice);
    }
    return;
  }
  if (choice is! _Bulk || !context.mounted) return;

  final Future<bool> action = switch (choice) {
    _Bulk.done => _setDone(context, ref, records, done: true),
    _Bulk.notDone => _setDone(context, ref, records, done: false),
    _Bulk.category => _setCategory(context, ref, records),
    _Bulk.delete => _delete(context, ref, records),
  };
  if (await action) ref.read(feedSelectionProvider.notifier).clear();
}

/// Runs [write] per record; frozen or refused ones are counted as skipped.
Future<List<FeedRecord>> _each(
  WidgetRef ref,
  List<FeedRecord> records,
  Future<void> Function(FeedRecord r) write, {
  bool frozenAllowed = false,
}) async {
  final FreezeLookup freeze = ref.read(freezeLookupProvider);
  final List<FeedRecord> written = <FeedRecord>[];
  for (final FeedRecord r in records) {
    if (!frozenAllowed && freeze.isFrozen(r.budgetPeriodId)) continue;
    try {
      await write(r);
      written.add(r);
    } on PeriodFrozen {
      continue;
    } on BeyondHardDeadline {
      continue;
    }
  }
  return written;
}

void _saySkipped(BuildContext context, int skipped) {
  if (skipped == 0 || !context.mounted) return;
  ScaffoldMessenger.of(context).say(
    tr('feed.bulk.skipped', namedArgs: <String, String>{'count': '$skipped'}),
  );
}

/// An income without an amount is left alone: a receipt needs one.
Future<bool> _setDone(
  BuildContext context,
  WidgetRef ref,
  List<FeedRecord> records, {
  required bool done,
}) async {
  final List<FeedRecord> targets = <FeedRecord>[
    for (final FeedRecord r in records)
      if (r.isPaid != done && !(done && r.isIncome && r.amount == null)) r,
  ];
  if (!done &&
      targets.any((FeedRecord r) => r.isMandatory) &&
      !await confirmMandatory(context, MandatoryChange.unpay)) {
    return false;
  }
  final Repositories repos = ref.read(repositoriesProvider);
  final List<FeedRecord> written = await _each(
    ref,
    targets,
    (FeedRecord r) => repos.setRecordDone(r, done: done),
  );
  ref.invalidate(periodRefreshProvider);
  if (context.mounted) _saySkipped(context, targets.length - written.length);
  return true;
}

/// Incomes have no category.
Future<bool> _setCategory(
  BuildContext context,
  WidgetRef ref,
  List<FeedRecord> records,
) async {
  final CategoryChoice? choice = await pickCategory(context, selectedId: null);
  if (choice == null) return false;
  final Repositories repos = ref.read(repositoriesProvider);
  await _each(
    ref,
    <FeedRecord>[
      for (final FeedRecord r in records)
        if (!r.isIncome) r,
    ],
    (FeedRecord r) => repos.payments.update(
      r.id,
      categoryId: Value<String?>(choice.category?.id),
    ),
    frozenAllowed: true,
  );
  return true;
}

Future<bool> _delete(
  BuildContext context,
  WidgetRef ref,
  List<FeedRecord> records,
) async {
  if (records.any((FeedRecord r) => r.isMandatory) &&
      !await confirmMandatory(context, MandatoryChange.delete)) {
    return false;
  }
  final Repositories repos = ref.read(repositoriesProvider);
  final List<FeedRecord> deleted = await _each(
    ref,
    records,
    repos.softDeleteRecord,
  );
  ref.invalidate(periodRefreshProvider);
  if (!context.mounted) return true;
  final int skipped = records.length - deleted.length;
  if (deleted.isEmpty) {
    _saySkipped(context, skipped);
    return true;
  }
  showUndoSnackbar(
    context,
    message: <String>[
      if (deleted.length == 1)
        tr(
          'feed.deleted',
          namedArgs: <String, String>{'title': deleted.single.title},
        )
      else
        tr(
          'feed.bulk.deleted',
          namedArgs: <String, String>{'count': '${deleted.length}'},
        ),
      if (skipped > 0)
        tr(
          'feed.bulk.skipped',
          namedArgs: <String, String>{'count': '$skipped'},
        ),
    ].join(' · '),
    onUndo: () async {
      for (final FeedRecord r in deleted) {
        await repos.restoreRecord(r);
      }
      ref.invalidate(periodRefreshProvider);
    },
  );
  return true;
}

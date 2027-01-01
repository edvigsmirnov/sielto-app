import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/features/categories/category_picker.dart';
import 'package:sielto/features/feed/feed_menu.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/record_actions.dart';
import 'package:sielto/features/feed/record_menu.dart';
import 'package:sielto/features/feed/record_writes.dart';
import 'package:sielto/features/periods/period_providers.dart';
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

/// Long-press menu on a row outside the Feed: the Feed row's actions.
Future<void> showRecordMenu(
  BuildContext context,
  WidgetRef ref, {
  required FeedRecord record,
}) => showBulkActions(context, ref, records: <FeedRecord>[record]);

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
    _Bulk.done || _Bulk.notDone when records.length == 1 => togglePaid(
      context,
      ref,
      records.single,
    ).then((_) => true),
    _Bulk.done => _setDone(context, ref, records, done: true),
    _Bulk.notDone => _setDone(context, ref, records, done: false),
    _Bulk.category => _setCategory(context, ref, records),
    _Bulk.delete => _delete(context, ref, records),
  };
  if (await action) ref.read(feedSelectionProvider.notifier).clear();
}

/// Says how many entries were left out, and why.
String? _leftOut({required int closed, int withoutAmount = 0}) {
  final String text = <String>[
    if (closed > 0)
      tr('feed.bulk.skipped', namedArgs: <String, String>{'count': '$closed'}),
    if (withoutAmount > 0)
      tr(
        'feed.bulk.withoutAmount',
        namedArgs: <String, String>{'count': '$withoutAmount'},
      ),
  ].join(' · ');
  return text.isEmpty ? null : text;
}

Future<bool> _setDone(
  BuildContext context,
  WidgetRef ref,
  List<FeedRecord> records, {
  required bool done,
}) async {
  final List<FeedRecord> open = <FeedRecord>[
    for (final FeedRecord r in records)
      if (r.isPaid != done) r,
  ];
  if (!done &&
      open.any((FeedRecord r) => r.isMandatory) &&
      !await confirmMandatory(context, MandatoryChange.unpay)) {
    return false;
  }
  final int withoutAmount = done
      ? open.where((FeedRecord r) => r.lacksAmount).length
      : 0;
  final List<FeedRecord> written = await ref
      .read(repositoriesProvider)
      .setAllDone(open, done: done);
  ref.invalidate(periodRefreshProvider);
  final String? leftOut = _leftOut(
    closed: open.length - withoutAmount - written.length,
    withoutAmount: withoutAmount,
  );
  if (leftOut != null && context.mounted) {
    ScaffoldMessenger.of(context).say(leftOut);
  }
  return true;
}

Future<bool> _setCategory(
  BuildContext context,
  WidgetRef ref,
  List<FeedRecord> records,
) async {
  final CategoryChoice? choice = await pickCategory(context, selectedId: null);
  if (choice == null) return false;
  await ref
      .read(repositoriesProvider)
      .setCategory(records, choice.category?.id);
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
  if (!context.mounted) return false;
  final Repositories repos = ref.read(repositoriesProvider);
  final ProviderContainer container = ProviderScope.containerOf(
    context,
    listen: false,
  );
  final List<FeedRecord> deleted = await repos.softDeleteAll(records);
  container.invalidate(periodRefreshProvider);
  if (!context.mounted) return true;
  final String? leftOut = _leftOut(closed: records.length - deleted.length);
  if (deleted.isEmpty) {
    if (leftOut != null) ScaffoldMessenger.of(context).say(leftOut);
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
      ?leftOut,
    ].join(' · '),
    // Undo outlives the page, and with it [ref].
    onUndo: () async {
      for (final FeedRecord r in deleted) {
        await repos.restoreRecord(r);
      }
      container.invalidate(periodRefreshProvider);
    },
  );
  return true;
}

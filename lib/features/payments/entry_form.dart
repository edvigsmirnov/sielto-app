import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/record_deletion.dart';
import 'package:sielto/features/periods/freeze_ui.dart';
import 'package:sielto/features/space/budget_ledger.dart';

/// What the forms for an expense, an income and a regular income share.
mixin EntryForm<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool _isSaving = false;

  bool get isSaving => _isSaving;

  CalendarDate? get hardDeadline => ref.read(hardDeadlineProvider);

  /// Today, or a fixed deadline already passed.
  CalendarDate get todayWithinDeadline {
    final CalendarDate today = ref.read(spaceClockProvider).today();
    final CalendarDate? last = hardDeadline;
    return last != null && today.isAfter(last) ? last : today;
  }

  /// Redraws the form as [fields] change; the Save button depends on them.
  void redrawOnChange(List<TextEditingController> fields) {
    for (final TextEditingController field in fields) {
      field.addListener(() => setState(() {}));
    }
  }

  /// Runs [save] with [isSaving] set, and says why an entry was refused.
  Future<void> whileSaving(Future<void> Function() save) async {
    setState(() => _isSaving = true);
    try {
      await save();
    } on Exception catch (e) {
      if (!mounted || !sayRefusal(context, e)) rethrow;
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// Closes the form once; a dialog above it stays.
  void close() {
    if (mounted) closeOwnRoute(context);
  }

  /// Deletes [record] with Undo. [closeWhenGone] then closes the form, so the
  /// message belongs to the page under all others, which outlives it.
  Future<void> deleteAndClose(FeedRecord record) => deleteRecord(
    Navigator.of(context, rootNavigator: true).context,
    ref,
    record,
  );

  /// Closes the form once no row of [rows] is [isOpenEntry], such as after a
  /// deletion here or on another device. Call it in `build`.
  void closeWhenGone<R>(
    ProviderListenable<AsyncValue<List<R>>> rows,
    bool Function(R row) isOpenEntry,
  ) => ref.listen(rows, (_, AsyncValue<List<R>> next) {
    final List<R>? all = next.value;
    if (all != null && !all.any(isOpenEntry)) close();
  });
}

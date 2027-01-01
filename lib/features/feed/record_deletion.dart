import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/record_writes.dart';
import 'package:sielto/features/periods/freeze_ui.dart';
import 'package:sielto/features/periods/period_providers.dart';

/// Deletes [record] and offers Undo; a mandatory expense asks first. Undo
/// shows only while [context] is still mounted after the deletion.
Future<void> deleteRecord(
  BuildContext context,
  WidgetRef ref,
  FeedRecord record,
) async {
  if (record.isMandatory &&
      !await confirmMandatory(context, MandatoryChange.delete)) {
    return;
  }
  if (!context.mounted) return;
  final Repositories repos = ref.read(repositoriesProvider);
  final ProviderContainer container = ProviderScope.containerOf(
    context,
    listen: false,
  );

  final bool deleted = await guardWrite(
    context,
    () => repos.softDeleteRecord(record),
  );
  container.invalidate(periodRefreshProvider);
  if (!deleted || !context.mounted) return;
  showUndoSnackbar(
    context,
    message: tr(
      'feed.deleted',
      namedArgs: <String, String>{'title': record.title},
    ),
    // Undo outlives the page, and with it [ref].
    onUndo: () async {
      await repos.restoreRecord(record);
      container.invalidate(periodRefreshProvider);
    },
  );
}

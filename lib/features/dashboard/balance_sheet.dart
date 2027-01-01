import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Asks for the balance and opens with [shown], the one on the page. Saving
/// it unchanged keeps the day it was set, since paid expenses dated on or
/// before that day are excluded from the walk.
Future<void> showBalanceSheet(
  BuildContext context,
  WidgetRef ref, {
  required Space space,
  required MoneyFormat money,
  required Decimal? shown,
}) {
  final Decimal? current = space.balanceSetOn == null ? null : shown;
  return showAmountSheet(
    context,
    title: tr('balance.sheetTitle'),
    body: tr('balance.sheetBody'),
    money: money,
    initial: current,
    onSave: (Decimal? value) async {
      if (value == current) return;
      await ref
          .read(repositoriesProvider)
          .spaces
          .setManualBalance(space.id, value!);
    },
  );
}

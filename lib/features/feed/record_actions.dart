import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/record_writes.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/incomes/receipt_dialog.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/periods/freeze_ui.dart';
import 'package:sielto/features/periods/period_providers.dart';

/// Record actions shared by the Feed, the Calendar and the overdue list.
void editRecord(BuildContext context, FeedRecord record) {
  if (record.isIncome) {
    openIncomeForm(context, incomeId: record.id, date: record.date);
    return;
  }
  openPaymentForm(context, paymentId: record.id, date: record.date);
}

/// Unmarking a mandatory payment asks for confirmation.
Future<void> togglePaid(
  BuildContext context,
  WidgetRef ref,
  FeedRecord record,
) async {
  final Repositories repos = ref.read(repositoriesProvider);
  final ProviderContainer container = ProviderScope.containerOf(
    context,
    listen: false,
  );
  final bool next = !record.isPaid;

  if (!next &&
      record.isMandatory &&
      !await confirmMandatory(context, MandatoryChange.unpay)) {
    return;
  }
  if (!context.mounted) return;

  if (next && record.lacksAmount) {
    openIncomeForm(context, incomeId: record.id, date: record.date);
    return;
  }

  CalendarDate? actual;
  if (next && record.isIncome) {
    final Income? income = await repos.incomes.byId(record.id);
    final bool isAnchor = await repos.incomeRules.isAnchor(
      income?.recurrenceRuleId,
    );
    if (!context.mounted) return;
    actual = await askReceiptDate(
      context,
      expected: record.date,
      isAnchor: isAnchor,
    );
    if (actual == null || !context.mounted) return;
  }

  await guardWrite(
    context,
    () => repos.setRecordDone(record, done: next, actualDate: actual),
  );
  // An early anchor moves its cycle.
  if (record.isIncome) container.invalidate(periodRefreshProvider);
}

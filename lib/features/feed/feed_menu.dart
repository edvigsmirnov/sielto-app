import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/record_menu.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/settings/holidays_page.dart';

enum _QuickAdd { payment, income, nonWorkingDay }

/// Add an expense, an income or a day off.
List<SheetAction<_QuickAdd>> _quickAdd(
  WidgetRef ref, {
  required bool showShortcut,
}) => <SheetAction<_QuickAdd>>[
  SheetAction<_QuickAdd>(
    Icons.remove_circle_outline,
    tr('payment.add'),
    _QuickAdd.payment,
    shortcut: showShortcut ? tr('shortcut.addExpense') : null,
  ),
  SheetAction<_QuickAdd>(
    Icons.add_circle_outline,
    // In Budget mode an income is a top-up of the fund.
    ref.read(currentSpaceProvider)!.budgetMode == BudgetMode.budget
        ? tr('budget.topUp')
        : tr('income.add'),
    _QuickAdd.income,
  ),
  // A day off only moves when regular income is expected.
  if (ref.read(currentSpaceProvider)!.budgetMode == BudgetMode.incomeDriven)
    SheetAction<_QuickAdd>(
      Icons.event_busy_outlined,
      tr('holidays.markDay'),
      _QuickAdd.nonWorkingDay,
    ),
];

/// The + button and a Calendar day's long press share these actions.
/// [showShortcut] names the key for a new expense, which always adds on today.
/// A desktop menu opens at [at] when given.
Future<void> showQuickAddMenu(
  BuildContext context,
  WidgetRef ref, {
  required CalendarDate date,
  required String title,
  bool askDate = true,
  bool showShortcut = false,
  Offset? at,
}) async {
  HapticFeedback.lightImpact();
  final _QuickAdd? choice = await showActionSheet<_QuickAdd>(
    context,
    title: title,
    groups: <List<SheetAction<_QuickAdd>>>[
      _quickAdd(ref, showShortcut: showShortcut),
    ],
    at: at,
  );
  if (choice == null || !context.mounted) return;
  HapticFeedback.lightImpact();

  switch (choice) {
    case _QuickAdd.payment:
      await openPaymentForm(context, date: date);
    case _QuickAdd.income:
      await openIncomeForm(context, date: date);
    case _QuickAdd.nonWorkingDay:
      await markNonWorkingDay(context, ref, initial: date, askDate: askDate);
  }
}

/// Opens the form that [action] asks for beside [record].
Future<void> runRecordAction(
  BuildContext context,
  WidgetRef ref,
  FeedRecord record,
  RecordAction action,
) async {
  if (record.isIncome) {
    await openIncomeForm(context, date: record.date.addDays(action.dayShift));
    return;
  }
  final Payment? payment = await ref
      .read(repositoriesProvider)
      .payments
      .byId(record.id);
  if (payment == null || !context.mounted) return;
  await openPaymentBeside(context, payment, action);
}

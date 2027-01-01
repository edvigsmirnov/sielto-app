import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/calendar_date.dart';

/// What a receipt on another day than [expected] changes. An early income that
/// starts periods moves the start of its own.
String receiptDateNote({
  required CalendarDate expected,
  required CalendarDate received,
  required bool isAnchor,
}) => tr(
  isAnchor && received.isBefore(expected)
      ? 'income.actualDateStartsPeriod'
      : 'income.actualDateNote',
);

/// Asks when an income arrived, prefilled with the expected date. [isAnchor]:
/// it starts a period. Null when dismissed.
Future<CalendarDate?> askReceiptDate(
  BuildContext context, {
  required CalendarDate expected,
  required bool isAnchor,
}) => showDialog<CalendarDate>(
  context: context,
  builder: (BuildContext context) =>
      _ReceiptDialog(expected: expected, isAnchor: isAnchor),
);

class _ReceiptDialog extends ConsumerStatefulWidget {
  const _ReceiptDialog({required this.expected, required this.isAnchor});

  final CalendarDate expected;
  final bool isAnchor;

  @override
  ConsumerState<_ReceiptDialog> createState() => _ReceiptDialogState();
}

class _ReceiptDialogState extends ConsumerState<_ReceiptDialog> {
  late CalendarDate _actual = widget.expected;

  Future<void> _pick() async {
    final CalendarDate? picked = await pickDate(context, _actual);
    if (picked != null && mounted) setState(() => _actual = picked);
  }

  @override
  Widget build(BuildContext context) => SageDialog(
    title: tr('income.markReceived'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FieldLabel(tr('income.fieldActualDate')),
        DateField(
          label: context.dates.dayMonth(
            _actual,
            reference: ref.watch(todayProvider),
          ),
          onTap: _pick,
        ),
        if (_actual != widget.expected) ...<Widget>[
          const SizedBox(height: SageSpace.sm),
          Text(
            receiptDateNote(
              expected: widget.expected,
              received: _actual,
              isAnchor: widget.isAnchor,
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    ),
    actions: ChoiceGrid(
      choices: <(String, VoidCallback)>[
        (tr('common.cancel'), () => Navigator.of(context).pop()),
        (tr('common.save'), () => Navigator.of(context).pop(_actual)),
      ],
      primaryLast: true,
    ),
  );
}

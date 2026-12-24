import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';
import 'package:sielto/features/help/help_page.dart';

/// One line of a worked sum: `+ $300.00 more coming in`.
class SumLine {
  const SumLine(this.sign, this.amount, this.label);

  final String sign;
  final String amount;
  final String label;
}

/// The explanation behind an (i). For a Dashboard figure it can hold the sum
/// in the reader's own numbers.
class FigureInfo {
  const FigureInfo({
    required this.title,
    required this.what,
    required this.topic,
    this.sum = const <SumLine>[],
    this.note,
    this.advice,
  });

  final String title;
  final String what;

  /// Where Help says more.
  final HelpTopic topic;

  /// The last line is the result.
  final List<SumLine> sum;

  final String? note;

  /// Only when the figure is short.
  final String? advice;
}

/// Start, income and spending of [run], then what is left or short.
List<SumLine> runSum(
  LedgerRun run,
  MoneyFormat money, {
  required String startLabel,
  String? spendLabel,
}) {
  final bool short = run.finalBalance < Decimal.zero;
  return <SumLine>[
    SumLine('', money.format(run.available), startLabel),
    if (run.incoming > Decimal.zero)
      SumLine('+', money.format(run.incoming), tr('info.comingIn')),
    SumLine('−', money.format(run.outgoing), spendLabel ?? tr('info.planned')),
    SumLine(
      '=',
      money.format(short ? -run.finalBalance : run.finalBalance),
      tr(short ? 'info.short' : 'info.left'),
    ),
  ];
}

/// A small (i) that opens [info].
class InfoButton extends StatelessWidget {
  const InfoButton(this.info, {this.dense = false, super.key});

  final FigureInfo info;

  /// Fits a text line, for rows of figures.
  final bool dense;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tr('info.explain'),
    child: InkWell(
      onTap: () => showInfo(context, info),
      customBorder: const CircleBorder(),
      child: Padding(
        padding: dense
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
            : const EdgeInsets.all(12),
        child: Icon(Icons.info_outline, size: 16, color: context.sage.inkLabel),
      ),
    ),
  );
}

/// Small text with an (i) after it that opens [info].
class NoteWithInfo extends StatelessWidget {
  const NoteWithInfo(this.text, {required this.info, super.key});

  final String text;
  final FigureInfo info;

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
      TitledInfoButton(info),
    ],
  );
}

/// An (i) of full touch size that opens [info] and is named by its title.
class TitledInfoButton extends StatelessWidget {
  const TitledInfoButton(this.info, {super.key});

  final FigureInfo info;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(Icons.info_outline, size: 18, color: context.sage.inkLabel),
    tooltip: info.title,
    onPressed: () => showInfo(context, info),
  );
}

/// Opens at [origin] in a wide window, from the bottom on a phone.
Future<void> showInfo(BuildContext origin, FigureInfo info) => isWide(origin)
    ? showPopover<void>(
        origin,
        builder: (BuildContext _) => _InfoBody(info, origin: origin),
      )
    : showModalBottomSheet<void>(
        context: origin,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: origin.sage.card,
        builder: (BuildContext _) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              SageSpace.gutter,
              0,
              SageSpace.gutter,
              SageSpace.lg,
            ),
            child: _InfoBody(info, origin: origin),
          ),
        ),
      );

class _InfoBody extends StatelessWidget {
  const _InfoBody(this.info, {required this.origin});

  final FigureInfo info;
  final BuildContext origin;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SheetTitle(info.title),
        const SizedBox(height: SageSpace.sm),
        Text(info.what, style: text.bodyMedium),
        if (info.sum.isNotEmpty) ...<Widget>[
          const SizedBox(height: SageSpace.md),
          TintBox(
            child: Column(
              children: <Widget>[
                for (int i = 0; i < info.sum.length; i++) ...<Widget>[
                  if (i == info.sum.length - 1) ...<Widget>[
                    const SizedBox(height: SageSpace.xs),
                    const Hairline(),
                    const SizedBox(height: SageSpace.xs),
                  ],
                  _SumRow(info.sum[i], result: i == info.sum.length - 1),
                ],
              ],
            ),
          ),
        ],
        if (info.note != null) ...<Widget>[
          const SizedBox(height: SageSpace.md),
          Text(
            info.note!,
            style: text.bodySmall?.copyWith(color: sage.inkSecondary),
          ),
        ],
        if (info.advice != null) ...<Widget>[
          const SizedBox(height: SageSpace.md),
          Text(
            info.advice!,
            style: text.bodySmall?.copyWith(color: sage.warning),
          ),
        ],
        const SizedBox(height: SageSpace.sm),
        MoreInHelp(info.topic, origin: origin),
      ],
    );
  }
}

class _SumRow extends StatelessWidget {
  const _SumRow(this.line, {required this.result});

  final SumLine line;
  final bool result;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final TextStyle? style = result ? text.titleSmall : text.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          SizedBox(width: 20, child: Text(line.sign, style: style)),
          Expanded(child: Text(line.label, style: style)),
          Text(
            line.amount,
            style: style?.copyWith(
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

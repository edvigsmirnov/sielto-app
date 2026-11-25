import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/features/help/help_page.dart';

/// Explains the anchor income.
Future<void> showAnchorHelp(BuildContext context) async {
  if (isWide(context)) {
    return showPopover<void>(
      context,
      builder: (BuildContext popover) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            tr('income.anchorHelpTitle'),
            style: Theme.of(popover).textTheme.titleMedium,
          ),
          const SizedBox(height: SageSpace.sm),
          Text(
            tr('income.anchorHelpBody'),
            style: Theme.of(popover).textTheme.bodyMedium,
          ),
          const SizedBox(height: SageSpace.sm),
          MoreInHelp(HelpTopic.periods, origin: context),
        ],
      ),
    );
  }
  final bool? more = await choiceDialog<bool>(
    context,
    title: tr('income.anchorHelpTitle'),
    body: tr('income.anchorHelpBody'),
    choices: <(String, bool)>[
      (tr('help.more'), true),
      (tr('common.close'), false),
    ],
  );
  if ((more ?? false) && context.mounted) {
    await openHelp(context, topic: HelpTopic.periods);
  }
}

class AnchorHelpButton extends StatelessWidget {
  const AnchorHelpButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(Icons.info_outline, size: 18, color: context.sage.inkLabel),
    tooltip: tr('income.anchorHelpTitle'),
    onPressed: () => showAnchorHelp(context),
  );
}

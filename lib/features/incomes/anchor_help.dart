import 'package:easy_localization/easy_localization.dart';
import 'package:sielto/features/dashboard/figure_info.dart';
import 'package:sielto/features/help/help_page.dart';

/// Explains the anchor income.
FigureInfo anchorInfo() => FigureInfo(
  title: tr('income.anchorHelpTitle'),
  what: tr('income.anchorHelpBody'),
  topic: HelpTopic.periods,
);

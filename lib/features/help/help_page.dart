import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/plain_markdown.dart';
import 'package:sielto/core/ui/sage_widgets.dart';

/// Help's sections, in the order shown. Each has `help.<name>.title` and
/// `help.<name>.body`; [gestures] is `gesturesDesktop` with a keyboard and a
/// mouse.
enum HelpTopic {
  spaceTypes,
  periods,
  closedPeriods,
  figures,
  feed,
  calendar,
  categories,
  gestures,
  sharing,
  backups;

  String get title => tr('help.$_section.title');
  String get body => tr('help.$_section.body');

  String get _section =>
      this == gestures && desktopInput ? 'gesturesDesktop' : name;
}

/// Opens Help at [topic] where pages opened from [context] go.
Future<void> openHelp(BuildContext context, {HelpTopic? topic}) =>
    DetailHost.push(
      context,
      MaterialPageRoute<void>(
        builder: (BuildContext _) => HelpPage(topic: topic),
      ),
    );

/// Every topic collapsed, except [topic]: that one opens expanded and in view.
class HelpPage extends StatefulWidget {
  const HelpPage({this.topic, super.key});

  final HelpTopic? topic;

  @override
  State<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends State<HelpPage> {
  final GlobalKey _opened = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.topic == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? section = _opened.currentContext;
      if (section != null) Scrollable.ensureVisible(section);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.sage.surface,
    appBar: sageAppBar(context, title: Text(tr('help.title'))),
    body: SingleChildScrollView(
      padding: scrollPadding(
        context,
        const EdgeInsets.symmetric(vertical: SageSpace.sm),
      ),
      child: Readable(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (final HelpTopic topic in HelpTopic.values) ...<Widget>[
              if (topic.index > 0)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: SageSpace.gutter),
                  child: Hairline(),
                ),
              _Section(
                topic,
                key: topic == widget.topic ? _opened : null,
                expanded: topic == widget.topic,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section(this.topic, {required this.expanded, super.key});

  final HelpTopic topic;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    return ExpansionTile(
      initiallyExpanded: expanded,
      shape: const Border(),
      collapsedShape: const Border(),
      tilePadding: const EdgeInsets.symmetric(horizontal: SageSpace.gutter),
      childrenPadding: const EdgeInsets.fromLTRB(
        SageSpace.gutter,
        0,
        SageSpace.gutter,
        SageSpace.sm,
      ),
      textColor: sage.ink,
      collapsedTextColor: sage.ink,
      iconColor: sage.inkLabel,
      collapsedIconColor: sage.inkLabel,
      title: Text(topic.title, style: text.titleSmall),
      children: <Widget>[
        SelectionArea(
          child: MarkdownColumn(topic.body, headingStyle: text.labelLarge),
        ),
      ],
    );
  }
}

/// "More in Help" at the foot of an explanation: closes it and opens Help at
/// [topic] where pages opened from [origin] go.
class MoreInHelp extends StatelessWidget {
  const MoreInHelp(this.topic, {required this.origin, super.key});

  final HelpTopic topic;
  final BuildContext origin;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton(
      // Text level with the explanation above it.
      style: TextButton.styleFrom(padding: EdgeInsets.zero),
      onPressed: () {
        Navigator.of(context).pop();
        if (origin.mounted) openHelp(origin, topic: topic);
      },
      child: Text(tr('help.more')),
    ),
  );
}

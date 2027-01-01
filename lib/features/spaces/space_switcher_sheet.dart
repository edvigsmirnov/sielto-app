import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/members/join_space_page.dart';
import 'package:sielto/features/settings/space_settings_page.dart';
import 'package:sielto/features/spaces/space_avatar.dart';
import 'package:sielto/features/spaces/space_coverage.dart';
import 'package:sielto/features/spaces/space_form_page.dart';
import 'package:sielto/features/update/update_ui.dart';

/// Spaces switcher sheet; wide layouts show [SpacesPage] in a column instead.
/// No combined total: Spaces can differ in currency. [onSettings] opens general
/// settings after the sheet closed; without it the sheet leads nowhere else.
Future<void> showSpaceSwitcher(
  BuildContext context, {
  VoidCallback? onSettings,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (BuildContext _) => _SpaceSwitcher(onSettings: onSettings),
);

/// The switcher as a page, in a column or the side panel.
class SpacesPage extends StatelessWidget {
  const SpacesPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.sage.surface,
    appBar: sageAppBar(context, title: Text(tr('settings.spaces'))),
    body: const Padding(
      padding: EdgeInsets.only(top: SageSpace.sm),
      child: _SpaceSwitcher(heading: false),
    ),
  );
}

/// With several Spaces and none open: the person picks one.
class ChooseSpacePage extends StatelessWidget {
  const ChooseSpacePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.sage.surface,
    appBar: sageAppBar(context, title: Text(tr('space.choose'))),
    body: const Readable(
      maxWidth: 560,
      child: Padding(
        padding: EdgeInsets.only(top: SageSpace.sm),
        child: _SpaceSwitcher(heading: false),
      ),
    ),
  );
}

/// In place of the shell when the open Space needs a newer app. The other
/// Spaces stay within reach.
class NewerSpacePage extends StatelessWidget {
  const NewerSpacePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.sage.surface,
    appBar: sageAppBar(context, title: Text(tr('space.choose'))),
    body: Readable(
      maxWidth: 560,
      // One scroll: with large text the notice alone fills a phone.
      child: SingleChildScrollView(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(SageSpace.gutter),
              child: Text(tr('space.needsNewerApp')),
            ),
            const UpdateSection(),
            const SizedBox(height: SageSpace.md),
            const _SpaceSwitcher(heading: false),
          ],
        ),
      ),
    ),
  );
}

class _SpaceSwitcher extends ConsumerStatefulWidget {
  const _SpaceSwitcher({this.heading = true, this.onSettings});

  /// A page already names itself in its app bar.
  final bool heading;

  /// Opens general settings. Null shows no way to them.
  final VoidCallback? onSettings;

  @override
  ConsumerState<_SpaceSwitcher> createState() => _SpaceSwitcherState();
}

class _SpaceSwitcherState extends ConsumerState<_SpaceSwitcher> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final List<Space> spaces =
        ref.watch(spaceListProvider).value ?? const <Space>[];
    final String? currentId = ref.watch(currentSpaceProvider)?.id;
    final List<Space> archived =
        ref.watch(archivedSpacesProvider).value ?? const <Space>[];
    final Map<String, Coverage> coverage =
        ref.watch(spaceCoverageProvider).value ?? const <String, Coverage>{};

    final List<Space> shown = _query.isEmpty
        ? spaces
        : spaces
              .where(
                (Space s) =>
                    s.title.toLowerCase().contains(_query.toLowerCase()),
              )
              .toList();

    return SafeArea(
      // A sheet does not move up for the keyboard by itself.
      minimum: widget.heading
          ? EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom)
          : EdgeInsets.zero,
      child: SingleChildScrollView(
        // Leaves a drag to the page where everything fits.
        primary: false,
        padding: const EdgeInsets.fromLTRB(
          SageSpace.gutter,
          0,
          SageSpace.gutter,
          SageSpace.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (widget.heading) ...<Widget>[
              SheetTitle(tr('settings.spaces')),
              const SizedBox(height: SageSpace.md),
            ],
            TextField(
              autofocus: desktopInput,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search, size: 20),
                hintText: tr('space.search'),
                isDense: true,
              ),
              onChanged: (String value) => setState(() => _query = value),
            ),
            const SizedBox(height: SageSpace.md),
            if (shown.isEmpty && spaces.isNotEmpty)
              Center(
                heightFactor: 2,
                child: Text(
                  tr('space.noneFound'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            for (final (int i, Space space) in shown.indexed) ...<Widget>[
              if (i > 0) const Hairline(),
              _SpaceRow(
                space: space,
                isCurrent: space.id == currentId,
                coverage: coverage[space.id],
                onOpen: () => _open(space),
                onSettings: () => _openSettings(space),
              ),
            ],
            if (archived.isNotEmpty)
              ExpansionTile(
                initiallyExpanded: spaces.isEmpty,
                tilePadding: EdgeInsets.zero,
                shape: const Border(),
                collapsedShape: const Border(),
                title: Text(
                  tr('space.archived', args: <String>['${archived.length}']),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                children: <Widget>[
                  for (final Space space in archived)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: SpaceAvatar(
                        spaceId: space.id,
                        title: space.title,
                      ),
                      title: TextWithButton(
                        text: space.title,
                        button: TextButton(
                          onPressed: () => _unarchive(space),
                          child: Text(tr('space.unarchive')),
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: SageSpace.md),
            DashedButton(
              label: '+ ${tr('space.createTitle')}',
              onTap: _createSpace,
            ),
            Center(
              child: TextButton(
                onPressed: () => _push(const JoinSpacePage()),
                child: Text(tr('members.joinWithCode')),
              ),
            ),
            if (widget.onSettings
                case final VoidCallback onSettings) ...<Widget>[
              const SizedBox(height: SageSpace.md),
              const Hairline(),
              // General settings.
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('settings.accountSettings')),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.of(context).pop();
                  onSettings();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _open(Space space) async {
    await ref.read(currentSpaceIdProvider.notifier).select(space.id);
    // Pops to the shell.
    if (mounted) {
      Navigator.of(context).popUntil((Route<void> r) => r.isFirst);
    }
  }

  Future<void> _unarchive(Space space) async {
    HapticFeedback.lightImpact();
    await ref
        .read(repositoriesProvider)
        .spaces
        .setArchived(space.id, isArchived: false);
  }

  void _openSettings(Space space) {
    HapticFeedback.lightImpact();
    _push(SpaceSettingsPage(space: space));
  }

  void _createSpace() => _push(const SpaceFormPage());

  // The sheet closes first; the page stays below, for the back button.
  void _push(Widget page) {
    final NavigatorState navigator = Navigator.of(context);
    if (widget.heading) navigator.pop();
    pushPage<void>(navigator.context, page);
  }
}

class _SpaceRow extends StatelessWidget {
  const _SpaceRow({
    required this.space,
    required this.isCurrent,
    required this.coverage,
    required this.onOpen,
    required this.onSettings,
  });

  final Space space;
  final bool isCurrent;

  /// Null when there is nothing to compute.
  final Coverage? coverage;

  final VoidCallback onOpen;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final String storage = tr('storage.${space.storageMode.name}.name');

    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onOpen,
      // For screen readers; the avatar's ring and the weight show it.
      selected: isCurrent,
      selectedColor: sage.ink,
      leading: SpaceAvatar(
        spaceId: space.id,
        title: space.title,
        highlighted: isCurrent,
      ),
      title: Text(
        space.title,
        overflow: TextOverflow.ellipsis,
        style: text.bodyLarge?.copyWith(
          fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Wrap(
          spacing: SageSpace.sm,
          runSpacing: SageSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Tag(
              tr('mode.${space.budgetMode.name}.name'),
              ink: sage.accentStrong,
              fill: sage.accentTintAlt,
            ),
            Tooltip(
              message: storage,
              excludeFromSemantics: true,
              child: Icon(
                space.storageMode == StorageMode.cloud
                    ? Icons.cloud_outlined
                    : desktopInput
                    ? Icons.computer_outlined
                    : Icons.smartphone,
                size: 14,
                color: sage.inkLabel,
                semanticLabel: storage,
              ),
            ),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (coverage != null) ...<Widget>[
            CoverageDot(coverage!),
            const SizedBox(width: SageSpace.md),
          ],
          // Opens that Space's settings without switching.
          SoftIconButton(
            icon: Icons.settings_outlined,
            tooltip: tr('spaceSettings.title'),
            onTap: onSettings,
          ),
        ],
      ),
    );
  }
}

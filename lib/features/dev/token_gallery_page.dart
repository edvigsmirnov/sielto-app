import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/theme/theme_mode_controller.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';

/// The colours, the text styles and the basic parts, with theme and locale
/// switches. Development only. Labels are fixtures, not localized.
class TokenGalleryPage extends ConsumerWidget {
  const TokenGalleryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SageColors c = context.sage;
    final ThemeMode mode = ref.watch(themeModeProvider);

    return Scaffold(
      appBar: sageAppBar(
        context,
        title: const Text('Sage tokens'),
        actions: <Widget>[
          TextButton(
            onPressed: () => unawaited(_cycleLocale(context)),
            child: Text(context.locale.toString()),
          ),
          TextButton.icon(
            onPressed: () => ref.read(themeModeProvider.notifier).cycle(),
            icon: Icon(switch (mode) {
              ThemeMode.system => Icons.brightness_auto_outlined,
              ThemeMode.light => Icons.light_mode_outlined,
              ThemeMode.dark => Icons.dark_mode_outlined,
            }),
            label: Text(switch (mode) {
              ThemeMode.system => tr('theme.system'),
              ThemeMode.light => tr('theme.light'),
              ThemeMode.dark => tr('theme.dark'),
            }),
          ),
          const SizedBox(width: SageSpace.sm),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          SageSpace.gutter,
          SageSpace.sm,
          SageSpace.gutter,
          SageSpace.xl * 2,
        ),
        children: <Widget>[
          const SectionLabel('Loader'),
          const _LoaderPreview(),

          const SectionLabel('Grounds'),
          _Swatches(<_Token>[
            _Token('canvas', c.canvas, 'Outer canvas, sheet backdrop'),
            _Token('surface', c.surface, 'App background'),
            _Token('card', c.card, 'Cards, inputs, rows'),
            _Token(
              'cardRaised',
              c.cardRaised,
              'Dark elevation; equals card on light',
            ),
          ]),

          const SectionLabel('Ink'),
          _Swatches(<_Token>[
            _Token('ink', c.ink, 'Primary text'),
            _Token('inkHeading', c.inkHeading, 'Section headings'),
            _Token('inkSecondary', c.inkSecondary, 'Secondary text'),
            _Token('inkLabel', c.inkLabel, 'Field labels'),
            _Token('hairline', c.hairline, 'Row dividers'),
            _Token('border', c.border, 'Input borders'),
          ]),

          const SectionLabel('Accent'),
          _Swatches(<_Token>[
            _Token('accent', c.accent, 'Solid fills, the brand pair'),
            _Token(
              'accentStrong',
              c.accentStrong,
              'Positive figures, action text',
            ),
            _Token('accentOn', c.accentOn, 'On a solid accent fill'),
            _Token('accentTint', c.accentTint, 'Selected card'),
            _Token('accentTintAlt', c.accentTintAlt, 'Icon chips'),
          ]),

          const SectionLabel('Semantic'),
          _Swatches(<_Token>[
            _Token('danger', c.danger, 'Overspend, destructive'),
            _Token('dangerTint', c.dangerTint, 'Overdue section'),
            _Token('warning', c.warning, 'Warning text and icons'),
            _Token('warningTint', c.warningTint, 'Warning wash'),
            _Token('sand', c.sand, 'Uncertainty band'),
          ]),

          const SectionLabel('Coverage indicator'),
          SageCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SageSpace.md,
              children: <Widget>[
                for (final Coverage coverage in Coverage.values)
                  Row(
                    spacing: SageSpace.md,
                    children: <Widget>[
                      CoverageDot(coverage),
                      Text(
                        tr('coverage.${coverage.name}'),
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ],
                  ),
              ],
            ),
          ),

          const SectionLabel('Plurals'),
          SageCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SageSpace.sm,
              children: <Widget>[
                for (final int n in <int>[1, 2, 5])
                  Text(
                    'balance.excludedFromWalker'.plural(
                      n,
                      args: <String>['$n'],
                    ),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
              ],
            ),
          ),

          const SectionLabel('Type ramp'),
          SageCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SageSpace.sm,
              children: <Widget>[
                Text(
                  '1 240,00',
                  style: Theme.of(context).textTheme.displaySmall,
                ),
                Text(
                  'Free money',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text('Rent', style: Theme.of(context).textTheme.titleSmall),
                Text(
                  'Groceries this week',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                Text(
                  'Paid 12 August',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                Text(
                  tr('payment.fieldAmount'),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),

          const SectionLabel('Primitives'),
          SageCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SageSpace.md,
              children: <Widget>[
                FilledButton(onPressed: () {}, child: Text(tr('payment.add'))),
                OutlinedButton(
                  onPressed: () {},
                  child: Text(tr('common.cancel')),
                ),
                TextField(
                  decoration: InputDecoration(
                    labelText: tr('payment.fieldTitle'),
                    hintText: 'Rent',
                  ),
                ),
                Wrap(
                  spacing: SageSpace.sm,
                  children: <Widget>[
                    Chip(
                      label: Text(tr('payment.mandatory')),
                      backgroundColor: c.accentTintAlt,
                    ),
                    Chip(
                      label: Text(tr('payment.overdue')),
                      backgroundColor: c.dangerTint,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Cycles supported locales, pseudo included in debug.
Future<void> _cycleLocale(BuildContext context) {
  final List<Locale> locales = context.supportedLocales;
  final int next = (locales.indexOf(context.locale) + 1) % locales.length;
  return context.setLocale(locales[next]);
}

class _Token {
  const _Token(this.name, this.color, this.use);

  final String name;
  final Color color;
  final String use;
}

class _Swatches extends StatelessWidget {
  const _Swatches(this.tokens);

  final List<_Token> tokens;

  @override
  Widget build(BuildContext context) {
    final SageColors c = context.sage;
    return Wrap(
      spacing: SageSpace.md,
      runSpacing: SageSpace.md,
      children: <Widget>[
        for (final _Token t in tokens)
          SizedBox(
            width: 168,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  height: 46,
                  decoration: BoxDecoration(
                    color: t.color,
                    borderRadius: BorderRadius.circular(SageRadius.chip),
                    border: Border.all(color: c.border),
                  ),
                ),
                const SizedBox(height: SageSpace.xs + 2),
                Text(t.name, style: Theme.of(context).textTheme.titleSmall),
                Text(
                  _hex(t.color),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                Text(t.use, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
      ],
    );
  }

  static String _hex(Color c) {
    final int a = (c.a * 255).round();
    final int r = (c.r * 255).round();
    final int g = (c.g * 255).round();
    final int b = (c.b * 255).round();
    String two(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
    return a == 255
        ? '#${two(r)}${two(g)}${two(b)}'
        : '#${two(a)}${two(r)}${two(g)}${two(b)}';
  }
}

/// Loader at three sizes, with slow motion and full screen.
class _LoaderPreview extends StatefulWidget {
  const _LoaderPreview();

  @override
  State<_LoaderPreview> createState() => _LoaderPreviewState();
}

class _LoaderPreviewState extends State<_LoaderPreview> {
  @override
  void dispose() {
    timeDilation = 1;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: <Widget>[
      const Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: <Widget>[
          LeafLoader(size: 48),
          LeafLoader(),
          LeafLoader(size: 160),
        ],
      ),
      SwitchListTile.adaptive(
        contentPadding: const EdgeInsets.symmetric(horizontal: SageSpace.sm),
        title: const Text('Slow motion x5'),
        value: timeDilation != 1,
        onChanged: (bool slow) => setState(() => timeDilation = slow ? 5 : 1),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          onPressed: () => pushPage<void>(
            context,
            const Scaffold(body: Center(child: LeafLoader())),
          ),
          child: const Text('Full screen'),
        ),
      ),
    ],
  );
}

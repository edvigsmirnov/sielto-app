import 'dart:ui' show PathMetric;

import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';

/// Card with the standard inner gutter; look from `cardTheme`.
class SageCard extends StatelessWidget {
  const SageCard({
    required this.child,
    this.padding = const EdgeInsets.all(SageSpace.gutter),
    this.onTap,
    this.selected,
    this.color,
    super.key,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  /// Null when the card is not one choice of several.
  final bool? selected;

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final Widget body = Padding(padding: padding, child: child);
    return Card(
      color: color ?? ((selected ?? false) ? sage.accentTint : sage.card),
      child: onTap == null
          ? body
          : Semantics(
              button: true,
              selected: selected,
              inMutuallyExclusiveGroup: selected == null ? null : true,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(SageRadius.card),
                child: body,
              ),
            ),
    );
  }
}

/// A note or figure on the accent tint, full width.
class TintBox extends StatelessWidget {
  const TintBox({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(SageSpace.md),
    decoration: BoxDecoration(
      color: context.sage.accentTint,
      borderRadius: BorderRadius.circular(SageRadius.button),
    ),
    child: child,
  );
}

/// A short label on a pill.
class Tag extends StatelessWidget {
  const Tag(this.text, {required this.ink, required this.fill, super.key});

  final String text;
  final Color ink;
  final Color fill;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(SageRadius.pill),
    ),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: ink),
    ),
  );
}

/// A sheet's or panel's centred heading.
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: SizedBox(
      width: double.infinity,
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    ),
  );
}

/// A row that opens something: icon, title, an optional line, a chevron.
class LinkTile extends StatelessWidget {
  const LinkTile({
    required this.title,
    required this.onTap,
    this.icon,
    this.subtitle,
    this.padding,
    super.key,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  /// Zero inside a list that has its own gutter.
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: padding,
    leading: icon == null ? null : Icon(icon),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}

/// A row's text with its button at the end, or under it where both do not fit
/// on one line.
class TextWithButton extends StatelessWidget {
  const TextWithButton({required this.text, required this.button, super.key});

  final String text;
  final Widget button;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: OverflowBar(
      alignment: MainAxisAlignment.spaceBetween,
      overflowAlignment: OverflowBarAlignment.end,
      children: <Widget>[Text(text), button],
    ),
  );
}

/// Uppercase label above a form field.
class FieldLabel extends StatelessWidget {
  const FieldLabel(
    this.text, {
    this.padding = const EdgeInsets.only(bottom: SageSpace.sm),
    super.key,
  });

  final String text;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Semantics(
      header: true,
      child: Text(
        text.toUpperCase(),
        semanticsLabel: text,
        style: Theme.of(context).textTheme.labelSmall,
      ),
    ),
  );
}

class LabelledField extends StatelessWidget {
  const LabelledField({required this.label, required this.child, super.key});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      ExcludeSemantics(child: FieldLabel(label)),
      Semantics(label: label, child: child),
    ],
  );
}

/// One choice from a short list, as segments.
class SegmentedChoice<T> extends StatelessWidget {
  const SegmentedChoice({
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.enabled = true,
    this.tooltipOf,
    super.key,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;
  final String Function(T value)? tooltipOf;

  /// Disabled still shows the selected value.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Container(
      decoration: BoxDecoration(
        color: sage.card,
        borderRadius: BorderRadius.circular(SageRadius.input),
        border: Border.all(color: sage.border),
      ),
      padding: const EdgeInsets.all(3),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final List<Widget> segments = <Widget>[
            for (final T value in values)
              _Segment<T>(
                label: labelOf(value),
                tooltip: tooltipOf?.call(value),
                isSelected: value == selected,
                onTap: enabled ? () => onChanged(value) : null,
              ),
          ];
          // One row, else two columns for an even count, else one per line.
          final int n = values.length;
          final int columns = _fits(context, constraints.maxWidth, n)
              ? n
              : n > 2 && n.isEven && _fits(context, constraints.maxWidth, 2)
              ? 2
              : 1;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int i = 0; i < n; i += columns)
                Row(
                  children: <Widget>[
                    for (int j = i; j < i + columns; j++)
                      Expanded(child: segments[j]),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  bool _fits(BuildContext context, double width, int columns) {
    final double share = width / columns - 2 * _Segment.inset;
    final TextStyle? style = Theme.of(context).textTheme.labelLarge;
    return values.every(
      (T value) => textWidth(context, labelOf(value), style) <= share,
    );
  }
}

class _Segment<T> extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.isSelected,
    required this.onTap,
    required this.tooltip,
  });

  final String label;
  final String? tooltip;
  final bool isSelected;
  final VoidCallback? onTap;

  static const double inset = 6;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final bool enabled = onTap != null;
    final Color selectedGround = enabled
        ? sage.accent
        : sage.ink.withValues(alpha: 0.12);
    final Color ink = !enabled
        ? sage.inkDisabled
        : isSelected
        ? sage.accentOn
        : sage.inkSecondary;
    final Widget segment = Semantics(
      button: true,
      enabled: enabled,
      selected: isSelected,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(SageRadius.chip),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: inset),
          decoration: BoxDecoration(
            color: isSelected ? selectedGround : Colors.transparent,
            borderRadius: BorderRadius.circular(SageRadius.chip),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(color: ink),
          ),
        ),
      ),
    );
    return tooltip == null
        ? segment
        : Tooltip(message: tooltip, excludeFromSemantics: true, child: segment);
  }
}

/// Coverage: a green tick for spare, an orange equals sign for exact, a red
/// exclamation mark for short.
class CoverageDot extends StatelessWidget {
  const CoverageDot(this.coverage, {this.size = 16, super.key});

  final Coverage coverage;
  final double size;

  /// Neutral when [coverage] is null.
  static Color colorOf(BuildContext context, Coverage? coverage) =>
      switch (coverage) {
        Coverage.covered => context.sage.accentStrong,
        Coverage.exact => context.sage.warning,
        Coverage.short => context.sage.danger,
        null => context.sage.ink,
      };

  @override
  Widget build(BuildContext context) {
    final String label = tr('coverage.${coverage.name}');
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        label: label,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: colorOf(context, coverage),
            shape: BoxShape.circle,
          ),
          child: Icon(
            switch (coverage) {
              Coverage.covered => Icons.check,
              Coverage.exact => Icons.drag_handle,
              Coverage.short => Icons.priority_high,
            },
            size: size * 0.75,
            color: context.sage.card,
          ),
        ),
      ),
    );
  }
}

/// 1px row divider.
class Hairline extends StatelessWidget {
  const Hairline({this.indent = 0, super.key});

  final double indent;

  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    thickness: 1,
    indent: indent,
    color: context.sage.hairline,
  );
}

class StatColumn extends StatelessWidget {
  const StatColumn({
    required this.label,
    required this.value,
    this.valueColor,
    super.key,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: text.labelMedium),
        const SizedBox(height: SageSpace.xs),
        Text(
          value,
          style: text.titleSmall?.copyWith(
            color: valueColor,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// Icon on a soft square, for secondary actions.
class SoftIconButton extends StatelessWidget {
  const SoftIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 36,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final double target = size < kMinInteractiveDimension
        ? kMinInteractiveDimension
        : size;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox.square(
            dimension: target,
            child: Center(
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: sage.canvas,
                  borderRadius: BorderRadius.circular(SageRadius.button),
                  border: Border.all(color: sage.border),
                ),
                child: Icon(icon, size: size / 2, color: sage.inkSecondary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dashed outline button for adding an item.
class DashedButton extends StatelessWidget {
  const DashedButton({required this.label, required this.onTap, super.key});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(SageRadius.card),
        child: CustomPaint(
          painter: _DashedBorderPainter(
            color: sage.border,
            radius: SageRadius.card,
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            alignment: Alignment.center,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: sage.inkSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final Path path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );

    const double dash = 6;
    const double gap = 4;
    for (final PathMetric metric in path.computeMetrics()) {
      double start = 0;
      while (start < metric.length) {
        final double end = (start + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(start, end), paint);
        start = end + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}

/// Label left, value right.
class StatRow extends StatelessWidget {
  const StatRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.emphasised = false,
    this.labelTrailing,
    super.key,
  });

  final String label;
  final String value;
  final Color? valueColor;

  /// Right after the label, such as an (i).
  final Widget? labelTrailing;

  /// Value at title weight.
  final bool emphasised;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SageSpace.xs),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints box) => Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Expanded(
              child: Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      label,
                      style: text.bodyMedium?.copyWith(
                        color: context.sage.inkSecondary,
                      ),
                    ),
                  ),
                  ?labelTrailing,
                ],
              ),
            ),
            const SizedBox(width: SageSpace.md),
            // The label keeps room for a word beside a long value.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: (emphasised ? text.titleMedium : text.bodyLarge)
                    ?.copyWith(
                      color: valueColor ?? context.sage.ink,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Animates between values. For display only: every frame, the last one too, is
/// rounded to two decimal places.
class AnimatedMoney extends StatelessWidget {
  const AnimatedMoney({
    required this.value,
    required this.format,
    this.style,
    this.duration = const Duration(milliseconds: 300),
    super.key,
  });

  final Decimal value;
  final String Function(Decimal value) format;
  final TextStyle? style;
  final Duration duration;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween<double>(end: value.toDouble()),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : duration,
    curve: Curves.easeOutCubic,
    builder: (BuildContext context, double frame, Widget? _) => Text(
      format(Decimal.parse(frame.toStringAsFixed(2))),
      style: (style ?? Theme.of(context).textTheme.titleSmall)?.copyWith(
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    ),
  );
}

/// A button's label; while its action runs, the loader.
class ActionLabel extends StatelessWidget {
  const ActionLabel(this.label, {required this.running, super.key});

  final String label;
  final bool running;

  @override
  Widget build(BuildContext context) =>
      running ? const LeafLoader(size: 24) : Text(label);
}

/// Destructive action on a tinted button.
class DangerButton extends StatelessWidget {
  const DangerButton({
    required this.label,
    required this.onPressed,
    this.running = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool running;

  static ButtonStyle styleOf(BuildContext context) => FilledButton.styleFrom(
    backgroundColor: context.sage.dangerTint,
    foregroundColor: context.sage.danger,
  );

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    style: styleOf(context),
    child: ActionLabel(label, running: running),
  );
}

/// Empty-state message with an optional action.
class EmptyState extends StatelessWidget {
  const EmptyState({required this.message, this.action, super.key});

  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(SageSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (action != null) ...<Widget>[
            const SizedBox(height: SageSpace.lg),
            action!,
          ],
        ],
      ),
    ),
  );
}

/// Upper-case label over a settings section.
class SectionLabel extends FieldLabel {
  const SectionLabel(super.text, {super.key})
    : super(
        padding: const EdgeInsets.fromLTRB(
          SageSpace.gutter,
          SageSpace.md,
          SageSpace.gutter,
          SageSpace.xs,
        ),
      );
}

/// Reorder grip for a [ReorderableListView] item: 48 dp wide, and it
/// lights up on touch, before the drag starts.
class DragGrip extends StatefulWidget {
  const DragGrip({required this.index, super.key});

  final int index;

  @override
  State<DragGrip> createState() => _DragGripState();
}

class _DragGripState extends State<DragGrip> {
  bool _pressed = false;

  void _press(bool pressed) {
    if (pressed == _pressed) return;
    if (pressed) HapticFeedback.lightImpact();
    setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return ReorderableDragStartListener(
      index: widget.index,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _press(true),
        onPointerUp: (_) => _press(false),
        onPointerCancel: (_) => _press(false),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.all(SageSpace.xs),
              decoration: BoxDecoration(
                color: _pressed ? sage.accentTint : Colors.transparent,
                borderRadius: BorderRadius.circular(SageRadius.chip),
              ),
              child: Icon(
                Icons.drag_indicator,
                size: 22,
                color: _pressed ? sage.accentStrong : sage.inkLabel,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [value] through [builder]; the loader while it loads, a notice if it fails.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody(this.value, {required this.builder, super.key});

  final AsyncValue<T> value;
  final Widget Function(T) builder;

  @override
  Widget build(BuildContext context) => value.when(
    loading: () => const Center(child: LeafLoader()),
    error: (Object _, StackTrace _) =>
        EmptyState(message: tr('common.loadFailed')),
    data: builder,
  );
}

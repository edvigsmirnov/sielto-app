import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/action_sheet.dart';

/// Rings the focused control after a key press, until the next click, and
/// scrolls it into view. Text fields keep their own focused border and scroll
/// to their cursor.
class FocusRing extends StatefulWidget {
  const FocusRing({required this.child, super.key});

  final Widget child;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  Rect? _rect;
  bool _watching = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance
      ..addListener(_onFocus)
      ..addHighlightModeListener(_onMode);
    keyboardDriven.addListener(_check);
  }

  @override
  void dispose() {
    FocusManager.instance
      ..removeListener(_onFocus)
      ..removeHighlightModeListener(_onMode);
    keyboardDriven.removeListener(_check);
    super.dispose();
  }

  void _onMode(FocusHighlightMode _) => _check();

  // Tab scrolls only onwards and Shift+Tab only back, so a step past either
  // end of a page would leave the focus out of view.
  void _onFocus() {
    final BuildContext? at = _focusedControl();
    if (at != null) {
      for (final ScrollPositionAlignmentPolicy policy
          in const <ScrollPositionAlignmentPolicy>[
            ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          ]) {
        Scrollable.ensureVisible(at, alignmentPolicy: policy);
      }
    }
    _check();
  }

  /// Null unless the keyboard moved the focus to a control with a ring.
  BuildContext? _focusedControl() {
    if (FocusManager.instance.highlightMode != FocusHighlightMode.traditional ||
        !keyboardDriven.value) {
      return null;
    }
    final FocusNode? node = FocusManager.instance.primaryFocus;
    final BuildContext? at = node?.context;
    // A node Tab skips is a key listener, not a control.
    if (node == null ||
        node is FocusScopeNode ||
        node.skipTraversal ||
        at == null) {
      return null;
    }
    if (at.findAncestorWidgetOfExactType<EditableText>() != null) return null;
    final RenderObject? box = at.findRenderObject();
    return box != null && box.attached ? at : null;
  }

  /// The control's global rect, cut by every clip above it: a control
  /// scrolled or slid out of its column is ringed only where it shows.
  static Rect? _visible(RenderObject box) {
    Rect rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      box.paintBounds,
    );
    RenderObject child = box;
    for (RenderObject? parent = child.parent; parent != null;) {
      final Rect? clip = parent.describeApproximatePaintClip(child);
      if (clip != null) {
        rect = rect.intersect(
          MatrixUtils.transformRect(parent.getTransformTo(null), clip),
        );
      }
      child = parent;
      parent = parent.parent;
    }
    return rect.isFinite && rect.width > 0 && rect.height > 0 ? rect : null;
  }

  // Follows the control through scrolls and transitions, frame by frame, also
  // while it is out of view.
  void _check() {
    if (!mounted) return;
    final RenderObject? box = _focusedControl()?.findRenderObject();
    final Rect? rect = box == null ? null : _visible(box);
    if (rect != _rect) setState(() => _rect = rect);
    if (box != null && !_watching) {
      _watching = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _watching = false;
        _check();
      });
    }
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _RingPainter(_rect, context.sage.accent),
    child: widget.child,
  );
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.rect, this.color);

  final Rect? rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect? r = rect;
    if (r == null) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        r.inflate(3).intersect((Offset.zero & size).deflate(2)),
        const Radius.circular(12),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.rect != rect || old.color != color;
}

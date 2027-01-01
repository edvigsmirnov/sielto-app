import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/layout.dart';

/// A card by [anchor]. For an anchor larger than it, by the last click, or by
/// the focused control after a key press.
Future<T?> showPopover<T>(
  BuildContext anchor, {
  required WidgetBuilder builder,
  double width = 360,
}) {
  final RenderBox box = anchor.findRenderObject()! as RenderBox;
  final bool large = box.size.height > 120 || box.size.width > width;
  final Offset? click = lastPointer;
  final Rect? pressed =
      keyboardTarget ??
      // Clicked controls are at least this tall; the card clears them.
      (click == null
          ? null
          : Rect.fromCenter(
              center: click,
              width: 1,
              height: kMinInteractiveDimension,
            ));
  final Rect at = large && pressed != null
      ? pressed
      : box.localToGlobal(Offset.zero) & box.size;
  return showGeneralDialog<T>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: MediaQuery.disableAnimationsOf(anchor)
        ? Duration.zero
        : const Duration(milliseconds: 120),
    transitionBuilder: (
      BuildContext _,
      Animation<double> animation,
      Animation<double> _,
      Widget child,
    ) => FadeTransition(opacity: animation, child: child),
    pageBuilder:
        (BuildContext context, Animation<double> _, Animation<double> _) =>
            CustomSingleChildLayout(
              delegate: _Placement(at),
              child: SizedBox(
                width: width,
                child: Material(
                  color: context.sage.card,
                  elevation: 6,
                  shadowColor: SageBrand.popoverShadow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(SageRadius.card),
                    side: BorderSide(color: context.sage.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(SageSpace.gutter),
                    child: builder(context),
                  ),
                ),
              ),
            ),
  );
}

class _Placement extends SingleChildLayoutDelegate {
  const _Placement(this.anchor);

  final Rect anchor;

  static const double _margin = 16;
  static const double _gap = 4;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest)
          .deflate(const EdgeInsets.all(_margin));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final double below = anchor.bottom + _gap;
    final double y = below + child.height <= size.height - _margin
        ? below
        : (anchor.top - _gap - child.height).clamp(_margin, double.infinity);
    final double x = (anchor.center.dx - child.width / 2).clamp(
      _margin,
      size.width - _margin - child.width,
    );
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_Placement old) => old.anchor != anchor;
}

/// A popover when wide, a bottom sheet otherwise.
Future<T?> showAdaptiveSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double width = 400,
  bool dragHandle = false,
}) => isWide(context)
    ? showPopover<T>(context, builder: builder, width: width)
    : showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: dragHandle,
        builder: builder,
      );

/// Text to read in a popover when wide, in a padded bottom sheet that scrolls
/// otherwise. [sheetColor] replaces the ground of the sheet.
Future<void> showExplanation(
  BuildContext context, {
  required WidgetBuilder builder,
  double width = 360,
  Color? sheetColor,
}) => isWide(context)
    ? showPopover<void>(context, builder: builder, width: width)
    : showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: sheetColor,
        builder: (BuildContext sheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              SageSpace.gutter,
              0,
              SageSpace.gutter,
              SageSpace.lg,
            ),
            child: builder(sheet),
          ),
        ),
      );

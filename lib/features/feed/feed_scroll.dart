import 'package:flutter/gestures.dart' show Drag;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/feed/feed_model.dart';

/// Heights of a day heading and of a cutoff line at normal text size.
const double feedHeaderExtent = 40;
const double feedCutoffExtent = 34;

/// Where each item of the Feed's list begins. Every height is known without
/// a layout, so an offset leads to its row and back.
@immutable
class FeedExtents {
  const FeedExtents._(this.items, this._starts, this._headers);

  /// [rowHeight] is what a record's row takes with its border; headings and
  /// cutoff lines grow by [growth].
  factory FeedExtents.of(
    List<FeedItem> items, {
    required double Function(FeedRecord record) rowHeight,
    required double growth,
  }) {
    final List<double> starts = <double>[0];
    final List<CalendarDate?> headers = <CalendarDate?>[];
    CalendarDate? header;
    for (final FeedItem item in items) {
      if (item is FeedHeader) header = item.date;
      headers.add(header);
      starts.add(
        starts.last +
            switch (item) {
              FeedHeader() => feedHeaderExtent * growth,
              FeedCutoff() => feedCutoffExtent * growth,
              FeedRow(:final FeedRecord record) => rowHeight(record),
            },
      );
    }
    return FeedExtents._(items, starts, headers);
  }

  static const FeedExtents empty = FeedExtents._(<FeedItem>[], <double>[
    0,
  ], <CalendarDate?>[]);

  final List<FeedItem> items;

  /// One more than [items]: the last one is the total height.
  final List<double> _starts;

  /// The day each item stands under.
  final List<CalendarDate?> _headers;

  double get total => _starts.last;

  /// Null past the last item.
  double? extentAt(int index) =>
      index < items.length ? _starts[index + 1] - _starts[index] : null;

  /// Where the first day on or after [date] begins; null without one.
  double? startOfDay(CalendarDate date) =>
      _startOf((FeedItem i) => i is FeedHeader && !i.date.isBefore(date));

  /// Where [item], perhaps of an earlier list, begins; null when it is gone.
  double? startOf(FeedItem item) => _startOf((FeedItem i) => i.key == item.key);

  double? _startOf(bool Function(FeedItem) test) {
    final int i = items.indexWhere(test);
    return i < 0 ? null : _starts[i];
  }

  /// The day of the item at [offset]; null for an empty list.
  CalendarDate? dayAt(double offset) {
    if (items.isEmpty) return null;
    int low = 0;
    int high = items.length - 1;
    while (low < high) {
      final int middle = (low + high) ~/ 2;
      if (_starts[middle + 1] > offset) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    return _headers[low];
  }
}

/// Moves the Feed's list and the figures that float over its top on a low
/// screen.
class FeedScroll {
  FeedScroll() {
    controller.addListener(_moveFigures);
    FocusManager.instance.addListener(_clearFocusedRow);
  }

  final ScrollController controller = _FeedScrollController();

  /// Stands around the list and never takes the focus itself.
  final FocusNode rowsFocus = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Height of the floating figures; 0 when they stand above the list.
  double floatingHeight = 0;

  /// How much of the floating figures has moved out at the top.
  final ValueNotifier<double> figuresOut = ValueNotifier<double>(0);

  double _lastPixels = 0;

  /// Moves to a place the app chose that are under way. A second one starts
  /// before the first reports its end.
  int _placements = 0;

  Drag? _figuresDrag;

  bool get hasClients => controller.hasClients;

  ScrollPosition get position => controller.position;

  /// The first offset the figures leave uncovered.
  double get top => position.pixels - figuresOut.value;

  /// True while the list moves towards a fixed offset, which rows added above
  /// would make wrong.
  bool get isAnimating =>
      hasClients && (position as _FeedScrollPosition).isAnimating;

  void dispose() {
    FocusManager.instance.removeListener(_clearFocusedRow);
    controller.dispose();
    rowsFocus.dispose();
    figuresOut.dispose();
  }

  /// Puts [offset] at the top, under the figures when they float.
  Future<void> place(double offset, {bool animate = false}) async {
    _placements++;
    figuresOut.value = 0;
    if (animate) {
      await controller.animateTo(
        offset,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    } else {
      controller.jumpTo(offset);
    }
    _placements--;
  }

  /// Keeps the same rows in view after rows of [height] were added above
  /// them. Call it before the longer list is laid out: a swipe or drag then
  /// goes on, and no frame shows the wrong rows.
  void keepPlace(double height) {
    if (!hasClients) return;
    position.correctBy(height);
    _lastPixels += height;
    if (rowsFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refocus());
    }
  }

  /// A focused row out of view is dropped when its index changes. Without a
  /// focus in the list, Page Up and the arrows would stop working.
  void _refocus() {
    if (!hasClients || rowsFocus.hasFocus) return;
    final Rect view = rowsFocus.rect;
    rowsFocus.traversalDescendants
        .where((FocusNode n) => n.rect.top >= view.top + floatingHeight)
        .firstOrNull
        ?.requestFocus();
  }

  /// Floating figures leave as the list scrolls down and return as it scrolls
  /// up.
  void _moveFigures() {
    final double moved = position.pixels - _lastPixels;
    _lastPixels = position.pixels;
    if (_placements > 0) return;
    // Up without a finger: the focus moved to a row above, which the figures
    // would cover.
    final bool toFocus =
        moved < 0 && position.userScrollDirection == ScrollDirection.idle;
    _setFiguresOut(toFocus ? floatingHeight : figuresOut.value + moved);
  }

  /// The list does not scroll to a focused row that is in view, although the
  /// figures cover it.
  void _clearFocusedRow() {
    if (floatingHeight == 0 || !hasClients) return;
    final FocusNode? focused = FocusManager.instance.primaryFocus;
    final BuildContext? row = focused?.context;
    if (row == null) return;
    final ScrollableState? list = Scrollable.maybeOf(row);
    if (list?.position != position) return;
    final RenderBox listBox = list!.context.findRenderObject()! as RenderBox;
    final double top =
        focused!.rect.top - listBox.localToGlobal(Offset.zero).dy;
    if (top < floatingHeight - figuresOut.value) {
      _setFiguresOut(floatingHeight);
    }
  }

  /// Fits the figures to a list that a layout moved without a scroll event.
  void refitFigures() => _setFiguresOut(figuresOut.value);

  /// Never further than the list has scrolled, or a gap opens above its first
  /// row.
  void _setFiguresOut(double out) {
    figuresOut.value = out.clamp(0, position.pixels.clamp(0, floatingHeight));
  }

  /// A drag that starts on the figures scrolls the list.
  void startDrag(DragStartDetails details) =>
      _figuresDrag = position.drag(details, () => _figuresDrag = null);

  void updateDrag(DragUpdateDetails details) => _figuresDrag?.update(details);

  void endDrag(DragEndDetails details) => _figuresDrag?.end(details);

  void cancelDrag() => _figuresDrag?.cancel();
}

class _FeedScrollController extends ScrollController {
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _FeedScrollPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    debugLabel: debugLabel,
  );
}

class _FeedScrollPosition extends ScrollPositionWithSingleContext {
  _FeedScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    super.initialPixels,
    super.keepScrollOffset,
    super.debugLabel,
  });

  bool get isAnimating => activity is DrivenScrollActivity;
}

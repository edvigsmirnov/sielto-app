import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

const double sidebarBreakpoint = 960;

/// Room for the desktop layout. A phone held sideways has the width, never the
/// height.
bool isWide(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= sidebarBreakpoint && !isLow(context);

/// Android's limit of a compact window height.
const double lowBreakpoint = 480;

/// Sideways, or half of a split screen: bars that stay in place leave little
/// room for the content.
bool isLow(BuildContext context) =>
    MediaQuery.sizeOf(context).height < lowBreakpoint;

/// Android's limit of a compact window width.
const double sidewaysBreakpoint = 600;

/// A phone held sideways: what stands above or below the content upright goes
/// beside it.
bool isSideways(BuildContext context) =>
    isLow(context) && MediaQuery.sizeOf(context).width >= sidewaysBreakpoint;

const double readableWidth = 720;

/// [padding] plus the navigation bar, which an explicit ListView padding drops.
/// Below an app bar, so the status bar is left out.
EdgeInsets scrollPadding(BuildContext context, EdgeInsets padding) =>
    padding + MediaQuery.paddingOf(context).copyWith(top: 0);

/// How much larger than designed body text is. Widths and heights that must
/// hold text grow by it: `TextScaler.scale` takes font sizes only, and Android
/// hardly enlarges a large one.
double textGrowth(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) / 14;

/// Whether a dialog or sheet has the height to keep its buttons in view while
/// the text above them scrolls. Otherwise the buttons scroll along.
bool canPinActions(BuildContext context) {
  final double height =
      MediaQuery.sizeOf(context).height -
      MediaQuery.viewInsetsOf(context).bottom;
  return height >= 420 * textGrowth(context);
}

/// One line of [value] laid out in [style], at the reader's text size.
double textWidth(BuildContext context, String value, TextStyle? style) {
  final TextPainter painter = TextPainter(
    text: TextSpan(text: value, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final double width = painter.width;
  painter.dispose();
  return width;
}

/// Names a route whose page lays itself out across the whole window, wide.
const String fullWindowRoute = 'full-window';

/// Mouse and keyboard: copy says "click", right-click stands in for a long press.
bool get desktopInput => switch (defaultTargetPlatform) {
  TargetPlatform.linux ||
  TargetPlatform.windows ||
  TargetPlatform.macOS => true,
  _ => false,
};

/// [label] followed by its key, as in "Today (T)", where a keyboard is at hand.
String withShortcut(String label, String shortcut) =>
    desktopInput ? '$label ($shortcut)' : label;

/// Centres [child] at most [maxWidth] wide.
class Readable extends StatelessWidget {
  const Readable({
    required this.child,
    this.maxWidth = readableWidth,
    super.key,
  });

  final Widget child;
  final double maxWidth;

  /// The Feed's list and totals, as rows and as a table.
  static const double feed = 960;
  static const double feedTable = 1280;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}

const double columnsBreakpoint = 1200;

enum ShellMode { phone, sidebar, columns }

/// How the main shell lays its screens out, for the screens inside it.
class ShellLayout extends InheritedWidget {
  const ShellLayout({required this.mode, required super.child, super.key});

  final ShellMode mode;

  /// Outside the shell: by window width.
  static ShellMode of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellLayout>()?.mode ??
      (isWide(context) ? ShellMode.sidebar : ShellMode.phone);

  @override
  bool updateShouldNotify(ShellLayout old) => old.mode != mode;
}

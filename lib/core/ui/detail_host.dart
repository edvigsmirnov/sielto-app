import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/layout.dart';

/// A navigator that pages opened anywhere under it go to. [builder] places
/// it; [root] is its first page, an empty one when null.
class DetailHost extends StatefulWidget {
  const DetailHost({
    required this.builder,
    this.root,
    this.observers = const <NavigatorObserver>[],
    super.key,
  });

  final List<NavigatorObserver> observers;

  /// Lays out [navigator]; [open] is true while a page is pushed on [root].
  final Widget Function(
    BuildContext context,
    Widget navigator, {
    required bool open,
  })
  builder;

  final Widget? root;

  /// Pushes [route] into the nearest host, replacing what it showed, or onto
  /// the caller's own navigator inside the host or without one. [here] keeps
  /// it in the caller's own column when that has a navigator of its own.
  static Future<T?> push<T>(
    BuildContext context,
    Route<T> route, {
    bool here = false,
  }) {
    final NavigatorState own = Navigator.of(context);
    final NavigatorState? host = context
        .getInheritedWidgetOfExactType<_Scope>()
        ?.navigator
        .currentState;
    if (host == null ||
        identical(host, own) ||
        (here && !identical(own, Navigator.of(context, rootNavigator: true)))) {
      return own.push(route);
    }
    return replace(host, route);
  }

  /// Pushes [route] in place of the pages open in [navigator]. A form with
  /// unsaved edits asks first; null when the user keeps it.
  static Future<T?> replace<T>(NavigatorState navigator, Route<T> route) async {
    final List<Element> unsaved = _unsavedForms(navigator);
    if (unsaved.isNotEmpty &&
        !(await _mayDiscard(unsaved) && navigator.mounted)) {
      return null;
    }
    return navigator.pushAndRemoveUntil(route, (Route<dynamic> r) => r.isFirst);
  }

  /// Closes the pages open in [navigator]. A form with unsaved edits asks
  /// first; false when the user keeps it.
  static Future<bool> close(NavigatorState navigator) async {
    if (!await _mayDiscard(_unsavedForms(navigator))) return false;
    if (navigator.mounted) {
      navigator.popUntil((Route<dynamic> r) => r.isFirst);
    }
    return true;
  }

  static List<Element> _unsavedForms(NavigatorState navigator) {
    final List<Element> found = <Element>[];
    void visit(Element e) {
      if (e.widget case final DiscardGuard guard) {
        if (guard.isDirty()) found.add(e);
        return;
      }
      // The pages of a navigator inside stay open with it.
      if (e.widget is Navigator) return;
      e.visitChildElements(visit);
    }

    if (navigator.canPop()) navigator.context.visitChildElements(visit);
    return found;
  }

  static Future<bool> _mayDiscard(List<Element> forms) async {
    for (final Element form in forms) {
      if (!form.mounted) continue;
      if (!await (form.widget as DiscardGuard).mayDiscard(form)) return false;
    }
    return true;
  }

  /// Route arguments of the page open in the host; null when none is.
  static Object? openOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Scope>()?.notifier?.value;

  @override
  State<DetailHost> createState() => _DetailHostState();
}

class _DetailHostState extends State<DetailHost> {
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  final ValueNotifier<Object?> _open = ValueNotifier<Object?>(null);
  bool _shown = false;
  late final _Observer _observer = _Observer((Route<dynamic>? top) {
    if (!mounted) return;
    final bool shown = top != null && !top.isFirst;
    _open.value = shown ? top.settings.arguments : null;
    if (shown != _shown) setState(() => _shown = shown);
  });

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Scope(
    navigator: _navigator,
    notifier: _open,
    child: widget.builder(
      context,
      // Escape closes the page open here, also while typing in it.
      CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _navigator.currentState?.maybePop(),
        },
        child: SemanticColumn(
          child: Navigator(
            key: _navigator,
            observers: <NavigatorObserver>[_observer, ...widget.observers],
            onGenerateRoute: (RouteSettings _) => PageRouteBuilder<void>(
              pageBuilder: (
                BuildContext _,
                Animation<double> _,
                Animation<double> _,
              ) => widget.root ?? const SizedBox.shrink(),
            ),
          ),
        ),
      ),
      open: _shown,
    ),
  );
}

/// Goes around a navigator that shares the window with other columns. A route
/// hides everything drawn before it from screen readers, up to the nearest
/// semantics container.
class SemanticColumn extends StatelessWidget {
  const SemanticColumn({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Semantics(container: true, child: child);
}

/// A panel of [width] beside [child] that slides in while [open], on the
/// right, or the left when [start].
class SidePanel extends StatelessWidget {
  const SidePanel({
    required this.child,
    required this.panel,
    required this.open,
    required this.width,
    this.start = false,
    super.key,
  });

  final Widget child;
  final Widget panel;
  final bool open;
  final double width;
  final bool start;

  @override
  Widget build(BuildContext context) {
    final Widget box = AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
      width: open ? width + 1 : 0,
      decoration: BoxDecoration(
        border: Border(
          left: start
              ? BorderSide.none
              : BorderSide(color: Theme.of(context).dividerColor),
          right: start
              ? BorderSide(color: Theme.of(context).dividerColor)
              : BorderSide.none,
        ),
      ),
      child: ClipRect(
        child: OverflowBox(
          alignment: start ? Alignment.centerRight : Alignment.centerLeft,
          minWidth: width,
          maxWidth: width,
          child: ExcludeFocus(excluding: !open, child: panel),
        ),
      ),
    );
    return Row(
      children: start
          ? <Widget>[box, Expanded(child: child)]
          : <Widget>[Expanded(child: child), box],
    );
  }
}

class _Scope extends InheritedNotifier<ValueNotifier<Object?>> {
  const _Scope({
    required this.navigator,
    required super.notifier,
    required super.child,
  });

  final GlobalKey<NavigatorState> navigator;
}

class _Observer extends NavigatorObserver {
  _Observer(this.onTop);

  final ValueChanged<Route<dynamic>?> onTop;

  // After the frame: the navigator reports while it builds.
  void _report(Route<dynamic>? top) =>
      WidgetsBinding.instance.addPostFrameCallback((_) => onTop(top));

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _report(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _report(previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _report(newRoute);
}

/// The pages of a column's navigator, bottom first, and the titles of those
/// covered by another page.
class ColumnRoutes extends NavigatorObserver with ChangeNotifier {
  final List<Route<dynamic>> stack = <Route<dynamic>>[];
  final Map<Route<dynamic>, String?> titles = <Route<dynamic>, String?>{};

  /// Whether a page is open over the column's own screen.
  final ValueNotifier<bool> hasPages = ValueNotifier<bool>(false);

  /// Called after the frame in which a page opened over the column's own
  /// screen.
  VoidCallback? onOpened;

  // After the frame: the navigator reports while it builds.
  void _count() => WidgetsBinding.instance.addPostFrameCallback(
    (_) => hasPages.value =
        stack.where((Route<dynamic> r) => r.isActive).length > 1,
  );

  /// A navigator rebuilt after a layout change leaves its old pages behind.
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    stack
      ..removeWhere((Route<dynamic> r) => !r.isActive && r != route)
      ..add(route);
    _count();
    if (previousRoute != null && !previousRoute.isFirst) {
      _remember(previousRoute);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closeTwin(route);
      if (previousRoute != null) onOpened?.call();
    });
  }

  ColumnRoutes? _other;

  /// Pairs two columns: a screen is open in one of them at a time, the
  /// latest.
  set other(ColumnRoutes value) {
    _other = value;
    value._other = this;
  }

  /// Closes the page of the other column with the title of [route]. A form
  /// with unsaved edits asks first; [route] goes again when the user keeps it.
  Future<void> _closeTwin(Route<dynamic> route) async {
    final ColumnRoutes? other = _other;
    final NavigatorState? column = other?.navigator;
    final String? title = _titleOf(route);
    if (other == null || column == null || title == null) return;
    final List<Route<dynamic>> open = other.stack
        .where((Route<dynamic> r) => r.isActive)
        .toList();
    final int at = open.indexWhere(
      (Route<dynamic> r) => !r.isFirst && _titleOf(r) == title,
    );
    if (at <= 0) return;
    final List<Element> unsaved = DetailHost._unsavedForms(column)
        .where((Element form) => open.indexOf(ModalRoute.of(form)!) >= at)
        .toList();
    if (!await DetailHost._mayDiscard(unsaved)) {
      if (route.isActive) route.navigator?.removeRoute(route);
      return;
    }
    if (column.mounted && open[at].isActive) {
      column.popUntil((Route<dynamic> r) => r == open[at - 1]);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _forget(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _forget(route);

  void _forget(Route<dynamic> route) {
    stack.remove(route);
    titles.remove(route);
    _count();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final int at = oldRoute == null ? -1 : stack.indexOf(oldRoute);
    if (at >= 0 && newRoute != null) stack[at] = newRoute;
  }

  // Its elements can be read only outside a build.
  void _remember(Route<dynamic> route) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        titles[route] = _titleOf(route);
        notifyListeners();
      });
}

/// Names a column's own screen and tracks its pages, so back buttons can
/// name the previous screen.
class ColumnHome extends InheritedNotifier<ColumnRoutes> {
  const ColumnHome({
    required this.label,
    required ColumnRoutes routes,
    required super.child,
    super.key,
  }) : super(notifier: routes);

  final String label;

  @override
  bool updateShouldNotify(ColumnHome oldWidget) =>
      oldWidget.label != label || super.updateShouldNotify(oldWidget);
}

/// "‹ Settings": the screen below this one in a column. Null outside a
/// column, for the usual back arrow.
Widget? columnBack(BuildContext context) {
  final String? label = _backLabel(context);
  if (label == null) return null;
  return Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      onPressed: () => Navigator.of(context).maybePop(),
      icon: Icon(
        Icons.chevron_left,
        semanticLabel: MaterialLocalizations.of(context).backButtonTooltip,
      ),
      label: Text(label, overflow: TextOverflow.ellipsis),
    ),
  );
}

String? _backLabel(BuildContext context) {
  final ColumnHome? home = context
      .dependOnInheritedWidgetOfExactType<ColumnHome>();
  final ModalRoute<Object?>? route = ModalRoute.of(context);
  if (home == null || route == null) return null;
  final ColumnRoutes routes = home.notifier!;
  final int at = routes.stack.indexOf(route);
  if (at <= 0) return null;
  if (at == 1) return home.label;
  return routes.titles[routes.stack[at - 1]];
}

/// The text title of the first app bar on [route].
String? _titleOf(Route<dynamic> route) {
  final BuildContext? root = route is ModalRoute ? route.subtreeContext : null;
  if (root == null) return null;
  String? found;
  void visit(Element e) {
    if (found != null) return;
    final Widget w = e.widget;
    if (w is _PageTitle) {
      found = _textOf(w.child);
      return;
    }
    if (w is AppBar && w.title is! _BackSlot) {
      found = _textOf(w.title);
      return;
    }
    e.visitChildElements(visit);
  }

  root.visitChildElements(visit);
  return found;
}

String? _textOf(Widget? w) => switch (w) {
  final Text t => t.data,
  final Semantics s => _textOf(s.child),
  final FittedBox f => _textOf(f.child),
  _ => null,
};

/// Opens [page] on top; across the whole window when [fullWindow].
Future<T?> pushPage<T>(
  BuildContext context,
  Widget page, {
  bool fullWindow = false,
}) => Navigator.of(context).push(
  MaterialPageRoute<T>(
    settings: fullWindow ? const RouteSettings(name: fullWindowRoute) : null,
    builder: (_) => page,
  ),
);

/// The app bar for pushed pages. In a column the back button gets its own
/// row and the title sits centred under it. A title too long for its row gets
/// smaller.
PreferredSizeWidget sageAppBar(
  BuildContext context, {
  Widget? title,
  List<Widget>? actions,
  Color? backgroundColor,
  bool automaticallyImplyLeading = true,
  PreferredSizeWidget? bottom,
}) {
  final Widget? back = columnBack(context);
  final Widget? fittedTitle = title == null
      ? null
      : FittedBox(fit: BoxFit.scaleDown, child: title);
  if (back == null) {
    return AppBar(
      title: fittedTitle,
      // Desktop titles are centred.
      centerTitle: isWide(context) ? true : null,
      actions: actions,
      backgroundColor: backgroundColor,
      automaticallyImplyLeading: automaticallyImplyLeading,
      bottom: bottom,
    );
  }
  // High enough up to a text size of 1.5.
  final double titleRow = 44 * math.max(1, textGrowth(context) / 1.5);
  return AppBar(
    automaticallyImplyLeading: false,
    backgroundColor: backgroundColor,
    toolbarHeight: 48,
    titleSpacing: 8,
    centerTitle: false,
    title: _BackSlot(child: back),
    actions: actions,
    bottom: PreferredSize(
      preferredSize: Size.fromHeight(
        titleRow + (bottom?.preferredSize.height ?? 0),
      ),
      child: Column(
        children: <Widget>[
          SizedBox(
            height: titleRow,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.titleLarge,
                  child: Semantics(
                    header: true,
                    child: _PageTitle(child: fittedTitle ?? const SizedBox()),
                  ),
                ),
              ),
            ),
          ),
          ?bottom,
        ],
      ),
    ),
  );
}

/// The title under a column's back row, found by the next page's back label.
class _PageTitle extends StatelessWidget {
  const _PageTitle({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The back button sitting in an app bar's title slot.
class _BackSlot extends StatelessWidget {
  const _BackSlot({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

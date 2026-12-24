import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/backup/drive.dart';
import 'package:sielto/features/calendar/calendar_page.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/dashboard/dashboard_page.dart';
import 'package:sielto/features/feed/feed_filter.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/feed/feed_selection.dart';
import 'package:sielto/features/members/members_page.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/shell/columns_bar.dart';
import 'package:sielto/features/shell/shell_tab.dart';
import 'package:sielto/features/shell/sidebar.dart';
import 'package:sielto/features/spaces/space_switcher_sheet.dart';
import 'package:sielto/features/sync/activity.dart';
import 'package:sielto/features/sync/sync_controller.dart';
import 'package:sielto/features/update/update_controller.dart';

/// Dashboard, Feed and Calendar, switched by the bottom bar, the rail of a phone
/// held sideways or, wide, the sidebar.
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  late final PageController _controller = PageController(initialPage: _index);

  /// Keeps the tab pages' state when the sidebar comes and goes.
  final GlobalKey _pages = GlobalKey();

  /// Below the panel host, so Ctrl+N opens the form in the panel.
  final GlobalKey _inside = GlobalKey();

  /// A PageView rebuilt after the columns opens on the controller's first page.
  void _keepPage(int index) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_controller.hasClients && _controller.page?.round() != index) {
          _controller.jumpToPage(index);
        }
      });

  /// One panel in both wide layouts, so what is open in it survives a switch.
  final GlobalKey _host = GlobalKey();

  void _openInPanel(Widget page) {
    if (_closed(_calendarRoutes, page)) return;
    DetailHost.push(_inside.currentContext ?? context, _route(page));
  }

  static MaterialPageRoute<void> _route(Widget page) => MaterialPageRoute<void>(
    settings: RouteSettings(name: '${page.runtimeType}'),
    builder: (BuildContext _) => page,
  );

  /// A second click on the button that opened a page closes it, or brings it
  /// back from under the other panel.
  bool _closed(ColumnRoutes routes, Widget page) {
    final List<Route<dynamic>> open = routes.stack
        .where((Route<dynamic> r) => r.isActive)
        .toList();
    if (open.length < 2 || open[1].settings.name != '${page.runtimeType}') {
      return false;
    }
    if (_isCovered(routes)) {
      _latestPanel.value = routes;
    } else {
      DetailHost.close(routes.navigator!);
    }
    return true;
  }

  final ColumnRoutes _dashboardRoutes = ColumnRoutes();

  /// The Dashboard column's navigator: Analytics and Spaces open in it.
  final GlobalKey<NavigatorState> _dashboard = GlobalKey<NavigatorState>();
  final ColumnRoutes _calendarRoutes = ColumnRoutes();

  /// One column: the Space list slides in on the left, under its button.
  final GlobalKey _spacesInside = GlobalKey();
  final ColumnRoutes _spacesRoutes = ColumnRoutes();

  late final Listenable _openPages = Listenable.merge(<Listenable>[
    _calendarRoutes.hasPages,
    _spacesRoutes.hasPages,
    _dashboardRoutes.hasPages,
    _latestPanel,
  ]);

  /// One column: the side panel a page opened in last.
  late final ValueNotifier<ColumnRoutes> _latestPanel =
      ValueNotifier<ColumnRoutes>(_calendarRoutes);

  static const double _panelWidth = 440;

  /// What two open panels leave to the screen between them at least.
  static const double _minPageWidth = 260;

  /// One column: whether both side panels fit beside the screen.
  bool _fitsBothPanels = true;

  /// Whether [routes] makes room for the other panel, opened later. Its pages
  /// stay as they are.
  bool _isCovered(ColumnRoutes routes) =>
      _mode == ShellMode.sidebar &&
      !_fitsBothPanels &&
      _calendarRoutes.hasPages.value &&
      _spacesRoutes.hasPages.value &&
      _latestPanel.value != routes;

  ShellMode _mode = ShellMode.phone;

  /// The navigator of a panel or column with a page open, null without one.
  NavigatorState? get _openPanel {
    final List<ColumnRoutes> panels = switch (_mode) {
      ShellMode.phone => const <ColumnRoutes>[],
      ShellMode.sidebar => <ColumnRoutes>[
        _latestPanel.value,
        _calendarRoutes,
        _spacesRoutes,
      ],
      ShellMode.columns => <ColumnRoutes>[_calendarRoutes, _dashboardRoutes],
    };
    return panels
        .where((ColumnRoutes r) => r.hasPages.value)
        .firstOrNull
        ?.navigator;
  }

  /// What the side columns leave to the Feed at least.
  static const double _minFeedWidth = 300;
  static const double _dividerWidth = 9;

  /// Dashboard and Calendar keep navigators of their own: Analytics opens in
  /// the first, entries in the second.
  Widget _columns(BuildContext context) {
    final SageColors sage = context.sage;
    final ColumnsLayout layout = ref.watch(columnsLayoutProvider);
    final ColumnsLayoutController columns = ref.read(
      columnsLayoutProvider.notifier,
    );
    // A double click puts the widths back.
    Widget divider(ValueChanged<double> onDrag) => MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (DragUpdateDetails d) => onDrag(d.delta.dx),
        onHorizontalDragEnd: (DragEndDetails _) => columns.save(),
        onDoubleTap: () => columns.reset(),
        child: SizedBox(
          width: _dividerWidth,
          child: Center(child: VerticalDivider(width: 1, color: sage.hairline)),
        ),
      ),
    );
    // Collapsed columns stay built, so what was open in them survives.
    Widget column({
      required bool shown,
      required double width,
      required Widget child,
      required Widget rail,
    }) => Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (!shown) rail,
        SizedBox(
          width: shown ? width : 0,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: width,
              maxWidth: width,
              child: ExcludeFocus(excluding: !shown, child: child),
            ),
          ),
        ),
      ],
    );

    return Column(
      children: <Widget>[
        ColumnsBar(
          onOpen: _openInPanel,
          onSpaces: () {
            if (_closed(_dashboardRoutes, const SpacesPage())) return;
            if (ref.read(columnsLayoutProvider).dashboardCollapsed) {
              ref.read(columnsLayoutProvider.notifier).toggleDashboard();
            }
            if (_dashboard.currentState case final NavigatorState column) {
              DetailHost.replace(column, _route(const SpacesPage()));
            }
          },
        ),
        Expanded(
          child: DetailHost(
            key: _host,
            root: const CalendarPage(),
            observers: <NavigatorObserver>[_calendarRoutes],
            builder: (BuildContext _, Widget calendar, {required bool open}) {
              final bool calendarShown = !layout.calendarCollapsed || open;
              final double room =
                  MediaQuery.sizeOf(context).width -
                  _minFeedWidth -
                  2 * _dividerWidth;
              final ColumnsLayout widths =
                  layout.dashboardCollapsed || !calendarShown
                  ? layout
                  : layout.fittedTo(room);
              // From the widths on screen, so a drag moves the edge at once.
              void drag({double dashboard = 0, double calendar = 0}) =>
                  columns.resize(
                    dashboard: math.min(
                      widths.dashboard + dashboard,
                      room - ColumnsLayout.min,
                    ),
                    calendar: math.min(
                      widths.calendar + calendar,
                      room - ColumnsLayout.min,
                    ),
                  );
              return Row(
                key: _inside,
                children: <Widget>[
                  column(
                    shown: !layout.dashboardCollapsed,
                    width: widths.dashboard,
                    rail: _Rail(
                      tab: ShellTabController.dashboard,
                      onTap: columns.toggleDashboard,
                    ),
                    child: ColumnHome(
                      label: tr(shellTabs[ShellTabController.dashboard].$3),
                      routes: _dashboardRoutes,
                      child: Navigator(
                        key: _dashboard,
                        observers: <NavigatorObserver>[_dashboardRoutes],
                        onGenerateRoute: (RouteSettings _) =>
                            PageRouteBuilder<void>(
                              pageBuilder: (
                                BuildContext _,
                                Animation<double> _,
                                Animation<double> _,
                              ) => const DashboardPage(),
                            ),
                      ),
                    ),
                  ),
                  if (layout.dashboardCollapsed)
                    VerticalDivider(width: 1, color: sage.hairline)
                  else
                    divider((double dx) => drag(dashboard: dx)),
                  const Expanded(child: FeedPage()),
                  if (calendarShown)
                    divider((double dx) => drag(calendar: -dx))
                  else
                    VerticalDivider(width: 1, color: sage.hairline),
                  column(
                    shown: calendarShown,
                    width: widths.calendar,
                    rail: _Rail(
                      tab: ShellTabController.calendar,
                      onTap: columns.toggleCalendar,
                    ),
                    child: ColumnHome(
                      label: tr(shellTabs[ShellTabController.calendar].$3),
                      routes: _calendarRoutes,
                      child: calendar,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  int get _index => ref.read(shellTabProvider);

  final FocusNode _focus = FocusNode(skipTraversal: true);
  Map<ShortcutActivator, VoidCallback> _keys =
      const <ShortcutActivator, VoidCallback>{};

  /// The shell's shortcuts while the focus is outside it.
  bool _strayKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        _focus.hasFocus ||
        ref.read(appLockProvider) ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return false;
    }
    _focus.requestFocus();
    for (final MapEntry<ShortcutActivator, VoidCallback> key in _keys.entries) {
      if (key.key.accepts(event, HardwareKeyboard.instance)) {
        key.value();
        return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_strayKey);
    for (final ColumnRoutes routes in <ColumnRoutes>[
      _calendarRoutes,
      _spacesRoutes,
    ]) {
      routes.onOpened = () => _latestPanel.value = routes;
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_strayKey);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _show(int index) {
    ref.read(feedSelectionProvider.notifier).clear();
    ref.read(shellTabProvider.notifier).show(index);
  }

  void _goTo(int index) {
    final int distance = (index - _index).abs();
    _show(index);
    // Three columns show every tab at once.
    if (!_controller.hasClients) return;
    // Jumps over intermediate tabs, and always with reduced motion.
    if (distance > 1 || MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpToPage(index);
      return;
    }
    _controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  /// A newly opened Space starts on its Dashboard.
  void _resetOnSpaceChange() {
    ref.listen<String?>(currentSpaceIdProvider, (
      String? previous,
      String? next,
    ) {
      if (previous == next || _index == ShellTabController.dashboard) return;
      // After the frame: the notification can arrive mid-build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _show(ShellTabController.dashboard);
        if (_controller.hasClients) {
          _controller.jumpToPage(ShellTabController.dashboard);
        }
      });
    });
  }

  /// Back closes a page open beside the tabs first, then leaves a selection and
  /// the Calendar zoom, then returns to the Dashboard.
  void _back() {
    if (_openPanel case final NavigatorState panel) {
      panel.maybePop();
      return;
    }
    final FeedSelectionController selection = ref.read(
      feedSelectionProvider.notifier,
    );
    if (ref.read(feedSelectionProvider).isActive) {
      selection.clear();
      return;
    }
    if (_index == ShellTabController.calendar &&
        ref.read(calendarViewProvider.notifier).back()) {
      return;
    }
    if (_index != ShellTabController.dashboard) {
      _goTo(ShellTabController.dashboard);
    }
  }

  Future<void> _showDay(CalendarDate day) async {
    if (_mode == ShellMode.columns) {
      // The Calendar may be covered by a page, or collapsed.
      final NavigatorState? column = _calendarRoutes.navigator;
      if (column != null && !await DetailHost.close(column)) return;
      if (!mounted) return;
      if (ref.read(columnsLayoutProvider).calendarCollapsed) {
        await ref.read(columnsLayoutProvider.notifier).toggleCalendar();
      }
      if (!mounted) return;
    }
    ref.read(selectedDateProvider.notifier).select(day);
    ref.read(calendarViewProvider.notifier).select(CalendarView.day);
    _goTo(ShellTabController.calendar);
  }

  @override
  Widget build(BuildContext context) {
    _resetOnSpaceChange();
    // Keeps the daily Drive snapshot and update check running while the
    // shell is up.
    if (driveSupported) ref.watch(driveProvider);
    ref.watch(updateProvider);
    ref.listen(syncProvider.select((SyncState s) => s.unlinked), (
      bool? was,
      bool now,
    ) {
      if (now && was == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('devices.wasUnlinked')),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    });
    ref.listen(activityProvider, (List<Activity>? _, List<Activity> batch) {
      showActivity(context, ref, batch, onShow: _showDay);
    });
    ref.listen(releasedPinsProvider, (List<String>? _, List<String> titles) {
      ScaffoldMessenger.of(context).say(
        titles.length == 1
            ? tr(
                'period.pinReleased',
                namedArgs: <String, String>{'title': titles.single},
              )
            : plural('period.pinsReleased', titles.length),
      );
    });
    ref.listen(retentionNoticeProvider, (
      List<RetentionNotice>? _,
      List<RetentionNotice> notices,
    ) {
      for (final RetentionNotice n in notices) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'members.retentionNotice',
                namedArgs: <String, String>{
                  'name': n.name ?? tr('members.noName'),
                  'space': n.spaceTitle,
                },
              ),
            ),
            duration: const Duration(seconds: 10),
            persist: false,
            action: SnackBarAction(
              label: tr('members.title'),
              onPressed: () =>
                  pushPage<void>(context, MembersPage(spaceId: n.spaceId)),
            ),
          ),
        );
      }
    });
    final int index = ref.watch(shellTabProvider);
    final bool selecting = ref.watch(feedSelectionProvider).isActive;
    final bool wide = isWide(context);
    final bool sideways = isSideways(context);
    final ShellMode mode = !wide
        ? ShellMode.phone
        : ref.watch(threeColumnsProvider) &&
              MediaQuery.sizeOf(context).width >= columnsBreakpoint
        ? ShellMode.columns
        : ShellMode.sidebar;
    _mode = mode;
    final double sidebarWidth = ref.watch(compactSidebarProvider)
        ? Sidebar.compactWidth
        : Sidebar.width;
    _fitsBothPanels =
        MediaQuery.sizeOf(context).width - sidebarWidth >=
        2 * _panelWidth + _minPageWidth;
    _keepPage(index);
    _calendarRoutes.other = mode == ShellMode.columns
        ? _dashboardRoutes
        : _spacesRoutes;
    final String here = tr(shellTabs[index].$3);
    final Widget pages = PageView(
      key: _pages,
      controller: _controller,
      physics: const NeverScrollableScrollPhysics(),
      children: <Widget>[
        for (final (int i, Widget page) in const <Widget>[
          DashboardPage(),
          FeedPage(),
          CalendarPage(),
        ].indexed)
          _KeepAlive(
            child: ExcludeFocus(excluding: i != index, child: page),
          ),
      ],
    );
    // A side panel over [child] with a navigator of its own.
    Widget panel({
      required GlobalKey inside,
      required Widget root,
      required ColumnRoutes routes,
      required Widget child,
      Key? key,
      bool start = false,
    }) => DetailHost(
      key: key,
      root: root,
      observers: <NavigatorObserver>[routes],
      builder: (BuildContext _, Widget navigator, {required bool open}) =>
          ListenableBuilder(
            listenable: _openPages,
            builder: (BuildContext _, Widget? _) => SidePanel(
              key: inside,
              start: start,
              panel: ColumnHome(label: here, routes: routes, child: navigator),
              open: open && !_isCovered(routes),
              width: _panelWidth,
              child: child,
            ),
          ),
    );
    _keys = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
          openPaymentForm(_inside.currentContext ?? context),
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
        ref.read(feedFilterOpenProvider.notifier).set(open: true);
        if (mode != ShellMode.columns && index != ShellTabController.feed) {
          _goTo(ShellTabController.feed);
        }
      },
    };
    return CallbackShortcuts(
      bindings: _keys,
      // Keeps a focus inside the shell, so its shortcuts hear the keys.
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: ListenableBuilder(
          listenable: _openPages,
          builder: (BuildContext _, Widget? child) => PopScope(
            canPop:
                index == ShellTabController.dashboard &&
                !selecting &&
                _openPanel == null,
            onPopInvokedWithResult: (bool didPop, Object? _) {
              if (!didPop) _back();
            },
            child: child!,
          ),
          child: Scaffold(
            backgroundColor: context.sage.surface,
            body: ShellLayout(
              mode: mode,
              child: switch (mode) {
                ShellMode.phone when sideways => Row(
                  children: <Widget>[
                    FocusTraversalGroup(
                      child: _TabRail(index: index, onSelect: _goTo),
                    ),
                    Expanded(
                      // The rail keeps clear of the left edge itself.
                      child: MediaQuery.removePadding(
                        context: context,
                        removeLeft: true,
                        child: SafeArea(
                          top: false,
                          bottom: false,
                          child: pages,
                        ),
                      ),
                    ),
                  ],
                ),
                ShellMode.phone => pages,
                ShellMode.sidebar => Column(
                  children: <Widget>[
                    ColumnsBar(
                      onOpen: _openInPanel,
                      onSpaces: () {
                        if (_closed(_spacesRoutes, const SpacesPage())) return;
                        DetailHost.push(
                          _spacesInside.currentContext ?? context,
                          _route(const SpacesPage()),
                        );
                      },
                      toggles: false,
                    ),
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          Sidebar(index: index, onSelect: _goTo),
                          VerticalDivider(
                            width: 1,
                            color: context.sage.hairline,
                          ),
                          Expanded(
                            child: panel(
                              inside: _spacesInside,
                              root: const SizedBox.shrink(),
                              routes: _spacesRoutes,
                              start: true,
                              child: panel(
                                key: _host,
                                inside: _inside,
                                root: const CalendarPage(),
                                routes: _calendarRoutes,
                                child: pages,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                ShellMode.columns => _columns(context),
              },
            ),
            bottomNavigationBar: wide || sideways
                ? null
                : FocusTraversalGroup(
                    // A swipe up opens the Spaces switcher.
                    child: GestureDetector(
                      onVerticalDragEnd: (DragEndDetails d) {
                        if ((d.primaryVelocity ?? 0) < -300) {
                          showSpaceSwitcher(context);
                        }
                      },
                      child: NavigationBar(
                        selectedIndex: index,
                        onDestinationSelected: _goTo,
                        destinations: <NavigationDestination>[
                          for (final (
                                IconData icon,
                                IconData selected,
                                String name,
                              )
                              in shellTabs)
                            NavigationDestination(
                              icon: Icon(icon),
                              selectedIcon: Icon(selected),
                              label: tr(name),
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The tabs of a phone held sideways, where a bottom bar would take a fifth of
/// the height.
class _TabRail extends StatelessWidget {
  const _TabRail({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    // As NavigationBar limits its labels.
    maxScaleFactor: 1.3,
    child: NavigationRail(
      selectedIndex: index,
      onDestinationSelected: onSelect,
      labelType: NavigationRailLabelType.all,
      groupAlignment: 0,
      scrollable: true,
      destinations: <NavigationRailDestination>[
        for (final (IconData icon, IconData selected, String name) in shellTabs)
          NavigationRailDestination(
            icon: Icon(icon),
            selectedIcon: Icon(selected),
            label: Text(tr(name)),
          ),
      ],
    ),
  );
}

/// Keeps a tab alive while another is shown.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin<_KeepAlive> {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// A collapsed column: its name, read upwards; a click expands it.
class _Rail extends StatelessWidget {
  const _Rail({required this.tab, required this.onTap});

  final int tab;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final (IconData icon, _, String name) = shellTabs[tab];
    return Material(
      color: sage.canvas,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 44,
          child: Column(
            children: <Widget>[
              const SizedBox(height: SageSpace.md),
              Icon(icon, size: 20, color: sage.inkSecondary),
              const SizedBox(height: SageSpace.md),
              RotatedBox(
                quarterTurns: 3,
                child: Text(
                  tr(name),
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: sage.inkSecondary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart' show HapticFeedback, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/calendar_repository.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/calendar/calendar_cell.dart';
import 'package:sielto/features/calendar/calendar_data.dart';
import 'package:sielto/features/calendar/calendar_legend.dart';
import 'package:sielto/features/calendar/calendar_picker.dart';
import 'package:sielto/features/calendar/calendar_scope.dart';
import 'package:sielto/features/calendar/day_marks.dart';
import 'package:sielto/features/calendar/day_view.dart';
import 'package:sielto/features/calendar/month_view.dart';
import 'package:sielto/features/calendar/week_categories.dart';
import 'package:sielto/features/calendar/week_view.dart';
import 'package:sielto/features/calendar/year_view.dart';
import 'package:sielto/features/feed/feed_menu.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/feed_selection.dart';
import 'package:sielto/features/feed/record_actions.dart';
import 'package:sielto/features/feed/record_deletion.dart';
import 'package:sielto/features/periods/freeze_providers.dart';
import 'package:sielto/features/shell/app_header.dart';
import 'package:sielto/features/shell/shell_tab.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Day, Week, Month and Year over one [selectedDateProvider].
class CalendarPage extends ConsumerWidget {
  const CalendarPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Space space = ref.space;
    final bool wide = ShellLayout.of(context) != ShellMode.phone;
    final CalendarView chosen = ref.watch(calendarViewProvider);
    final CalendarView view = wide && chosen == CalendarView.day
        ? CalendarView.month
        : chosen;
    final CalendarDate selected = ref.watch(selectedDateProvider);
    final CalendarDate today = ref.watch(spaceClockProvider).today();
    final DateLabels dates = context.dates;
    final MoneyFormat money = context.moneyIn(space.currencyCode);

    final bool atBottom = controlsAtBottom(
      context,
      ref,
      ControlsScreen.calendar,
    );
    final String todayTooltip = _tooltip(
      tr('feed.today'),
      'today',
      hasKeys: wide,
    );
    void showToday() => ref.read(selectedDateProvider.notifier).select(today);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        // Wide enough, one toolbar row: today and the month left, views
        // right. Otherwise today sits in the header.
        final bool oneRow =
            wide && box.maxWidth - SageSpace.gutter * 2 >= _oneRowWidth;
        // A low screen keeps its height for the days.
        final bool sideBySide =
            isLow(context) && box.maxWidth >= _sideBySideWidth;
        final Widget navigator = _DateNavigator(
          view: view,
          selected: selected,
          today: today,
          dates: dates,
          money: money,
          wide: wide,
          daysShowBalance:
              view == CalendarView.month &&
              MonthView.showsBalance(
                _Body.gridWidth(
                  box.maxWidth - 2 * SageSpace.gutter,
                  hasPane: wide,
                ),
              ),
        );
        final Widget controls = Padding(
          padding: const EdgeInsets.symmetric(horizontal: SageSpace.gutter),
          child: oneRow
              ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: _Body.wideWidth,
                    ),
                    child: Row(
                      children: <Widget>[
                        Tooltip(
                          message: todayTooltip,
                          excludeFromSemantics: true,
                          child: OutlinedButton(
                            onPressed: showToday,
                            child: Text(tr('feed.today')),
                          ),
                        ),
                        const SizedBox(width: SageSpace.sm),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 400),
                              child: navigator,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: _Body.paneWidth,
                          child: _ViewSwitcher(view: view, wide: wide),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: sideBySide
                      ? <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(child: navigator),
                              const SizedBox(width: SageSpace.sm),
                              Expanded(
                                child: _ViewSwitcher(view: view, wide: wide),
                              ),
                            ],
                          ),
                        ]
                      : <Widget>[
                          _ViewSwitcher(view: view, wide: wide),
                          const SizedBox(height: SageSpace.sm),
                          navigator,
                        ],
                ),
        );
        return Scaffold(
          backgroundColor: context.sage.surface,
          appBar: AppHeader(
            title: tr('nav.calendar'),
            trailing: oneRow
                ? null
                : <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(right: SageSpace.sm),
                      child: SoftIconButton(
                        size: 44,
                        icon: Icons.today_outlined,
                        tooltip: todayTooltip,
                        onTap: showToday,
                      ),
                    ),
                  ],
          ),
          floatingActionButton: view == CalendarView.day && !wide
              // Only the Day view has a FAB; other views add through a long press.
              ? FloatingActionButton(
                  tooltip: tr('common.add'),
                  backgroundColor: context.sage.accent,
                  foregroundColor: context.sage.accentOn,
                  shape: const CircleBorder(),
                  onPressed: () => showDayMenu(context, ref, date: selected),
                  child: const Icon(Icons.add),
                )
              : null,
          bottomNavigationBar: atBottom
              ? SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(top: SageSpace.sm),
                    child: controls,
                  ),
                )
              : null,
          body: FocusTraversalGroup(
            child: SafeArea(
              top: false,
              child: Column(
                children: <Widget>[
                  if (!atBottom) ...<Widget>[
                    controls,
                    const SizedBox(height: SageSpace.sm),
                  ],
                  // No freeze banner: the Calendar is not bound to one period.
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: SageSpace.gutter,
                      ),
                      child: _Keys(
                        view: view,
                        enabled: wide,
                        child: _Swipe(
                          view: view,
                          enabled: !desktopInput,
                          child: _Body(
                            view: view,
                            selected: selected,
                            today: today,
                            money: money,
                            dates: dates,
                            wide: wide,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static const double _oneRowWidth = 860;

  /// Beside the tabs of a phone 800 wide, with a camera cutout and larger text.
  static const double _sideBySideWidth = 600;
}

/// [label] with its key's name from `shortcut.[key]`. The narrow layout has no
/// Calendar keys.
String _tooltip(String label, String key, {required bool hasKeys}) =>
    hasKeys ? withShortcut(label, tr('shortcut.$key')) : label;

/// A horizontal swipe steps the view, like the arrows. Off in the Day view,
/// whose rows swipe themselves.
class _Swipe extends ConsumerWidget {
  const _Swipe({
    required this.view,
    required this.enabled,
    required this.child,
  });

  final CalendarView view;
  final bool enabled;
  final Widget child;

  static const double _velocityThreshold = 200;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (view == CalendarView.day || !enabled) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (DragEndDetails details) {
        final double? velocity = details.primaryVelocity;
        if (velocity == null || velocity.abs() < _velocityThreshold) return;
        HapticFeedback.lightImpact();
        ref
            .read(selectedDateProvider.notifier)
            .step(view, velocity > 0 ? -1 : 1);
      },
      child: child,
    );
  }
}

class _ViewSwitcher extends ConsumerWidget {
  const _ViewSwitcher({required this.view, required this.wide});

  final CalendarView view;

  /// No Day view: the day has a pane.
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      SegmentedChoice<CalendarView>(
        values: wide
            ? const <CalendarView>[
                CalendarView.week,
                CalendarView.month,
                CalendarView.year,
              ]
            : CalendarView.values,
        selected: view,
        labelOf: (CalendarView v) => tr('calendar.view.${v.name}'),
        tooltipOf: wide && desktopInput
            ? (CalendarView v) =>
                  _tooltip(tr('calendar.view.${v.name}'), v.name, hasKeys: true)
            : null,
        onChanged: (CalendarView v) =>
            ref.read(calendarViewProvider.notifier).select(v),
      );
}

/// Arrows step the view; tapping the label opens a picker.
class _DateNavigator extends ConsumerWidget {
  const _DateNavigator({
    required this.view,
    required this.selected,
    required this.today,
    required this.dates,
    required this.money,
    required this.wide,
    required this.daysShowBalance,
  });

  final CalendarView view;
  final CalendarDate selected;
  final CalendarDate today;
  final DateLabels dates;
  final MoneyFormat money;
  final bool wide;

  /// See [MonthView.showsBalance].
  final bool daysShowBalance;

  /// Fixed width, so the label does not shift when an arrow hides.
  static const double _slot = 48;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SageColors sage = context.sage;
    final CalendarViewController views = ref.read(
      calendarViewProvider.notifier,
    );
    // A wide window shows the month for the Day view too.
    final bool backStaysHere =
        wide && ref.watch(calendarViewProvider) == CalendarView.day;
    void step(int by) => ref.read(selectedDateProvider.notifier).step(view, by);

    return Row(
      children: <Widget>[
        SizedBox(
          width: _slot,
          child: views.canGoBack() && !backStaysHere
              ? IconButton(
                  onPressed: views.back,
                  icon: const Icon(Icons.arrow_back),
                  tooltip: tr('calendar.back'),
                )
              : null,
        ),
        IconButton(
          onPressed: () => step(-1),
          icon: const Icon(Icons.chevron_left),
          color: sage.accentStrong,
          tooltip: _tooltip(tr('calendar.previous'), 'previous', hasKeys: wide),
        ),
        Expanded(
          child: Semantics(
            button: true,
            child: InkWell(
              onTap: () => _pick(context, ref),
              borderRadius: BorderRadius.circular(SageRadius.chip),
              child: Container(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimension,
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: SageSpace.sm,
                  vertical: SageSpace.xs,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    spacing: SageSpace.xs,
                    children: <Widget>[
                      Text(
                        _label(),
                        maxLines: 1,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Icon(Icons.expand_more, size: 16, color: sage.inkLabel),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          onPressed: () => step(1),
          icon: const Icon(Icons.chevron_right),
          color: sage.accentStrong,
          tooltip: _tooltip(tr('calendar.next'), 'next', hasKeys: wide),
        ),
        SizedBox(
          width: _slot,
          child: view == CalendarView.month || view == CalendarView.week
              ? Builder(
                  builder: (BuildContext button) => IconButton(
                    onPressed: () => showCalendarLegend(
                      button,
                      mode: ref.read(currentSpaceProvider)!.budgetMode,
                      money: money,
                      figures: view == CalendarView.week
                          ? LegendFigures.signed
                          : daysShowBalance
                          ? LegendFigures.balance
                          : LegendFigures.gainSigned,
                      hasDayView: !wide,
                      loadThreshold: ref
                          .read(dayMarksProvider(view))
                          .value
                          ?.threshold,
                    ),
                    icon: const Icon(Icons.info_outline),
                    color: sage.inkLabel,
                    tooltip: tr('calendar.legend.title'),
                  ),
                )
              : null,
        ),
      ],
    );
  }

  String _label() {
    final ({CalendarDate from, CalendarDate to}) range = rangeOf(
      view,
      selected,
    );
    return switch (view) {
      CalendarView.day => dates.weekdayAndDate(selected, reference: today),
      CalendarView.week => dates.range(range.from, range.to, reference: today),
      CalendarView.month => dates.monthYear(selected),
      CalendarView.year => selected.year.toString(),
    };
  }

  /// Jumps at the grain of the current view.
  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final CalendarDate? picked = await pickCalendarDate(
      context,
      view: view,
      selected: selected,
      today: today,
    );
    if (picked == null) return;
    ref.read(selectedDateProvider.notifier).select(picked);
  }
}

class _Body extends ConsumerWidget {
  const _Body({
    required this.view,
    required this.selected,
    required this.today,
    required this.money,
    required this.dates,
    required this.wide,
  });

  final CalendarView view;
  final CalendarDate selected;
  final CalendarDate today;
  final MoneyFormat money;
  final DateLabels dates;
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _StepSlide(
    view: view,
    anchor: rangeOf(view, selected).from,
    child: _content(context, ref),
  );

  Widget _content(BuildContext context, WidgetRef ref) {
    if (view == CalendarView.day) {
      return _DayBody(day: selected, today: today, money: money);
    }
    // Loading keeps the grid on screen; a failed read must not look like days
    // without entries.
    final AsyncValue<Map<CalendarDate, DayTotals>> read = ref.watch(
      view == CalendarView.year
          ? monthlyTotalsProvider
          : dailyTotalsProvider(view),
    );
    if (read.hasError) return EmptyState(message: tr('common.loadFailed'));
    final Map<CalendarDate, DayTotals> totals =
        read.value ?? const <CalendarDate, DayTotals>{};
    if (view == CalendarView.year) {
      return YearView(
        year: selected.year,
        totals: totals,
        today: today,
        selected: selected,
        money: money,
        dates: dates,
        onOpenMonth: (CalendarDate month) {
          ref.read(selectedDateProvider.notifier).select(month);
          ref.read(calendarViewProvider.notifier).open(CalendarView.month);
        },
      );
    }

    final DayMarks marks =
        ref.watch(dayMarksProvider(view)).value ?? DayMarks.empty;

    void openDay(CalendarDate date) {
      ref.read(selectedDateProvider.notifier).select(date);
      if (!wide) ref.read(calendarViewProvider.notifier).open(CalendarView.day);
    }

    void holdDay(CalendarDate date) => showDayMenu(context, ref, date: date);

    final Widget days = view == CalendarView.week
        ? WeekView(
            week: selected.startOfWeek,
            selected: selected,
            totals: totals,
            marks: marks,
            categories:
                ref.watch(weekCategoriesProvider).value ??
                const <CalendarDate, List<Category>>{},
            today: today,
            money: money,
            dates: dates,
            onOpenDay: openDay,
            onHoldDay: holdDay,
          )
        : MonthView(
            month: selected,
            selected: selected,
            totals: totals,
            marks: marks,
            today: today,
            money: money,
            dates: dates,
            onOpenDay: openDay,
            onHoldDay: holdDay,
          );
    // Tab goes to the days before the pane beside them.
    final Widget grid = FocusTraversalGroup(child: days);
    if (!wide) {
      if (view == CalendarView.week) return grid;
      return LayoutBuilder(
        builder: (BuildContext context, BoxConstraints box) =>
            SingleChildScrollView(
              child: SizedBox(
                height: math.max(box.maxHeight, MonthView.minHeight(context)),
                child: grid,
              ),
            ),
      );
    }
    final Widget pane = _DayPane(
      day: selected,
      today: today,
      money: money,
      dates: dates,
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) =>
          box.maxWidth >= _sideBySide
          ? Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: _maxGridWidth),
                    child: SizedBox(
                      height: math.min(box.maxHeight, 620),
                      child: grid,
                    ),
                  ),
                ),
                const SizedBox(width: SageSpace.lg),
                SizedBox(
                  width: paneWidth,
                  height: math.min(box.maxHeight, 620),
                  child: _OwnWheel(child: pane),
                ),
              ],
            )
          : _stacked(context, box, grid, pane, week: view == CalendarView.week),
    );
  }

  /// The grid over the day. With large text in a short window there is no
  /// room for both, and they scroll together, the day a full screen tall.
  static Widget _stacked(
    BuildContext context,
    BoxConstraints box,
    Widget grid,
    Widget pane, {
    required bool week,
  }) {
    final double gridHeight = math.max(
      week
          ? math.min(
              WeekView.naturalHeight(context),
              box.maxHeight - SageSpace.md - _paneMin,
            )
          : math.min(box.maxHeight * 0.55, 420),
      MonthView.minHeight(context),
    );
    if (gridHeight + SageSpace.md + _paneMin <= box.maxHeight) {
      return Column(
        children: <Widget>[
          SizedBox(height: gridHeight, child: grid),
          const SizedBox(height: SageSpace.md),
          Expanded(child: _OwnWheel(child: pane)),
        ],
      );
    }
    return _OwnWheel(
      child: ListView(
        children: <Widget>[
          SizedBox(height: gridHeight, child: grid),
          const SizedBox(height: SageSpace.md),
          SizedBox(height: box.maxHeight, child: pane),
        ],
      ),
    );
  }

  static const double _paneMin = 200;

  static const double _sideBySide = 720;

  static const double _maxGridWidth = 760;

  /// The day pane beside the grid, and the view switcher above it.
  static const double paneWidth = 360;

  /// The grid, the gap and the day pane side by side.
  static const double wideWidth = _maxGridWidth + SageSpace.lg + paneWidth;

  /// Width of the days in a body this [width], beside the day pane when it has
  /// one and there is room.
  static double gridWidth(double width, {required bool hasPane}) =>
      hasPane && width >= _sideBySide
      ? math.min(_maxGridWidth, width - SageSpace.lg - paneWidth)
      : width;
}

/// Keeps the wheel for the lists in [child], also at their ends, where the
/// Calendar would step.
class _OwnWheel extends StatelessWidget {
  const _OwnWheel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (PointerSignalEvent event) => GestureBinding
        .instance
        .pointerSignalResolver
        .register(event, (PointerSignalEvent _) {}),
    child: child,
  );
}

/// The selected day beside or under the month, with an add button.
class _DayPane extends ConsumerWidget {
  const _DayPane({
    required this.day,
    required this.today,
    required this.money,
    required this.dates,
  });

  final CalendarDate day;
  final CalendarDate today;
  final MoneyFormat money;
  final DateLabels dates;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      LayoutBuilder(
        builder: (BuildContext _, BoxConstraints box) {
          void add() => showDayMenu(context, ref, date: day);
          return Row(
            children: <Widget>[
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    dates.weekdayAndDate(day, reference: today),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
              // With large text a labelled button leaves the date no width.
              if (box.maxWidth < 300 * textGrowth(context))
                IconButton(
                  onPressed: add,
                  icon: const Icon(Icons.add, size: 18),
                  tooltip: tr('common.add'),
                )
              else
                TextButton.icon(
                  onPressed: add,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('common.add')),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: SageSpace.sm),
      Expanded(
        child: _DayBody(day: day, today: today, money: money),
      ),
    ],
  );
}

/// Desktop keys: arrows move the day, or the month in the Year view, PageUp and
/// PageDown step the view, T goes to today, W, M and Y switch views, the menu
/// keys open the selected day's menu. The wheel steps the view too, unless a
/// list under the pointer takes it.
class _Keys extends ConsumerStatefulWidget {
  const _Keys({required this.view, required this.enabled, required this.child});

  final CalendarView view;
  final bool enabled;
  final Widget child;

  @override
  ConsumerState<_Keys> createState() => _KeysState();
}

class _KeysState extends ConsumerState<_Keys> {
  final FocusNode _focus = FocusNode(
    debugLabel: 'calendar',
    skipTraversal: true,
  );
  Duration? _lastWheel;

  @override
  void initState() {
    super.initState();
    if (ref.read(shellTabProvider) == ShellTabController.calendar) _claim();
  }

  // Opening the Calendar from the sidebar leaves focus there.
  void _claim() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && widget.enabled) _focus.requestFocus();
  });

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _step(int by) =>
      ref.read(selectedDateProvider.notifier).step(widget.view, by);

  void _moveAside(int by) {
    final CalendarDate date = ref.read(selectedDateProvider);
    ref
        .read(selectedDateProvider.notifier)
        .select(
          widget.view == CalendarView.year
              ? date.addMonths(by)
              : date.addDays(by),
        );
  }

  void _moveRow(int by) => _moveAside(
    by *
        (widget.view == CalendarView.year
            ? YearView.monthsPerRow(context.size!.width)
            : 7),
  );

  void _openDayMenu() {
    final Offset? at = selectedDayCenter(context);
    if (at == null) return;
    showDayMenu(context, ref, date: ref.read(selectedDateProvider), at: at);
  }

  void _show(CalendarView view) =>
      ref.read(calendarViewProvider.notifier).select(view);

  /// Keeps the chosen day or month in view after it moved, and the keyboard
  /// focus on it when a cell has the focus.
  void _follow() {
    final bool cellHadFocus = _focus.hasFocus && isGridCellFocused();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) revealChosenCell(context, focus: cellHadFocus);
    });
  }

  // A trackpad sends a burst per swipe: one step per burst.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    // A list under the pointer registers first and wins.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      // The time of the event, which a correction of the clock does not move.
      final Duration? last = _lastWheel;
      if (last != null &&
          (event.timeStamp - last).abs() < const Duration(milliseconds: 350)) {
        return;
      }
      _lastWheel = event.timeStamp;
      _step(event.scrollDelta.dy > 0 ? 1 : -1);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    ref.listen(shellTabProvider, (int? _, int tab) {
      if (tab == ShellTabController.calendar) _claim();
    });
    ref
      ..listen(
        selectedDateProvider,
        (CalendarDate? _, CalendarDate _) => _follow(),
      )
      ..listen(
        calendarViewProvider,
        (CalendarView? _, CalendarView _) => _follow(),
      );
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _moveAside(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _moveAside(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _moveRow(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _moveRow(1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _step(-1),
        const SingleActivator(LogicalKeyboardKey.pageDown): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.keyT): () => ref
            .read(selectedDateProvider.notifier)
            .select(ref.read(spaceClockProvider).today()),
        const SingleActivator(LogicalKeyboardKey.keyW): () =>
            _show(CalendarView.week),
        const SingleActivator(LogicalKeyboardKey.keyM): () =>
            _show(CalendarView.month),
        const SingleActivator(LogicalKeyboardKey.keyY): () =>
            _show(CalendarView.year),
        ...menuKeys(_openDayMenu),
      },
      child: Focus(
        focusNode: _focus,
        child: Listener(
          onPointerDown: (PointerDownEvent _) => _focus.requestFocus(),
          onPointerSignal: _wheel,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Slides the view sideways on a step, in the direction of travel; fades on a
/// change of view. Wraps the views so the outgoing one keeps its own data.
class _StepSlide extends StatefulWidget {
  const _StepSlide({
    required this.view,
    required this.anchor,
    required this.child,
  });

  final CalendarView view;

  /// First day of the range on screen.
  final CalendarDate anchor;
  final Widget child;

  @override
  State<_StepSlide> createState() => _StepSlideState();
}

class _StepSlideState extends State<_StepSlide> {
  /// 1 forward, -1 back, 0 for a change of view.
  int _direction = 0;

  @override
  void didUpdateWidget(_StepSlide old) {
    super.didUpdateWidget(old);
    if (widget.view != old.view) {
      _direction = 0;
    } else if (widget.anchor != old.anchor) {
      _direction = widget.anchor.isAfter(old.anchor) ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Key current = ValueKey<String>(
      '${widget.view.name}:${widget.anchor.toIso()}',
    );
    return ClipRect(
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (Widget? child, List<Widget> previous) => Stack(
          alignment: Alignment.topCenter,
          children: <Widget>[...previous, ?child],
        ),
        // Rebuilt each time, so the outgoing child also uses the latest direction.
        transitionBuilder: (Widget child, Animation<double> animation) {
          if (_direction == 0) {
            return FadeTransition(opacity: animation, child: child);
          }
          final double side = child.key == current
              ? _direction.toDouble()
              : -_direction.toDouble();
          return SlideTransition(
            position: Tween<Offset>(
              begin: Offset(side, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          );
        },
        child: KeyedSubtree(key: current, child: widget.child),
      ),
    );
  }
}

/// Day view actions; same behaviour as the Feed.
class _DayBody extends ConsumerWidget {
  const _DayBody({required this.day, required this.today, required this.money});

  final CalendarDate day;
  final CalendarDate today;
  final MoneyFormat money;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncBody<DayRecords>(
    ref.watch(dayRecordsProvider(day)),
    builder: (DayRecords records) => DayView(
      day: day,
      records: records,
      today: today,
      categories:
          ref.watch(categoryIndexProvider).value ?? const <String, Category>{},
      density: ref.watch(feedDensityProvider),
      money: money,
      isFrozen: ref.watch(freezeLookupProvider).isFrozen,
      dayOff: ref.watch(
        dayOffNamesProvider((day: day, language: context.locale.languageCode)),
      ),
      deadline: ref.watch(dayDeadlineProvider(day)),
      onEdit: (FeedRecord r) => editRecord(context, r),
      onTogglePaid: (FeedRecord r) => togglePaid(context, ref, r),
      onDelete: (FeedRecord r) => deleteRecord(context, ref, r),
      onHoldRecord: (FeedRecord r) => showRecordMenu(context, ref, record: r),
    ),
  );
}

/// Long-press on a day, its pane's Add and the Day view's FAB: the + button's
/// actions on that day. A desktop menu opens at [at] when given.
Future<void> showDayMenu(
  BuildContext context,
  WidgetRef ref, {
  required CalendarDate date,
  Offset? at,
}) => showQuickAddMenu(
  context,
  ref,
  date: date,
  title: context.dates.weekdayAndDate(date),
  askDate: false,
  at: at,
);

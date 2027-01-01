import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart' show HapticFeedback, HardwareKeyboard;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/bulk_button.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/balance_sheet.dart';
import 'package:sielto/features/dashboard/period_selector.dart';
import 'package:sielto/features/feed/feed_columns.dart';
import 'package:sielto/features/feed/feed_filter.dart';
import 'package:sielto/features/feed/feed_menu.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/feed_reorder.dart';
import 'package:sielto/features/feed/feed_row.dart';
import 'package:sielto/features/feed/feed_scroll.dart';
import 'package:sielto/features/feed/feed_selection.dart';
import 'package:sielto/features/feed/feed_source.dart';
import 'package:sielto/features/feed/feed_window.dart';
import 'package:sielto/features/feed/record_actions.dart';
import 'package:sielto/features/feed/record_deletion.dart';
import 'package:sielto/features/feed/record_writes.dart';
import 'package:sielto/features/overdue/overdue.dart';
import 'package:sielto/features/periods/freeze_providers.dart';
import 'package:sielto/features/periods/freeze_ui.dart';
import 'package:sielto/features/periods/period_providers.dart';
import 'package:sielto/features/shell/app_header.dart';
import 'package:sielto/features/space/period_ledger.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Chronological list of payments and incomes.
class FeedPage extends ConsumerStatefulWidget {
  const FeedPage({super.key});

  @override
  ConsumerState<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends ConsumerState<FeedPage> {
  final FeedScroll _scroll = FeedScroll();

  /// The last built list, for the scroll listener and the arrows.
  FeedExtents _extents = FeedExtents.empty;

  List<FeedRecord> _records = const <FeedRecord>[];

  bool _edgeCheckQueued = false;

  /// Order just dropped, shown until the query reads it back.
  Map<String, int>? _dropped;

  /// True from widening the window until the wider list is built.
  bool _extending = false;

  /// Top item before older rows were added above, to keep the view in place.
  FeedItem? _keptTop;

  /// The Space the list was last placed in: its period, or today. Null while
  /// a search shows other rows.
  String? _placedIn;

  /// The period chosen by scrolling, which the list already shows.
  String? _scrolledTo;

  /// The [feedGrowth] behind the current offsets.
  double? _grow;

  @override
  void initState() {
    super.initState();
    _scroll.controller.addListener(_extendOnEdge);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Checks the edges after layout: a list that fits never scrolls.
  void _queueEdgeCheck() {
    if (_edgeCheckQueued) return;
    _edgeCheckQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _edgeCheckQueued = false;
      if (mounted) _extendOnEdge();
    });
  }

  /// Widens the window at either end and, while the user scrolls, syncs the
  /// selected period.
  void _extendOnEdge() {
    if (!_scroll.hasClients) {
      _scroll.figuresOut.value = 0;
      _extendWhenEmpty();
      return;
    }
    _scroll.refitFigures();
    final ScrollPosition position = _scroll.position;
    if (position.userScrollDirection != ScrollDirection.idle) {
      _syncPeriodToScroll();
    }
    if (_scroll.isAnimating) {
      _queueEdgeCheck();
      return;
    }
    if (_extending) return;
    // Two screens ahead, so rows are in place before they come into view.
    final double margin = math.max(400, position.viewportDimension * 2);
    final FeedWindow window = ref.read(feedWindowProvider);
    if (position.pixels <= position.minScrollExtent + margin &&
        _anyRecord((CalendarDate d) => d.isBefore(window.from))) {
      _extendBackwards();
    } else if (position.pixels >= position.maxScrollExtent - margin) {
      if (_anyRecord((CalendarDate d) => d.isAfter(window.to))) {
        _extendForwards();
      }
      reachPast(ref, window.to);
    }
  }

  void _extendBackwards() {
    _extending = true;
    _keptTop = _extents.items.firstOrNull;
    ref.read(feedWindowProvider.notifier).extendBackwards();
  }

  void _extendForwards() {
    _extending = true;
    ref.read(feedWindowProvider.notifier).extendForwards();
  }

  /// An empty list has no edge to scroll to, so it widens by itself while
  /// entries lie outside the window.
  void _extendWhenEmpty() {
    if (_extending || _extents.items.isNotEmpty) return;
    final FeedWindow window = ref.read(feedWindowProvider);
    if (_anyRecord((CalendarDate d) => d.isBefore(window.from))) {
      _extendBackwards();
    } else if (_anyRecord((CalendarDate d) => d.isAfter(window.to))) {
      _extendForwards();
    }
  }

  bool _anyRecord(bool Function(CalendarDate) test) =>
      (ref.read(spacePaymentsProvider).value ?? const <Payment>[]).any(
        (Payment p) => test(p.dueDate),
      ) ||
      (ref.read(spaceIncomesProvider).value ?? const <Income>[]).any(
        (Income i) => test(i.expectedDate),
      );

  void _afterExtend() {
    _extending = false;
    final FeedItem? kept = _keptTop;
    _keptTop = null;
    if (kept == null) return;
    if (_extents.startOf(kept) case final double added) {
      _scroll.keepPlace(added);
    }
  }

  /// Room under the last row so the last period can reach the top.
  double _bottomSlack(double viewport, bool byPeriod) {
    const double floor = 96;
    final BudgetPeriod? last = ref.read(incomePeriodsProvider).lastOrNull;
    if (!byPeriod || last == null) return floor;
    final double? start = _extents.startOfDay(last.startDate);
    if (start == null) return floor;
    return math.max(floor, viewport - (_extents.total - start));
  }

  @override
  Widget build(BuildContext context) {
    final Space space = ref.space;
    final AsyncValue<Map<String, Category>> categories = ref.watch(
      categoryIndexProvider,
    );
    final bool table = ShellLayout.of(context) != ShellMode.phone;
    // The table has one row height.
    final FeedDensity density = table
        ? FeedDensity.compact
        : ref.watch(feedDensityProvider);
    final MoneyFormat money = context.moneyIn(space.currencyCode);
    final DateLabels dates = context.dates;

    final FeedSource? source = ref.watch(feedSourceProvider);
    if (source == null) {
      return Scaffold(
        backgroundColor: context.sage.surface,
        appBar: AppHeader(title: tr('nav.feed')),
        body: const Center(child: LeafLoader()),
      );
    }

    final FeedFilter filter = ref.watch(feedFilterProvider);
    final FeedSelection selection = ref.watch(feedSelectionProvider);
    _records = _withDropped(source.records);
    final List<FeedRecord> chosen = _selected(selection.ids, filter);
    final List<FeedItem> items = buildFeedItems(
      records: filter.isActive
          ? _records.where(filter.matches).toList()
          : _records,
      orderMode: space.feedOrderMode,
      coverage: source.coverage,
      moneyEndsAt: source.moneyEndsAt,
      today: filter.isActive ? null : source.today,
      emptyPeriodStarts: filter.isActive
          ? const <CalendarDate>[]
          : source.emptyPeriodStarts,
    );
    final double grow = feedGrowth(context);
    final double border = hasRowBorder(density, table: table) ? rowBorder : 0;
    _extents = FeedExtents.of(
      items,
      rowHeight: (FeedRecord r) =>
          rowHeightFor(context, density, hasNote: r.note != null) + border,
      growth: grow,
    );
    // Every extent scales by the same factor, so the same day stays on top.
    if (_grow case final double was when was != grow && _scroll.hasClients) {
      final double offset = _scroll.position.pixels * grow / was;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.place(offset);
      });
    }
    _grow = grow;
    if (_extending) _afterExtend();
    _queueEdgeCheck();
    if (filter.isActive) {
      _placedIn = null;
    } else if (_placedIn != space.id && items.isNotEmpty) {
      _placedIn = space.id;
      final BudgetPeriod? selected = ref.read(selectedPeriodProvider);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (source.byPeriod && selected != null) {
          _scrollToPeriod(selected, animate: false);
        } else if (_extents.startOfDay(source.today) case final double y
            when _scroll.hasClients) {
          _scroll.place(y);
        }
      });
    }
    ref.listen<String?>(selectedPeriodIdProvider, _followPeriod);
    final bool atBottom = controlsAtBottom(context, ref, ControlsScreen.feed);
    const Widget selector = PeriodSelector();
    // The bar has to know the notice's height before it is laid out.
    final int overdueLines = textGrowth(context) > 1 ? 2 : 1;
    final bool anyOverdue = !ref.watch(overduePaymentsProvider).isEmpty;
    // A search covers all periods, the figures and arrows only one.
    final bool showsPeriod = !filter.isActive;
    final _FeedTotals? totals = table || !(showsPeriod || anyOverdue)
        ? null
        : _FeedTotals(
            showsFigures: showsPeriod,
            source: source,
            money: money,
            oneRow: isSideways(context),
            onBalanceTap: space.budgetMode == BudgetMode.flow
                ? () => showBalanceSheet(
                    context,
                    ref,
                    space: space,
                    money: money,
                    shown: source.available,
                  )
                : null,
            overdueLines: overdueLines,
            overdueHeight: anyOverdue
                ? SageSpace.sm +
                      OverdueChip.heightFor(
                        context,
                        MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: _FeedTotals.maxTextScale),
                        nameLines: overdueLines,
                      )
                : 0,
            selector: showsPeriod && source.byPeriod && !atBottom
                ? selector
                : null,
          );
    // Fixed bars would leave a low screen no room for entries.
    final bool floats = totals != null && isLow(context);
    final double floatingHeight = floats ? totals.preferredSize.height : 0;
    _scroll.floatingHeight = floatingHeight;
    void addEntry() => showQuickAddMenu(
      context,
      ref,
      date: source.today,
      title: tr('feed.today'),
      showShortcut: true,
    );

    final Widget page = Scaffold(
      backgroundColor: context.sage.surface,
      appBar: AppHeader(
        title: tr('nav.feed'),
        trailing: table
            ? null
            : <Widget>[
                if (!selection.isActive && items.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: SageSpace.sm),
                    child: SoftIconButton(
                      size: 44,
                      icon: Icons.checklist,
                      tooltip: tr('common.select'),
                      onTap: ref.read(feedSelectionProvider.notifier).start,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: SageSpace.sm),
                  child: Badge(
                    isLabelVisible: filter.isActive,
                    backgroundColor: context.sage.accentStrong,
                    smallSize: 8,
                    child: SoftIconButton(
                      size: 44,
                      icon: Icons.search,
                      tooltip: withShortcut(
                        tr('feed.filter.title'),
                        tr('shortcut.search'),
                      ),
                      onTap: () => showFeedFilter(context),
                    ),
                  ),
                ),
              ],
        bottom: floats ? null : totals,
      ),
      bottomNavigationBar: source.byPeriod && atBottom && showsPeriod
          ? const SafeArea(top: false, child: selector)
          : null,
      floatingActionButton: chosen.isNotEmpty
          ? BulkActionsButton(
              tooltip: tr('feed.bulk.title'),
              onPressed: () => showBulkActions(context, ref, records: chosen),
            )
          : selection.isActive || table
          ? null
          : FloatingActionButton(
              tooltip: tr('common.add'),
              backgroundColor: context.sage.accent,
              foregroundColor: context.sage.accentOn,
              shape: const CircleBorder(),
              onPressed: addEntry,
              child: const Icon(Icons.add),
            ),
      body: FocusTraversalGroup(
        child: Readable(
          maxWidth: ShellLayout.of(context) == ShellMode.phone
              ? Readable.feed
              : Readable.feedTable,
          child: Column(
            children: <Widget>[
              if (table)
                _TableToolbar(
                  source: source,
                  money: money,
                  filtered: filter.isActive,
                  onBalanceTap: space.budgetMode == BudgetMode.flow
                      ? () => showBalanceSheet(
                          context,
                          ref,
                          space: space,
                          money: money,
                          shown: source.available,
                        )
                      : null,
                  figures:
                      ShellLayout.of(context) != ShellMode.columns ||
                      ref.watch(columnsLayoutProvider).dashboardCollapsed,
                  onSelect: selection.isActive || items.isEmpty
                      ? null
                      : ref.read(feedSelectionProvider.notifier).start,
                  onSearch: () => ref
                      .read(feedFilterOpenProvider.notifier)
                      .set(open: !ref.read(feedFilterOpenProvider)),
                  onAdd: addEntry,
                ),
              if (selection.isActive)
                Semantics(
                  container: true,
                  liveRegion: true,
                  child: _SelectionBar(
                    count: chosen.length,
                    move: chosen.length == 1 && !filter.isActive
                        ? _moveButtons(chosen.single, space.feedOrderMode)
                        : null,
                    onClose: ref.read(feedSelectionProvider.notifier).clear,
                  ),
                ),
              if (table)
                _Unfold(
                  child: ref.watch(feedFilterOpenProvider)
                      // At most a third of the window, so the table keeps
                      // room.
                      ? ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height / 3,
                          ),
                          child: SingleChildScrollView(
                            child: FeedFilterPanel(
                              shown: feedMatches(ref, filter),
                              money: money,
                            ),
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              if (filter.isActive &&
                  !(table && ref.watch(feedFilterOpenProvider)))
                Semantics(
                  container: true,
                  child: FeedFilterBar(
                    shown: feedMatches(ref, filter),
                    money: money,
                    onEdit: () => table
                        ? ref
                              .read(feedFilterOpenProvider.notifier)
                              .set(open: true)
                        : showFeedFilter(context),
                  ),
                ),
              Expanded(
                child: _tableCard(
                  table: table,
                  header: items.isNotEmpty,
                  fitWidth: (FeedColumn c) => _fitWidth(
                    c,
                    categories: categories.value ?? const <String, Category>{},
                    leftAfter: source.leftAfter,
                    money: money,
                    dates: dates,
                  ),
                  child: items.isEmpty
                      ? Column(
                          children: <Widget>[
                            if (floats)
                              SizedBox(height: floatingHeight, child: totals),
                            Expanded(
                              child: filter.isActive
                                  ? EmptyState(
                                      message: tr('feed.filter.nothing'),
                                      // The open panel has a clear button.
                                      action:
                                          table &&
                                              ref.watch(feedFilterOpenProvider)
                                          ? null
                                          : FilledButton(
                                              onPressed: ref
                                                  .read(
                                                    feedFilterProvider.notifier,
                                                  )
                                                  .clear,
                                              child: Text(
                                                tr('feed.filter.clear'),
                                              ),
                                            ),
                                    )
                                  : EmptyState(
                                      message: tr(
                                        space.budgetMode == BudgetMode.budget
                                            ? 'feed.emptyBudget'
                                            : 'feed.empty',
                                      ),
                                      action: FilledButton(
                                        onPressed: addEntry,
                                        child: Text(tr('feed.addEntry')),
                                      ),
                                    ),
                            ),
                          ],
                        )
                      : LayoutBuilder(
                          builder: (BuildContext context, BoxConstraints box) =>
                              _underFigures(
                                floats ? totals : null,
                                Focus(
                                  focusNode: _scroll.rowsFocus,
                                  includeSemantics: false,
                                  child: FocusTraversalGroup(
                                    child: ReorderableListView.builder(
                                      scrollController: _scroll.controller,
                                      buildDefaultDragHandles: false,
                                      padding: EdgeInsets.only(
                                        top: floatingHeight,
                                        bottom: _bottomSlack(
                                          box.maxHeight - floatingHeight,
                                          source.byPeriod,
                                        ),
                                      ),
                                      itemCount: items.length,
                                      // A jump then builds only the rows it
                                      // ends at.
                                      itemExtentBuilder: (int index, _) =>
                                          _extents.extentAt(index),
                                      itemBuilder:
                                          (BuildContext context, int index) =>
                                              _buildItem(
                                                context,
                                                items[index],
                                                index: index,
                                                density: density,
                                                money: money,
                                                dates: dates,
                                                today: source.today,
                                                categories:
                                                    categories.value ??
                                                    const <String, Category>{},
                                                freeze: ref.watch(
                                                  freezeLookupProvider,
                                                ),
                                                beyondDeadline:
                                                    source.beyondDeadline,
                                                canReorder:
                                                    !filter.isActive &&
                                                    !selection.isActive,
                                                selection: selection,
                                                leftAfter: table
                                                    ? source.leftAfter
                                                    : null,
                                              ),
                                      onReorderStart: (int index) =>
                                          HapticFeedback.mediumImpact(),
                                      onReorderItem:
                                          (int oldIndex, int newIndex) =>
                                              _applyReorder(
                                                items,
                                                resolveReorder(
                                                  items: items,
                                                  oldIndex: oldIndex,
                                                  insertAt: newIndex,
                                                  orderMode:
                                                      space.feedOrderMode,
                                                ),
                                              ),
                                    ),
                                  ),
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
    if (!table) return page;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final ThemeData theme = Theme.of(context);
        return Theme(
          data: theme.copyWith(
            snackBarTheme: theme.snackBarTheme.copyWith(
              width:
                  math.min(box.maxWidth, Readable.feedTable) - 2 * SageSpace.md,
            ),
          ),
          child: ScaffoldMessenger(child: page),
        );
      },
    );
  }

  /// [list] with [figures] floating over its top.
  Widget _underFigures(_FeedTotals? figures, Widget list) {
    if (figures == null) return list;
    return Stack(
      children: <Widget>[
        Positioned.fill(child: list),
        ValueListenableBuilder<double>(
          valueListenable: _scroll.figuresOut,
          builder: (BuildContext context, double out, Widget? child) =>
              Positioned(
                top: -out,
                left: 0,
                right: 0,
                height: _scroll.floatingHeight,
                child: child!,
              ),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (bool inside) {
              if (inside) _scroll.figuresOut.value = 0;
            },
            includeSemantics: false,
            child: GestureDetector(
              excludeFromSemantics: true,
              onVerticalDragStart: _scroll.startDrag,
              onVerticalDragUpdate: _scroll.updateDrag,
              onVerticalDragEnd: _scroll.endDrag,
              onVerticalDragCancel: _scroll.cancelDrag,
              child: ColoredBox(
                color: context.sage.surface,
                // One node per figure, as inside an app bar.
                child: Semantics(explicitChildNodes: true, child: figures),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The widest entry of [c] among the loaded rows, or its heading.
  double _fitWidth(
    FeedColumn c, {
    required Map<String, Category> categories,
    required Map<String, Decimal>? leftAfter,
    required MoneyFormat money,
    required DateLabels dates,
  }) {
    final TextStyle heading = Theme.of(context).textTheme.labelSmall!
        .copyWith(fontWeight: FontWeight.w700);
    double widest = textWidth(
      context,
      tr('feed.table.${c.name}').toUpperCase(),
      heading,
    );
    for (final FeedRecord r in _records) {
      final Decimal? left = leftAfter?[r.id];
      final (String value, TextStyle style) = tableCellText(
        context,
        c,
        record: r,
        category: r.categoryId == null ? null : categories[r.categoryId],
        date: dates.dayMonthShort(r.date),
        leftAfter: left == null ? null : money.format(left),
        amount: feedAmountLabel(r, money),
      );
      widest = math.max(widest, textWidth(context, value, style));
    }
    // The cell's padding, and a pixel against rounding.
    return widest + 24 + 1;
  }

  /// The table sits on a card with its headings.
  Widget _tableCard({
    required bool table,
    required bool header,
    required double Function(FeedColumn c) fitWidth,
    required Widget child,
  }) {
    if (!table) return child;
    final SageColors sage = context.sage;
    return Container(
      margin: const EdgeInsets.fromLTRB(
        SageSpace.md,
        0,
        SageSpace.md,
        SageSpace.md,
      ),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: sage.card,
        borderRadius: BorderRadius.circular(SageRadius.card),
        border: Border.all(color: sage.border),
      ),
      child: Column(
        children: <Widget>[
          if (header) FeedTableHeader(fitWidth: fitWidth),
          Expanded(child: child),
        ],
      ),
    );
  }

  /// [records] in the order just dropped; the overlay goes once they match.
  List<FeedRecord> _withDropped(List<FeedRecord> records) {
    final Map<String, int>? dropped = _dropped;
    if (dropped == null) return records;
    if (records.every(
      (FeedRecord r) => (dropped[r.id] ?? r.sortOrder) == r.sortOrder,
    )) {
      _dropped = null;
      return records;
    }
    return <FeedRecord>[
      for (final FeedRecord r in records)
        r.withSortOrder(dropped[r.id] ?? r.sortOrder),
    ];
  }

  /// The selected records that [filter] shows, in list order.
  List<FeedRecord> _selected(Set<String> ids, FeedFilter filter) =>
      <FeedRecord>[
        for (final FeedRecord r in _records)
          if (ids.contains(r.id) && (!filter.isActive || filter.matches(r))) r,
      ];

  /// Selects the period of the top visible day.
  void _syncPeriodToScroll() {
    final CalendarDate? top = _extents.dayAt(_scroll.top);
    if (top == null) return;
    final BudgetPeriod? period = periodOn(ref.read(incomePeriodsProvider), top);
    if (period == null || ref.read(selectedPeriodIdProvider) == period.id) {
      return;
    }
    _scrolledTo = period.id;
    ref.read(selectedPeriodIdProvider.notifier).select(period.id);
  }

  /// Goes to a period chosen elsewhere: with the arrows, on the Dashboard or
  /// in the Calendar.
  void _followPeriod(String? _, String? id) {
    if (id == _scrolledTo) return;
    _scrolledTo = null;
    // After a search the list is placed again.
    if (id == null || ref.read(feedFilterProvider).isActive) return;
    if (ref.read(selectedPeriodProvider) case final BudgetPeriod period) {
      _scrollToPeriod(period);
    }
  }

  /// Scrolls to where [period] begins.
  void _scrollToPeriod(BudgetPeriod period, {bool animate = true}) {
    if (!_scroll.hasClients) return;
    final FeedWindow window = ref.read(feedWindowProvider);
    if (!window.contains(period.startDate)) {
      period.startDate.isBefore(window.from)
          ? _extendBackwards()
          : _extendForwards();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToPeriod(period, animate: false);
      });
      return;
    }
    if (_extents.startOfDay(period.startDate) case final double y) {
      _scroll.place(
        y,
        animate: animate && !MediaQuery.disableAnimationsOf(context),
      );
    }
  }

  Widget _buildItem(
    BuildContext context,
    FeedItem item, {
    required int index,
    required FeedDensity density,
    required MoneyFormat money,
    required DateLabels dates,
    required CalendarDate today,
    required Map<String, Category> categories,
    required FreezeLookup freeze,
    required Set<String> beyondDeadline,
    required bool canReorder,
    required FeedSelection selection,
    required Map<String, Decimal>? leftAfter,
  }) {
    final List<FeedItem> items = _extents.items;
    switch (item) {
      case FeedHeader():
        return _DayHeader(
          key: ValueKey<String>(item.key),
          header: item,
          today: today,
          dates: dates,
          band: leftAfter != null,
          empty: index + 1 >= items.length || items[index + 1] is FeedHeader,
        );
      case FeedCutoff():
        return _CutoffLine(key: ValueKey<String>(item.key), item: item);
      case FeedRow():
        final FeedRecord record = item.record;
        final Decimal? left = leftAfter?[record.id];
        return FeedRowTile(
          key: ValueKey<String>(item.key),
          record: record,
          table: leftAfter == null
              ? null
              : FeedTableCells(
                  date: dates.dayMonthShort(record.date),
                  leftAfter: left == null ? null : money.format(left),
                  short: left != null && left < Decimal.zero,
                  layout: ref.watch(feedColumnsProvider),
                ),
          isCovered: item.isCovered,
          density: density,
          money: money,
          category: categories[record.categoryId],
          // Ctrl-click selects, as a long press does.
          onTap: () =>
              !selection.isActive && !HardwareKeyboard.instance.isControlPressed
              ? editRecord(context, record)
              : ref.read(feedSelectionProvider.notifier).toggle(record.id),
          onSecondaryTap: () => showBulkActions(
            context,
            ref,
            records: selection.ids.contains(record.id)
                ? _selected(selection.ids, ref.read(feedFilterProvider))
                : <FeedRecord>[record],
          ),
          selecting: selection.isActive,
          isSelected:
              selection.ids.contains(record.id) ||
              record.id == DetailHost.openOf(context),
          onTogglePaid: () => togglePaid(context, ref, record),
          onDelete: () => deleteRecord(context, ref, record),
          isFrozen: freeze.isFrozen(record.budgetPeriodId),
          isOverdue: record.isOverdue(today),
          isBeyondDeadline: beyondDeadline.contains(record.id),
          onLongPress: () =>
              ref.read(feedSelectionProvider.notifier).toggle(record.id),
          holdHint: tr('a11y.hold.select'),
          // The grip is outside the row's gesture area, so the row's long-press does not
          // compete with it.
          dragHandle: canReorder ? DragGrip(index: index) : null,
        );
    }
  }

  /// Moves [record] past its neighbour in the day, without dragging.
  Widget _moveButtons(FeedRecord record, FeedOrderMode orderMode) {
    final List<FeedItem> items = _extents.items;
    VoidCallback? move(int step) => switch (moveWithinDay(
      items: items,
      recordId: record.id,
      step: step,
      orderMode: orderMode,
    )) {
      final ReorderWithinDay outcome => () => _applyReorder(items, outcome),
      null => null,
    };
    return MoveButtons(onUp: move(-1), onDown: move(1));
  }

  Future<void> _applyReorder(
    List<FeedItem> items,
    ReorderOutcome outcome,
  ) async {
    final Repositories repos = ref.read(repositoriesProvider);

    switch (outcome) {
      case ReorderRejected():
        return;

      case ReorderWithinDay(orderedIds: final List<String> ids):
        final Map<String, int> orders = sortOrdersOf(ids);
        setState(() => _dropped = orders);
        try {
          await repos.setRecordOrders(<FeedRecord>[
            for (final FeedItem item in items)
              if (item is FeedRow) item.record,
          ], orders);
        } catch (_) {
          if (mounted) setState(() => _dropped = null);
          rethrow;
        }

      case ReorderToOtherDay(
        recordId: final String id,
        suggestedDate: final CalendarDate suggested,
      ):
        final CalendarDate? date = await pickDate(context, suggested);
        if (date == null) return;
        final FeedRow? row = items
            .whereType<FeedRow>()
            .where((FeedRow r) => r.record.id == id)
            .firstOrNull;
        if (row == null) return;
        if (!mounted) return;
        await guardWrite(context, () => repos.moveRecord(row.record, date));
        // The new date may belong to another period.
        ref.invalidate(periodRefreshProvider);
    }
  }
}

extension on FeedFigure {
  String text(MoneyFormat money) => switch (amount) {
    final Decimal amount => money.format(amount),
    null => tr(withoutAmount),
  };
}

/// The four figures above the list, in a 2x2 grid or in one row, and the
/// notice on missed payments.
class _FeedTotals extends StatelessWidget implements PreferredSizeWidget {
  const _FeedTotals({
    required this.source,
    required this.money,
    required this.showsFigures,
    required this.selector,
    required this.overdueLines,
    required this.overdueHeight,
    required this.oneRow,
    this.onBalanceTap,
  });

  final FeedSource source;
  final MoneyFormat money;

  /// Without the figures only the notice on missed payments is left.
  final bool showsFigures;

  /// Flow only: the balance opens its sheet, as on the Dashboard.
  final VoidCallback? onBalanceTap;

  final Widget? selector;

  /// The most lines of the overdue notice's name.
  final int overdueLines;

  /// What the overdue notice takes with its margin, 0 without one: the bar
  /// declares its height before the notice builds.
  final double overdueHeight;

  /// The bar declares its height up front, so its text grows only so far.
  static const double maxTextScale = 1.3;

  final bool oneRow;

  static const double _tileHeight = 58;

  double get _figuresHeight {
    if (!showsFigures) return 0;
    return oneRow ? _tileHeight : _tileHeight * 2 + SageSpace.sm;
  }

  @override
  Size get preferredSize => Size.fromHeight(
    (selector == null ? 8 : 48 + SageSpace.sm) +
        _figuresHeight +
        SageSpace.md +
        overdueHeight,
  );

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: maxTextScale,
      child: Readable(
        maxWidth: Readable.feed,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            SageSpace.gutter,
            0,
            SageSpace.gutter,
            SageSpace.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (selector case final Widget selector) ...<Widget>[
                selector,
                const SizedBox(height: SageSpace.sm),
              ],
              if (showsFigures)
                ..._tileRows(<Widget>[
                  _Tile(
                    figure: source.start,
                    money: money,
                    highlighted: true,
                    onTap: onBalanceTap,
                  ),
                  _Tile(figure: source.left, money: money),
                  _Tile(figure: source.paidFigure, money: money),
                  _Tile(figure: source.leftToPay, money: money),
                ]),
              OverdueChip(
                money: money,
                margin: const EdgeInsets.only(top: SageSpace.sm),
                nameLines: overdueLines,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

extension on _FeedTotals {
  /// One row of four or two rows of two.
  List<Widget> _tileRows(List<Widget> tiles) {
    Widget row(List<Widget> part) => SizedBox(
      height: _FeedTotals._tileHeight,
      child: Row(
        children: <Widget>[
          for (int i = 0; i < part.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: SageSpace.sm),
            Expanded(child: part[i]),
          ],
        ],
      ),
    );
    if (oneRow) return <Widget>[row(tiles)];
    return <Widget>[
      row(tiles.sublist(0, 2)),
      const SizedBox(height: SageSpace.sm),
      row(tiles.sublist(2)),
    ];
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.figure,
    required this.money,
    this.highlighted = false,
    this.onTap,
  });

  final FeedFigure figure;
  final MoneyFormat money;

  /// Accent tint.
  final bool highlighted;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme style = Theme.of(context).textTheme;

    return Material(
      color: highlighted ? sage.accentTint : sage.card,
      borderRadius: BorderRadius.circular(SageRadius.button),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(SageRadius.button),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(SageRadius.button),
            border: Border.all(color: sage.border),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                tr(figure.label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.bodySmall?.copyWith(color: sage.inkLabel),
              ),
              const SizedBox(height: 2),
              if (figure.amount case final Decimal amount)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AnimatedMoney(value: amount, format: money.format),
                )
              else
                Text(
                  figure.text(money),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.titleSmall?.copyWith(
                    color: figure.isShort ? sage.danger : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.header,
    required this.today,
    required this.dates,
    this.band = false,
    this.empty = false,
    super.key,
  });

  final FeedHeader header;

  /// Nothing under it: a period's first day.
  final bool empty;
  final CalendarDate today;
  final DateLabels dates;

  /// A tinted row across the table, with the weekday.
  final bool band;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;

    final bool isToday = header.date == today;
    final String note = empty && !isToday ? ' · ${tr('feed.periodEmpty')}' : '';
    if (band) {
      final String day =
          dates.weekdayAndDate(header.date, reference: today) + note;
      return Container(
        height: feedHeaderExtent * feedGrowth(context),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: SageSpace.gutter),
        decoration: BoxDecoration(
          color: sage.surface,
          border: Border(bottom: BorderSide(color: sage.hairline, width: 0.5)),
        ),
        child: Semantics(
          header: true,
          child: Text(
            isToday ? '${tr('feed.today')} · $day' : day,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.labelLarge?.copyWith(
              color: isToday ? sage.accentStrong : sage.inkSecondary,
            ),
          ),
        ),
      );
    }
    // Pinned to [feedHeaderExtent] for the scroll arithmetic.
    return Container(
      height: feedHeaderExtent * feedGrowth(context),
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.fromLTRB(
        SageSpace.gutter,
        0,
        SageSpace.gutter,
        SageSpace.xs,
      ),
      child: Semantics(
        header: true,
        child: Text(
          isToday
              ? tr('feed.today')
              : dates.dayMonth(header.date, reference: today) + note,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: text.labelMedium?.copyWith(
            color: isToday ? sage.accentStrong : sage.inkLabel,
          ),
        ),
      ),
    );
  }
}

class _CutoffLine extends StatelessWidget {
  const _CutoffLine({required this.item, super.key});

  final FeedCutoff item;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Container(
      height: feedCutoffExtent * feedGrowth(context),
      padding: const EdgeInsets.symmetric(horizontal: SageSpace.gutter),
      // Equal lines either side, whatever the label's length.
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints box) => Row(
          children: <Widget>[
            Expanded(child: Container(height: 1, color: sage.danger)),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: SageSpace.sm),
                child: Text(
                  tr('feed.cutoff'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: sage.danger),
                ),
              ),
            ),
            Expanded(child: Container(height: 1, color: sage.danger)),
          ],
        ),
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.count, required this.onClose, this.move});

  final int count;

  /// Arrows that reorder a single selected entry.
  final Widget? move;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Container(
    color: context.sage.accentTint,
    padding: const EdgeInsets.only(left: SageSpace.gutter),
    child: Row(
      children: <Widget>[
        Expanded(
          child: Text(
            count == 0
                ? tr(
                    desktopInput
                        ? 'feed.bulk.selectHintDesktop'
                        : 'feed.bulk.selectHint',
                  )
                : tr(
                    'feed.bulk.selected',
                    namedArgs: <String, String>{'count': '$count'},
                  ),
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        ?move,
        IconButton(
          icon: const Icon(Icons.close),
          tooltip: tr('common.close'),
          onPressed: onClose,
        ),
      ],
    ),
  );
}

/// Above the table: select, the period's figures, search and add.
class _TableToolbar extends StatelessWidget {
  const _TableToolbar({
    required this.source,
    required this.money,
    required this.filtered,
    required this.onAdd,
    required this.onSearch,
    required this.onSelect,
    required this.figures,
    this.onBalanceTap,
  });

  /// The period's figures, where the Dashboard is out of sight.
  final bool figures;

  final VoidCallback onSearch;

  /// Null while selecting and with nothing to select.
  final VoidCallback? onSelect;

  final FeedSource source;
  final MoneyFormat money;
  final bool filtered;

  final VoidCallback onAdd;

  /// Flow only: the balance opens its sheet.
  final VoidCallback? onBalanceTap;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;

    // A small tile: the mobile figures, shrunk.
    Widget tile(
      FeedFigure figure, {
      Color? color,
      bool highlighted = false,
      VoidCallback? onTap,
    }) => Material(
      color: highlighted ? sage.accentTint : sage.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SageRadius.button),
        side: BorderSide(color: sage.border),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(SageRadius.button),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: SageSpace.md,
            vertical: 6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                tr(figure.label),
                style: text.labelSmall?.copyWith(color: sage.inkSecondary),
              ),
              Text(
                figure.text(money),
                style: text.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: figure.isShort ? sage.danger : color ?? sage.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    // A tight column puts Add under the search.
    final Widget side = Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: SageSpace.sm,
        runSpacing: SageSpace.xs,
        children: <Widget>[
          Badge(
            isLabelVisible: filtered,
            backgroundColor: sage.accentStrong,
            smallSize: 8,
            child: Tooltip(
              message: withShortcut(
                tr('feed.filter.title'),
                tr('shortcut.search'),
              ),
              excludeFromSemantics: true,
              child: OutlinedButton.icon(
                onPressed: onSearch,
                icon: const Icon(Icons.search, size: 18),
                label: Text(tr('feed.filter.title')),
              ),
            ),
          ),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 18),
            label: Text(tr('common.add')),
          ),
        ],
      ),
    );

    final Widget select = onSelect == null
        ? const SizedBox.shrink()
        : OutlinedButton.icon(
            onPressed: onSelect,
            icon: const Icon(Icons.checklist, size: 18),
            label: Text(tr('common.select')),
          );

    Widget buttons({required bool labelled}) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (onSelect != null && !labelled)
          Tooltip(
            message: tr('common.select'),
            excludeFromSemantics: true,
            child: OutlinedButton(
              onPressed: onSelect,
              child: Icon(
                Icons.checklist,
                size: 18,
                semanticLabel: tr('common.select'),
              ),
            ),
          )
        else
          select,
        const SizedBox(width: SageSpace.sm),
        Expanded(child: side),
      ],
    );

    final Widget totals = Wrap(
      alignment: WrapAlignment.center,
      spacing: SageSpace.sm,
      runSpacing: SageSpace.xs,
      children: <Widget>[
        tile(source.start, highlighted: true, onTap: onBalanceTap),
        tile(source.paidFigure),
        tile(source.leftToPay),
        tile(source.left, color: sage.accentStrong),
      ],
    );

    // An invisible copy of the right buttons under Select keeps the figures
    // in the middle, under the title.
    final Widget figuresBetweenButtons = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Flexible(
          flex: 2,
          child: Stack(
            children: <Widget>[
              ExcludeFocus(
                child: ExcludeSemantics(
                  child: IgnorePointer(child: Opacity(opacity: 0, child: side)),
                ),
              ),
              Positioned.fill(
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: select,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: SageSpace.md),
        Expanded(flex: 3, child: totals),
        const SizedBox(width: SageSpace.md),
        Flexible(flex: 2, child: side),
      ],
    );

    final double growth = textGrowth(context);
    return Padding(
      padding: const EdgeInsets.all(SageSpace.md),
      child: LayoutBuilder(
        builder: (BuildContext _, BoxConstraints box) {
          if (figures && box.maxWidth >= _oneRowWidth * growth) {
            return figuresBetweenButtons;
          }
          final Widget row = buttons(
            labelled: box.maxWidth >= _labelledWidth * growth,
          );
          if (!figures) return row;
          return Column(
            children: <Widget>[
              row,
              const SizedBox(height: SageSpace.sm),
              totals,
            ],
          );
        },
      ),
    );
  }

  /// From here the figures fit between the buttons without breaking a label.
  static const double _oneRowWidth = 660;

  /// From here Select has room for its label beside Search.
  static const double _labelledWidth = 360;
}

/// Grows and shrinks with its child; at once under reduced motion, where a
/// zero-length AnimatedSize re-lays itself out during layout and throws.
class _Unfold extends StatelessWidget {
  const _Unfold({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? child
      : AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: child,
        );
}

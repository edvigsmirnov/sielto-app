import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart'
    show HapticFeedback, HardwareKeyboard, KeyEvent, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/categories/category_colors.dart';
import 'package:sielto/features/categories/category_title.dart';
import 'package:sielto/features/feed/feed_columns.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/sync/refused_mark.dart';

/// How much the Feed's fixed extents grow with the reader's text size.
double feedGrowth(BuildContext context) => math.max(1, textGrowth(context));

/// Row height per density. A row's content always fits it: the Feed finds a
/// day by adding these up.
double rowHeightFor(
  BuildContext context,
  FeedDensity density, {
  required bool hasNote,
}) =>
    feedGrowth(context) *
    switch (density) {
      FeedDensity.compact => 56,
      FeedDensity.standard => 72,
      FeedDensity.spacious => hasNote ? 114 : 100,
    };

/// Under a table or spacious row, on top of [rowHeightFor].
const double rowBorder = 0.5;

bool hasRowBorder(FeedDensity density, {required bool table}) =>
    table || density == FeedDensity.spacious;

/// A row of a closed period cannot be marked as paid or deleted; it opens,
/// has a menu and can be moved within its day.
class FeedRowTile extends StatelessWidget {
  const FeedRowTile({
    required this.record,
    required this.isCovered,
    required this.density,
    required this.money,
    required this.category,
    required this.onTap,
    required this.onTogglePaid,
    required this.onDelete,
    required this.onLongPress,
    required this.holdHint,
    this.onSecondaryTap,
    this.table,
    this.isFrozen = false,
    this.isOverdue = false,
    this.isBeyondDeadline = false,
    this.dragHandle,
    this.selecting = false,
    this.isSelected = false,
    super.key,
  });

  final FeedRecord record;
  final bool isCovered;
  final FeedDensity density;
  final MoneyFormat money;

  /// Null without a category, and for incomes.
  final Category? category;

  final VoidCallback onTap;
  final VoidCallback onTogglePaid;
  final VoidCallback onDelete;
  final VoidCallback onLongPress;

  /// What a screen reader says a hold does, as in "hold to select". Not said
  /// for a selected row, which a hold deselects.
  final String holdHint;

  /// Right-click and the menu keys; the long press when null.
  final VoidCallback? onSecondaryTap;

  /// The wide layout's table columns; null for the narrow row.
  final FeedTableCells? table;

  final bool isFrozen;

  final bool isOverdue;

  /// Dimmed and excluded.
  final bool isBeyondDeadline;

  final Widget? dragHandle;

  /// While any row is selected, a tap selects and swipes are off.
  final bool selecting;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    // Incomes green; expenses red when uncovered or overdue.
    final Color amountColor = record.isIncome
        ? sage.accentStrong
        : (isOverdue || !isCovered ? sage.danger : sage.ink);

    final Widget row = _spoken(context, _row(context, amountColor));
    if (isBeyondDeadline) return Opacity(opacity: 0.45, child: row);
    return row;
  }

  /// One announcement for the row. The paid circle, the note and the refused
  /// mark stay buttons of their own.
  Widget _spoken(BuildContext context, Widget row) => Semantics(
    label: <String>[
      record.title,
      feedAmountLabel(record, money),
      if (record.isIncome)
        tr(record.isPaid ? 'income.received' : 'income.expected')
      else
        tr(record.isPaid ? 'payment.paid' : 'payment.unpaid'),
      if (record.expenseType == ExpenseType.mandatory) tr('payment.mandatory'),
      if (category case final Category c) c.shownTitle,
      if (isOverdue) tr('payment.overdue'),
      if (!record.isIncome && !isCovered && !record.isPaid)
        tr('coverage.short'),
      if (isFrozen) tr('freeze.frozenTitle'),
    ].join('. '),
    selected: isSelected,
    button: true,
    onLongPressHint: selecting && isSelected ? null : holdHint,
    child: row,
  );

  Widget _row(BuildContext context, Color amountColor) {
    final SageColors sage = context.sage;
    final bool bordered = hasRowBorder(density, table: table != null);
    // A note under the row: the controls stay level with the title.
    final bool tall =
        density == FeedDensity.spacious && table == null && record.note != null;
    final CrossAxisAlignment align = tall
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center;

    return Dismissible(
      key: ValueKey<String>('dismiss:${record.id}'),
      // Right deletes, left toggles paid.
      direction: isFrozen || selecting || desktopInput
          ? DismissDirection.none
          : DismissDirection.horizontal,
      background: const _SwipeAction(
        alignment: Alignment.centerLeft,
        icon: Icons.delete_outline,
        labelKey: 'common.delete',
        isDestructive: true,
      ),
      secondaryBackground: _SwipeAction(
        alignment: Alignment.centerRight,
        icon: Icons.check_circle_outline,
        labelKey: record.isIncome ? 'income.received' : 'payment.togglePaid',
        isDestructive: false,
      ),
      confirmDismiss: (DismissDirection direction) async {
        HapticFeedback.mediumImpact();
        if (direction == DismissDirection.startToEnd) {
          onDelete();
        } else {
          onTogglePaid();
        }
        // The query removes the row, so an undo brings it back.
        return false;
      },
      // Its own Material, so the tint clips with the list.
      child: Material(
        type: MaterialType.transparency,
        child: Ink(
          decoration: BoxDecoration(
            color: isSelected
                ? sage.accentTint
                : (isOverdue ? sage.dangerTint : Colors.transparent),
            border: bordered
                ? Border(
                    bottom: BorderSide(color: sage.hairline, width: rowBorder),
                  )
                : null,
          ),
          child: ConstrainedBox(
            // Ink adds the border below it (rowBorder).
            constraints: BoxConstraints(
              minHeight: rowHeightFor(
                context,
                density,
                hasNote: record.note != null,
              ),
            ),
            child: Row(
              crossAxisAlignment: align,
              children: <Widget>[
                // The grip is outside the tappable area, so long-press does not compete with
                // it.
                Expanded(
                  child: CallbackShortcuts(
                    bindings: menuKeys(onSecondaryTap ?? onLongPress),
                    child: _KeyedInkWell(
                      keys: <LogicalKeyboardKey, VoidCallback>{
                        if (!selecting &&
                            !isFrozen) ...<LogicalKeyboardKey, VoidCallback>{
                          LogicalKeyboardKey.delete: onDelete,
                          LogicalKeyboardKey.space: onTogglePaid,
                        },
                      },
                      onTap: onTap,
                      onSecondaryTap: onSecondaryTap ?? onLongPress,
                      onLongPress: () {
                        HapticFeedback.mediumImpact();
                        onLongPress();
                      },
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          SageSpace.gutter - _leadInset,
                          density == FeedDensity.compact ? 4 : SageSpace.sm,
                          dragHandle != null
                              ? SageSpace.xs
                              : table != null
                              ? FeedTableInsets.trail
                              : SageSpace.gutter,
                          density == FeedDensity.compact ? 4 : SageSpace.sm,
                        ),
                        child: Row(
                          crossAxisAlignment: align,
                          children: <Widget>[
                            if (selecting)
                              SizedBox.square(
                                dimension: kMinInteractiveDimension,
                                child: Icon(
                                  isSelected
                                      ? Icons.check_box
                                      : Icons.check_box_outline_blank,
                                  size: 24,
                                  color: isSelected
                                      ? sage.accentStrong
                                      : sage.inkLabel,
                                ),
                              )
                            else
                              _PaidCircle(
                                record: record,
                                onTap: isFrozen ? null : onTogglePaid,
                              ),
                            const SizedBox(width: SageSpace.md - _leadInset),
                            if (table == null) ...<Widget>[
                              // Level with the circle in a tall row too.
                              SizedBox(
                                height: kMinInteractiveDimension,
                                child: Center(
                                  child: _TypeMarker(
                                    record: record,
                                    category: category,
                                  ),
                                ),
                              ),
                              const SizedBox(width: SageSpace.md),
                            ],
                            if (isOverdue && table == null) ...<Widget>[
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 16,
                                color: sage.danger,
                              ),
                              const SizedBox(width: SageSpace.xs),
                            ],
                            Expanded(
                              child: switch (table) {
                                final FeedTableCells cells => _TableCells(
                                  record: record,
                                  isOverdue: isOverdue,
                                  isFrozen: isFrozen,
                                  category: category,
                                  cells: cells,
                                  amount: feedAmountLabel(record, money),
                                  amountColor: amountColor,
                                ),
                                null => _RowBody(
                                  record: record,
                                  category: category,
                                  density: density,
                                  amount: feedAmountLabel(record, money),
                                  amountColor: amountColor,
                                  isFrozen: isFrozen,
                                ),
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (dragHandle case final Widget grip)
                  tall
                      ? Padding(
                          padding: const EdgeInsets.only(top: SageSpace.sm),
                          child: grip,
                        )
                      : grip,
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The 48 dp circle box reaches this far past the 26 dp circle.
  static const double _leadInset = (kMinInteractiveDimension - 26) / 2;
}

String feedAmountLabel(FeedRecord r, MoneyFormat money) {
  if (r.amount == null) return tr('income.amountUnknown');
  return r.isIncome ? '+${money.format(r.amount!)}' : money.format(r.amount!);
}

/// A table cell's text and style, colour aside.
(String, TextStyle) tableCellText(
  BuildContext context,
  FeedColumn c, {
  required FeedRecord record,
  required Category? category,
  required String date,
  required String? leftAfter,
  required String amount,
}) {
  final TextTheme text = Theme.of(context).textTheme;
  final TextStyle muted = text.bodySmall!;
  final TextStyle figures = text.bodyMedium!.copyWith(
    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
  );
  return switch (c) {
    FeedColumn.date => (date, muted),
    FeedColumn.category => (category?.shownTitle ?? '', muted),
    FeedColumn.kind => (
      tr(
        record.isIncome
            ? 'feed.income'
            : 'expenseType.${record.isMandatory ? 'mandatory' : 'variable'}',
      ),
      muted,
    ),
    FeedColumn.note => (
      switch (record.note) {
        final String note => shownNote(context, note),
        null => '',
      },
      muted,
    ),
    FeedColumn.amount => (
      amount,
      figures.copyWith(fontWeight: FontWeight.w700),
    ),
    FeedColumn.left => (leftAfter ?? '', figures),
  };
}

/// What a table row shows beyond the narrow row.
class FeedTableCells {
  const FeedTableCells({
    required this.date,
    required this.leftAfter,
    required this.short,
    required this.layout,
  });

  final String date;

  /// Left to spend after this entry; null when not worked out.
  final String? leftAfter;
  final bool short;
  final FeedColumnLayout layout;
}

/// An InkWell with [keys] of its own. They work only while the InkWell itself
/// has the focus, so a button inside it keeps Space.
class _KeyedInkWell extends StatefulWidget {
  const _KeyedInkWell({
    required this.keys,
    required this.onTap,
    required this.onSecondaryTap,
    required this.onLongPress,
    required this.child,
  });

  final Map<LogicalKeyboardKey, VoidCallback> keys;
  final VoidCallback onTap;
  final VoidCallback onSecondaryTap;
  final VoidCallback onLongPress;
  final Widget child;

  @override
  State<_KeyedInkWell> createState() => _KeyedInkWellState();
}

class _KeyedInkWellState extends State<_KeyedInkWell> {
  late final FocusNode _focus = FocusNode(onKeyEvent: _onKey);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    for (final MapEntry<LogicalKeyboardKey, VoidCallback> e
        in widget.keys.entries) {
      if (SingleActivator(e.key).accepts(event, HardwareKeyboard.instance)) {
        e.value();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => InkWell(
    focusNode: _focus,
    onTap: widget.onTap,
    onSecondaryTap: widget.onSecondaryTap,
    onLongPress: widget.onLongPress,
    child: widget.child,
  );
}

/// Space the table keeps before and after its columns.
abstract final class FeedTableInsets {
  /// The paid circle and its gaps.
  static const double lead =
      SageSpace.gutter -
      FeedRowTile._leadInset +
      kMinInteractiveDimension +
      SageSpace.md -
      FeedRowTile._leadInset;

  /// The drag grip and its gap; rows without a grip keep the space.
  static const double trail = SageSpace.xs + 48;
}

/// Column headings above the table. Their edges drag to resize; the columns
/// button at the end, or a right-click, hides or shows columns.
class FeedTableHeader extends ConsumerWidget {
  const FeedTableHeader({this.fitWidth, super.key});

  /// Width that fits a column's widest entry; a double-click on its edge
  /// sets it.
  final double Function(FeedColumn c)? fitWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SageColors sage = context.sage;
    final FeedColumnLayout layout = ref.watch(feedColumnsProvider);
    final FeedColumnsController columns = ref.read(
      feedColumnsProvider.notifier,
    );
    final TextStyle? style = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: sage.inkLabel, fontWeight: FontWeight.w700);
    Text label(String key) => Text(
      tr('feed.table.$key').toUpperCase(),
      style: style,
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    Widget cell(FeedColumn c, double room) {
      final Widget edge = _ColumnEdge(
        onLeft: c.dragsLeftEdge,
        onDrag: (double dx) => columns.widen(c, c.dragsLeftEdge ? -dx : dx),
        onDragEnd: columns.save,
        onFit: switch (fitWidth) {
          final double Function(FeedColumn) fit => () {
            columns.resize(c, math.min(fit(c), layout.roomFor(c, room)));
            columns.save();
          },
          null => null,
        },
      );
      return SizedBox(
        width: layout.widthOf(c),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Center(child: label(c.name)),
              ),
            ),
            Positioned(
              top: 0,
              bottom: 0,
              left: c.dragsLeftEdge ? 0 : null,
              right: c.dragsLeftEdge ? null : 0,
              child: edge,
            ),
          ],
        ),
      );
    }

    // Sits above the rows' drag grips.
    final Widget columnsButton = Builder(
      builder: (BuildContext button) => IconButton(
        icon: const Icon(Icons.view_column_outlined, size: 18),
        tooltip: tr('feed.table.columns'),
        padding: EdgeInsets.zero,
        onPressed: () {
          final RenderBox box = button.findRenderObject()! as RenderBox;
          _menu(
            context,
            box.localToGlobal(box.size.bottomCenter(Offset.zero)),
            layout,
            columns,
          );
        },
      ),
    );

    return GestureDetector(
      // The Columns button opens the same menu.
      excludeFromSemantics: true,
      onSecondaryTapUp: (TapUpDetails d) =>
          _menu(context, d.globalPosition, layout, columns),
      child: Container(
        // A finger needs a taller Columns button than a mouse. The border
        // takes one pixel of it.
        height: desktopInput ? 32 : kMinInteractiveDimension + 1,
        padding: const EdgeInsets.only(left: FeedTableInsets.lead),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: sage.hairline)),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: ExcludeSemantics(
                child: LayoutBuilder(
                  builder: (BuildContext _, BoxConstraints box) {
                    final List<FeedColumn> shown = layout.shownIn(box.maxWidth);
                    return _TableLine(
                      columns: shown,
                      cell: (FeedColumn c) => cell(c, box.maxWidth),
                      title: label('title'),
                    );
                  },
                ),
              ),
            ),
            SizedBox(width: FeedTableInsets.trail, child: columnsButton),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(
    BuildContext context,
    Offset at,
    FeedColumnLayout layout,
    FeedColumnsController columns,
  ) async {
    final double Function(FeedColumn)? fit = fitWidth;
    final double room =
        context.size!.width - FeedTableInsets.lead - FeedTableInsets.trail;
    final Object? picked = await showMenu<Object>(
      context: context,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      // The position is global; a column's own navigator is offset.
      useRootNavigator: true,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: <PopupMenuEntry<Object>>[
        for (final FeedColumn c in FeedColumn.values)
          CheckedPopupMenuItem<Object>(
            value: c,
            checked: !layout.hidden.contains(c),
            child: Text(tr('feed.table.${c.name}')),
          ),
        const PopupMenuDivider(),
        if (fit != null)
          PopupMenuItem<Object>(value: #fit, child: Text(tr('feed.table.fit'))),
        PopupMenuItem<Object>(
          value: #reset,
          child: Text(tr('feed.table.reset')),
        ),
      ],
    );
    if (picked is FeedColumn) await columns.toggle(picked);
    if (picked == #fit) await columns.fit(room, fit!);
    if (picked == #reset) await columns.reset();
  }
}

/// A heading's draggable edge: a short line, stronger under the pointer.
class _ColumnEdge extends StatefulWidget {
  const _ColumnEdge({
    required this.onLeft,
    required this.onDrag,
    required this.onDragEnd,
    required this.onFit,
  });

  final bool onLeft;
  final ValueChanged<double> onDrag;
  final VoidCallback onDragEnd;
  final VoidCallback? onFit;

  @override
  State<_ColumnEdge> createState() => _ColumnEdgeState();
}

class _ColumnEdgeState extends State<_ColumnEdge> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (DragUpdateDetails d) =>
            widget.onDrag(d.delta.dx),
        onHorizontalDragEnd: (DragEndDetails _) => widget.onDragEnd(),
        onDoubleTap: widget.onFit,
        child: SizedBox(
          width: 12,
          height: double.infinity,
          child: Align(
            alignment: widget.onLeft
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: Container(
              width: _hovered ? 2 : 1,
              height: _hovered ? 20 : 14,
              color: _hovered ? sage.accentStrong : sage.border,
            ),
          ),
        ),
      ),
    );
  }
}

class _TableCells extends StatelessWidget {
  const _TableCells({
    required this.record,
    required this.isOverdue,
    required this.isFrozen,
    required this.category,
    required this.cells,
    required this.amount,
    required this.amountColor,
  });

  final FeedRecord record;
  final bool isOverdue;
  final bool isFrozen;
  final Category? category;
  final FeedTableCells cells;
  final String amount;
  final Color amountColor;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final FeedColumnLayout layout = cells.layout;
    Widget cell(FeedColumn c) {
      final (String value, TextStyle style) = tableCellText(
        context,
        c,
        record: record,
        category: category,
        date: cells.date,
        leftAfter: cells.leftAfter,
        amount: amount,
      );
      final Color color = switch (c) {
        FeedColumn.amount => amountColor,
        FeedColumn.left when cells.short => sage.danger,
        _ => sage.inkSecondary,
      };
      Widget content = Text(
        value,
        style: style.copyWith(color: color),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
      );
      // A cut note shows in full on hover.
      if (c == FeedColumn.note && value.isNotEmpty) {
        final Widget line = content;
        content = LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) =>
              textWidth(context, value, style) > box.maxWidth
              ? Tooltip(
                  message: value,
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: line,
                )
              : line,
        );
      }
      return SizedBox(
        width: layout.widthOf(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: content,
        ),
      );
    }

    return LayoutBuilder(
      builder: (BuildContext _, BoxConstraints box) {
        final List<FeedColumn> shown = layout.shownIn(box.maxWidth);
        return _TableLine(
          columns: shown,
          cell: cell,
          title: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (isOverdue) ...<Widget>[
                Icon(Icons.warning_amber_rounded, size: 16, color: sage.danger),
                const SizedBox(width: SageSpace.xs),
              ],
              Flexible(
                child: Text(
                  record.title,
                  style: text.bodyLarge!.copyWith(
                    fontWeight: FontWeight.w600,
                    color: record.isPaid ? sage.inkSecondary : sage.ink,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
              if (record.refused) RefusedMark(record),
              if (isFrozen) const _LockMark(),
            ],
          ),
        );
      },
    );
  }
}

/// On an entry of a closed period.
class _LockMark extends StatelessWidget {
  const _LockMark();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: SageSpace.sm),
    child: Icon(Icons.lock_outline, size: 16, color: context.sage.inkLabel),
  );
}

/// The date column, the title in the remaining room, then the other columns.
class _TableLine extends StatelessWidget {
  const _TableLine({
    required this.columns,
    required this.cell,
    required this.title,
  });

  final List<FeedColumn> columns;
  final Widget Function(FeedColumn c) cell;
  final Widget title;

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      for (final FeedColumn c in columns)
        if (c == FeedColumn.date) cell(c),
      Expanded(child: title),
      for (final FeedColumn c in columns)
        if (c != FeedColumn.date) cell(c),
    ],
  );
}

/// Title and amount on one line when both fit, else the amount below. Then
/// the category from standard up, and the note's start in spacious.
class _RowBody extends StatelessWidget {
  const _RowBody({
    required this.record,
    required this.category,
    required this.density,
    required this.amount,
    required this.amountColor,
    required this.isFrozen,
  });

  final FeedRecord record;
  final Category? category;
  final FeedDensity density;
  final String amount;
  final Color amountColor;
  final bool isFrozen;

  /// Wider amounts go under the title.
  static const double _amountShare = 0.4;

  /// The category's icon and its gap stay when the amount takes the rest.
  static const double _categoryIconRoom = 20 + SageSpace.xs;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final String? note = switch (record.note) {
      final String n => shownNote(context, n),
      null => null,
    };
    final bool spacious = density == FeedDensity.spacious;

    final TextStyle titleStyle = text.bodyLarge!.copyWith(
      fontWeight: FontWeight.w600,
      color: record.isPaid ? sage.inkSecondary : sage.ink,
    );
    final TextStyle amountStyle = text.bodyLarge!.copyWith(
      color: amountColor,
      fontWeight: FontWeight.w600,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );

    final List<Widget> marks = <Widget>[
      if (record.refused) RefusedMark(record),
      if (isFrozen) const _LockMark(),
      if (note != null && !spacious)
        Semantics(
          label: tr('feed.a11y.showNote'),
          button: true,
          excludeSemantics: true,
          onTap: () => _showNote(context, note),
          child: InkWell(
            onTap: () => _showNote(context, note),
            customBorder: const CircleBorder(),
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Icon(
                Icons.sticky_note_2_outlined,
                size: 18,
                color: sage.inkLabel,
              ),
            ),
          ),
        ),
    ];
    final double marksWidth =
        (record.refused ? 48 : 0) +
        (isFrozen ? 24 : 0) +
        (note != null && !spacious ? 48 : 0);

    // The row's own label says all of this.
    final Widget title = ExcludeSemantics(
      child: Text(
        record.title,
        // Two lines fit the fixed row height only where no note follows.
        maxLines: spacious && note == null ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        style: titleStyle,
      ),
    );
    final Widget amountText = ExcludeSemantics(
      child: Text(
        amount,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: amountStyle,
      ),
    );

    final Category? c = category;
    final Widget? meta = density == FeedDensity.compact || c == null
        ? null
        : ExcludeSemantics(
            child: Row(
              children: <Widget>[
                CategoryMark(color: c.color, icon: c.icon, size: 20),
                const SizedBox(width: SageSpace.xs),
                Flexible(
                  child: Text(
                    c.shownTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(color: sage.inkSecondary),
                  ),
                ),
              ],
            ),
          );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double titleWidth = textWidth(context, record.title, titleStyle);
        final double amountWidth = textWidth(context, amount, amountStyle);
        final double room = constraints.maxWidth - marksWidth - SageSpace.sm;
        final bool oneLine =
            titleWidth + amountWidth <= room ||
            amountWidth <= constraints.maxWidth * _amountShare;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // The amount sits on the row's middle, level with the circle and
            // the grip.
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      title,
                      if (oneLine && meta != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: meta,
                        ),
                      if (!oneLine && meta == null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: amountText,
                        ),
                      if (!oneLine && meta != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            children: <Widget>[
                              Expanded(child: meta),
                              const SizedBox(width: SageSpace.sm),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: math.min(
                                    constraints.maxWidth * 0.7,
                                    room - _categoryIconRoom,
                                  ),
                                ),
                                child: amountText,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                // Beside both lines: a mark is taller than the title, and
                // above the second line it would stretch the row.
                ...marks,
                if (oneLine) ...<Widget>[
                  const SizedBox(width: SageSpace.sm),
                  amountText,
                ],
              ],
            ),
            if (spacious && note != null)
              Semantics(
                label: tr('feed.a11y.showNote'),
                button: true,
                excludeSemantics: true,
                onTap: () => _showNote(context, note),
                child: InkWell(
                  onTap: () => _showNote(context, note),
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: kMinInteractiveDimension,
                    ),
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.sticky_note_2_outlined,
                            size: 14,
                            color: sage.inkLabel,
                          ),
                        ),
                        const SizedBox(width: SageSpace.xs),
                        Expanded(
                          child: Text(
                            note,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The whole note.
void _showNote(BuildContext context, String note) {
  showDialog<void>(
    context: context,
    builder: (BuildContext context) => SageDialog(
      content: Text(note, style: Theme.of(context).textTheme.bodyLarge),
      actions: ChoiceGrid(
        choices: <(String, VoidCallback)>[
          (tr('common.close'), () => Navigator.of(context).pop()),
        ],
      ),
    ),
  );
}

/// Filled once paid. Becoming paid sends short rays out of it.
class _PaidCircle extends StatefulWidget {
  const _PaidCircle({required this.record, required this.onTap});

  final FeedRecord record;

  /// Null when frozen.
  final VoidCallback? onTap;

  @override
  State<_PaidCircle> createState() => _PaidCircleState();
}

class _PaidCircleState extends State<_PaidCircle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rays = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  @override
  void didUpdateWidget(_PaidCircle old) {
    super.didUpdateWidget(old);
    if (widget.record.isPaid &&
        !old.record.isPaid &&
        !MediaQuery.disableAnimationsOf(context)) {
      _rays.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _rays.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final bool paid = widget.record.isPaid;
    // Without an action it repeats what the row already says.
    return ExcludeSemantics(
      excluding: widget.onTap == null,
      child: Semantics(
        button: true,
        label: tr(
          'feed.bulk.${paid ? 'unmark' : 'mark'}.'
          '${widget.record.isIncome ? 'received' : 'paid'}',
        ),
        excludeSemantics: true,
        onTap: widget.onTap,
        child: InkWell(
          onTap: widget.onTap == null
              ? null
              : () {
                  HapticFeedback.lightImpact();
                  widget.onTap!();
                },
          customBorder: const CircleBorder(),
          child: SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: Center(
              child: SizedBox(
                width: 26,
                height: 26,
                child: CustomPaint(
                  foregroundPainter: _RaysPainter(
                    progress: _rays,
                    color: sage.accentStrong,
                  ),
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: paid ? sage.accent : Colors.transparent,
                        border: Border.all(
                          color: paid ? sage.accent : sage.border,
                          width: 1.5,
                        ),
                      ),
                      child: Icon(
                        Icons.check,
                        size: 15,
                        color: paid ? sage.accentOn : sage.border,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Eight thin strokes that travel outward and fade.
class _RaysPainter extends CustomPainter {
  _RaysPainter({required this.progress, required this.color})
    : super(repaint: progress);

  final Animation<double> progress;
  final Color color;

  static const int _count = 8;

  @override
  void paint(Canvas canvas, Size size) {
    final double t = progress.value;
    if (t == 0 || t == 1) return;
    final double eased = Curves.easeOutCubic.transform(t);
    final Offset centre = size.center(Offset.zero);
    final double inner = 12 + 6 * eased;
    final double outer = inner + 5 * (1 - t);
    final Paint paint = Paint()
      ..color = color.withValues(alpha: 0.7 * (1 - t))
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < _count; i++) {
      final double angle = i * 2 * math.pi / _count;
      final Offset dir = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(centre + dir * inner, centre + dir * outer, paint);
    }
  }

  @override
  bool shouldRepaint(_RaysPainter old) =>
      old.progress != progress || old.color != color;
}

/// Solid for mandatory, hollow for variable, in the category colour. Incomes
/// use the accent.
class _TypeMarker extends StatelessWidget {
  const _TypeMarker({required this.record, required this.category});

  final FeedRecord record;
  final Category? category;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final Color color = parseCategoryColor(category?.color) ?? sage.accent;
    final bool solid = record.isIncome || record.isMandatory;
    return Container(
      width: 3,
      height: 22,
      decoration: BoxDecoration(
        color: solid ? color : color.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

/// Background shown while a row is swiped.
class _SwipeAction extends StatelessWidget {
  const _SwipeAction({
    required this.alignment,
    required this.icon,
    required this.labelKey,
    required this.isDestructive,
  });

  final Alignment alignment;
  final IconData icon;
  final String labelKey;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final Color tint = isDestructive ? sage.dangerTint : sage.accentTint;
    final Color ink = isDestructive ? sage.danger : sage.accentStrong;
    // Feedback only: the row's circle and menu are the actions.
    return ExcludeSemantics(
      child: Container(
        color: tint,
        alignment: alignment,
        padding: const EdgeInsets.symmetric(horizontal: SageSpace.lg),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 20, color: ink),
            const SizedBox(width: SageSpace.sm),
            Text(
              tr(labelKey),
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: ink),
            ),
          ],
        ),
      ),
    );
  }
}

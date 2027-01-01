import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/format/currencies.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/core/ui/sage_widgets.dart';

/// Shows [value]; a tap opens a sheet of [options] titled [title].
class ChoiceField<T> extends StatelessWidget {
  const ChoiceField({
    required this.value,
    required this.options,
    required this.labelOf,
    required this.title,
    required this.onChanged,
    this.columns,
    this.search,
    super.key,
  });

  final T value;
  final List<T> options;
  final String Function(T) labelOf;
  final String title;
  final ValueChanged<T> onChanged;

  /// Lays short options out in a grid of this many columns, or of fewer where
  /// they would be too narrow to tap.
  final int? columns;

  /// Null shows no search field over the options.
  final ChoiceSearch? search;

  Future<void> _pick(BuildContext context) async {
    final (T,)? picked = await pickChoice<T>(
      context,
      title: title,
      options: options,
      value: value,
      labelOf: labelOf,
      columns: columns,
      search: search,
    );
    if (picked != null && picked.$1 != value) onChanged(picked.$1);
  }

  @override
  Widget build(BuildContext context) => TapField(
    onTap: () => _pick(context),
    decoration: const InputDecoration(suffixIcon: Icon(Icons.arrow_drop_down)),
    child: Text(
      labelOf(value),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyLarge,
    ),
  );
}

/// The texts of a search over choices.
typedef ChoiceSearch = ({String hint, String noneFound});

/// A sheet of [options] with [value] checked. The choice comes in a record,
/// so a null [T] is still a choice; null when dismissed. With [search], a
/// field above the list filters it by label.
Future<(T,)?> pickChoice<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required T value,
  required String Function(T) labelOf,
  int? columns,
  ChoiceSearch? search,
}) => showAdaptiveSheet<(T,)>(
  context,
  dragHandle: true,
  builder: (BuildContext _) => search == null
      ? _ChoiceSheet<T>(
          title: title,
          options: options,
          value: value,
          labelOf: labelOf,
          columns: columns,
        )
      : _SearchSheet<T>(
          title: title,
          options: options,
          value: value,
          labelOf: labelOf,
          search: search,
        ),
);

/// Keeps its height while the search shortens the list.
class _SearchSheet<T> extends StatefulWidget {
  const _SearchSheet({
    required this.title,
    required this.options,
    required this.value,
    required this.labelOf,
    required this.search,
  });

  final String title;
  final List<T> options;
  final T value;
  final String Function(T) labelOf;
  final ChoiceSearch search;

  @override
  State<_SearchSheet<T>> createState() => _SearchSheetState<T>();
}

class _SearchSheetState<T> extends State<_SearchSheet<T>> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final String query = _query.trim().toLowerCase();
    final List<T> shown = <T>[
      for (final T option in widget.options)
        if (widget.labelOf(option).toLowerCase().contains(query)) option,
    ];
    final double keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: SageSpace.md + keyboard),
        child: SizedBox(
          height: (MediaQuery.sizeOf(context).height - keyboard) * 0.75,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  SageSpace.gutter,
                  0,
                  SageSpace.gutter,
                  SageSpace.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SheetTitle(widget.title),
                    const SizedBox(height: SageSpace.md),
                    TextField(
                      autofocus: desktopInput,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search, size: 20),
                        hintText: widget.search.hint,
                        isDense: true,
                      ),
                      onChanged: (String value) =>
                          setState(() => _query = value),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: shown.isEmpty
                    ? EmptyState(message: widget.search.noneFound)
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (BuildContext context, int index) =>
                            _ChoiceTile<T>(
                              option: shown[index],
                              selected: shown[index] == widget.value,
                              labelOf: widget.labelOf,
                            ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Closes the sheet with [option].
class _ChoiceTile<T> extends StatelessWidget {
  const _ChoiceTile({
    required this.option,
    required this.selected,
    required this.labelOf,
  });

  final T option;
  final bool selected;
  final String Function(T) labelOf;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(labelOf(option)),
    trailing: selected
        ? Icon(Icons.check, color: context.sage.accentStrong)
        : null,
    selected: selected,
    onTap: () => Navigator.of(context).pop((option,)),
  );
}

class _ChoiceSheet<T> extends StatelessWidget {
  const _ChoiceSheet({
    required this.title,
    required this.options,
    required this.value,
    required this.labelOf,
    required this.columns,
  });

  final String title;
  final List<T> options;
  final T value;
  final String Function(T) labelOf;
  final int? columns;

  static const double _gridGap = SageSpace.xs;

  /// As many columns as leave each cell large enough to tap.
  static int _columnsIn(double width) =>
      (width - 2 * SageSpace.gutter + _gridGap) ~/
      (kMinInteractiveDimension + _gridGap);

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.only(bottom: SageSpace.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SageSpace.gutter,
              0,
              SageSpace.gutter,
              SageSpace.sm,
            ),
            child: SheetTitle(title),
          ),
          Flexible(
            child: columns == null
                ? ListView.builder(
                    shrinkWrap: true,
                    itemCount: options.length,
                    itemBuilder: (BuildContext context, int index) =>
                        _ChoiceTile<T>(
                          option: options[index],
                          selected: options[index] == value,
                          labelOf: labelOf,
                        ),
                  )
                : LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints box) =>
                        GridView.count(
                          shrinkWrap: true,
                          crossAxisCount: math.min(
                            columns!,
                            _columnsIn(box.maxWidth),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: SageSpace.gutter,
                          ),
                          mainAxisSpacing: _gridGap,
                          crossAxisSpacing: _gridGap,
                          children: <Widget>[
                            for (final T option in options)
                              _GridCell(
                                label: labelOf(option),
                                selected: option == value,
                                onTap: () =>
                                    Navigator.of(context).pop((option,)),
                              ),
                          ],
                        ),
                  ),
          ),
        ],
      ),
    ),
  );
}

class _GridCell extends StatelessWidget {
  const _GridCell({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? sage.accent : sage.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SageRadius.button),
          side: BorderSide(color: selected ? sage.accent : sage.border),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SageRadius.button),
          ),
          child: Center(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: selected ? sage.accentOn : null),
            ),
          ),
        ),
      ),
    );
  }
}

/// The currency choice: the current one, the common ones, then all others.
class CurrencyField extends StatelessWidget {
  const CurrencyField({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ChoiceField<String>(
    value: value,
    options: Currencies.offered(value),
    labelOf: (String code) => Currencies.label(code, context.locale.toString()),
    title: tr('space.fieldCurrency'),
    search: (
      hint: tr('space.currencySearch'),
      noneFound: tr('space.currencyNoneFound'),
    ),
    onChanged: onChanged,
  );
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/sage_widgets.dart';

/// Payment title with autocomplete from this Space's earlier titles. Uses
/// [RawAutocomplete] with the form's controller.
class TitleField extends ConsumerStatefulWidget {
  const TitleField({
    required this.controller,
    required this.spaceId,
    this.autofocus = false,
    super.key,
  });

  final TextEditingController controller;
  final String spaceId;
  final bool autofocus;

  static const int minimumPrefix = 2;

  static const Duration debounce = Duration(milliseconds: 250);

  @override
  ConsumerState<TitleField> createState() => _TitleFieldState();
}

class _TitleFieldState extends ConsumerState<TitleField> {
  /// Kept across rebuilds; [RawAutocomplete] tracks focus through it.
  final FocusNode _focus = FocusNode();

  /// About four rows.
  static const double _maxOverlayHeight = 200;

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;

    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focus,
      optionsBuilder: (TextEditingValue value) async {
        final String prefix = value.text.trim();
        if (prefix.length < TitleField.minimumPrefix) {
          return const Iterable<String>.empty();
        }
        // Debounce: a newer keystroke makes this call stale.
        await Future<void>.delayed(TitleField.debounce);
        if (!mounted || widget.controller.text.trim() != prefix) {
          return const Iterable<String>.empty();
        }
        final List<String> matches = await ref
            .read(repositoriesProvider)
            .payments
            .titleSuggestions(widget.spaceId, prefix);
        // Enter takes the marked option, at first the one in front. The typed
        // text stands there, unlisted, so only an arrow key marks a name.
        return <String>[
          value.text,
          for (final String match in matches)
            if (match.toLowerCase() != prefix.toLowerCase()) match,
        ];
      },
      fieldViewBuilder:
          (
            BuildContext context,
            TextEditingController field,
            FocusNode focus,
            VoidCallback onSubmitted,
          ) => TextField(
            controller: field,
            focusNode: focus,
            inputFormatters: titleLimit,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            onSubmitted: (String _) => onSubmitted(),
          ),
      optionsViewBuilder:
          (
            BuildContext context,
            void Function(String) onSelected,
            Iterable<String> options,
          ) => Material(
            color: sage.card,
            elevation: 4,
            borderRadius: BorderRadius.circular(SageRadius.input),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _maxOverlayHeight),
              child: ListView.separated(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                // Without the typed text in front.
                itemCount: options.length - 1,
                separatorBuilder: (BuildContext _, int _) => const Hairline(),
                itemBuilder: (BuildContext context, int index) {
                  final String name = options.elementAt(index + 1);
                  return _Suggestion(
                    name,
                    isMarked:
                        AutocompleteHighlightedOption.of(context) == index + 1,
                    onTap: () => onSelected(name),
                  );
                },
              ),
            ),
          ),
    );
  }
}

/// Scrolls into view while the arrow keys mark it.
class _Suggestion extends StatelessWidget {
  const _Suggestion(this.name, {required this.isMarked, required this.onTap});

  final String name;
  final bool isMarked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (isMarked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Scrollable.ensureVisible(context, alignment: 0.5);
      });
    }
    return Semantics(
      button: true,
      selected: isMarked,
      child: Ink(
        color: isMarked ? context.sage.accentTint : null,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(SageSpace.md),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
      ),
    );
  }
}

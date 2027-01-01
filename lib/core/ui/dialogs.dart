import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/character_limit.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/sage_widgets.dart';

/// The app's dialog: a centred title and body over [content], then [actions].
class SageDialog extends StatelessWidget {
  const SageDialog({
    this.title,
    this.body,
    this.content,
    this.actions,
    super.key,
  });

  final String? title;
  final String? body;
  final Widget? content;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final Widget? pinned = canPinActions(context) ? actions : null;
    final Widget? scrolling = pinned == null ? actions : null;
    return AlertDialog(
      scrollable: true,
      title: title == null
          ? null
          : SizedBox(
              width: _width,
              child: Text(
                title!,
                textAlign: TextAlign.center,
                style: text.titleMedium,
              ),
            ),
      contentPadding: EdgeInsets.fromLTRB(
        _padding,
        SageSpace.gutter,
        _padding,
        pinned == null ? _padding : SageSpace.lg,
      ),
      content: SizedBox(
        width: _width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (body != null)
              Text(body!, textAlign: TextAlign.center, style: text.bodyMedium),
            if (body != null && content != null)
              const SizedBox(height: SageSpace.md),
            ?content,
            if (scrolling != null) ...<Widget>[
              const SizedBox(height: SageSpace.lg),
              scrolling,
            ],
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        _padding,
        0,
        _padding,
        _padding,
      ),
      actions: pinned == null
          ? null
          : <Widget>[SizedBox(width: _width, child: pinned)],
    );
  }

  static const double _padding = 24;

  /// A phone narrows it.
  static const double _width = 400;
}

/// One of [choices], laid out by [ChoiceGrid]; null when dismissed.
Future<T?> choiceDialog<T>(
  BuildContext context, {
  required List<(String, T)> choices,
  String? title,
  String? body,
  int columns = 2,
  bool destructive = false,
  bool destructiveLast = false,
  bool primaryLast = false,
  bool dismissible = true,
}) => showDialog<T>(
  context: context,
  barrierDismissible: dismissible,
  builder: (BuildContext context) => PopScope(
    canPop: dismissible,
    child: SageDialog(
      title: title,
      body: body,
      actions: ChoiceGrid(
        columns: columns,
        destructive: destructive,
        destructiveLast: destructiveLast,
        primaryLast: primaryLast,
        choices: <(String, VoidCallback)>[
          for (final (String label, T value) in choices)
            (label, () => Navigator.of(context).pop(value)),
        ],
      ),
    ),
  ),
);

/// Returns false when dismissed.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  bool isDestructive = false,
}) async =>
    await choiceDialog<bool>(
      context,
      title: title,
      body: body,
      choices: <(String, bool)>[
        (tr('common.cancel'), false),
        (confirmLabel, true),
      ],
      destructiveLast: isDestructive,
      primaryLast: true,
    ) ??
    false;

/// Back asks before throwing away edits; [isDirty] is read on each press.
class DiscardGuard extends StatelessWidget {
  const DiscardGuard({required this.isDirty, required this.child, super.key});

  final bool Function() isDirty;
  final Widget child;

  /// Whether the edits may be thrown away; asks when there are any.
  Future<bool> mayDiscard(BuildContext context) async =>
      !isDirty() ||
      await confirmDialog(
        context,
        title: tr('common.discardTitle'),
        body: tr('common.discardBody'),
        confirmLabel: tr('common.discard'),
        isDestructive: true,
      );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (bool didPop, Object? _) async {
      if (didPop) return;
      final NavigatorState navigator = Navigator.of(context);
      if (await mayDiscard(context)) navigator.pop();
    },
    child: child,
  );
}

/// Closes the page or sheet that [context] stands in, even below an open
/// dialog. Does nothing when it is already closing.
void closeOwnRoute(BuildContext context, [Object? result]) {
  final ModalRoute<Object?>? route = ModalRoute.of(context);
  if (route == null || !route.isActive) return;
  final NavigatorState navigator = Navigator.of(context);
  if (route.isCurrent) {
    navigator.pop(result);
  } else {
    navigator.removeRoute(route, result);
  }
}

enum MandatoryChange { move, unpay, delete }

/// Confirmation before a mandatory payment is moved, unpaid or deleted.
Future<bool> confirmMandatory(BuildContext context, MandatoryChange change) =>
    confirmDialog(
      context,
      title: tr('payment.mandatoryConfirmTitle'),
      body: tr('payment.mandatoryConfirm.${change.name}'),
      confirmLabel: tr(switch (change) {
        MandatoryChange.move => 'common.move',
        MandatoryChange.unpay => 'feed.bulk.unmark.paid',
        MandatoryChange.delete => 'common.delete',
      }),
      isDestructive: change == MandatoryChange.delete,
    );

extension Say on ScaffoldMessengerState {
  /// A plain message in place of any shown one.
  void say(String message) => this
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Runs [save]. When it fails, says so and returns false.
Future<bool> saveOrSay(
  BuildContext context,
  Future<void> Function() save,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  try {
    await save();
    return true;
  } on Exception catch (e) {
    logFailure('save', e);
    messenger.say(tr('common.saveFailed'));
    return false;
  }
}

const Duration undoWindow = Duration(seconds: 5);

/// Shown after a deletion; the action takes it back. Stays until closed while
/// a screen reader is on.
void showUndoSnackbar(
  BuildContext context, {
  required String message,
  required VoidCallback onUndo,
}) {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final bool stays = MediaQuery.accessibleNavigationOf(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: undoWindow,
        persist: stays,
        showCloseIcon: stays,
        // The action slot takes only a label, so the button is in the content row.
        content: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: SageSpace.sm),
            _UndoButton(
              showsCountdown: !stays,
              onUndo: () {
                messenger.hideCurrentSnackBar();
                onUndo();
              },
            ),
          ],
        ),
      ),
    );
}

/// Undo button, with a ring that empties over [undoWindow] when
/// [showsCountdown] and animations are on.
class _UndoButton extends StatefulWidget {
  const _UndoButton({required this.showsCountdown, required this.onUndo});

  final bool showsCountdown;
  final VoidCallback onUndo;

  @override
  State<_UndoButton> createState() => _UndoButtonState();
}

class _UndoButtonState extends State<_UndoButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: undoWindow,
  )..reverse(from: 1);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color ink =
        Theme.of(context).snackBarTheme.actionTextColor ??
        context.sage.accentStrong;
    final bool showsRing =
        widget.showsCountdown && !MediaQuery.disableAnimationsOf(context);
    return TextButton(
      onPressed: widget.onUndo,
      style: TextButton.styleFrom(foregroundColor: ink),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (showsRing) ...<Widget>[
            SizedBox(
              width: 16,
              height: 16,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (BuildContext context, Widget? _) =>
                    CircularProgressIndicator(
                      value: _controller.value,
                      strokeWidth: 2,
                      color: ink,
                      backgroundColor: ink.withValues(alpha: 0.2),
                    ),
              ),
            ),
            const SizedBox(width: SageSpace.sm),
          ],
          Text(tr('common.undo')),
        ],
      ),
    );
  }
}

/// [columns] buttons a row; a short last row stretches to fill it.
class ChoiceGrid extends StatelessWidget {
  const ChoiceGrid({
    required this.choices,
    this.columns = 2,
    this.destructive = false,
    this.destructiveLast = false,
    this.primaryLast = false,
    super.key,
  });

  /// A null callback disables that choice.
  final List<(String, VoidCallback?)> choices;

  final int columns;

  /// Every choice in the danger colour.
  final bool destructive;

  /// Only the last one.
  final bool destructiveLast;

  /// The last one is filled: the confirming action.
  final bool primaryLast;

  @override
  Widget build(BuildContext context) {
    final ButtonStyle danger = OutlinedButton.styleFrom(
      foregroundColor: context.sage.danger,
    );
    Widget button((String, VoidCallback?) choice) {
      final bool last = identical(choice, choices.last);
      final bool red = destructive || (destructiveLast && last);
      final Widget label = Text(choice.$1, textAlign: TextAlign.center);
      if (primaryLast && last) {
        return FilledButton(
          onPressed: choice.$2,
          style: red ? DangerButton.styleOf(context) : null,
          child: label,
        );
      }
      return OutlinedButton(
        onPressed: choice.$2,
        style: red ? danger : null,
        child: label,
      );
    }

    return Column(
      spacing: SageSpace.sm,
      children: <Widget>[
        for (int i = 0; i < choices.length; i += columns)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SageSpace.sm,
              children: <Widget>[
                for (final (String, VoidCallback?) choice
                    in choices.skip(i).take(columns))
                  Expanded(child: button(choice)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Typed text, trimmed; null when cancelled. Without [allowEmpty] the
/// confirming button waits for some text. [digitsOnly] refuses other characters.
Future<String?> textDialog(
  BuildContext context, {
  required String title,
  String? body,
  String initial = '',
  String? hint,
  String? confirmLabel,
  int? maxLength,
  int maxLines = 1,
  bool allowEmpty = true,
  bool digitsOnly = false,
  TextInputType? keyboardType,
  TextCapitalization capitalization = TextCapitalization.words,
}) => showDialog<String>(
  context: context,
  builder: (BuildContext context) => _TextDialog(
    title: title,
    body: body,
    initial: initial,
    field: (TextEditingController controller, VoidCallback submit) => TextField(
      controller: controller,
      autofocus: true,
      maxLength: maxLength,
      inputFormatters: <TextInputFormatter>[
        if (digitsOnly) FilteringTextInputFormatter.digitsOnly,
        if (maxLength != null) CharacterLimit(maxLength),
      ],
      buildCounter: characterCounter(controller),
      maxLines: maxLines,
      minLines: 1,
      keyboardType: keyboardType,
      textCapitalization: capitalization,
      decoration: InputDecoration(hintText: hint, hintMaxLines: 2),
      onSubmitted: (String _) => submit(),
    ),
    confirmLabel: confirmLabel ?? tr('common.save'),
    allowEmpty: allowEmpty,
  ),
);

/// Owns its controller: the dialog outlives the future during its exit.
class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.body,
    required this.initial,
    required this.field,
    required this.confirmLabel,
    required this.allowEmpty,
  });

  final String title;
  final String? body;
  final String initial;
  final Widget Function(TextEditingController, VoidCallback submit) field;
  final String confirmLabel;
  final bool allowEmpty;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  )..addListener(() => setState(() {}));

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _text => _controller.text.trim();

  bool get _ready => widget.allowEmpty || _text.isNotEmpty;

  void _submit() {
    if (_ready) Navigator.of(context).pop(_text);
  }

  @override
  Widget build(BuildContext context) => SageDialog(
    title: widget.title,
    body: widget.body,
    content: widget.field(_controller, _submit),
    actions: ChoiceGrid(
      choices: <(String, VoidCallback?)>[
        (tr('common.cancel'), () => Navigator.of(context).pop()),
        (widget.confirmLabel, _ready ? _submit : null),
      ],
      primaryLast: true,
    ),
  );
}

/// A destructive confirmation that stays disabled until [word] is typed.
Future<bool> typedConfirmDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String word,
  required String confirmLabel,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (BuildContext _) => _TypedConfirmDialog(
        title: title,
        body: body,
        word: word,
        confirmLabel: confirmLabel,
      ),
    ) ??
    false;

class _TypedConfirmDialog extends StatefulWidget {
  const _TypedConfirmDialog({
    required this.title,
    required this.body,
    required this.word,
    required this.confirmLabel,
  });

  final String title;
  final String body;
  final String word;
  final String confirmLabel;

  @override
  State<_TypedConfirmDialog> createState() => _TypedConfirmDialogState();
}

class _TypedConfirmDialogState extends State<_TypedConfirmDialog> {
  final TextEditingController _typed = TextEditingController();

  @override
  void initState() {
    super.initState();
    _typed.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool matches =
        _typed.text.trim().toLowerCase() == widget.word.trim().toLowerCase();
    return SageDialog(
      title: widget.title,
      body: widget.body,
      content: TextField(
        controller: _typed,
        autofocus: true,
        autocorrect: false,
      ),
      actions: ChoiceGrid(
        choices: <(String, VoidCallback?)>[
          (tr('common.cancel'), () => Navigator.of(context).pop(false)),
          (
            widget.confirmLabel,
            matches ? () => Navigator.of(context).pop(true) : null,
          ),
        ],
        destructiveLast: true,
        primaryLast: true,
      ),
    );
  }
}

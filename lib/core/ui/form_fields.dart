import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/currencies.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/device_region.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/format/money_input.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/amount_formatter.dart';
import 'package:sielto/core/ui/character_limit.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/period/freeze.dart';
import 'package:sielto/domain/value/calendar_date.dart';

/// Text limits. The server's CHECKs mirror all but [dayTitle], which stays on
/// the device.
abstract final class TextLimits {
  static const int title = 100;
  static const int name = 40;
  static const int deviceName = 60;
  static const int dayTitle = 200;
  static const int reason = 500;
  static const int note = noteLimit;
}

/// Caps a title without a counter under the field.
const List<TextInputFormatter> titleLimit = <TextInputFormatter>[
  CharacterLimit(TextLimits.title),
];

const List<TextInputFormatter> nameLimit = <TextInputFormatter>[
  CharacterLimit(TextLimits.name),
];

/// A form's main action: stays on screen, above the keyboard, while the
/// fields scroll. On a low screen it steps aside while the keyboard is open:
/// both together leave no room for the focused field. Goes in
/// `Scaffold.bottomNavigationBar`.
class FormActionBar extends StatelessWidget {
  const FormActionBar({required this.child, this.onDelete, super.key});

  final Widget child;

  /// A Delete button beside [child].
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final double keyboard = MediaQuery.viewInsetsOf(context).bottom;
    if (keyboard > 0 && isLow(context)) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: ColoredBox(
        color: context.sage.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              SageSpace.formGutter,
              SageSpace.sm,
              SageSpace.formGutter,
              SageSpace.md,
            ),
            child: onDelete == null
                ? child
                : Row(
                    children: <Widget>[
                      Expanded(
                        child: DangerButton(
                          label: tr('common.delete'),
                          onPressed: onDelete,
                        ),
                      ),
                      const SizedBox(width: SageSpace.sm),
                      Expanded(child: child),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// A small form in a bottom sheet: centred title and text, fields, and a
/// full-width action.
class FormSheet extends StatelessWidget {
  const FormSheet({
    required this.title,
    required this.body,
    required this.children,
    required this.action,
    super.key,
  });

  final String title;
  final String body;
  final List<Widget> children;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final bool pinsAction = canPinActions(context);
    final List<Widget> actionRow = <Widget>[
      const SizedBox(height: SageSpace.lg),
      action,
    ];
    return Padding(
      padding: EdgeInsets.only(
        left: SageSpace.formGutter,
        right: SageSpace.formGutter,
        top: SageSpace.lg,
        bottom: MediaQuery.viewInsetsOf(context).bottom + SageSpace.lg,
      ),
      // Clear of the system navigation bar.
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SheetTitle(title),
                    const SizedBox(height: SageSpace.sm),
                    Text(
                      body,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium,
                    ),
                    const SizedBox(height: SageSpace.lg),
                    ...children,
                    if (!pinsAction) ...actionRow,
                  ],
                ),
              ),
            ),
            if (pinsAction) ...actionRow,
          ],
        ),
      ),
    );
  }
}

/// Weeks in the date picker start on Monday, as in the Calendar.
Locale? pickerLocale(BuildContext context) =>
    context.locale.languageCode == 'en' ? const Locale('en', 'GB') : null;

/// The one span every record date picker offers. Null when dismissed.
/// [last] caps the choice, as a fixed deadline does.
Future<CalendarDate?> pickDate(
  BuildContext context,
  CalendarDate initial, {
  CalendarDate? last,
}) async {
  // Keeps the keyboard closed after the picker.
  FocusManager.instance.primaryFocus?.unfocus();
  final DateTime? picked = await showDatePicker(
    initialEntryMode: isWide(context)
        ? DatePickerEntryMode.calendarOnly
        : DatePickerEntryMode.calendar,
    context: context,
    locale: pickerLocale(context),
    initialDate: (last != null && initial.isAfter(last) ? last : initial)
        .toUtcMidnight(),
    firstDate: DateTime.utc(initial.year - 10),
    lastDate: last?.toUtcMidnight() ?? DateTime.utc(initial.year + 15),
  );
  return picked == null ? null : CalendarDate.fromDateTime(picked);
}

/// Digits grouped in the device region's separators; parsing happens on
/// save.
class MoneyField extends StatefulWidget {
  const MoneyField({
    required this.controller,
    required this.money,
    this.enabled = true,
    this.autofocus = false,
    this.hintText,
    this.onSubmitted,
    super.key,
  });

  final TextEditingController controller;
  final MoneyFormat money;
  final bool enabled;
  final bool autofocus;
  final String? hintText;
  final ValueChanged<String>? onSubmitted;

  @override
  State<MoneyField> createState() => _MoneyFieldState();
}

class _MoneyFieldState extends State<MoneyField> {
  late AmountFormatter _formatter;

  bool get _cents => Currencies.hasCents(widget.money.currencyCode);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_normalize);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _formatter = AmountFormatter(
      DeviceRegion.numberLocale(Localizations.localeOf(context)),
      cents: _cents,
    );
    // The form may listen with setState, which is not allowed mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _normalize());
  }

  @override
  void didUpdateWidget(MoneyField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_normalize);
    widget.controller.addListener(_normalize);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_normalize);
    super.dispose();
  }

  /// Text set in code, such as a saved amount, gets the typed grouping.
  void _normalize() {
    if (!mounted) return;
    final String text = _formatter.normalize(widget.controller.text);
    if (text == widget.controller.text) return;
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    enabled: widget.enabled,
    autofocus: widget.autofocus,
    keyboardType: TextInputType.numberWithOptions(decimal: _cents),
    inputFormatters: <TextInputFormatter>[_formatter],
    decoration: InputDecoration(
      suffixText: widget.money.symbol,
      hintText: widget.hintText,
    ),
    onSubmitted: widget.onSubmitted,
  );
}

/// A read-only field that acts when tapped, drawn like a text field.
class TapField extends StatelessWidget {
  const TapField({
    required this.onTap,
    required this.decoration,
    required this.child,
    super.key,
  });

  /// Null turns the field off.
  final VoidCallback? onTap;
  final InputDecoration decoration;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(SageRadius.input),
      child: InputDecorator(
        decoration: decoration.copyWith(enabled: onTap != null),
        child: child,
      ),
    ),
  );
}

/// Tappable date field.
class DateField extends StatelessWidget {
  const DateField({
    required this.label,
    required this.onTap,
    this.warn = false,
    super.key,
  });

  final String label;

  /// Null when the period is frozen.
  final VoidCallback? onTap;

  final bool warn;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final bool enabled = onTap != null;
    return TapField(
      onTap: onTap,
      decoration: InputDecoration(
        suffixIcon: Icon(
          Icons.calendar_today_outlined,
          size: 18,
          color: enabled ? sage.inkLabel : sage.inkDisabled,
        ),
        enabledBorder: warn
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(SageRadius.input),
                borderSide: BorderSide(color: sage.warning),
              )
            : null,
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(color: enabled ? sage.ink : sage.inkDisabled),
      ),
    );
  }
}

final RegExp _addedStamp = RegExp(r'\[added (\d{4}-\d{2}-\d{2})\]: ');

/// A note as the reader sees it: the stored date stamps of appended text in
/// the reader's language. A typed stamp with an impossible date stays as it is.
String shownNote(BuildContext context, String note) {
  final DateLabels dates = context.dates;
  return note.replaceAllMapped(_addedStamp, (Match m) {
    final CalendarDate day;
    try {
      day = CalendarDate.parse(m[1]!);
    } on FormatException {
      return m[0]!;
    }
    return tr(
      'freeze.addedOn',
      namedArgs: <String, String>{'date': dates.full(day)},
    );
  });
}

/// Notes. In a frozen period the stored note is shown and new text goes to
/// [added], to be appended.
class NotesField extends StatelessWidget {
  const NotesField({
    required this.label,
    required this.controller,
    required this.added,
    required this.frozen,
    this.existing,
    super.key,
  });

  final String label;
  final TextEditingController controller;
  final TextEditingController added;
  final bool frozen;
  final String? existing;

  @override
  Widget build(BuildContext context) {
    final String? note = existing?.trim().isEmpty ?? true ? null : existing;
    Widget field(TextEditingController controller, {String? hint}) => TextField(
      controller: controller,
      maxLines: 3,
      maxLength: TextLimits.note,
      inputFormatters: const <TextInputFormatter>[
        CharacterLimit(TextLimits.note),
      ],
      buildCounter: characterCounter(controller),
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(hintText: hint),
    );
    if (!frozen) {
      return LabelledField(label: label, child: field(controller));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (note != null) ...<Widget>[
          LabelledField(
            label: label,
            child: SageCard(
              child: Text(
                shownNote(context, note),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ),
          const SizedBox(height: SageSpace.lg),
        ],
        LabelledField(
          label: tr('freeze.addNote'),
          child: field(added, hint: tr('freeze.addNoteHint')),
        ),
      ],
    );
  }
}

/// Obscured text with a show/hide toggle.
class SecretField extends StatefulWidget {
  const SecretField({
    required this.controller,
    this.autofocus = false,
    this.errorText,
    this.selectOnError = false,
    this.onSubmitted,
    super.key,
  });

  final TextEditingController controller;
  final bool autofocus;
  final String? errorText;

  /// Selects the text when [errorText] appears, so typing replaces it. For
  /// errors that come after a check, not while typing.
  final bool selectOnError;
  final ValueChanged<String>? onSubmitted;

  @override
  State<SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<SecretField> {
  final FocusNode _focus = FocusNode();
  bool _hidden = true;

  @override
  void didUpdateWidget(SecretField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectOnError &&
        widget.errorText != null &&
        oldWidget.errorText == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _focus.requestFocus();
        widget.controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.controller.text.length,
        );
      });
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    focusNode: _focus,
    autofocus: widget.autofocus,
    obscureText: _hidden,
    autocorrect: false,
    enableSuggestions: false,
    onSubmitted: widget.onSubmitted,
    decoration: InputDecoration(
      errorText: widget.errorText,
      suffixIcon: IconButton(
        tooltip: tr(_hidden ? 'common.show' : 'common.hide'),
        icon: Icon(
          _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        ),
        onPressed: () => setState(() => _hidden = !_hidden),
      ),
    ),
  );
}

/// One amount in a sheet. With [optional], an empty field saves null.
Future<void> showAmountSheet(
  BuildContext context, {
  required String title,
  required String body,
  required MoneyFormat money,
  required Decimal? initial,
  required Future<void> Function(Decimal?) onSave,
  bool optional = false,
  String? hint,
}) => showAdaptiveSheet<void>(
  context,
  builder: (BuildContext _) => _AmountSheet(
    title: title,
    body: body,
    money: money,
    initial: initial,
    onSave: onSave,
    optional: optional,
    hint: hint,
  ),
);

class _AmountSheet extends StatefulWidget {
  const _AmountSheet({
    required this.title,
    required this.body,
    required this.money,
    required this.initial,
    required this.onSave,
    required this.optional,
    required this.hint,
  });

  final String title;
  final String body;
  final MoneyFormat money;
  final Decimal? initial;
  final Future<void> Function(Decimal?) onSave;
  final bool optional;
  final String? hint;

  @override
  State<_AmountSheet> createState() => _AmountSheetState();
}

class _AmountSheetState extends State<_AmountSheet> {
  late final TextEditingController _amount = TextEditingController(
    text: moneyText(widget.initial),
  )..addListener(() => setState(() {}));
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  bool get _empty => _amount.text.trim().isEmpty;

  Decimal? get _parsed => parseAmount(_amount.text);

  bool get _valid => _empty ? widget.optional : _parsed != null;

  Future<void> _save() async {
    if (!_valid || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(_empty ? null : _parsed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (mounted) closeOwnRoute(context);
  }

  @override
  Widget build(BuildContext context) => FormSheet(
    title: widget.title,
    body: widget.body,
    action: FilledButton(
      onPressed: _valid && !_saving ? _save : null,
      child: Text(tr('common.save')),
    ),
    children: <Widget>[
      MoneyField(
        controller: _amount,
        money: widget.money,
        autofocus: true,
        hintText: widget.hint,
        onSubmitted: (String _) => _save(),
      ),
    ],
  );
}

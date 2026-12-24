import 'package:flutter/widgets.dart';

/// Rebuilds everything under [child] when the language changes. `tr()` reads
/// no inherited widget, so a const widget would keep its text in the old one.
class LocaleRebuilder extends StatefulWidget {
  const LocaleRebuilder({required this.child, super.key});

  final Widget child;

  @override
  State<LocaleRebuilder> createState() => _LocaleRebuilderState();
}

class _LocaleRebuilderState extends State<LocaleRebuilder> {
  Locale? _locale;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Locale locale = Localizations.localeOf(context);
    final bool changed = _locale != null && _locale != locale;
    _locale = locale;
    if (!changed) return;
    void rebuild(Element element) {
      element
        ..markNeedsBuild()
        ..visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

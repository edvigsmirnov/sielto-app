import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/features/onboarding/onboarding_scaffold.dart';
import 'package:sielto/features/security/decryption_failure_page.dart';
import 'package:sielto/features/security/recovery_key.dart';

/// Linux without a keyring: the database password, set once and asked at
/// every start. With [onRetryKeyring], the key is in a keyring that did not
/// open, so the page asks for no password.
class PassphrasePage extends StatefulWidget {
  const PassphrasePage({
    required this.firstRun,
    required this.canRecover,
    required this.onSubmit,
    required this.onRecover,
    required this.onStartOver,
    this.onRetryKeyring,
    super.key,
  });

  final bool firstRun;
  final bool canRecover;

  /// False for a wrong password.
  final Future<bool> Function(String passphrase) onSubmit;

  /// False for a wrong Recovery Key.
  final Future<bool> Function(String recoveryKey, String passphrase) onRecover;
  final Future<void> Function() onStartOver;
  final Future<void> Function()? onRetryKeyring;

  @override
  State<PassphrasePage> createState() => _PassphrasePageState();
}

class _PassphrasePageState extends State<PassphrasePage> {
  final TextEditingController _password = TextEditingController();
  final TextEditingController _recoveryKey = TextEditingController();
  final NewRecoveryKey _next = NewRecoveryKey();
  bool _forgot = false;
  bool _busy = false;
  bool _wrong = false;
  bool _failed = false;

  @override
  void dispose() {
    _password.dispose();
    _recoveryKey.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _continue({required bool newPassword}) => _run(
    () => _forgot
        ? widget.onRecover(_recoveryKey.text, _next.first.text)
        : widget.onSubmit(newPassword ? _next.first.text : _password.text),
  );

  Future<void> _run(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _wrong = false;
      _failed = false;
    });
    final bool ok;
    try {
      ok = await action();
    } on Exception {
      // A file or the key store failed; the page stays usable.
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
      return;
    }
    if (mounted && !ok) {
      setState(() {
        _busy = false;
        _wrong = true;
      });
    }
  }

  Future<void> _retryKeyring() async {
    setState(() => _busy = true);
    await widget.onRetryKeyring!();
    if (mounted) setState(() => _busy = false);
  }

  String? _errorText(String wrongKey) => _failed
      ? tr('common.loadFailed')
      : _wrong
      ? tr(wrongKey)
      : null;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final bool keyring = widget.onRetryKeyring != null;
    final bool newPassword = widget.firstRun || _forgot;
    final String? explanation = switch ((_forgot, keyring)) {
      (true, _) when widget.canRecover => null,
      (true, true) => 'decryption.noRecoveryKey',
      (true, false) => 'passphrase.noRecovery',
      (false, true) => 'passphrase.keyringBody',
      (false, false) => widget.firstRun ? 'passphrase.why' : null,
    };
    return Scaffold(
      backgroundColor: context.sage.surface,
      body: SafeArea(
        child: SetupFrame(
          child: ListenableBuilder(
            listenable: _next.listenable,
            builder: (BuildContext context, Widget? _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.lock_outline,
                  size: 44,
                  color: context.sage.inkSecondary,
                ),
                const SizedBox(height: SageSpace.md),
                Text(
                  tr(
                    widget.firstRun
                        ? 'passphrase.setTitle'
                        : _forgot
                        ? 'passphrase.forgotTitle'
                        : keyring
                        ? 'passphrase.keyringTitle'
                        : 'passphrase.enterTitle',
                  ),
                  style: text.titleLarge,
                  textAlign: TextAlign.center,
                ),
                if (explanation != null) ...<Widget>[
                  const SizedBox(height: SageSpace.sm),
                  Text(
                    tr(explanation),
                    style: text.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: SageSpace.lg),
                if (_forgot && widget.canRecover) ...<Widget>[
                  LabelledField(
                    label: tr('recovery.title'),
                    child: SecretField(
                      controller: _recoveryKey,
                      autofocus: true,
                      errorText: _errorText('recovery.wrongKey'),
                    ),
                  ),
                  const SizedBox(height: SageSpace.lg),
                ],
                if (newPassword && (!_forgot || widget.canRecover))
                  NewRecoveryKeyFields(
                    draft: _next,
                    onDone: _busy
                        ? null
                        : () => _continue(newPassword: newPassword),
                  )
                else if (!_forgot && !keyring)
                  SecretField(
                    controller: _password,
                    autofocus: true,
                    errorText: _errorText('passphrase.wrong'),
                    onSubmitted: (_) =>
                        _run(() => widget.onSubmit(_password.text)),
                  ),
                const SizedBox(height: SageSpace.xl),
                if (!_forgot && keyring)
                  FilledButton(
                    onPressed: _busy ? null : _retryKeyring,
                    child: Text(tr('devices.tryAgain')),
                  )
                else if (!_forgot || widget.canRecover)
                  FilledButton(
                    onPressed: _busy || (newPassword && !_next.valid)
                        ? null
                        : () => _continue(newPassword: newPassword),
                    child: Text(
                      tr(_busy ? 'recovery.working' : 'common.continue'),
                    ),
                  ),
                if (!widget.firstRun) ...<Widget>[
                  const SizedBox(height: SageSpace.sm),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _forgot = !_forgot;
                            _wrong = false;
                          }),
                    child: Text(
                      tr(
                        _forgot
                            ? 'common.cancel'
                            : keyring
                            ? 'decryption.enterRecoveryKey'
                            : 'passphrase.forgot',
                      ),
                    ),
                  ),
                ],
                if (_forgot)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => confirmStartOver(context, widget.onStartOver),
                    style: TextButton.styleFrom(
                      foregroundColor: context.sage.danger,
                    ),
                    child: Text(tr('decryption.startOver')),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/security/pin_store.dart';
import 'package:sielto/features/security/recovery_key.dart';

const int pinMinLength = 4;
const int pinMaxLength = 6;

/// The clock that measures [lockGraceProvider].
final Provider<DateTime Function()> lockNowProvider =
    Provider<DateTime Function()>((Ref ref) => DateTime.now);

/// Time in the background before the lock returns.
final Provider<Duration> lockGraceProvider = Provider<Duration>(
  (Ref ref) => const Duration(seconds: 45),
);

final Provider<PinStore> pinStoreProvider = Provider<PinStore>(
  (Ref ref) => const PinStore(),
);

class AppLockEnabledController extends Notifier<bool> {
  @override
  bool build() =>
      ref.watch(localSettingsProvider).appLockEnabled &&
      // The PIN needs the keyring; the start password already guards the app.
      !ref.watch(keyManagerProvider).usesPassphrase;

  /// With biometrics too, where the device has them.
  Future<void> enable(String pin) async {
    await ref.read(pinStoreProvider).set(pin);
    await ref.read(localSettingsProvider).setAppLockEnabled(value: true);
    state = true;
    if (await ref.read(biometricAvailableProvider.future)) {
      await ref.read(biometricUnlockProvider.notifier).set(value: true);
    }
  }

  Future<void> disable() async {
    await ref.read(pinStoreProvider).clear();
    await ref.read(localSettingsProvider).setAppLockEnabled(value: false);
    await ref.read(biometricUnlockProvider.notifier).set(value: false);
    state = false;
  }
}

final NotifierProvider<AppLockEnabledController, bool> appLockEnabledProvider =
    NotifierProvider<AppLockEnabledController, bool>(
      AppLockEnabledController.new,
    );

class BiometricUnlockController extends Notifier<bool> {
  @override
  bool build() => ref.watch(localSettingsProvider).appLockBiometric;

  Future<void> set({required bool value}) async {
    await ref.read(localSettingsProvider).setAppLockBiometric(value: value);
    state = value;
  }
}

final NotifierProvider<BiometricUnlockController, bool>
biometricUnlockProvider = NotifierProvider<BiometricUnlockController, bool>(
  BiometricUnlockController.new,
);

/// local_auth has no Linux backend. Asked again whenever the app returns, since
/// a fingerprint can be added in the settings of the phone.
final FutureProvider<bool> biometricAvailableProvider = FutureProvider<bool>((
  Ref ref,
) async {
  if (Platform.isLinux) return false;
  final AppLifecycleListener lifecycle = AppLifecycleListener(
    onResume: ref.invalidateSelf,
  );
  ref.onDispose(lifecycle.dispose);
  final LocalAuthentication auth = LocalAuthentication();
  try {
    // On Android a screen PIN alone counts as supported.
    return Platform.isAndroid
        ? (await auth.getAvailableBiometrics()).isNotEmpty
        : await auth.isDeviceSupported();
  } on Exception {
    return false;
  }
});

enum BiometricResult {
  passed,

  /// The prompt was closed, or it has said itself what went wrong.
  notPassed,

  /// No prompt could be shown: locked out, or nothing enrolled.
  unavailable,
}

/// Never falls back to the PIN of the device, except on Windows, where Windows
/// Hello always takes its own PIN too. The prompt shows [reason]. [retries]
/// more tries after a system cancel while in the foreground.
Future<BiometricResult> authenticateBiometric({
  required String reason,
  int retries = 0,
}) async {
  try {
    return await LocalAuthentication().authenticate(
          localizedReason: reason,
          // The Windows plugin throws an UnsupportedError on true.
          biometricOnly: defaultTargetPlatform != TargetPlatform.windows,
        )
        ? BiometricResult.passed
        : BiometricResult.notPassed;
  } on LocalAuthException catch (e) {
    if (retries > 0 &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        (e.code == LocalAuthExceptionCode.systemCanceled ||
            e.code == LocalAuthExceptionCode.uiUnavailable)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return authenticateBiometric(reason: reason, retries: retries - 1);
    }
    return switch (e.code) {
      LocalAuthExceptionCode.authInProgress ||
      LocalAuthExceptionCode.userCanceled ||
      LocalAuthExceptionCode.systemCanceled ||
      LocalAuthExceptionCode.timeout ||
      LocalAuthExceptionCode.userRequestedFallback => BiometricResult.notPassed,
      _ => BiometricResult.unavailable,
    };
  } on Exception catch (e) {
    logFailure('ask for biometrics', e);
    return BiometricResult.unavailable;
  }
}

/// The lock screen covers the app's own navigator, so the Recovery Key prompt
/// and the page for a new PIN open in this one.
final GlobalKey<NavigatorState> _lockNavigator = GlobalKey<NavigatorState>();

/// True while the lock screen is up. Locked at a cold start, and again after
/// [lockGraceProvider] in the background.
class AppLockController extends Notifier<bool> with WidgetsBindingObserver {
  DateTime? _hiddenAt;

  /// Runs on when the clock is set back, but stands still while a phone
  /// sleeps, so the time away is measured both ways.
  final Stopwatch _sinceHidden = Stopwatch();

  @override
  bool build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() => WidgetsBinding.instance.removeObserver(this));
    return ref.read(appLockEnabledProvider);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _startCounting();
      case AppLifecycleState.inactive:
        // Also a window that is visible again without the focus.
        _lockAfterGrace();
        // Wayland reports a minimised window as one without the focus.
        Platform.isLinux ? _startCounting() : _stopCounting();
      case AppLifecycleState.resumed:
        _lockAfterGrace();
        _stopCounting();
      case AppLifecycleState.detached:
        break;
    }
  }

  void _startCounting() {
    _hiddenAt ??= ref.read(lockNowProvider)();
    _sinceHidden.start();
  }

  void _stopCounting() {
    _hiddenAt = null;
    _sinceHidden
      ..stop()
      ..reset();
  }

  void _lockAfterGrace() {
    final DateTime? hiddenAt = _hiddenAt;
    if (hiddenAt == null || !ref.read(appLockEnabledProvider)) return;
    final Duration grace = ref.read(lockGraceProvider);
    final Duration away = ref.read(lockNowProvider)().difference(hiddenAt);
    if (!away.isNegative && away < grace && _sinceHidden.elapsed < grace) {
      return;
    }
    state = true;
    // A confirmed Recovery Key counts no longer. Its prompt stays, since the
    // key may come from another app.
    _lockNavigator.currentState?.popUntil(
      (Route<dynamic> r) => r.isFirst || r is! PageRoute<dynamic>,
    );
  }

  /// Back closes what the lock screen opened, else leaves the app. It never
  /// closes a page under the lock screen.
  @override
  Future<bool> didPopRoute() async {
    if (!state) return false;
    final NavigatorState? navigator = _lockNavigator.currentState;
    if (navigator != null && navigator.canPop()) {
      await navigator.maybePop();
    } else {
      unawaited(SystemNavigator.pop());
    }
    return true;
  }

  void unlock() => state = false;
}

final NotifierProvider<AppLockController, bool> appLockProvider =
    NotifierProvider<AppLockController, bool>(AppLockController.new);

/// Covers [child] with the lock screen while locked.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate> {
  /// Whether Back has something to close in the app under the lock.
  bool _appHandlesBack = false;

  /// Kept from the system while locked: Back then belongs to the lock screen.
  bool _noteAppBack(NavigationNotification notification) {
    _appHandlesBack = notification.canHandlePop;
    return ref.read(appLockProvider);
  }

  @override
  Widget build(BuildContext context) {
    final bool locked = ref.watch(appLockProvider);
    // The lock screen's navigator told the system about its own pages.
    ref.listen(appLockProvider, (bool? _, bool locked) {
      if (!locked) {
        unawaited(SystemNavigator.setFrameworkHandlesBack(_appHandlesBack));
      }
    });
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // Hidden from screen readers too, or they would read out the money.
        ExcludeSemantics(
          excluding: locked,
          child: ExcludeFocus(
            excluding: locked,
            child: IgnorePointer(
              ignoring: locked,
              child: NotificationListener<NavigationNotification>(
                onNotification: _noteAppBack,
                child: widget.child,
              ),
            ),
          ),
        ),
        // Appears at once, fades out.
        AnimatedSwitcher(
          duration: Duration.zero,
          reverseDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
          child: locked ? const _LockScreen() : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _LockScreen extends ConsumerStatefulWidget {
  const _LockScreen();

  @override
  ConsumerState<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<_LockScreen> {
  late final AppLifecycleListener _lifecycle;
  final FocusScopeNode _focus = FocusScopeNode();

  /// Locked in a window without the focus: the prompt waits for it.
  bool _hidden =
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive;
  bool _authenticating = false;
  bool _promptAgain = false;

  @override
  void initState() {
    super.initState();
    // A prompt cancelled by the phone's own unlock is asked again on return.
    _lifecycle = AppLifecycleListener(
      onHide: () => _hidden = true,
      onResume: () {
        if (!_hidden) return;
        _hidden = false;
        unawaited(_autoPrompt());
      },
    );
    FocusManager.instance.addListener(_keepFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    _focus.dispose();
    _lifecycle.dispose();
    super.dispose();
  }

  /// A page that opens under the lock takes the focus from the PIN.
  void _keepFocus() {
    if (!_focus.hasFocus) _focus.requestFocus();
  }

  Future<void> _start() async {
    bool pinLost;
    try {
      pinLost = !await ref.read(pinStoreProvider).isSet();
    } on PlatformException {
      // The keystore may still hold the PIN, so the lock stays.
      pinLost = false;
    }
    if (pinLost) {
      // No way to check a PIN, so no lock.
      await ref.read(appLockEnabledProvider.notifier).disable();
      ref.read(appLockProvider.notifier).unlock();
      return;
    }
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _autoPrompt();
  }

  Future<void> _autoPrompt() async {
    if (!mounted || !ref.read(biometricUnlockProvider)) return;
    if (_authenticating) {
      _promptAgain = true;
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (mounted &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      await _biometric(retries: 2);
    }
  }

  Future<BiometricResult> _biometric({int retries = 0}) async {
    if (_authenticating) return BiometricResult.notPassed;
    _authenticating = true;
    final BiometricResult result = await authenticateBiometric(
      reason: tr('lock.biometricReason'),
      retries: retries,
    );
    _authenticating = false;
    if (!mounted) return result;
    if (result == BiometricResult.passed) {
      ref.read(appLockProvider.notifier).unlock();
    } else if (_promptAgain) {
      _promptAgain = false;
      await _autoPrompt();
    }
    return result;
  }

  @override
  Widget build(BuildContext context) => Material(
    color: context.sage.surface,
    child: FocusScope(
      node: _focus,
      child: HeroControllerScope.none(
        child: Navigator(
          key: _lockNavigator,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => _UnlockPage(onBiometric: _biometric),
          ),
        ),
      ),
    ),
  );
}

/// Asks for the PIN. Without it, the Recovery Key allows a new one.
class _UnlockPage extends ConsumerStatefulWidget {
  const _UnlockPage({required this.onBiometric});

  final Future<BiometricResult> Function() onBiometric;

  @override
  ConsumerState<_UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends ConsumerState<_UnlockPage> {
  String? _error;

  Future<void> _replaceForgottenPin() async {
    setState(() => _error = null);
    bool confirmed = false;
    await showRecoveryKeyPrompt(
      context,
      onSubmit: (String recoveryKey) async => confirmed = await ref
          .read(keyManagerProvider)
          .checkRecoveryKey(recoveryKey),
    );
    if (!confirmed || !mounted) return;
    final String? pin = await choosePin(context);
    if (pin == null || !mounted) return;
    try {
      await ref.read(pinStoreProvider).set(pin);
    } on Exception catch (e) {
      logFailure('save the PIN', e);
      if (mounted) setState(() => _error = tr('common.saveFailed'));
      return;
    }
    if (!mounted) return;
    ref.read(appLockProvider.notifier).unlock();
    ScaffoldMessenger.of(context).say(tr('lock.pinChanged'));
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: PinEntry(
      title: tr('lock.enterPin'),
      error: _error,
      check: (String pin) =>
          ref.read(pinStoreProvider).check(pin, DateTime.now()),
      onAccepted: (_) => ref.read(appLockProvider.notifier).unlock(),
      onBiometric: ref.watch(biometricUnlockProvider)
          ? widget.onBiometric
          : null,
      onForgotten: ref.watch(recoveryKeySetProvider)
          ? _replaceForgottenPin
          : null,
    ),
  );
}

/// A new PIN typed twice. Null when abandoned.
Future<String?> choosePin(BuildContext context) => Navigator.of(context)
    .push<String>(
      MaterialPageRoute<String>(
        builder: (BuildContext _) => const _ChoosePin(),
      ),
    );

class _ChoosePin extends StatefulWidget {
  const _ChoosePin();

  @override
  State<_ChoosePin> createState() => _ChoosePinState();
}

class _ChoosePinState extends State<_ChoosePin> {
  String? _first;
  String? _error;

  void _accept(String pin) {
    final String? first = _first;
    if (first == null) {
      setState(() {
        _first = pin;
        _error = null;
      });
    } else if (first == pin) {
      Navigator.of(context).pop(pin);
    } else {
      setState(() {
        _first = null;
        _error = tr('lock.pinsDiffer');
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.sage.surface,
    appBar: AppBar(),
    body: SafeArea(
      child: PinEntry(
        key: ValueKey<bool>(_first == null),
        title: tr(_first == null ? 'lock.choosePin' : 'lock.repeatPin'),
        error: _error,
        onAccepted: _accept,
      ),
    ),
  );
}

/// Dots and a keypad. [check] returns null to accept, else the time of the
/// next allowed attempt; without it any PIN of a valid length passes.
class PinEntry extends StatefulWidget {
  const PinEntry({
    required this.title,
    required this.onAccepted,
    this.check,
    this.onBiometric,
    this.onForgotten,
    this.error,
    super.key,
  });

  final String title;
  final Future<DateTime?> Function(String pin)? check;
  final ValueChanged<String> onAccepted;
  final Future<BiometricResult> Function()? onBiometric;

  /// Offered as "Forgot PIN?"; no button without it.
  final VoidCallback? onForgotten;

  /// Shown until the next digit.
  final String? error;

  @override
  State<PinEntry> createState() => _PinEntryState();
}

class _PinEntryState extends State<PinEntry>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  /// Dots of the rejected PIN, shown red while they shake.
  int _rejected = 0;

  String _pin = '';
  bool _busy = false;
  bool _wrong = false;
  DateTime? _retryAt;

  /// The wait as a screen reader says it: once, not every second.
  String _spokenWait = '';
  Timer? _tick;
  late String? _error = widget.error;

  @override
  void didUpdateWidget(PinEntry old) {
    super.didUpdateWidget(old);
    if (widget.error != old.error) _error = widget.error;
  }

  @override
  void dispose() {
    _tick?.cancel();
    _shake.dispose();
    super.dispose();
  }

  bool get _waiting => _retryAt != null && DateTime.now().isBefore(_retryAt!);

  void _type(String digit) {
    if (_busy || _waiting || _pin.length >= pinMaxLength) return;
    setState(() {
      _rejected = 0;
      _pin += digit;
      _wrong = false;
      _error = null;
    });
  }

  void _erase() {
    if (_busy || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    if (_busy || _waiting || _pin.length < pinMinLength) return;
    final String pin = _pin;
    final Future<DateTime?> Function(String pin)? check = widget.check;
    if (check == null) {
      setState(() => _pin = '');
      widget.onAccepted(pin);
      return;
    }
    setState(() => _busy = true);
    final DateTime? retryAt;
    try {
      retryAt = await check(pin);
    } on Exception catch (e) {
      logFailure('check the PIN', e);
      // Secure storage can fail after start; the keypad must stay usable.
      if (mounted) {
        setState(() {
          _busy = false;
          _pin = '';
          _error = tr('lock.checkFailed');
        });
      }
      return;
    }
    if (!mounted) return;
    if (retryAt == null) {
      widget.onAccepted(pin);
      return;
    }
    unawaited(HapticFeedback.heavyImpact());
    setState(() {
      _busy = false;
      _rejected = pin.length;
      _pin = '';
      _wrong = true;
      _retryAt = retryAt;
      _spokenWait = _waitText();
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() => _rejected = 0);
    } else {
      unawaited(
        _shake.forward(from: 0).then((_) {
          if (mounted) setState(() => _rejected = 0);
        }),
      );
    }
    _tick?.cancel();
    if (_waiting) {
      _tick = Timer.periodic(const Duration(seconds: 1), (Timer t) {
        if (!_waiting) {
          t.cancel();
          _wrong = false;
        }
        setState(() {});
      });
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final String? char = event.character;
    if (char != null && RegExp(r'^\d$').hasMatch(char)) {
      // Enter then confirms the PIN instead of pressing a focused key.
      node.requestFocus();
      _type(char);
    } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _erase();
    } else if (node.hasPrimaryFocus &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      unawaited(_submit());
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _useBiometric() async {
    final BiometricResult result = await widget.onBiometric!();
    if (!mounted || result != BiometricResult.unavailable) return;
    setState(() {
      _wrong = false;
      _error = tr('lock.biometricUnavailable');
    });
  }

  String _waitText() {
    final int seconds = _retryAt!.difference(DateTime.now()).inSeconds + 1;
    return seconds < 60
        ? plural('lock.retryIn', seconds)
        : plural('lock.retryInMinutes', (seconds / 60).ceil());
  }

  String? get _message {
    if (_waiting) return _waitText();
    if (_wrong) return tr('lock.wrongPin');
    return _error;
  }

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final List<Widget> entered = <Widget>[
      Icon(Icons.lock_outline, size: 40, color: sage.inkSecondary),
      const SizedBox(height: SageSpace.md),
      Text(widget.title, style: text.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: SageSpace.xl),
      AnimatedBuilder(
        animation: _shake,
        builder: (BuildContext context, Widget? child) {
          final double t = _shake.value;
          return Transform.translate(
            offset: Offset(math.sin(t * math.pi * 6) * 12 * (1 - t), 0),
            child: child,
          );
        },
        child: _Dots(
          filled: _rejected > 0 ? _rejected : _pin.length,
          rejected: _rejected > 0,
        ),
      ),
      const SizedBox(height: SageSpace.md),
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 20),
        child: Semantics(
          liveRegion: true,
          label: _waiting ? _spokenWait : _message ?? '',
          excludeSemantics: true,
          child: Text(
            _message ?? '',
            textAlign: TextAlign.center,
            style: text.bodySmall?.copyWith(color: sage.danger),
          ),
        ),
      ),
    ];
    final List<Widget> otherWays = <Widget>[
      if (widget.onBiometric != null) ...<Widget>[
        const SizedBox(height: SageSpace.md),
        TextButton.icon(
          onPressed: _useBiometric,
          icon: const Icon(Icons.fingerprint),
          label: Text(tr('lock.useBiometric')),
        ),
      ],
      if (widget.onForgotten != null) ...<Widget>[
        const SizedBox(height: SageSpace.md),
        TextButton(
          onPressed: widget.onForgotten,
          child: Text(tr('lock.forgotPin')),
        ),
      ],
    ];
    Widget keypad(double cell) => _Keypad(
      cellSize: cell,
      onDigit: _type,
      onErase: _erase,
      onSubmit: _pin.length >= pinMinLength && !_waiting ? _submit : null,
    );
    return ErasesOnBackspace(
      child: Focus(
        autofocus: true,
        // Listens for keys only, so the page gets no focus ring.
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) => Center(
            child: isSideways(context)
                ? SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: SageSpace.xl,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Row(
                        children: <Widget>[
                          // All the width beside the keys, so they stay in
                          // place when the title or message changes.
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[...entered, ...otherWays],
                            ),
                          ),
                          const SizedBox(width: 2 * SageSpace.xl),
                          keypad(box.maxHeight / 4),
                        ],
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(SageSpace.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ...entered,
                        const SizedBox(height: SageSpace.md),
                        keypad((box.maxWidth - 2 * SageSpace.xl) / 3),
                        ...otherWays,
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.filled, required this.rejected});

  final int filled;
  final bool rejected;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Semantics(
      label: plural('lock.digitsEntered', filled),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < pinMaxLength; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 16,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < filled
                    ? (rejected ? sage.danger : sage.accent)
                    : Colors.transparent,
                border: Border.all(
                  width: 1.5,
                  color: i < filled
                      ? (rejected ? sage.danger : sage.accent)
                      : i < pinMinLength
                      ? sage.inkLabel
                      : sage.hairline,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({
    required this.cellSize,
    required this.onDigit,
    required this.onErase,
    required this.onSubmit,
  });

  static const double _maxGap = 8;

  /// Room for one key with the gap around it.
  final double cellSize;
  final ValueChanged<String> onDigit;
  final VoidCallback onErase;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final double keySize = (cellSize - 2 * _maxGap).clamp(48, 88);
    // Keys never go under the touch target, so on the lowest screens the gap
    // gives way.
    final double gap = ((cellSize - keySize) / 2).clamp(2, _maxGap);
    Widget key(
      Widget label,
      VoidCallback? onTap, {
      String? tooltip,
      bool filled = false,
    }) => Padding(
      padding: EdgeInsets.all(gap),
      child: SizedBox.square(
        dimension: keySize,
        child: IconButton(
          tooltip: tooltip,
          style: IconButton.styleFrom(
            backgroundColor: filled ? sage.card : Colors.transparent,
          ),
          onPressed: onTap == null
              ? null
              : () {
                  unawaited(HapticFeedback.lightImpact());
                  onTap();
                },
          icon: label,
        ),
      ),
    );
    Widget digit(String d) => key(
      Text(d, style: Theme.of(context).textTheme.headlineMedium),
      () => onDigit(d),
      filled: true,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (final List<String> row in const <List<String>>[
          <String>['1', '2', '3'],
          <String>['4', '5', '6'],
          <String>['7', '8', '9'],
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[for (final String d in row) digit(d)],
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            key(
              const Icon(Icons.backspace_outlined),
              onErase,
              tooltip: tr('lock.erase'),
            ),
            digit('0'),
            key(
              const Icon(Icons.check),
              onSubmit,
              tooltip: tr('common.continue'),
            ),
          ],
        ),
      ],
    );
  }
}

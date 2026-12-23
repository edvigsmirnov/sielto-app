import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/character_limit.dart';
import 'package:sielto/core/ui/choice_field.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/leaf_scatter.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/backup/drive.dart';
import 'package:sielto/features/devices/join_page.dart';
import 'package:sielto/features/onboarding/onboarding_scaffold.dart';
import 'package:sielto/features/onboarding/welcome_page.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/recovery_key.dart';
import 'package:sielto/features/security/security_page.dart';
import 'package:sielto/features/settings/settings_page.dart';
import 'package:sielto/features/spaces/space_form_page.dart';
import 'package:sielto/features/update/update_controller.dart';

/// First run: basics, then the first Space.
class OnboardingPage extends ConsumerStatefulWidget {
  const OnboardingPage({super.key});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  // The PIN needs the keyring; the start password already guards the app.
  late final bool _protectStep = !ref.read(keyManagerProvider).usesPassphrase;
  late final int _stepCount = _protectStep ? 4 : 3;

  bool _started = false;
  int _page = 0;
  bool _forward = true;

  final SpaceDraft _firstSpace = SpaceDraft();

  final GlobalKey _welcome = GlobalKey();

  /// Snapshot of the welcome screen while it scatters.
  ui.Image? _leaving;
  Offset? _leavingFrom;

  @override
  void dispose() {
    _leaving?.dispose();
    _firstSpace.dispose();
    super.dispose();
  }

  Future<void> _start(Offset from) async {
    final ui.Image? image = await snapshotOf(_welcome);
    if (!mounted) return;
    setState(() {
      _started = true;
      _leaving = image;
      _leavingFrom = from;
    });
  }

  void _left() {
    setState(() {
      _leaving?.dispose();
      _leaving = null;
    });
  }

  void _go(int page) => setState(() {
    _forward = page > _page;
    _page = page;
  });

  /// A second tap reaches [page] when the step has already left, and then
  /// changes nothing.
  void _leave(int page) {
    if (page == _page) _go(page + 1);
  }

  /// Narrow, steps slide sideways; wide, the card changes in place.
  Widget _transition(Widget child, Animation<double> animation) {
    if (isWide(context)) {
      return FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(animation),
          child: child,
        ),
      );
    }
    final bool incoming = child.key == ValueKey<int>(_page);
    return SlideTransition(
      position: Tween<Offset>(
        begin: Offset(incoming == _forward ? 1 : -1, 0),
        end: Offset.zero,
      ).animate(animation),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) {
      return RepaintBoundary(
        key: _welcome,
        child: WelcomePage(
          onStart: _start,
          onJoin: () =>
              pushPage<void>(context, const JoinPage(), fullWindow: true),
        ),
      );
    }

    final ui.Image? leaving = _leaving;
    final List<Widget> pages = <Widget>[
      _ProfileStep(stepCount: _stepCount, onContinue: () => _leave(0)),
      if (_protectStep)
        _ProtectStep(stepCount: _stepCount, onContinue: () => _leave(1)),
      _RecoveryKeyStep(
        step: _stepCount - 1,
        stepCount: _stepCount,
        onContinue: () => _leave(_stepCount - 2),
      ),
      SpaceFormPage(
        isFirstSpace: true,
        draft: _firstSpace,
        step: _stepCount,
        stepCount: _stepCount,
      ),
    ];
    final Widget steps = PopScope(
      canPop: _page == 0,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) _go(_page - 1);
      },
      child: Scaffold(
        backgroundColor: context.sage.surface,
        body: ClipRect(
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 240),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            // A new closure each build re-runs the outgoing step's transition.
            transitionBuilder: (Widget child, Animation<double> animation) =>
                _transition(child, animation),
            child: KeyedSubtree(key: ValueKey<int>(_page), child: pages[_page]),
          ),
        ),
      ),
    );
    if (leaving == null) return steps;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        steps,
        LeafScatter(image: leaving, origin: _leavingFrom, onDone: _left),
      ],
    );
  }
}

/// Name, currency, theme and language. The currency becomes the default
/// for new Spaces; theme and language apply immediately.
class _ProfileStep extends ConsumerStatefulWidget {
  const _ProfileStep({required this.stepCount, required this.onContinue});

  final int stepCount;
  final VoidCallback onContinue;

  @override
  ConsumerState<_ProfileStep> createState() => _ProfileStepState();
}

class _ProfileStepState extends ConsumerState<_ProfileStep> {
  late final TextEditingController _name = TextEditingController(
    text: ref.read(nameProvider),
  );
  String? _currency;
  bool _restoreOpen = false;
  late bool _updateChecks =
      ref.read(localSettingsProvider).updateChecks ?? false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save(String currency) async {
    await ref.read(nameProvider.notifier).set(_name.text);
    await ref.read(localSettingsProvider).setCurrencyCode(currency);
    await ref.read(updateProvider.notifier).setEnabled(value: _updateChecks);
    if (mounted) widget.onContinue();
  }

  @override
  Widget build(BuildContext context) {
    final String currency =
        _currency ??
        ref.read(localSettingsProvider).currencyFor(context.locale);

    return OnboardingScaffold(
      step: 1,
      stepCount: widget.stepCount,
      title: tr('onboarding.profileTitle'),
      body: tr('onboarding.profileWhy'),
      primaryLabel: tr('common.next'),
      onPrimary: () => _save(currency),
      secondaryLabel: tr('backup.restoreInstead'),
      // Wide, the sources slide open in the card; a second click closes them.
      onSecondary: isWide(context) && driveSupported
          ? () => setState(() => _restoreOpen = !_restoreOpen)
          : () => restoreBackup(context, ref, inSetup: true),
      footer: isWide(context) && driveSupported
          ? RestoreOptions(open: _restoreOpen, inSetup: true)
          : null,
      children: <Widget>[
        LabelledField(
          label: tr('onboarding.fieldName'),
          child: TextField(
            controller: _name,
            maxLength: TextLimits.name,
            inputFormatters: nameLimit,
            buildCounter: characterCounter(_name),
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(hintText: tr('onboarding.nameHint')),
          ),
        ),
        const SizedBox(height: SageSpace.lg),
        LabelledField(
          label: tr('space.fieldCurrency'),
          child: CurrencyField(
            value: currency,
            onChanged: (String code) => setState(() => _currency = code),
          ),
        ),
        const SizedBox(height: SageSpace.xs),
        Text(
          tr('onboarding.currencyWhy'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: SageSpace.lg),
        const ThemeField(),
        const SizedBox(height: SageSpace.lg),
        LabelledField(
          label: tr('settings.language'),
          child: ChoiceField<AppLocale>(
            value: AppLocales.resolve(context.locale),
            options: AppLocales.offered,
            labelOf: (AppLocale language) => language.name,
            title: tr('settings.language'),
            onChanged: (AppLocale language) =>
                context.setLocale(language.locale),
          ),
        ),
        const SizedBox(height: SageSpace.md),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('update.checks')),
          subtitle: Text(tr('update.checksHint')),
          value: _updateChecks,
          onChanged: (bool value) => setState(() => _updateChecks = value),
        ),
      ],
    );
  }
}

/// Optional; the Dashboard plate reminds while it is skipped.
class _RecoveryKeyStep extends ConsumerStatefulWidget {
  const _RecoveryKeyStep({
    required this.step,
    required this.stepCount,
    required this.onContinue,
  });

  final int step;
  final int stepCount;
  final VoidCallback onContinue;

  @override
  ConsumerState<_RecoveryKeyStep> createState() => _RecoveryKeyStepState();
}

class _RecoveryKeyStepState extends ConsumerState<_RecoveryKeyStep> {
  final NewRecoveryKey _draft = NewRecoveryKey();
  bool _busy = false;

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    await ref.read(recoveryKeySetProvider.notifier).set(_draft.first.text);
    if (!mounted) return;
    setState(() => _busy = false);
    FocusScope.of(context).unfocus();
    widget.onContinue();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _draft.listenable,
    builder: (BuildContext context, Widget? _) => OnboardingScaffold(
      step: widget.step,
      stepCount: widget.stepCount,
      title: tr('recovery.title'),
      body: tr('recovery.why'),
      primaryLabel: tr(_busy ? 'recovery.working' : 'recovery.saveAndContinue'),
      onPrimary: _busy || !_draft.valid ? null : _save,
      secondaryLabel: tr('recovery.later'),
      onSecondary: _busy ? null : widget.onContinue,
      children: <Widget>[
        NewRecoveryKeyFields(draft: _draft, onDone: _busy ? null : _save),
      ],
    ),
  );
}

/// Optional app lock: a PIN, with biometrics where the device has them.
class _ProtectStep extends ConsumerWidget {
  const _ProtectStep({required this.stepCount, required this.onContinue});

  final int stepCount;
  final VoidCallback onContinue;

  Future<void> _setUp(BuildContext context, WidgetRef ref) async {
    final String? pin = await choosePin(context);
    if (pin == null) return;
    await ref.read(appLockEnabledProvider.notifier).enable(pin);
    if (await ref.read(biometricAvailableProvider.future)) {
      await ref.read(biometricUnlockProvider.notifier).set(value: true);
    }
    onContinue();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => OnboardingScaffold(
    step: 2,
    stepCount: stepCount,
    title: tr('security.protectTitle'),
    body: tr('security.protectWhy'),
    primaryLabel: tr('security.setPin'),
    onPrimary: () => _setUp(context, ref),
    secondaryLabel: tr('common.skip'),
    onSecondary: onContinue,
  );
}

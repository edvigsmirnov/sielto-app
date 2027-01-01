import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/save_errors.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/crypto/envelope.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/l10n/locale_rebuilder.dart';
import 'package:sielto/core/l10n/pseudo_asset_loader.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_file.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/theme/theme_mode_controller.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/action_sheet.dart';
import 'package:sielto/core/ui/focus_ring.dart';
import 'package:sielto/features/launch/launch_curtain.dart';
import 'package:sielto/features/onboarding/onboarding_page.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/decryption_failure_page.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/security/passphrase_page.dart';
import 'package:sielto/features/security/security_page.dart';
import 'package:sielto/features/shell/main_shell.dart';
import 'package:sielto/features/spaces/space_switcher_sheet.dart';
import 'package:sielto/features/sync/vanished_prompt.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  trackPointer();
  await openErrorLog();
  WidgetsBinding.instance.platformDispatcher.onError = reportUncaughtError;
  FlutterError.onError = reportWidgetError;
  await repairSettingsFile();
  await EasyLocalization.ensureInitialized();

  final LocalSettings settings = await LocalSettings.load();

  final Startup startup = await openDatabase();
  await ScreenshotGuard.apply(block: settings.blockScreenshots);

  await LaunchCurtain.arm();

  // BudgetAppRoot.build returns the ProviderScope.
  // ignore: riverpod_lint/missing_provider_scope
  runApp(BudgetAppRoot(startup: startup, settings: settings));
}

/// [ProviderScope] must stay above [EasyLocalization]: dictionary loads
/// rebuild everything below it.
class BudgetAppRoot extends StatefulWidget {
  const BudgetAppRoot({
    required this.startup,
    required this.settings,
    super.key,
  });

  final Startup startup;
  final LocalSettings settings;

  @override
  State<BudgetAppRoot> createState() => _BudgetAppRootState();
}

class _BudgetAppRootState extends State<BudgetAppRoot> {
  late Startup _startup = widget.startup;

  /// The deleted database held the cloud session, and the server ties the user
  /// id to it: the fresh data needs an id of its own. The PIN went with the
  /// old data too.
  Future<void> _forgetUser({String? newUserId}) async {
    await widget.settings.startOver(userId: newUserId);
    await widget.settings.setAppLockEnabled(value: false);
    await widget.settings.setAppLockBiometric(value: false);
  }

  Future<void> _startOver(StartupLocked locked) async {
    final Startup next = await startOver(locked.manager);
    await _forgetUser();
    if (mounted) setState(() => _startup = next);
  }

  Future<void> _restore(
    StartupLocked locked,
    BackupContents backup,
    String recoveryKey,
  ) async {
    final String userId = LocalSettings.newUserId();
    final StartupReady next = await replaceData(locked.manager, (
      StartupReady fresh,
    ) async {
      await BackupService(
        db: fresh.database,
        clock: SpaceClock(timezone: 'UTC'),
        userId: userId,
      ).restore(backup, const <String, RestoreChoice>{});
      await fresh.manager.setRecoveryKey(recoveryKey);
    });
    await _forgetUser(newUserId: userId);
    if (mounted) setState(() => _startup = next);
  }

  Future<bool> _openWithPassphrase(
    StartupNeedsPassphrase needs,
    String passphrase,
  ) async {
    final Startup next = await openDatabase(
      directory: needs.directory,
      passphrase: passphrase,
    );
    if (next case StartupLocked(
      reason: DatabaseKeyFailure.envelopeUnreadable,
    )) {
      return false;
    }
    if (mounted) setState(() => _startup = next);
    return true;
  }

  Future<void> _retry(Directory directory) async {
    final Startup next = await openDatabase(directory: directory);
    if (mounted) setState(() => _startup = next);
  }

  Future<bool> _recoverWithPassphrase(
    StartupNeedsPassphrase needs,
    String recoveryKey,
    String passphrase,
  ) async {
    final Startup next;
    try {
      next = await recoverWithPassphrase(
        needs.directory,
        recoveryKey,
        passphrase,
      );
    } on EnvelopeException {
      return false;
    }
    if (mounted) setState(() => _startup = next);
    return true;
  }

  Future<bool> _recover(StartupLocked locked, String recoveryKey) async {
    final Startup next;
    try {
      next = await recover(locked.manager, recoveryKey);
    } on EnvelopeException {
      return false;
    }
    if (mounted) setState(() => _startup = next);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final Startup startup = _startup;
    return ProviderScope(
      // A new container per startup: the override count changes with it.
      key: ObjectKey(startup),
      observers: const <ProviderObserver>[LoadErrorObserver()],
      overrides: [
        localSettingsProvider.overrideWithValue(widget.settings),
        if (startup is StartupReady) ...[
          databaseProvider.overrideWithValue(startup.database),
          keyManagerProvider.overrideWithValue(startup.manager),
        ],
      ],
      child: EasyLocalization(
        supportedLocales: AppLocales.supported,
        path: AppLocales.path,
        fallbackLocale: AppLocales.fallback,
        // Default true ignores CLDR plural rules.
        ignorePluralRules: false,
        assetLoader: const PseudoAssetLoader(),
        child: switch (startup) {
          StartupReady() => const AppGate(),
          final StartupNeedsPassphrase needs => BudgetApp(
            lockable: false,
            home: PassphrasePage(
              firstRun: needs.firstRun,
              canRecover: needs.canRecover,
              onRetryKeyring: needs.keyInKeyring
                  ? () => _retry(needs.directory)
                  : null,
              onSubmit: (String passphrase) =>
                  _openWithPassphrase(needs, passphrase),
              onRecover: (String recoveryKey, String passphrase) =>
                  _recoverWithPassphrase(needs, recoveryKey, passphrase),
              onStartOver: () => _startOver(
                StartupLocked(
                  DatabaseKeyFailure.envelopeUnreadable,
                  DatabaseKeyManager(
                    directory: needs.directory,
                    keyStore: PassphraseKeyStore(
                      directory: needs.directory,
                      passphrase: '',
                    ),
                  ),
                ),
              ),
            ),
          ),
          final StartupLocked locked => BudgetApp(
            lockable: false,
            home: DecryptionFailurePage(
              onRetry: locked.reason == DatabaseKeyFailure.keyStoreFailed
                  ? () => _retry(locked.manager.directory)
                  : null,
              damaged: locked.reason == DatabaseKeyFailure.databaseDamaged,
              canRecover: locked.manager.hasRecoveryKey,
              onRecover: (String key) => _recover(locked, key),
              onRestore: locked.manager.usesPassphrase
                  ? null
                  : (BackupContents backup, String key) =>
                        _restore(locked, backup, key),
              onStartOver: () => _startOver(locked),
            ),
          ),
        },
      ),
    );
  }
}

/// Chooses between onboarding and the main shell.
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<Space?> resolved = ref.watch(resolvedSpaceProvider);
    // The Space list also holds the archived ones, so a person who has only
    // those, such as after a restore, still reaches them.
    final bool anySpace = <AsyncValue<List<Space>>>[
      ref.watch(spaceListProvider),
      ref.watch(archivedSpacesProvider),
    ].any((AsyncValue<List<Space>> s) => s.value?.isNotEmpty ?? false);

    return switch (resolved) {
      AsyncData<Space?>(value: final Space? space) => BudgetApp(
        home: VanishedPrompt(
          child: space != null
              ? space.needsNewerApp
                    ? const NewerSpacePage()
                    : const MainShell()
              : anySpace
              ? const ChooseSpacePage()
              : const OnboardingPage(),
        ),
      ),
      AsyncError<Space?>() => const BudgetApp(home: _StartupError()),
      _ => const BudgetApp(home: _StartupLoading()),
    };
  }
}

class _StartupLoading extends StatelessWidget {
  const _StartupLoading();

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: SageBrand.night);
}

class _StartupError extends ConsumerWidget {
  const _StartupError();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(SageSpace.gutter),
        child: Text(
          tr(
            ref.watch(databaseProvider).isFromNewerApp
                ? 'common.savedByNewerApp'
                : 'common.loadFailed',
          ),
          textAlign: TextAlign.center,
        ),
      ),
    ),
  );
}

class BudgetApp extends ConsumerWidget {
  const BudgetApp({required this.home, this.lockable = true, super.key});

  final Widget home;

  /// False where no database is open.
  final bool lockable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Created before the MaterialApp, so the lock sees the back button first.
    if (lockable) ref.listen(appLockProvider, (bool? _, bool _) {});
    return MaterialApp(
      title: 'Sielto',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: appMessenger,
      theme: SageTheme.light,
      darkTheme: SageTheme.dark,
      themeMode: ref.watch(themeModeProvider),
      locale: context.locale,
      supportedLocales: context.supportedLocales,
      // easy_localization brings only the labels of Flutter's own Material
      // library, not those of material_ui.
      localizationsDelegates: <LocalizationsDelegate<dynamic>>[
        ...context.localizationDelegates,
        ...GlobalMaterialLocalizations.delegates,
      ],
      builder: (BuildContext context, Widget? child) {
        // System bars follow the theme where a screen sets none.
        final bool dark = Theme.of(context).brightness == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: context.sage.surface,
                systemNavigationBarIconBrightness: dark
                    ? Brightness.light
                    : Brightness.dark,
                systemNavigationBarContrastEnforced: false,
              ),
          child: LocaleRebuilder(
            child: FocusRing(
              child: LaunchCurtain(
                databaseOpen: lockable,
                child: lockable
                    ? AppLockGate(child: child ?? const SizedBox.shrink())
                    : child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        );
      },
      home: home,
    );
  }
}

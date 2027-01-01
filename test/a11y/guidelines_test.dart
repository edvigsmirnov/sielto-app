import 'dart:async';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/backup/backup_service.dart';
import 'package:sielto/core/backup/drive_backups.dart';
import 'package:sielto/core/crypto/kdf.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/analytics_repository.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/l10n/pseudolocalize.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/sync/device_link.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/update/update_service.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/analytics/analytics_page.dart';
import 'package:sielto/features/analytics/category_breakdown_page.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/backup/drive.dart';
import 'package:sielto/features/calendar/calendar_page.dart';
import 'package:sielto/features/categories/categories_page.dart';
import 'package:sielto/features/categories/category_form_page.dart';
import 'package:sielto/features/dashboard/dashboard_page.dart';
import 'package:sielto/features/devices/add_device_page.dart';
import 'package:sielto/features/devices/device_actions.dart';
import 'package:sielto/features/devices/devices_page.dart';
import 'package:sielto/features/devices/join_page.dart';
import 'package:sielto/features/error_log/error_log_page.dart';
import 'package:sielto/features/feed/feed_page.dart';
import 'package:sielto/features/help/help_page.dart';
import 'package:sielto/features/incomes/income_form_page.dart';
import 'package:sielto/features/incomes/income_rule_form_page.dart';
import 'package:sielto/features/incomes/income_rules_page.dart';
import 'package:sielto/features/members/invite_page.dart';
import 'package:sielto/features/members/join_space_page.dart';
import 'package:sielto/features/members/member_actions.dart';
import 'package:sielto/features/members/member_page.dart';
import 'package:sielto/features/members/members_page.dart';
import 'package:sielto/features/onboarding/onboarding_page.dart';
import 'package:sielto/features/onboarding/welcome_page.dart';
import 'package:sielto/features/overdue/overdue.dart';
import 'package:sielto/features/payments/payment_form_page.dart';
import 'package:sielto/features/security/app_lock.dart';
import 'package:sielto/features/security/decryption_failure_page.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/security/passphrase_page.dart';
import 'package:sielto/features/security/pin_store.dart';
import 'package:sielto/features/security/recovery_key.dart';
import 'package:sielto/features/security/security_page.dart';
import 'package:sielto/features/settings/about_page.dart';
import 'package:sielto/features/settings/holidays_page.dart';
import 'package:sielto/features/settings/privacy_page.dart';
import 'package:sielto/features/settings/settings_page.dart';
import 'package:sielto/features/settings/space_settings_page.dart';
import 'package:sielto/features/shell/main_shell.dart';
import 'package:sielto/features/spaces/space_form_page.dart';
import 'package:sielto/features/spaces/space_switcher_sheet.dart';
import 'package:sielto/features/sync/sync_controller.dart';
import 'package:sielto/features/update/update_ui.dart';

import '../support/test_app.dart';

/// WCAG 2.2, 2.5.8: the least a pointer needs. Touch screens keep to 48.
const AccessibilityGuideline _mouseTargetGuideline = MinimumTapTargetGuideline(
  size: Size.square(24),
  link: 'https://www.w3.org/TR/WCAG22/#target-size-minimum',
);

/// Tap targets, labels and contrast on every main screen, in both themes and
/// at text scale 2.0.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Space space;
  late IncomeRecurrenceRule salary;
  late bool codeClaimed;

  setUpAll(() async {
    await initializeTestApp();
    Kdf.cheap = true;
    PackageInfo.setMockInitialValues(
      appName: 'Sielto',
      packageName: 'dev.edvig.sielto',
      version: '1.0.0',
      buildNumber: '123',
      buildSignature: '',
    );
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    settings = await freshSettings();
    codeClaimed = false;
    db = inMemoryDatabase();
    final Repositories repos = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC'),
      userId: 'user-1',
    );
    space = await repos.spaces.create(
      title: 'Household',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.incomeDriven,
      ownerId: 'user-1',
      timezone: 'Europe/Berlin',
      currencyCode: 'EUR',
    );
    salary = await repos.incomeRules.createFirstAsAnchor(
      spaceId: space.id,
      mode: BudgetMode.incomeDriven,
      title: 'Salary',
      amount: Decimal.parse('1000'),
      schedule: FixedDateSchedule(5),
    );
    final today = SpaceClock(timezone: 'Europe/Berlin').today();
    await repos.payments.create(
      spaceId: space.id,
      title: 'Groceries',
      amount: Decimal.parse('22.50'),
      dueDate: today,
      isPaid: true,
      expenseType: ExpenseType.variable,
    );
    await repos.payments.create(
      spaceId: space.id,
      title: 'Phone',
      amount: Decimal.parse('15'),
      dueDate: today.addDays(-2),
      expenseType: ExpenseType.mandatory,
      notes: 'Ask about the new plan',
    );
    await repos.payments.create(
      spaceId: space.id,
      title: 'Rent',
      amount: Decimal.parse('400'),
      dueDate: today.addDays(3),
      expenseType: ExpenseType.mandatory,
    );
  });

  tearDown(() => db.close());

  Widget harness(
    Widget page,
    ThemeData theme,
    double scale, {
    Locale locale = AppLocales.en,
  }) => testApp(
    locale: locale,
    theme: theme,
    textScale: scale,
    disableAnimations: true,
    overrides: [
      databaseProvider.overrideWithValue(db),
      localSettingsProvider.overrideWithValue(settings),
      recoveryKeySetProvider.overrideWithBuild((_, _) => true),
      keyManagerProvider.overrideWithValue(
        DatabaseKeyManager(directory: Directory.systemTemp),
      ),
      syncProvider.overrideWith(_IdleSync.new),
      deviceActionsProvider.overrideWith(
        () => _Devices(claimed: () => codeClaimed),
      ),
      memberActionsProvider.overrideWith(_Members.new),
      openDriveProvider.overrideWithValue(_drive),
    ],
    home: WithSpace(page),
  );

  final Map<String, String> german = translationsOfEnglish(AppLocales.de);

  /// The text [label], given in English, in any language the runs use.
  Finder labelled(String label) {
    final Set<String> shown = <String>{
      label,
      pseudolocalize(label),
      german[label] ?? label,
    };
    return find.byWidgetPredicate(
      (Widget w) => w is Text && shown.contains(w.data),
    );
  }

  Future<void> Function(WidgetTester) tap(String label) =>
      (WidgetTester t) => t.tap(labelled(label));
  Future<void> waitFor(WidgetTester t, String label) => pumpUntil(
    t,
    () => labelled(label).evaluate().isNotEmpty,
    awaited: '"$label"',
  );
  Future<void> Function(WidgetTester) density(FeedDensity d) =>
      (WidgetTester _) => settings.setFeedDensity(d);

  const String recoveryKey = 'ABCD-EFGH';
  late Uint8List backupFile;
  BackupService backups() => BackupService(
    db: db,
    clock: SpaceClock(timezone: 'UTC'),
    userId: 'user-1',
  );
  Future<void> makeBackup(WidgetTester _) async =>
      backupFile = await backups().sealed(recoveryKey);
  Widget restorePage() => RestorePage(
    bytes: backupFile,
    conflictsOf: backups().conflicts,
    onRestore: (_, _, _) async {},
  );
  Future<void> openBackup(WidgetTester t) async {
    await t.enterText(find.byType(TextField), recoveryKey);
    await t.pump();
    await t.tap(find.byType(FilledButton));
    await waitFor(t, space.title);
  }

  Future<void> lockWithPin(WidgetTester _) async {
    await const PinStore().set('1234');
    await settings.setAppLockEnabled(value: true);
  }

  Future<void> enterWrongPin(WidgetTester t) async {
    for (int i = 0; i < pinMinLength; i++) {
      await t.tap(find.text('0'));
      await t.pump();
    }
    await t.tap(find.byIcon(Icons.check));
    await waitFor(t, 'Wrong PIN');
  }

  final Map<
    String,
    ({
      Widget Function() page,
      Future<void> Function(WidgetTester)? before,
      Future<void> Function(WidgetTester)? then,
    })
  >
  pages = {
    'dashboard': (page: () => const DashboardPage(), before: null, then: null),
    'feed': (page: () => const FeedPage(), before: null, then: null),
    'feed, compact': (
      page: () => const FeedPage(),
      before: density(FeedDensity.compact),
      then: null,
    ),
    'feed, spacious': (
      page: () => const FeedPage(),
      before: density(FeedDensity.spacious),
      then: null,
    ),
    'calendar month': (
      page: () => const CalendarPage(),
      before: null,
      then: null,
    ),
    'calendar day': (
      page: () => const CalendarPage(),
      before: null,
      then: tap('Day'),
    ),
    'calendar week': (
      page: () => const CalendarPage(),
      before: null,
      then: tap('Week'),
    ),
    'calendar year': (
      page: () => const CalendarPage(),
      before: null,
      then: tap('Year'),
    ),
    'analytics': (page: () => const AnalyticsPage(), before: null, then: null),
    'analytics, one category': (
      page: () => const CategoryBreakdownPage(
        categoryKey: AnalyticsRepository.uncategorisedKey,
        title: 'No category',
      ),
      before: null,
      then: (WidgetTester t) => waitFor(t, 'Groceries'),
    ),
    'settings': (page: () => const SettingsPage(), before: null, then: null),
    'space settings': (
      page: () => SpaceSettingsPage(space: space),
      before: null,
      then: null,
    ),
    'categories': (
      page: () => const CategoriesPage(),
      before: null,
      then: null,
    ),
    'payment form': (
      page: () => const PaymentFormPage(),
      before: null,
      then: null,
    ),
    'income form': (
      page: () => const IncomeFormPage(),
      before: null,
      then: null,
    ),
    'space form': (page: () => const SpaceFormPage(), before: null, then: null),
    'welcome': (
      page: () => WelcomePage(onStart: (Offset _) {}, onJoin: () {}),
      before: null,
      then: null,
    ),
    'onboarding': (
      page: () => const OnboardingPage(),
      before: null,
      then: null,
    ),
    'join device': (page: () => const JoinPage(), before: null, then: null),
    'join space': (page: () => const JoinSpacePage(), before: null, then: null),
    'devices': (
      page: () => const DevicesPage(),
      before: null,
      then: (WidgetTester t) => waitFor(t, 'Laptop'),
    ),
    'add device': (
      page: () => const AddDevicePage(),
      before: null,
      then: (WidgetTester t) => waitFor(t, 'Copy'),
    ),
    'add device, claimed': (
      page: () => const AddDevicePage(),
      before: (WidgetTester _) async => codeClaimed = true,
      then: (WidgetTester t) => waitFor(t, 'Allow'),
    ),
    'members': (
      page: () => MembersPage(spaceId: space.id),
      before: null,
      then: (WidgetTester t) => waitFor(t, 'Tatiana'),
    ),
    'member': (
      page: () => MemberPage(
        spaceId: space.id,
        member: _tatiana,
        label: null,
        canManage: true,
      ),
      before: null,
      then: null,
    ),
    'invite': (
      page: () => InvitePage(spaceId: space.id),
      before: null,
      then: (WidgetTester t) => waitFor(t, 'Copy'),
    ),
    'Google Drive copies': (
      page: () => const DriveSnapshotsPage(),
      before: null,
      then: (WidgetTester t) => waitFor(t, '20 KB'),
    ),
    'spaces': (page: () => const SpacesPage(), before: null, then: null),
    'choose space': (
      page: () => const ChooseSpacePage(),
      before: null,
      then: null,
    ),
    'newer space': (
      page: () => const NewerSpacePage(),
      before: null,
      then: null,
    ),
    'backup': (page: () => const BackupPage(), before: null, then: null),
    'restore': (page: restorePage, before: makeBackup, then: null),
    'restore, choices': (
      page: restorePage,
      before: makeBackup,
      then: openBackup,
    ),
    'app lock': (
      page: () => const AppLockGate(child: SizedBox.shrink()),
      before: lockWithPin,
      then: (WidgetTester t) => waitFor(t, 'Enter your PIN'),
    ),
    'app lock, wrong PIN': (
      page: () => const AppLockGate(child: SizedBox.shrink()),
      before: lockWithPin,
      then: enterWrongPin,
    ),
    'app lock, forgotten PIN': (
      page: () => const AppLockGate(child: SizedBox.shrink()),
      before: lockWithPin,
      then: (WidgetTester t) async {
        await waitFor(t, 'Forgot PIN?');
        await tap('Forgot PIN?')(t);
        await waitFor(t, 'Enter recovery key');
      },
    ),
    'new PIN': (
      page: () => Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () => choosePin(context),
          child: const Text('Open'),
        ),
      ),
      before: null,
      then: (WidgetTester t) async {
        await tap('Open')(t);
        await waitFor(t, 'Choose a PIN, 4 to 6 digits');
      },
    ),
    'security': (page: () => const SecurityPage(), before: null, then: null),
    'recovery key': (
      page: () => RecoveryKeyPage(onForgotten: (_) async => false),
      before: null,
      then: null,
    ),
    'holidays': (page: () => const HolidaysPage(), before: null, then: null),
    'about': (page: () => const AboutPage(), before: null, then: null),
    'error log': (page: () => const ErrorLogPage(), before: null, then: null),
    'privacy': (page: () => const PrivacyPage(), before: null, then: null),
    'help': (
      page: () => const HelpPage(topic: HelpTopic.figures),
      before: null,
      then: null,
    ),
    'help, gestures': (
      page: () => const HelpPage(topic: HelpTopic.gestures),
      before: null,
      then: null,
    ),
    'whats new': (
      page: () => WhatsNewPage(
        release: (
          version: Version.parse('1.1.0'),
          notes: '## Fixes\n\n- The Feed keeps its place.\n',
          page: Uri.parse('https://github.com/$repository/releases'),
          apk: null,
        ),
      ),
      before: null,
      then: null,
    ),
    'category form': (
      page: () => const CategoryFormPage(),
      before: null,
      then: null,
    ),
    'emoji picker': (
      page: () => const CategoryFormPage(),
      before: null,
      then: tap('+'),
    ),
    'regular incomes': (
      page: () => const IncomeRulesPage(),
      before: null,
      then: null,
    ),
    'regular income form': (
      page: () => IncomeRuleFormPage(rule: salary),
      before: null,
      then: null,
    ),
    'overdue': (
      page: () => OverduePage(
        money: MoneyFormat(locale: 'en', currencyCode: 'EUR'),
      ),
      before: null,
      then: null,
    ),
    'password': (
      page: () => PassphrasePage(
        firstRun: false,
        canRecover: true,
        onSubmit: (String _) async => true,
        onRecover: (String _, String _) async => true,
        onStartOver: () async {},
      ),
      before: null,
      then: null,
    ),
    'locked keyring': (
      page: () => PassphrasePage(
        firstRun: false,
        canRecover: true,
        onSubmit: (String _) async => true,
        onRecover: (String _, String _) async => true,
        onStartOver: () async {},
        onRetryKeyring: () async {},
      ),
      before: null,
      then: null,
    ),
    'decryption failure': (
      page: () => DecryptionFailurePage(
        onRetry: null,
        canRecover: true,
        onRecover: (String _) async => true,
        onRestore: (BackupContents _, String _) async {},
        onStartOver: () async {},
      ),
      before: null,
      then: null,
    ),
    'unreadable key': (
      page: () => DecryptionFailurePage(
        onRetry: () async {},
        canRecover: true,
        onRecover: (String _) async => true,
        onRestore: (BackupContents _, String _) async {},
        onStartOver: () async {},
      ),
      before: null,
      then: null,
    ),
  };

  /// [size] is the window in logical pixels; [platform] sets desktop input.
  void guidelines(
    String name,
    Widget Function() page, {
    Future<void> Function(WidgetTester)? before,
    Future<void> Function(WidgetTester)? then,
    Size size = const Size(1080 / 2.625, 2400 / 2.625),
    TargetPlatform? platform,
  }) {
    // Pseudo-accented text, a third longer, and German, whose long words do
    // not wrap, check for overflow.
    for (final (String, ThemeData, double, Locale) run
        in <(String, ThemeData, double, Locale)>[
          ('light, x1', SageTheme.light, 1, AppLocales.en),
          ('light, x2', SageTheme.light, 2, AppLocales.en),
          ('dark, x1', SageTheme.dark, 1, AppLocales.en),
          ('dark, x2', SageTheme.dark, 2, AppLocales.en),
          ('dark, pseudo', SageTheme.dark, 1, AppLocales.pseudo),
          ('light, German, x2', SageTheme.light, 2, AppLocales.de),
        ]) {
      final (String label, ThemeData theme, double scale, Locale locale) = run;
      testWidgets('$name, $label', (WidgetTester tester) async {
        debugDefaultTargetPlatformOverride = platform;
        tester.view.physicalSize = size * 2.625;
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.reset);
        final SemanticsHandle handle = tester.ensureSemantics();

        await tester.runAsync(() async {
          await before?.call(tester);
          final Widget shown = page();
          await tester.pumpWidget(harness(shown, theme, scale, locale: locale));
          await pumpUntil(
            tester,
            () => find.byWidget(shown).evaluate().isNotEmpty,
            awaited: 'the screen',
          );
          await pumpUntilIdle(tester);
          if (then != null) {
            await then(tester);
            await pumpUntilIdle(tester);
          }
        });
        final List<String> misses = <String>[
          for (final AccessibilityGuideline g in <AccessibilityGuideline>[
            platform == TargetPlatform.android
                ? androidTapTargetGuideline
                : _mouseTargetGuideline,
            labeledTapTargetGuideline,
            textContrastGuideline,
          ])
            if (await g.evaluate(tester) case final Evaluation e when !e.passed)
              e.reason!,
        ];
        handle.dispose();
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
        expect(misses, isEmpty, reason: misses.join('\n'));
      });
    }
  }

  for (final MapEntry<
        String,
        ({
          Widget Function() page,
          Future<void> Function(WidgetTester)? before,
          Future<void> Function(WidgetTester)? then,
        })
      >
      page
      in pages.entries) {
    guidelines(
      page.key,
      page.value.page,
      before: page.value.before,
      then: page.value.then,
    );
  }

  // Desktop: the shell's two wide layouts, the Feed table and its search
  // panel, and the setup cards.
  const Size desktop = Size(1600, 1000);
  Future<void> oneColumn(WidgetTester _) =>
      settings.setThreeColumns(value: false);
  Future<void> openSearch(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  guidelines('tablet, three columns', () => const MainShell(), size: desktop);
  guidelines(
    'tablet, Feed search',
    () => const MainShell(),
    then: openSearch,
    size: desktop,
  );
  guidelines(
    'desktop, three columns',
    () => const MainShell(),
    size: desktop,
    platform: TargetPlatform.linux,
  );
  for (final (String, Size) wide in <(String, Size)>[
    ('desktop', desktop),
    // Under the three-column breakpoint.
    ('desktop, narrow', const Size(1000, 800)),
  ]) {
    guidelines(
      '${wide.$1}, one column',
      () => const MainShell(),
      before: oneColumn,
      size: wide.$2,
      platform: TargetPlatform.linux,
    );
  }
  guidelines(
    'desktop, Feed search',
    () => const MainShell(),
    then: openSearch,
    size: desktop,
    platform: TargetPlatform.linux,
  );
  guidelines(
    'desktop, help on keyboard and mouse',
    () => const HelpPage(topic: HelpTopic.gestures),
    size: desktop,
    platform: TargetPlatform.linux,
  );
  guidelines(
    'desktop, onboarding',
    () => const OnboardingPage(),
    size: desktop,
    platform: TargetPlatform.linux,
  );
  guidelines(
    'desktop, join device',
    () => const JoinPage(),
    size: desktop,
    platform: TargetPlatform.linux,
  );

  guidelines(
    'narrow phone, emoji picker',
    pages['emoji picker']!.page,
    then: pages['emoji picker']!.then,
    size: const Size(360, 780),
  );

  const Size sideways = Size(914, 411);
  for (final String tab in <String>['Dashboard', 'Feed', 'Calendar']) {
    guidelines(
      'sideways, $tab',
      () => const MainShell(),
      then: tap(tab),
      size: sideways,
    );
  }
  for (final String name in <String>[
    'payment form',
    'income form',
    'app lock',
    'new PIN',
  ]) {
    guidelines(
      'sideways, $name',
      pages[name]!.page,
      before: pages[name]!.before,
      then: pages[name]!.then,
      size: sideways,
    );
  }
}

const Member _tatiana = (
  userId: 'user-2',
  name: 'Tatiana',
  owner: false,
  me: false,
  lastSeen: null,
);

/// Reaches no server.
class _IdleSync extends SyncController {
  @override
  SyncState build() => (unlinked: false);

  @override
  Future<void> syncNow() async {}
}

/// Two devices and an open code, which another device has claimed once
/// [claimed] is set.
class _Devices extends DeviceActions {
  _Devices({required this.claimed});

  final bool Function() claimed;

  @override
  Future<({CloudResult result, List<LinkedDevice> devices})> devices() async {
    final DateTime now = DateTime.now();
    return (
      result: CloudResult.done,
      devices: <LinkedDevice>[
        (id: 'here', name: 'Pixel 7', lastSeen: now, current: true),
        (
          id: 'there',
          name: 'Laptop',
          lastSeen: now.subtract(const Duration(days: 120)),
          current: false,
        ),
      ],
    );
  }

  @override
  Future<String?> newLinkCode() async => 'ABCD2345';

  @override
  Future<LinkClaim?> waitForClaim({required bool Function() keepGoing}) async =>
      claimed()
      ? (id: 'claim', publicKey: '', name: 'Tablet')
      : Completer<LinkClaim?>().future;
}

/// Two members and an open invitation.
class _Members extends MemberActions {
  @override
  Future<({CloudResult result, String? code, bool full})> createInvite(
    String spaceId,
  ) async => (result: CloudResult.done, code: 'ABCD2345', full: false);

  @override
  Future<({CloudResult result, List<Member> members})> members(
    String spaceId,
  ) async => (
    result: CloudResult.done,
    members: const <Member>[
      (userId: 'user-1', name: 'Edvig', owner: true, me: true, lastSeen: null),
      _tatiana,
    ],
  );

  @override
  Future<Map<String, MemberLabel>> labels(String spaceId) async =>
      const <String, MemberLabel>{};

  @override
  Future<void> setLabel(
    String spaceId,
    String targetUserId,
    MemberLabel label,
  ) async {}
}

/// A Google Drive with one copy.
Future<DriveBackups> _drive() async => DriveBackups(
  MockClient(
    (http.Request _) async => http.Response(
      '{"files": [{"id": "copy", "createdTime": "2026-12-24T18:30:00Z", '
      '"size": "20480"}]}',
      200,
    ),
  ),
);

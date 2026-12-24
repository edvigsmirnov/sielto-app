import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/members/members_data.dart';
import 'package:sielto/features/security/recovery_key.dart';
import 'package:sielto/features/settings/space_settings_page.dart';
import 'package:sielto/features/spaces/space_form_page.dart';
import 'package:sielto/features/sync/sync_controller.dart';

class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    return json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  }
}

/// A cloud that answers when the test says so.
class _Cloud extends SyncController {
  _Cloud(this.answer);

  final Completer<CloudResult> answer;

  @override
  SyncState build() => (unlinked: false, lastSync: null);

  @override
  Future<void> syncNow() async {}

  @override
  Future<CloudResult> moveToCloud(String spaceId) => answer.future;

  @override
  Future<CloudResult> deleteEverywhere(String spaceId) => answer.future;
}

void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;
  late Completer<CloudResult> cloudAnswer;
  late Completer<MemberList> members;

  const String user = 'user-1';
  const MemberList onlyMe = (
    result: CloudResult.done,
    members: <Member>[
      (userId: user, name: 'Edvig', owner: true, me: true, lastSeen: null),
    ],
    labels: <String, MemberLabel>{},
  );
  const MemberList unreachable = (
    result: CloudResult.noNetwork,
    members: <Member>[],
    labels: <String, MemberLabel>{},
  );
  const String limitHint = 'Including you';
  const String noNetwork = 'Can’t reach the cloud';

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
    SpaceClock.initialize();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    settings = await LocalSettings.load();
    db = inMemoryDatabase();
    repos = Repositories(
      db: db,
      clock: SpaceClock(timezone: 'UTC'),
      userId: user,
    );
    space = await repos.spaces.create(
      title: 'Home',
      spaceType: SpaceType.family,
      budgetMode: BudgetMode.flow,
      ownerId: user,
      timezone: 'UTC',
      currencyCode: 'EUR',
    );
    await settings.setCurrentSpaceId(space.id);
    await db
        .update(db.spaces)
        .write(
          const SpacesCompanion(
            storageMode: Value<StorageMode>(StorageMode.cloud),
            maxMembers: Value<int?>(3),
          ),
        );
    space = await db.select(db.spaces).getSingle();
    cloudAnswer = Completer<CloudResult>();
    members = Completer<MemberList>();
  });

  tearDown(() => db.close());

  Widget harness(Widget page) => EasyLocalization(
    supportedLocales: AppLocales.supported,
    path: AppLocales.path,
    fallbackLocale: AppLocales.fallback,
    startLocale: AppLocales.en,
    saveLocale: false,
    ignorePluralRules: false,
    assetLoader: const _FileAssetLoader(),
    child: ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localSettingsProvider.overrideWithValue(settings),
        userIdProvider.overrideWithValue(user),
        syncProvider.overrideWith(() => _Cloud(cloudAnswer)),
        membersProvider.overrideWith((Ref _, String _) => members.future),
        keyManagerProvider.overrideWithValue(
          DatabaseKeyManager(directory: Directory.systemTemp),
        ),
        recoveryKeySetProvider.overrideWithBuild((_, _) => true),
      ],
      child: Builder(
        builder: (BuildContext context) => MaterialApp(
          theme: SageTheme.light,
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: context.localizationDelegates,
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (BuildContext _) => page),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) => tester.runAsync(() async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });

  /// Closes the database streams, whose timers would outlive the test.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view
      ..physicalSize = const Size(420, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(() => tester.pumpWidget(harness(page)));
    await settle(tester);
    await tester.tap(find.text('Open'));
    await settle(tester);
  }

  Future<Space> stored(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.spaces).getSingle()))!;

  Finder inDialog(Finder matching) =>
      find.descendant(of: find.byType(AlertDialog), matching: matching);

  testWidgets('a name typed before Back is stored', (
    WidgetTester tester,
  ) async {
    await open(tester, SpaceSettingsPage(space: space));
    await tester.enterText(find.byType(TextField).first, 'Our home');
    await tester.binding.handlePopRoute();
    await settle(tester);

    expect(find.byType(SpaceSettingsPage), findsNothing);
    expect((await stored(tester)).title, 'Our home');
    await unmount(tester);
  });

  testWidgets('an emptied name keeps the stored one after Back', (
    WidgetTester tester,
  ) async {
    await open(tester, SpaceSettingsPage(space: space));
    await tester.enterText(find.byType(TextField).first, ' ');
    await tester.binding.handlePopRoute();
    await settle(tester);

    expect((await stored(tester)).title, 'Home');
    await unmount(tester);
  });

  testWidgets('the (i) of the Feed order says which payments come first', (
    WidgetTester tester,
  ) async {
    await open(tester, SpaceSettingsPage(space: space));
    await tester.tap(find.byTooltip('Order in the Feed'));
    await settle(tester);

    expect(
      find.text(
        'When money runs short, the payments higher up in a day are covered '
        'first.',
      ),
      findsOneWidget,
    );
    await unmount(tester);
  });

  testWidgets('the member limit takes three digits at most', (
    WidgetTester tester,
  ) async {
    members.complete(onlyMe);
    await open(tester, SpaceSettingsPage(space: space));
    await tester.tap(find.text('3'));
    await settle(tester);
    await tester.enterText(inDialog(find.byType(TextField)), '3000000000');
    await tester.tap(inDialog(find.text('Save')));
    await settle(tester);

    expect((await stored(tester)).maxMembers, 300);
    await unmount(tester);
  });

  testWidgets('a cloud that cannot be reached is named only after its answer', (
    WidgetTester tester,
  ) async {
    await open(tester, SpaceSettingsPage(space: space));
    expect(find.textContaining(limitHint), findsOneWidget);
    expect(find.textContaining(noNetwork), findsNothing);

    members.complete(unreachable);
    await settle(tester);
    expect(find.textContaining(noNetwork), findsOneWidget);
    await unmount(tester);
  });

  for (final (StorageMode from, String choice, String action)
      in <(StorageMode, String, String)>[
        (StorageMode.local, 'Cloud', 'Move'),
        (StorageMode.cloud, 'Local', 'Keep'),
      ]) {
    testWidgets('choosing $choice storage is confirmed with $action', (
      WidgetTester tester,
    ) async {
      members.complete(onlyMe);
      await tester.runAsync(
        () => db
            .update(db.spaces)
            .write(SpacesCompanion(storageMode: Value<StorageMode>(from))),
      );
      await open(tester, SpaceSettingsPage(space: await stored(tester)));
      await tester.tap(find.text(choice));
      await settle(tester);

      expect(inDialog(find.text(action)), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('deleting a cloud Space shows progress and takes no second tap', (
    WidgetTester tester,
  ) async {
    members.complete(onlyMe);
    await open(tester, SpaceSettingsPage(space: space));
    await tester.tap(find.text('Delete Space'));
    await settle(tester);
    await tester.enterText(inDialog(find.byType(TextField)), 'Home');
    await settle(tester);
    await tester.tap(inDialog(find.text('Delete')));
    await settle(tester);

    expect(find.byType(LeafLoader), findsOneWidget);
    final Iterable<FilledButton> buttons = tester.widgetList(
      find.byType(FilledButton),
    );
    expect(
      <bool>[for (final FilledButton b in buttons) b.enabled],
      <bool>[false, false],
    );

    cloudAnswer.complete(CloudResult.done);
    await settle(tester);
    expect(find.byType(SpaceSettingsPage), findsNothing);
    await unmount(tester);
  });

  testWidgets('creating a cloud Space shows progress until the cloud answers', (
    WidgetTester tester,
  ) async {
    await open(tester, const SpaceFormPage());
    await tester.enterText(find.byType(TextField).first, 'Trip');
    await tester.tap(find.text('Cloud'));
    await settle(tester);
    await tester.tap(find.byType(FilledButton));
    await settle(tester);
    expect(find.byType(LeafLoader), findsOneWidget);

    cloudAnswer.complete(CloudResult.done);
    await settle(tester);
    expect(find.byType(SpaceFormPage), findsNothing);
    await unmount(tester);
  });
}

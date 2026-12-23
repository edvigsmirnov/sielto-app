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
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/l10n/app_locales.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/members/members_data.dart';
import 'package:sielto/features/settings/space_settings_page.dart';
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
  Future<CloudResult> syncAgain(String spaceId) => answer.future;
}

/// "Sync again" in the settings of a cloud Space.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Completer<CloudResult> cloudAnswer;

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
    cloudAnswer = Completer<CloudResult>();
  });

  tearDown(() => db.close());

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

  Future<void> open(WidgetTester tester, {required String ownerId}) async {
    tester.view
      ..physicalSize = const Size(420, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // After a failed expectation too, else closing the database hangs.
    addTearDown(() => unmount(tester));
    await tester.runAsync(() async {
      await Repositories(
        db: db,
        clock: SpaceClock(timezone: 'UTC'),
        userId: 'me',
      ).spaces.create(
        title: 'Home',
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.flow,
        ownerId: ownerId,
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      await db
          .update(db.spaces)
          .write(
            const SpacesCompanion(
              storageMode: Value<StorageMode>(StorageMode.cloud),
            ),
          );
      final Space space = await db.select(db.spaces).getSingle();
      await tester.pumpWidget(
        EasyLocalization(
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
              userIdProvider.overrideWithValue('me'),
              syncProvider.overrideWith(() => _Cloud(cloudAnswer)),
              membersProvider.overrideWith(
                (Ref _, String _) => Completer<MemberList>().future,
              ),
            ],
            child: Builder(
              builder: (BuildContext context) => MaterialApp(
                theme: SageTheme.light,
                locale: context.locale,
                supportedLocales: context.supportedLocales,
                localizationsDelegates: context.localizationDelegates,
                home: SpaceSettingsPage(space: space),
              ),
            ),
          ),
        ),
      );
    });
    await settle(tester);
  }

  for (final (CloudResult result, String message) in <(CloudResult, String)>[
    (CloudResult.done, 'Sent. Open Sielto on the other device today'),
    (CloudResult.noNetwork, "Can't reach the cloud"),
  ]) {
    testWidgets('waits for the cloud, then tells about ${result.name}', (
      WidgetTester tester,
    ) async {
      await open(tester, ownerId: 'me');
      await tester.tap(find.text('Sync again'));
      await settle(tester);
      expect(find.byType(LeafLoader), findsOneWidget);

      cloudAnswer.complete(result);
      await settle(tester);
      expect(find.byType(LeafLoader), findsNothing);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining(message),
        ),
        findsOneWidget,
      );
      await unmount(tester);
    });
  }

  testWidgets('only the creator of the Space can sync again', (
    WidgetTester tester,
  ) async {
    await open(tester, ownerId: 'someone else');

    expect(find.text('Members'), findsOneWidget);
    expect(find.text('Sync again'), findsNothing);
    await unmount(tester);
  });
}

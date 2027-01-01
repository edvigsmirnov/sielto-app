import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/members/members_data.dart';
import 'package:sielto/features/settings/space_settings_page.dart';
import 'package:sielto/features/sync/sync_controller.dart';

import '../../support/test_app.dart';

/// A cloud that answers when the test says so.
class _Cloud extends SyncController {
  _Cloud(this.answer);

  final Completer<CloudResult> answer;

  @override
  SyncState build() => (unlinked: false);

  @override
  Future<CloudResult> syncAgain(String spaceId) => answer.future;
}

/// "Sync again" in the settings of a cloud Space.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Completer<CloudResult> cloudAnswer;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
    cloudAnswer = Completer<CloudResult>();
  });

  tearDown(() => db.close());

  /// Lets the database answer in real time.
  Future<void> settle(WidgetTester tester) =>
      tester.runAsync(() => pumpUntilIdle(tester));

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
        testApp(
          overrides: [
            databaseProvider.overrideWithValue(db),
            localSettingsProvider.overrideWithValue(settings),
            userIdProvider.overrideWithValue('me'),
            syncProvider.overrideWith(() => _Cloud(cloudAnswer)),
            membersProvider.overrideWith(
              (Ref _, String _) => Completer<MemberList>().future,
            ),
          ],
          home: SpaceSettingsPage(space: space),
        ),
      );
    });
    await settle(tester);
  }

  for (final (CloudResult result, String message) in <(CloudResult, String)>[
    (CloudResult.done, 'Sent. Open Sielto on the other device today'),
    (CloudResult.noNetwork, 'Can’t reach the cloud'),
  ]) {
    testWidgets('waits for the cloud, then tells about ${result.name}', (
      WidgetTester tester,
    ) async {
      await open(tester, ownerId: 'me');
      await tester.tap(find.text('Sync again'));
      await tester.runAsync(
        () => pumpUntil(
          tester,
          () => find.byType(LeafLoader).evaluate().isNotEmpty,
          awaited: 'the progress',
        ),
      );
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

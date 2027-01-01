import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/devices/device_actions.dart';
import 'package:sielto/features/devices/devices_page.dart';
import 'package:sielto/features/devices/join_page.dart';
import 'package:sielto/features/security/key_manager.dart';
import 'package:sielto/features/sync/sync_controller.dart';

import '../../support/test_app.dart';

/// Reaches no server.
class _IdleSync extends SyncController {
  @override
  SyncState build() => (unlinked: false);

  @override
  Future<void> syncNow() async {}
}

/// A device list that ends with [listResult], and an account that hands over
/// [accountKey].
class _Devices extends DeviceActions {
  _Devices({required this.listResult, this.accountKey});

  final CloudResult listResult;
  final String? accountKey;

  @override
  Future<({CloudResult result, List<LinkedDevice> devices})> devices() async =>
      (result: listResult, devices: const <LinkedDevice>[]);

  @override
  Future<({JoinResult result, String? recoveryKey})> join(
    String code, {
    required bool Function() keepGoing,
    VoidCallback? onClaimed,
  }) async => (result: JoinResult.joined, recoveryKey: accountKey);
}

/// Keeps its key in the given list; an empty one means no key is set.
class _Key extends RecoveryKeyController {
  _Key(this._stored);

  final List<String> _stored;

  @override
  bool build() => _stored.isNotEmpty;

  @override
  Future<void> set(String recoveryKey) async {
    _stored
      ..clear()
      ..add(recoveryKey);
    state = true;
  }
}

/// Linking a device again after it was unlinked.
void main() {
  late AppDatabase db;
  late LocalSettings settings;

  setUpAll(initializeTestApp);

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
  });

  tearDown(() => db.close());

  /// Call inside `runAsync`.
  Future<void> show(
    WidgetTester tester,
    Widget page, {
    required _Devices devices,
    List<String>? storedKey,
  }) async {
    await tester.pumpWidget(
      testApp(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          syncProvider.overrideWith(_IdleSync.new),
          deviceActionsProvider.overrideWith(() => devices),
          recoveryKeySetProvider.overrideWith(
            () => _Key(storedKey ?? <String>[]),
          ),
        ],
        home: page,
      ),
    );
    await pumpUntil(
      tester,
      () => find.byWidget(page).evaluate().isNotEmpty,
      awaited: 'the page',
    );
    await pumpUntilIdle(tester);
  }

  for (final (CloudResult result, Matcher offered) in <(CloudResult, Matcher)>[
    (CloudResult.unlinked, findsOneWidget),
    (CloudResult.done, findsNothing),
    (CloudResult.noNetwork, findsNothing),
  ]) {
    testWidgets('the device list offers linking, answer ${result.name}', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(
        () => show(
          tester,
          const DevicesPage(),
          devices: _Devices(listResult: result),
        ),
      );

      expect(find.text('Link this device'), offered);

      await unmount(tester);
    });
  }

  testWidgets('an unlinked device opens the page for the code', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      await show(
        tester,
        const DevicesPage(),
        devices: _Devices(listResult: CloudResult.unlinked),
      );
      await tester.tap(find.text('Link this device'));
      await pumpUntilIdle(tester);
    });

    expect(find.byType(JoinPage), findsOneWidget);

    await unmount(tester);
  });

  for (final (String? here, String? account, String? after)
      in <(String?, String?, String?)>[
        (null, 'account key', 'account key'),
        ('own key', 'account key', 'own key'),
        ('own key', null, 'own key'),
        (null, null, null),
      ]) {
    testWidgets('joining with key "$here" and account key "$account" keeps '
        '"$after"', (WidgetTester tester) async {
      final List<String> storedKey = <String>[?here];
      await tester.runAsync(() async {
        await show(
          tester,
          const JoinPage(),
          devices: _Devices(listResult: CloudResult.done, accountKey: account),
          storedKey: storedKey,
        );
        await tester.enterText(find.byType(TextField), 'ABCD2345');
        await pumpUntilIdle(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Link'));
        await pumpUntilIdle(tester);
      });

      expect(storedKey, <String>[?after]);
      expect(
        find.textContaining('Your other device has no recovery key yet'),
        after == null ? findsOneWidget : findsNothing,
      );

      await unmount(tester);
    });
  }
}

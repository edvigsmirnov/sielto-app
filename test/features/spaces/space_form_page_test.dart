import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/db/repositories/category_repository.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/spaces/space_form_page.dart';
import 'package:sielto/features/sync/sync_controller.dart';

import '../../support/test_app.dart';

/// Answers a new Space with [result] and stores nothing.
class _AnsweringSync extends SyncController {
  _AnsweringSync(this.result);

  final CloudResult result;

  @override
  SyncState build() => (unlinked: false);

  @override
  Future<CloudResult> createSpace({
    required String title,
    required BudgetMode budgetMode,
    required StorageMode storage,
    required String timezone,
    required String currencyCode,
    required List<StarterCategory> starters,
  }) async => result;
}

void main() {
  late LocalSettings settings;

  setUpAll(initializeTestApp);
  setUp(() async => settings = await freshSettings());

  for (final (CloudResult result, Matcher isShown) in <(CloudResult, Matcher)>[
    (CloudResult.done, findsNothing),
    (CloudResult.noNetwork, findsOneWidget),
  ]) {
    testWidgets('a cloud Space answered with ${result.name} says so when it '
        'stays on this device', (WidgetTester tester) async {
      await tester.pumpWidget(
        testApp(
          overrides: [
            localSettingsProvider.overrideWithValue(settings),
            syncProvider.overrideWith(() => _AnsweringSync(result)),
          ],
          home: const Scaffold(body: SpaceFormPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Trip');
      await tester.pump();

      await tester.runAsync(() async {
        await tester.tap(find.text('Create Space'));
        await pumpUntilIdle(tester);
      });

      expect(
        find.textContaining('The Space was created on this device only.'),
        isShown,
      );
    });
  }
}

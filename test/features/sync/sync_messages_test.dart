import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/sync/activity.dart';
import 'package:sielto/features/sync/cloud_body.dart';
import 'package:sielto/features/sync/refused_mark.dart';
import 'package:sielto/features/sync/sync_controller.dart';
import 'package:sielto/features/sync/vanished_prompt.dart';

import '../../support/test_app.dart';

typedef _Resolved = ({String table, String id, String? note, CalendarDate? on});

/// Reports how a refused change is resolved and reaches no server.
class _ReportingSync extends SyncController {
  _ReportingSync(this._onResolve);

  final void Function(_Resolved resolved) _onResolve;

  @override
  SyncState build() => (unlinked: false);

  @override
  Future<bool> resolveRefused(
    String table,
    String id, {
    String? note,
    CalendarDate? on,
  }) async {
    _onResolve((table: table, id: id, note: note, on: on));
    return true;
  }
}

/// What the app says and asks after a sync.
void main() {
  late AppDatabase db;
  late LocalSettings settings;
  late Repositories repos;
  late Space space;
  final SpaceClock clock = SpaceClock(
    timezone: 'UTC',
    now: () => DateTime.utc(2026, 3, 10, 12),
  );

  setUpAll(initializeTestApp);

  Future<Space> createSpace(String title) => repos.spaces.create(
    title: title,
    spaceType: SpaceType.family,
    budgetMode: BudgetMode.flow,
    ownerId: 'edvig',
    timezone: 'UTC',
    currencyCode: 'EUR',
  );

  setUp(() async {
    settings = await freshSettings();
    db = inMemoryDatabase();
    repos = Repositories(db: db, clock: clock, userId: 'edvig');
    space = await createSpace('Home');
    await settings.setCurrentSpaceId(space.id);
  });

  tearDown(() => db.close());

  /// Call inside `runAsync`.
  Future<void> open(
    WidgetTester tester,
    Widget page, {
    void Function(_Resolved resolved)? onResolve,
  }) async {
    await tester.pumpWidget(
      testApp(
        disableAnimations: true,
        overrides: [
          databaseProvider.overrideWithValue(db),
          localSettingsProvider.overrideWithValue(settings),
          spaceClockProvider.overrideWithValue(clock),
          syncProvider.overrideWith(() => _ReportingSync(onResolve ?? (_) {})),
        ],
        home: WithSpace(Scaffold(body: page)),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byWidget(page).evaluate().isNotEmpty,
      awaited: 'the page',
    );
    await pumpUntilIdle(tester);
  }

  group('changes by another member', () {
    Activity change(String title, {ConflictKind? conflict}) => (
      change: (
        spaceId: space.id,
        income: false,
        kind: ChangeKind.edited,
        title: title,
        amount: Decimal.fromInt(400),
        date: const CalendarDate(2026, 3, 5),
        author: 'tatiana',
        conflict: conflict,
        mine: DateTime.utc(2026, 3, 9, 10),
        theirs: DateTime.utc(2026, 3, 9, 11),
      ),
      who: 'Tatiana',
    );

    /// The messages for [batch], in the order they show.
    Future<List<String>> messagesFor(
      WidgetTester tester,
      List<Activity> batch,
    ) async {
      final List<String> shown = <String>[];
      await tester.runAsync(
        () => open(
          tester,
          Consumer(
            builder: (BuildContext context, WidgetRef ref, Widget? _) =>
                TextButton(
                  onPressed: () =>
                      showActivity(context, ref, batch, onShow: (_) {}),
                  child: const Text('show'),
                ),
          ),
        ),
      );
      await tester.tap(find.text('show'));
      await tester.pump();
      while (find.byType(SnackBar).evaluate().isNotEmpty) {
        final Text message =
            tester.widget<SnackBar>(find.byType(SnackBar)).content as Text;
        shown.add(message.data!);
        ScaffoldMessenger.of(tester.element(find.text('show')))
            .removeCurrentSnackBar();
        await tester.pump();
      }
      await unmount(tester);
      return shown;
    }

    testWidgets('are shown for the open Space', (WidgetTester tester) async {
      expect(await messagesFor(tester, <Activity>[change('Rent')]), <Matcher>[
        startsWith('Tatiana changed an expense: Rent'),
      ]);
    });

    testWidgets('are not shown for a muted Space, except a conflict', (
      WidgetTester tester,
    ) async {
      await settings.setQuietSpaces(<String>[space.id]);

      expect(
        await messagesFor(tester, <Activity>[
          change('Rent'),
          change('Phone', conflict: ConflictKind.overwritten),
        ]),
        <Matcher>[startsWith('“Phone” was edited on two devices.')],
      );
    });

    testWidgets('that undid three edits are named one by one', (
      WidgetTester tester,
    ) async {
      expect(
        await messagesFor(tester, <Activity>[
          for (final String title in <String>['Rent', 'Phone', 'Gym'])
            change(title, conflict: ConflictKind.overwritten),
        ]),
        <Matcher>[
          startsWith('“Rent”'),
          startsWith('“Phone”'),
          startsWith('“Gym”'),
        ],
      );
    });

    testWidgets('that undid four edits are counted', (
      WidgetTester tester,
    ) async {
      expect(
        await messagesFor(tester, <Activity>[
          for (final String title in <String>['Rent', 'Phone', 'Gym', 'Bus'])
            change(title, conflict: ConflictKind.overwritten),
        ]),
        <Matcher>[startsWith('4 of your edits weren’t kept')],
      );
    });
  });

  for (final (String choice, Matcher note) in <(String, Matcher)>[
    (
      'Keep as a note',
      allOf(startsWith('Edit that wasn’t accepted: Rent'), contains('400')),
    ),
    ('Use the shared version', isNull),
  ]) {
    testWidgets('a refused edit resolved with "$choice"', (
      WidgetTester tester,
    ) async {
      final List<_Resolved> resolved = <_Resolved>[];
      await tester.runAsync(() async {
        await open(
          tester,
          RefusedMark(
            FeedRecord(
              id: 'rent',
              date: const CalendarDate(2026, 3, 5),
              title: 'Rent',
              amount: Decimal.fromInt(400),
              isIncome: false,
              isPaid: false,
              sortOrder: 0,
              refused: true,
            ),
          ),
          onResolve: resolved.add,
        );
        await tester.tap(find.byTooltip('Edit not accepted'));
        await pumpUntilIdle(tester);
        await tester.tap(find.text(choice));
        await pumpUntilIdle(tester);
      });

      final _Resolved only = resolved.single;
      expect(
        (only.table, only.id, only.on),
        ('payments', 'rent', const CalendarDate(2026, 3, 10)),
      );
      expect(only.note, note);
      await unmount(tester);
    });
  }

  testWidgets('Spaces that are no longer shared are asked about in turn', (
    WidgetTester tester,
  ) async {
    late List<String> left;
    await tester.runAsync(() async {
      final Space trip = await createSpace('Trip');
      await open(tester, const VanishedPrompt(child: Text('page')));
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.text('page')),
      );
      final VanishedSpacesController vanished = container.read(
        vanishedSpacesProvider.notifier,
      );
      await vanished.add(<String>[trip.id]);
      await pumpUntilIdle(tester);
      await vanished.add(<String>[space.id]);
      await pumpUntilIdle(tester);

      expect(find.byType(SageDialog), findsOneWidget);
      expect(find.textContaining('“Trip”'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await pumpUntilIdle(tester);

      expect(find.textContaining('“Home”'), findsOneWidget);
      await tester.tap(find.text('Keep a copy'));
      await pumpUntilIdle(tester);
      left = <String>[
        for (final Space s in await db.select(db.spaces).get()) s.title,
      ];
    });

    expect(find.byType(SageDialog), findsNothing);
    expect(left, <String>['Home']);
    await unmount(tester);
  });

  for (final (CloudResult result, bool canLink, String message)
      in <(CloudResult, bool, String)>[
        (
          CloudResult.unlinked,
          true,
          'This device is no longer linked. Link it again to use the cloud.',
        ),
        (
          CloudResult.unlinked,
          false,
          'This device is no longer linked. Link it again under Your devices '
              'to use the cloud.',
        ),
        (
          CloudResult.noNetwork,
          true,
          'Can’t reach the cloud. Check your connection and try again.',
        ),
      ]) {
    testWidgets('the answer ${result.name}, with a way to link: $canLink', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(
        () => open(
          tester,
          CloudBody(
            result: result,
            onRetry: () {},
            unlinkedAction: canLink ? const Text('Link') : null,
            builder: (_) => const Text('content'),
          ),
        ),
      );

      expect(find.text(message), findsOneWidget);
      await unmount(tester);
    });
  }
}

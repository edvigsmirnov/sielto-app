import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/space/space_ledger.dart';

Decimal m(String v) => Decimal.parse(v);

class _OpenId extends CurrentSpaceIdController {
  _OpenId(this.initial);

  final String initial;

  @override
  String? build() => initial;

  void open(String id) => state = id;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SpaceClock.initialize();
  final SpaceClock clock = SpaceClock(timezone: 'UTC');

  test('after a switch no figure mixes the two Spaces', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalSettings settings = await LocalSettings.load();
    final AppDatabase db = inMemoryDatabase();
    addTearDown(db.close);
    final Repositories repos = Repositories(
      db: db,
      clock: clock,
      userId: 'edvig',
    );

    Future<Space> flowSpace(String title, String balance, String rent) async {
      final Space space = await repos.spaces.create(
        title: title,
        spaceType: SpaceType.personal,
        budgetMode: BudgetMode.flow,
        ownerId: 'edvig',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      await repos.spaces.setManualBalance(space.id, m(balance));
      await repos.payments.create(
        spaceId: space.id,
        title: 'Rent',
        amount: m(rent),
        dueDate: clock.today().addDays(3),
        expenseType: ExpenseType.mandatory,
      );
      return space;
    }

    final Space home = await flowSpace('Home', '1000', '300');
    final Space trip = await flowSpace('Trip', '50', '20');

    final _OpenId openId = _OpenId(home.id);
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        databaseProvider.overrideWithValue(db),
        localSettingsProvider.overrideWithValue(settings),
        currentSpaceIdProvider.overrideWith(() => openId),
      ],
    );
    addTearDown(container.dispose);

    // Every value the Dashboard would draw, as "left of planned".
    final List<String> shown = <String>[];
    final Completer<void> homeShown = Completer<void>();
    final Completer<void> tripShown = Completer<void>();
    container.listen(flowLedgerProvider, (_, AsyncValue<FlowLedger> next) {
      final FlowLedger? ledger = next.value;
      if (ledger == null) return;
      final String figures = '${ledger.freeCash} of ${ledger.totalPlanned}';
      if (shown.lastOrNull != figures) shown.add(figures);
      if (figures == '700 of 300' && !homeShown.isCompleted) {
        homeShown.complete();
      }
      if (figures == '30 of 20' && !tripShown.isCompleted) tripShown.complete();
    }, fireImmediately: true);

    await homeShown.future;
    openId.open(trip.id);
    await tripShown.future;

    expect(shown, <String>['700 of 300', '30 of 20']);
  });
}

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/app/startup.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/time/space_clock.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/feed/feed_model.dart';

CalendarDate d(String iso) => CalendarDate.parse(iso);

FeedRecord expense(
  String id,
  String date, {
  bool isPaid = false,
  ExpenseType type = ExpenseType.mandatory,
  int sortOrder = 0,
}) => FeedRecord(
  id: id,
  date: d(date),
  title: id,
  amount: Decimal.fromInt(100),
  isIncome: false,
  isPaid: isPaid,
  sortOrder: sortOrder,
  expenseType: type,
);

FeedRecord income(String id, String date, {int sortOrder = 0}) => FeedRecord(
  id: id,
  date: d(date),
  title: id,
  amount: Decimal.fromInt(900),
  isIncome: true,
  isPaid: false,
  sortOrder: sortOrder,
);

List<String> keysOf(List<FeedItem> items) =>
    items.map((FeedItem i) => i.key).toList();

void main() {
  setUpAll(SpaceClock.initialize);

  final CalendarDate today = d('2026-03-10');

  group('late records stay on their own day', () {
    test('an unpaid past expense keeps its place in the list', () {
      final List<FeedItem> items = buildFeedItems(
        records: <FeedRecord>[
          expense('later', '2026-03-20'),
          expense('missed', '2026-03-01'),
        ],
        orderMode: FeedOrderMode.grouped,
      );
      expect(keysOf(items), <String>[
        'header:2026-03-01',
        'row:missed',
        'header:2026-03-20',
        'row:later',
      ]);
    });

    test('a missed and a settled payment share one day heading', () {
      final List<FeedItem> items = buildFeedItems(
        records: <FeedRecord>[
          expense('missed', '2026-03-01', sortOrder: 0),
          expense('rent', '2026-03-01', isPaid: true, sortOrder: 1024),
        ],
        orderMode: FeedOrderMode.free,
      );
      expect(keysOf(items), <String>[
        'header:2026-03-01',
        'row:missed',
        'row:rent',
      ]);
    });

    test('a record still knows it is overdue', () {
      expect(expense('missed', '2026-03-01').isOverdue(today), isTrue);
      expect(expense('due', '2026-03-10').isOverdue(today), isFalse);
      expect(income('salary', '2026-03-01').isOverdue(today), isFalse);
    });
  });

  group('order within a day', () {
    final List<FeedRecord> day = <FeedRecord>[
      expense('gym', '2026-03-15', type: ExpenseType.variable, sortOrder: 0),
      expense('rent', '2026-03-15', sortOrder: 2048),
      income('salary', '2026-03-15', sortOrder: 4096),
    ];

    test('grouped puts incomes, then mandatory, then variable', () {
      final List<FeedItem> items = buildFeedItems(
        records: day,
        orderMode: FeedOrderMode.grouped,
      );
      expect(keysOf(items), <String>[
        'header:2026-03-15',
        'row:salary',
        'row:rent',
        'row:gym',
      ]);
    });

    test('free follows sort_order alone', () {
      final List<FeedItem> items = buildFeedItems(
        records: day,
        orderMode: FeedOrderMode.free,
      );
      expect(keysOf(items), <String>[
        'header:2026-03-15',
        'row:gym',
        'row:rent',
        'row:salary',
      ]);
    });

    test('a tied sort_order still orders deterministically', () {
      final List<FeedRecord> tied = <FeedRecord>[
        expense('b', '2026-03-15'),
        expense('a', '2026-03-15'),
      ];
      expect(
        keysOf(buildFeedItems(records: tied, orderMode: FeedOrderMode.free)),
        <String>['header:2026-03-15', 'row:a', 'row:b'],
      );
      expect(
        keysOf(
          buildFeedItems(
            records: tied.reversed.toList(),
            orderMode: FeedOrderMode.free,
          ),
        ),
        <String>['header:2026-03-15', 'row:a', 'row:b'],
      );
    });
  });

  group('cutoff line', () {
    test('is drawn immediately above the entry that does not fit', () {
      final List<FeedItem> items = buildFeedItems(
        records: <FeedRecord>[
          expense('covered', '2026-03-15', sortOrder: 0),
          expense('short', '2026-03-15', sortOrder: 1024),
        ],
        orderMode: FeedOrderMode.free,
        coverage: <String, bool>{'covered': true, 'short': false},
        moneyEndsAt: <String, bool>{'short': false},
      );
      expect(keysOf(items), <String>[
        'header:2026-03-15',
        'row:covered',
        'cutoff:short',
        'row:short',
      ]);
    });

    test('is drawn below the entry the money paid to the last unit', () {
      final List<FeedItem> items = buildFeedItems(
        records: <FeedRecord>[
          expense('last', '2026-03-15', sortOrder: 0),
          expense('after', '2026-03-15', sortOrder: 1024),
        ],
        orderMode: FeedOrderMode.free,
        moneyEndsAt: <String, bool>{'last': true},
      );
      expect(keysOf(items), <String>[
        'header:2026-03-15',
        'row:last',
        'cutoff:last',
        'row:after',
      ]);
    });

    test('no cutoff id means no line', () {
      final List<FeedItem> items = buildFeedItems(
        records: <FeedRecord>[expense('a', '2026-03-15')],
        orderMode: FeedOrderMode.free,
      );
      expect(items.whereType<FeedCutoff>(), isEmpty);
    });
  });

  test('days appear in chronological order', () {
    final List<FeedItem> items = buildFeedItems(
      records: <FeedRecord>[
        expense('c', '2026-04-01'),
        expense('a', '2026-03-12'),
        expense('b', '2026-03-20'),
      ],
      orderMode: FeedOrderMode.free,
    );
    expect(
      items.whereType<FeedHeader>().map((FeedHeader h) => h.date.toIso()),
      <String>['2026-03-12', '2026-03-20', '2026-04-01'],
    );
  });

  test('an empty ledger produces no items at all', () {
    expect(
      buildFeedItems(
        records: const <FeedRecord>[],
        orderMode: FeedOrderMode.grouped,
      ),
      isEmpty,
    );
  });

  test('today gets a heading even with nothing due', () {
    final List<FeedItem> items = buildFeedItems(
      records: <FeedRecord>[expense('later', '2026-03-20')],
      orderMode: FeedOrderMode.grouped,
      today: const CalendarDate(2026, 3, 10),
    );
    expect(keysOf(items), <String>[
      'header:2026-03-10',
      'header:2026-03-20',
      'row:later',
    ]);
  });

  test('a period with no entries still has a heading to scroll to', () {
    final List<FeedItem> items = buildFeedItems(
      records: <FeedRecord>[expense('rent', '2026-10-01')],
      orderMode: FeedOrderMode.grouped,
      emptyPeriodStarts: <CalendarDate>[d('2026-08-03')],
    );
    expect(keysOf(items), <String>[
      'header:2026-08-03',
      'header:2026-10-01',
      'row:rent',
    ]);
  });

  for (final (SyncStatus status, bool refused) in <(SyncStatus, bool)>[
    (SyncStatus.rejected, true),
    (SyncStatus.pending, false),
  ]) {
    test('an income with status ${status.name} is refused: $refused', () async {
      final AppDatabase db = inMemoryDatabase();
      addTearDown(db.close);
      final SpaceClock clock = SpaceClock(timezone: 'UTC');
      final Repositories repos = Repositories(
        db: db,
        clock: clock,
        userId: 'user-1',
      );
      final Space space = await repos.spaces.create(
        title: 'Household',
        spaceType: SpaceType.family,
        budgetMode: BudgetMode.flow,
        ownerId: 'user-1',
        timezone: 'UTC',
        currencyCode: 'EUR',
      );
      final Income salary = await repos.incomes.create(
        spaceId: space.id,
        title: 'Salary',
        expectedDate: today,
      );

      final FeedRecord record = FeedRecord.fromIncome(
        salary.copyWith(syncStatus: status),
      );

      expect(record.refused, refused);
    });
  }
}

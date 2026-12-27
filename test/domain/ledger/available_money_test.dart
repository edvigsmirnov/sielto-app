import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/domain/ledger/available_money.dart';
import 'package:sielto/domain/ledger/ledger_entry.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';

CalendarDate d(String iso) => CalendarDate.parse(iso);
Decimal m(String v) => Decimal.parse(v);

/// A balance set at noon.
BalanceTime balanceOn(String date) =>
    (at: DateTime.parse('${date}T12:00:00Z'), day: d(date));

LedgerEntry expense(
  String id,
  String date,
  String amount, {
  bool isPaid = false,
  String? paidAt,
  ExpenseType type = ExpenseType.mandatory,
}) => LedgerEntry(
  id: id,
  date: d(date),
  amount: m(amount),
  isIncome: false,
  expenseType: type,
  isPaid: isPaid,
  paidAt: paidAt == null ? null : DateTime.parse(paidAt),
  title: id,
);

void main() {
  group('flow, and the double-count rule', () {
    final List<LedgerEntry> entries = <LedgerEntry>[
      expense('rent', '2026-03-01', '600', isPaid: true),
      expense('internet', '2026-03-05', '40', isPaid: true),
      expense('groceries', '2026-03-20', '200'),
    ];

    test('paid expenses on or before the balance date are dropped', () {
      final LedgerContext ctx = FlowContext.build(
        manualBalance: m('1000'),
        entries: entries,
        balanceSet: balanceOn('2026-03-10'),
      );
      expect(ctx.entries.map((LedgerEntry e) => e.id), <String>['groceries']);

      final LedgerRun run = LedgerWalker.walk(
        available: ctx.available,
        entries: ctx.entries,
      );
      // Without the rule: 160, rent and internet charged twice.
      expect(run.finalBalance, m('800'));
    });

    test('a paid expense due after the balance date still counts', () {
      final LedgerContext ctx = FlowContext.build(
        manualBalance: m('1000'),
        entries: <LedgerEntry>[
          expense('prepaid', '2026-03-20', '150', isPaid: true),
        ],
        balanceSet: balanceOn('2026-03-10'),
      );
      expect(ctx.entries, hasLength(1));
    });

    test('an unpaid expense before the balance date still counts', () {
      // Unpaid: the money is still there.
      final LedgerContext ctx = FlowContext.build(
        manualBalance: m('1000'),
        entries: <LedgerEntry>[expense('overdue', '2026-03-01', '150')],
        balanceSet: balanceOn('2026-03-10'),
      );
      expect(ctx.entries, hasLength(1));
    });

    test('an expense due exactly on the balance date is dropped', () {
      // Inclusive boundary.
      final LedgerContext ctx = FlowContext.build(
        manualBalance: m('1000'),
        entries: <LedgerEntry>[
          expense('sameDay', '2026-03-10', '150', isPaid: true),
        ],
        balanceSet: balanceOn('2026-03-10'),
      );
      expect(ctx.entries, isEmpty);
    });

    for (final (String date, String paidAt, bool isDropped)
        in <(String, String, bool)>[
          ('2026-03-01', '2026-03-10T11:59:59Z', true),
          ('2026-03-01', '2026-03-10T12:00:01Z', false),
          ('2026-03-20', '2026-03-10T11:59:59Z', true),
          ('2026-03-20', '2026-03-11T00:00:00Z', false),
        ]) {
      test('an expense of $date paid at $paidAt is dropped: $isDropped', () {
        final LedgerContext ctx = FlowContext.build(
          manualBalance: m('1000'),
          entries: <LedgerEntry>[
            expense('rent', date, '150', isPaid: true, paidAt: paidAt),
          ],
          balanceSet: balanceOn('2026-03-10'),
        );
        expect(ctx.entries, hasLength(isDropped ? 0 : 1));
      });
    }

    test('with no balance date nothing is dropped', () {
      final LedgerContext ctx = FlowContext.build(
        manualBalance: m('1000'),
        entries: entries,
      );
      expect(ctx.entries, hasLength(3));
    });

    test('the excluded count is reportable', () {
      expect(
        FlowContext.excludedCount(
          entries: entries,
          balanceSet: balanceOn('2026-03-10'),
        ),
        2,
      );
      expect(FlowContext.excludedCount(entries: entries), 0);
    });

    test('incomes are never dropped', () {
      final List<LedgerEntry> withIncome = <LedgerEntry>[
        LedgerEntry(
          id: 'salary',
          date: d('2026-03-01'),
          amount: m('900'),
          isIncome: true,
          isPaid: true,
        ),
      ];
      final LedgerContext ctx = FlowContext.build(
        manualBalance: m('100'),
        entries: withIncome,
        balanceSet: balanceOn('2026-03-10'),
      );
      expect(ctx.entries, hasLength(1));
    });
  });

  group('budget', () {
    for (final (String? deadline, bool isHard, List<String> beyond)
        in <(String?, bool, List<String>)>[
          ('2026-08-15', true, <String>['souvenirs']),
          ('2026-08-15', false, <String>[]),
          ('2026-08-20', true, <String>[]),
          (null, false, <String>[]),
        ]) {
      test('beyond the deadline $deadline, hard: $isHard, lie $beyond', () {
        final List<LedgerEntry> found = entriesBeyondDeadline(
          <LedgerEntry>[
            expense('hotel', '2026-08-10', '400'),
            expense('souvenirs', '2026-08-20', '100'),
          ],
          deadline: deadline == null ? null : d(deadline),
          isHard: isHard,
        );
        expect(found.map((LedgerEntry e) => e.id), beyond);
      });
    }
  });
}

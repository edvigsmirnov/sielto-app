import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/domain/ledger/ledger_entry.dart';
import 'package:sielto/domain/ledger/ledger_walker.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/figure_info.dart';

/// The last line of the sum behind a figure. Without translations `tr` returns
/// the key.
void main() {
  final MoneyFormat money = MoneyFormat(locale: 'en', currencyCode: 'EUR');

  SumLine resultOf({required int spent}) => runSum(
    LedgerWalker.walk(
      available: Decimal.fromInt(100),
      entries: <LedgerEntry>[
        LedgerEntry(
          id: 'rent',
          date: const CalendarDate(2026, 3, 1),
          amount: Decimal.fromInt(spent),
          isIncome: false,
          expenseType: ExpenseType.mandatory,
          title: 'rent',
        ),
      ],
    ),
    money,
    startLabel: 'Income',
  ).last;

  for (final (int spent, String amount, String label)
      in <(int, String, String)>[
        (60, '€40.00', 'info.left'),
        (100, '€0.00', 'info.left'),
        (130, '€30.00', 'info.short'),
      ]) {
    test('$spent spent of 100 reads $amount, $label', () {
      final SumLine result = resultOf(spent: spent);
      expect((result.amount, result.label), (amount, label));
    });
  }
}

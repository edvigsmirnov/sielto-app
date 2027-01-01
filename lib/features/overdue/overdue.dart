import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/feed/feed_model.dart';
import 'package:sielto/features/feed/feed_row.dart';
import 'package:sielto/features/feed/feed_selection.dart';
import 'package:sielto/features/feed/record_actions.dart';
import 'package:sielto/features/feed/record_deletion.dart';
import 'package:sielto/features/periods/freeze_providers.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Past-due unpaid payments, in any period.
@immutable
class OverdueSummary {
  const OverdueSummary({required this.payments, required this.total});

  /// Oldest first.
  final List<Payment> payments;

  final Decimal total;

  int get count => payments.length;

  bool get isEmpty => payments.isEmpty;
}

/// Unpaid and due before today. Incomes are excluded.
OverdueSummary summariseOverdue(List<Payment> payments, CalendarDate today) {
  final List<Payment> missed =
      payments
          .where((Payment p) => !p.isPaid && p.dueDate.isBefore(today))
          .toList()
        ..sort((Payment a, Payment b) => a.dueDate.compareTo(b.dueDate));

  return OverdueSummary(
    payments: missed,
    total: missed.fold(
      Decimal.zero,
      (Decimal sum, Payment p) => sum + p.amount,
    ),
  );
}

final Provider<OverdueSummary> overduePaymentsProvider =
    Provider<OverdueSummary>(
      (Ref ref) => summariseOverdue(
        ref.watch(spacePaymentsProvider).value ?? const <Payment>[],
        ref.watch(spaceClockProvider).today(),
      ),
    );

/// Total owed late, opening [OverduePage]. Draws nothing when empty.
class OverdueChip extends ConsumerWidget {
  const OverdueChip({
    required this.money,
    this.margin,
    this.nameLines = 2,
    super.key,
  });

  final MoneyFormat money;

  /// Applied only when the chip shows.
  final EdgeInsets? margin;

  /// The most lines its name takes.
  final int nameLines;

  /// Its height without [margin] when the name takes [nameLines] lines.
  static double heightFor(
    BuildContext context,
    TextScaler scaler, {
    required int nameLines,
  }) {
    final TextStyle? name = Theme.of(context).textTheme.bodyMedium;
    final double line =
        scaler.scale(name?.fontSize ?? 14) * (name?.height ?? 1.5);
    const double borders = 2;
    return math.max(
      kMinInteractiveDimension,
      nameLines * line + 2 * SageSpace.sm + borders,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SageColors sage = context.sage;
    final OverdueSummary summary = ref.watch(overduePaymentsProvider);
    if (summary.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: InkWell(
        onTap: () => openOverduePage(context, money: money),
        borderRadius: BorderRadius.circular(SageRadius.button),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: SageSpace.md,
            vertical: SageSpace.sm,
          ),
          decoration: BoxDecoration(
            color: sage.dangerTint,
            borderRadius: BorderRadius.circular(SageRadius.button),
            border: Border.all(color: sage.danger.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.warning_amber_rounded, size: 18, color: sage.danger),
              const SizedBox(width: SageSpace.sm),
              Expanded(
                child: Text(
                  tr('overdue.title'),
                  maxLines: nameLines,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: sage.danger),
                ),
              ),
              Text(
                money.format(summary.total),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: sage.danger,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              const SizedBox(width: SageSpace.xs),
              Icon(Icons.chevron_right, size: 18, color: sage.danger),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> openOverduePage(
  BuildContext context, {
  required MoneyFormat money,
}) => pushPage<void>(context, OverduePage(money: money));

/// Every missed payment, oldest first, as Feed rows.
class OverduePage extends ConsumerWidget {
  const OverduePage({required this.money, super.key});

  final MoneyFormat money;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SageColors sage = context.sage;
    final OverdueSummary summary = ref.watch(overduePaymentsProvider);
    final CalendarDate today = ref.watch(spaceClockProvider).today();
    final FeedDensity density = ref.watch(feedDensityProvider);
    final Map<String, Category> categories =
        ref.watch(categoryIndexProvider).value ?? const <String, Category>{};
    final FreezeLookup freeze = ref.watch(freezeLookupProvider);
    final DateLabels dates = context.dates;

    return Scaffold(
      backgroundColor: sage.surface,
      appBar: sageAppBar(context, title: Text(tr('overdue.title'))),
      body: summary.isEmpty
          ? EmptyState(message: tr('overdue.allSettled'))
          : Column(
              children: <Widget>[
                _Total(summary: summary, money: money),
                Expanded(
                  child: ListView.builder(
                    padding: scrollPadding(
                      context,
                      const EdgeInsets.only(bottom: SageSpace.xl),
                    ),
                    itemCount: summary.payments.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Payment payment = summary.payments[index];
                      final Payment? previous = index == 0
                          ? null
                          : summary.payments[index - 1];
                      final FeedRecord record = FeedRecord.fromPayment(payment);

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          // One heading per day.
                          if (previous == null ||
                              previous.dueDate != payment.dueDate)
                            _DayHeading(
                              label: dates.dayMonth(
                                payment.dueDate,
                                reference: today,
                              ),
                            ),
                          FeedRowTile(
                            key: ValueKey<String>('overdue:${payment.id}'),
                            record: record,
                            isCovered: true,
                            density: density,
                            money: money,
                            category: categories[record.categoryId],
                            isFrozen: freeze.isFrozen(payment.budgetPeriodId),
                            isOverdue: true,
                            onTap: () => editRecord(context, record),
                            onTogglePaid: () =>
                                togglePaid(context, ref, record),
                            onDelete: () => deleteRecord(context, ref, record),
                            onLongPress: () =>
                                showRecordMenu(context, ref, record: record),
                            holdHint: tr('a11y.hold.openMenu'),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

/// Count and total.
class _Total extends StatelessWidget {
  const _Total({required this.summary, required this.money});

  final OverdueSummary summary;
  final MoneyFormat money;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        SageSpace.gutter,
        0,
        SageSpace.gutter,
        SageSpace.md,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              plural('overdue.count', summary.count),
              style: text.bodyMedium?.copyWith(color: sage.inkLabel),
            ),
          ),
          Text(
            money.format(summary.total),
            style: text.titleMedium?.copyWith(
              color: sage.danger,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Day heading, in red.
class _DayHeading extends StatelessWidget {
  const _DayHeading({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      SageSpace.gutter,
      SageSpace.md,
      SageSpace.gutter,
      SageSpace.xs,
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelMedium
          ?.copyWith(color: context.sage.danger),
    ),
  );
}

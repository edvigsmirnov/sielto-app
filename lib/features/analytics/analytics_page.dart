import 'package:decimal/decimal.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/analytics_repository.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/money_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/features/analytics/analytics_data.dart';
import 'package:sielto/features/analytics/analytics_parts.dart';
import 'package:sielto/features/analytics/analytics_range.dart';
import 'package:sielto/features/analytics/category_breakdown_page.dart';
import 'package:sielto/features/analytics/donut_chart.dart';
import 'package:sielto/features/categories/category_colors.dart';
import 'package:sielto/features/categories/category_title.dart';
import 'package:sielto/features/space/space_ledger.dart';

/// Analytics level 1: top categories of a calendar range. Opened from the
/// Dashboard; closes back to it.
class AnalyticsPage extends ConsumerWidget {
  const AnalyticsPage({super.key});

  /// Closing goes back to the default range.
  static Future<void> open(BuildContext context) async {
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    await pushPage<void>(context, const AnalyticsPage());
    container.invalidate(analyticsChoiceProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Space space = ref.space;
    final MoneyFormat money = context.moneyIn(space.currencyCode);
    final Map<String, Category> categories =
        ref.watch(categoryIndexProvider).value ?? const <String, Category>{};
    final bool byName =
        ref.watch(analyticsGroupingProvider) == AnalyticsGrouping.name;
    return Scaffold(
      backgroundColor: context.sage.surface,
      appBar: sageAppBar(
        context,
        backgroundColor: context.sage.surface,
        title: Text(tr('analytics.title')),
        // The close button is the only exit outside a column.
        automaticallyImplyLeading: false,
        actions: <Widget>[
          if (columnBack(context) == null)
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: tr('common.close'),
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop();
              },
            ),
        ],
      ),
      body: SwipeBack(
        child: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: SageSpace.gutter),
            children: <Widget>[
              const RangeHeader(),
              const SizedBox(height: SageSpace.md),
              const ExpenseTypeFilter(),
              const SizedBox(height: SageSpace.sm),
              SegmentedChoice<AnalyticsGrouping>(
                values: AnalyticsGrouping.values,
                selected: byName
                    ? AnalyticsGrouping.name
                    : AnalyticsGrouping.category,
                labelOf: (AnalyticsGrouping g) => tr('analytics.by.${g.name}'),
                onChanged: (AnalyticsGrouping g) =>
                    ref.read(analyticsGroupingProvider.notifier).select(g),
              ),
              const SizedBox(height: SageSpace.lg),
              AsyncBody<List<AnalyticsSlice>>(
                ref.watch(
                  analyticsSlicesProvider((byTitle: byName, categoryKey: null)),
                ),
                builder: (List<AnalyticsSlice> slices) {
                  final Decimal total = AnalyticsSlice.sum(slices).total;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (slices.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: SageSpace.xl),
                          child: EmptyState(message: tr('analytics.empty')),
                        )
                      else if (byName) ...<Widget>[
                        Center(
                          child: Text(
                            money.format(total),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        const SizedBox(height: SageSpace.md),
                        for (final AnalyticsSlice slice in slices)
                          SliceRow(
                            label: '${slice.label} · ${slice.count}',
                            value: money.format(slice.total),
                          ),
                      ] else ...<Widget>[
                        _Summary(
                          slices: slices,
                          total: total,
                          categories: categories,
                          money: money,
                        ),
                        const SizedBox(height: SageSpace.lg),
                        for (final AnalyticsSlice slice in slices)
                          _CategoryRow(
                            slice: slice,
                            category: categories[slice.key],
                            money: money,
                            onTap: () => CategoryBreakdownPage.open(
                              context,
                              categoryKey: slice.key,
                              title: _titleOf(categories[slice.key]),
                            ),
                          ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Deleted categories keep their name; a missing one is uncategorised.
String _titleOf(Category? category) =>
    category?.reportTitle ?? tr('category.none');

Color _colorOf(Category? category, SageColors sage) =>
    parseCategoryColor(category?.color) ?? sage.sand;

/// The rest goes into one "other" wedge.
const int _wedgeCount = 5;

List<DonutSlice> _wedges(
  List<AnalyticsSlice> slices,
  Decimal total,
  Map<String, Category> categories,
  SageColors sage,
) {
  if (total == Decimal.zero) return const <DonutSlice>[];
  double fraction(Decimal part) => (part / total).toDouble();

  return <DonutSlice>[
    for (final AnalyticsSlice s in slices.take(_wedgeCount))
      DonutSlice(
        fraction: fraction(s.total),
        color: _colorOf(categories[s.key], sage),
      ),
    if (slices.length > _wedgeCount)
      DonutSlice(
        fraction: fraction(AnalyticsSlice.sum(slices.skip(_wedgeCount)).total),
        color: sage.hairline,
      ),
  ];
}

class _Summary extends StatelessWidget {
  const _Summary({
    required this.slices,
    required this.total,
    required this.categories,
    required this.money,
  });

  final List<AnalyticsSlice> slices;
  final Decimal total;
  final Map<String, Category> categories;
  final MoneyFormat money;

  /// Legend entries under the ring.
  static const int _legend = 3;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Row(
      children: <Widget>[
        DonutChart(
          slices: _wedges(slices, total, categories, sage),
          centre: money.short(total),
          caption: tr('analytics.inRange'),
        ),
        const SizedBox(width: SageSpace.md),
        Expanded(
          child: Column(
            children: <Widget>[
              for (final AnalyticsSlice slice in slices.take(_legend))
                _LegendLine(
                  color: _colorOf(categories[slice.key], sage),
                  label: _titleOf(categories[slice.key]),
                  amount: money.short(slice.total),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LegendLine extends StatelessWidget {
  const _LegendLine({
    required this.color,
    required this.label,
    required this.amount,
  });

  final Color color;
  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: SageSpace.sm),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodyMedium?.copyWith(color: context.sage.ink),
            ),
          ),
          const SizedBox(width: SageSpace.sm),
          Text(amount, maxLines: 1, style: text.labelMedium),
        ],
      ),
    );
  }
}

/// Category, record count, total; opens level 2.
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.slice,
    required this.category,
    required this.money,
    required this.onTap,
  });

  final AnalyticsSlice slice;
  final Category? category;
  final MoneyFormat money;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;

    return Column(
      children: <Widget>[
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: SageSpace.md),
            child: Row(
              children: <Widget>[
                CategoryMark(
                  color: category?.color,
                  icon: category?.icon,
                  size: 30,
                ),
                const SizedBox(width: SageSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _titleOf(category),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyLarge,
                      ),
                      Text(
                        plural('analytics.records', slice.count),
                        style: text.bodySmall?.copyWith(color: sage.inkLabel),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: SageSpace.sm),
                Text(
                  money.format(slice.total),
                  style: text.titleSmall?.copyWith(
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: sage.inkLabel),
              ],
            ),
          ),
        ),
        const Hairline(),
      ],
    );
  }
}

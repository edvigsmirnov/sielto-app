import 'package:easy_localization/easy_localization.dart';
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

/// Analytics level 2: one category by title, with the average payment.
class CategoryBreakdownPage extends ConsumerWidget {
  const CategoryBreakdownPage({
    required this.categoryKey,
    required this.title,
    super.key,
  });

  /// Category id, or [AnalyticsRepository.uncategorisedKey].
  final String categoryKey;

  final String title;

  static Future<void> open(
    BuildContext context, {
    required String categoryKey,
    required String title,
  }) => pushPage<void>(
    context,
    CategoryBreakdownPage(categoryKey: categoryKey, title: title),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Space space = ref.space;
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final MoneyFormat money = context.moneyIn(space.currencyCode);
    return Scaffold(
      backgroundColor: sage.surface,
      appBar: sageAppBar(
        context,
        backgroundColor: sage.surface,
        title: Text(title, overflow: TextOverflow.ellipsis),
      ),
      body: SwipeBack(
        child: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: SageSpace.gutter),
            children: <Widget>[
              const RangeCaption(),
              const SizedBox(height: SageSpace.xs),
              AsyncBody<List<AnalyticsSlice>>(
                ref.watch(
                  analyticsSlicesProvider((
                    byTitle: true,
                    categoryKey: categoryKey,
                  )),
                ),
                builder: (List<AnalyticsSlice> slices) {
                  final AnalyticsSlice all = AnalyticsSlice.sum(slices);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Center(
                        child: Text(
                          money.format(all.total),
                          style: text.titleLarge,
                        ),
                      ),
                      const SizedBox(height: SageSpace.md),
                      if (slices.isNotEmpty)
                        SageCard(
                          color: sage.accentTint,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                tr('analytics.averageTicket'),
                                style: text.bodySmall?.copyWith(
                                  color: sage.accentStrong,
                                ),
                              ),
                              const SizedBox(height: SageSpace.xs),
                              Text(
                                money.format(all.average),
                                style: text.titleMedium,
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: SageSpace.lg),
                      if (slices.isEmpty)
                        EmptyState(message: tr('analytics.empty'))
                      else
                        for (final AnalyticsSlice slice in slices)
                          SliceRow(
                            label: slice.label,
                            value: money.format(slice.total),
                          ),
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

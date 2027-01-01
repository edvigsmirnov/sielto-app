import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/backup/backup_page.dart';
import 'package:sielto/features/dashboard/budget_dashboard.dart';
import 'package:sielto/features/dashboard/dashboard_parts.dart';
import 'package:sielto/features/dashboard/flow_dashboard.dart';
import 'package:sielto/features/dashboard/period_dashboard.dart';
import 'package:sielto/features/security/recovery_key.dart';
import 'package:sielto/features/shell/app_header.dart';
import 'package:sielto/features/update/update_ui.dart';

/// Aggregated figures for the open Space, by mode.
class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Space space = ref.space;

    return Scaffold(
      backgroundColor: context.sage.surface,
      appBar: AppHeader(
        title: isWide(context) ? tr('nav.dashboard') : space.title,
      ),
      body: FocusTraversalGroup(
        child: Readable(
          child: Column(
            children: <Widget>[
              RecoveryKeyPlate(
                onTap: () => pushPage<void>(context, const BackupPage()),
              ),
              const UpdatePlate(),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  SageSpace.gutter,
                  0,
                  SageSpace.gutter,
                  SageSpace.sm,
                ),
                child: Semantics(
                  container: true,
                  child: ModeBadge(tr('mode.${space.budgetMode.name}.name')),
                ),
              ),
              Expanded(
                child: FocusTraversalGroup(
                  child: switch (space.budgetMode) {
                    BudgetMode.flow => FlowDashboardBody(space: space),
                    BudgetMode.incomeDriven => PeriodDashboardBody(
                      space: space,
                    ),
                    BudgetMode.budget => BudgetDashboardBody(space: space),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

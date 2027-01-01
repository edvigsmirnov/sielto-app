import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/features/sync/sync_controller.dart';

/// The loader while [result] is null, [builder] once it is done, else the
/// failure with a retry for a network one. [unlinkedAction] links an unlinked
/// device again; without it the message says where to do that.
class CloudBody extends StatelessWidget {
  const CloudBody({
    required this.result,
    required this.onRetry,
    required this.builder,
    this.unlinkedAction,
    super.key,
  });

  final CloudResult? result;
  final VoidCallback onRetry;
  final WidgetBuilder builder;
  final Widget? unlinkedAction;

  @override
  Widget build(BuildContext context) => switch (result) {
    null => const Center(child: LeafLoader()),
    CloudResult.done => builder(context),
    final CloudResult result => EmptyState(
      message: tr(
        result == CloudResult.unlinked && unlinkedAction != null
            ? 'devices.unlinkedHere'
            : 'storage.${result.name}',
      ),
      action: switch (result) {
        CloudResult.noNetwork => FilledButton(
          onPressed: onRetry,
          child: Text(tr('devices.tryAgain')),
        ),
        CloudResult.unlinked => unlinkedAction,
        _ => null,
      },
    ),
  };
}

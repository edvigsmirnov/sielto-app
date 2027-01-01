import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/features/update/update_controller.dart';

/// The errors this device recorded, exactly as "Copy" hands them over. Works
/// without an open database.
class ErrorLogPage extends ConsumerWidget {
  const ErrorLogPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SageColors sage = context.sage;
    final TextTheme text = Theme.of(context).textTheme;
    final PackageInfo? info = ref.watch(appVersionProvider).value;
    final List<String> entries = failures();
    final String app =
        'Sielto ${info?.version} (${info?.buildNumber}), '
        '${Platform.operatingSystem}';
    final String report = <String>[app, ...entries.reversed].join('\n');

    return Scaffold(
      backgroundColor: sage.surface,
      appBar: sageAppBar(
        context,
        title: Text(tr('errorLog.title')),
        actions: <Widget>[
          if (entries.isNotEmpty)
            IconButton(
              tooltip: tr('errorLog.copy'),
              icon: const Icon(Icons.copy_outlined),
              onPressed: () async {
                final ScaffoldMessengerState messenger = ScaffoldMessenger.of(
                  context,
                );
                await Clipboard.setData(ClipboardData(text: report));
                messenger.say(tr('devices.copied'));
              },
            ),
        ],
      ),
      body: ListView(
        padding: scrollPadding(context, const EdgeInsets.all(SageSpace.gutter)),
        children: <Widget>[
          Text(
            tr(entries.isEmpty ? 'errorLog.empty' : 'errorLog.body'),
            style: text.bodyMedium?.copyWith(color: sage.inkSecondary),
          ),
          if (entries.isNotEmpty) ...<Widget>[
            const SizedBox(height: SageSpace.lg),
            SelectableText(
              report,
              style: text.bodySmall?.copyWith(color: sage.ink),
            ),
          ],
        ],
      ),
    );
  }
}

/// Opens the [ErrorLogPage] from the pages shown while the data stays closed.
class ErrorLogButton extends StatelessWidget {
  const ErrorLogButton({super.key});

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () =>
        pushPage<void>(context, fullWindow: true, const ErrorLogPage()),
    child: Text(tr('errorLog.title')),
  );
}

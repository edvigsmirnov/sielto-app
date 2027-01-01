import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/devices/add_device_page.dart';
import 'package:sielto/features/devices/device_actions.dart';
import 'package:sielto/features/devices/join_page.dart';
import 'package:sielto/features/security/security_page.dart';
import 'package:sielto/features/sync/cloud_body.dart';
import 'package:sielto/features/sync/sync_controller.dart';

enum _Action { rename, unlink }

final devicesProvider =
    FutureProvider.autoDispose<
      ({CloudResult result, List<LinkedDevice> devices})
    >((Ref ref) => ref.read(deviceActionsProvider.notifier).devices());

/// The devices linked to this account: rename, unlink, add.
class DevicesPage extends ConsumerStatefulWidget {
  const DevicesPage({super.key});

  @override
  ConsumerState<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends ConsumerState<DevicesPage> {
  static const int _inactiveDays = 90;

  void _load() => ref.invalidate(devicesProvider);

  Future<void> _after(Future<bool> call) async {
    final bool done = await call;
    if (!mounted) return;
    if (!done) {
      ScaffoldMessenger.of(context).say(tr('storage.noNetwork'));
    }
    _load();
  }

  Future<void> _act(LinkedDevice device, _Action action) async {
    final DeviceActions devices = ref.read(deviceActionsProvider.notifier);
    final String name = device.name ?? tr('devices.unnamed');
    switch (action) {
      case _Action.rename:
        final String? name = await textDialog(
          context,
          title: tr('devices.renameTitle'),
          initial: device.name ?? '',
          maxLength: TextLimits.deviceName,
        );
        if (name == null || name.isEmpty || name == device.name) return;
        await _after(devices.rename(device.id, name));
      case _Action.unlink:
        final bool confirmed = await confirmDialog(
          context,
          title: tr(
            'devices.unlinkTitle',
            namedArgs: <String, String>{'name': name},
          ),
          body: tr('devices.unlinkBody'),
          confirmLabel: tr('devices.unlink'),
          isDestructive: true,
        );
        if (confirmed && mounted && await confirmIdentity(context, ref)) {
          await _after(devices.unlink(device.id));
        }
    }
  }

  Future<void> _unlinkOthers() async {
    final bool confirmed = await confirmDialog(
      context,
      title: tr('devices.unlinkOthersTitle'),
      body: tr('devices.unlinkOthersBody'),
      confirmLabel: tr('devices.unlink'),
      isDestructive: true,
    );
    if (confirmed && mounted && await confirmIdentity(context, ref)) {
      await _after(ref.read(deviceActionsProvider.notifier).unlinkOthers());
    }
  }

  Future<void> _add() async {
    await pushPage<void>(context, const AddDevicePage());
    if (mounted) _load();
  }

  Future<void> _linkAgain() async {
    await pushPage<void>(context, const JoinPage());
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final AsyncValue<({CloudResult result, List<LinkedDevice> devices})> state =
        ref.watch(devicesProvider);
    final ({CloudResult result, List<LinkedDevice> devices})? loaded =
        state.isLoading ? null : state.value;
    return Scaffold(
      backgroundColor: context.sage.surface,
      appBar: sageAppBar(context, title: Text(tr('devices.listTitle'))),
      body: CloudBody(
        result: loaded?.result,
        onRetry: _load,
        unlinkedAction: FilledButton(
          onPressed: _linkAgain,
          child: Text(tr('devices.joinTitle')),
        ),
        builder: (BuildContext context) {
          final List<LinkedDevice> devices = loaded!.devices;
          return ListView(
            padding: scrollPadding(
              context,
              const EdgeInsets.symmetric(vertical: SageSpace.md),
            ),
            children: <Widget>[
              for (final LinkedDevice device in devices) _tile(device, text),
              Padding(
                padding: const EdgeInsets.all(SageSpace.formGutter),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    FilledButton(
                      onPressed: _add,
                      child: Text(tr('devices.addTitle')),
                    ),
                    if (devices.length > 1) ...<Widget>[
                      const SizedBox(height: SageSpace.sm),
                      OutlinedButton(
                        onPressed: _unlinkOthers,
                        child: Text(tr('devices.unlinkOthers')),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(LinkedDevice device, TextTheme text) {
    final CalendarDate today = CalendarDate.fromDateTime(DateTime.now());
    final CalendarDate seenOn = CalendarDate.fromDateTime(
      device.lastSeen.toLocal(),
    );
    final int away = seenOn.daysUntil(today);
    final String seen = device.current
        ? tr('devices.thisDevice')
        : away == 0
        ? tr('devices.activeToday')
        : tr(
            'devices.lastActive',
            args: <String>[context.dates.dayMonth(seenOn, reference: today)],
          );
    return ListTile(
      leading: const Icon(Icons.devices_outlined),
      title: Text(device.name ?? tr('devices.unnamed')),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(seen),
          if (!device.current && away >= _inactiveDays)
            Text(
              plural('devices.inactive', away),
              style: text.bodyMedium?.copyWith(color: context.sage.warning),
            ),
        ],
      ),
      trailing: PopupMenuButton<_Action>(
        tooltip: tr('devices.actions'),
        onSelected: (_Action action) => _act(device, action),
        itemBuilder: (BuildContext _) => <PopupMenuEntry<_Action>>[
          PopupMenuItem<_Action>(
            value: _Action.rename,
            child: Text(tr('devices.rename')),
          ),
          if (!device.current)
            PopupMenuItem<_Action>(
              value: _Action.unlink,
              child: Text(
                tr('devices.unlink'),
                style: TextStyle(color: context.sage.danger),
              ),
            ),
        ],
      ),
    );
  }
}

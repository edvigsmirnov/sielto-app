import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/members/members_page.dart';
import 'package:sielto/features/periods/released_pins.dart';
import 'package:sielto/features/sync/activity.dart';
import 'package:sielto/features/sync/sync_controller.dart';

/// Shows what syncing reports as messages at the bottom of the window.
class ShellMessages extends ConsumerWidget {
  const ShellMessages({
    required this.onShowDay,
    required this.onOpenPage,
    required this.child,
    super.key,
  });

  /// Shows a day in the Calendar.
  final ValueChanged<CalendarDate> onShowDay;

  /// Opens a page where the layout has its place for pages.
  final ValueChanged<Widget> onOpenPage;

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(syncProvider.select((SyncState s) => s.unlinked), (
      bool? was,
      bool now,
    ) {
      if (now && was == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('devices.wasUnlinked')),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    });
    ref.listen(activityProvider, (List<Activity>? _, List<Activity> batch) {
      showActivity(context, ref, batch, onShow: onShowDay);
    });
    ref.listen(releasedPinsProvider, (List<String>? _, List<String> titles) {
      ScaffoldMessenger.of(context).say(
        titles.length == 1
            ? tr(
                'period.pinReleased',
                namedArgs: <String, String>{'title': titles.single},
              )
            : plural('period.pinsReleased', titles.length),
      );
    });
    ref.listen(retentionNoticeProvider, (
      List<RetentionNotice>? _,
      List<RetentionNotice> notices,
    ) {
      for (final RetentionNotice n in notices) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'members.retentionNotice',
                namedArgs: <String, String>{
                  'name': n.name ?? tr('members.noName'),
                  'space': n.spaceTitle,
                },
              ),
            ),
            duration: const Duration(seconds: 10),
            persist: false,
            action: SnackBarAction(
              label: tr('members.title'),
              onPressed: () => onOpenPage(MembersPage(spaceId: n.spaceId)),
            ),
          ),
        );
      }
    });
    return child;
  }
}

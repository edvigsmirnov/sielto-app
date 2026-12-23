import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/sync/sync_worker.dart';
import 'package:sielto/domain/value/calendar_date.dart';

/// A change by another member; [who] is the name this user sees.
typedef Activity = ({RemoteChange change, String? who});

/// The latest batch of messages for the shell to show.
class Posted<T> extends Notifier<List<T>> {
  @override
  List<T> build() => <T>[];

  void post(List<T> batch) => state = batch;
}

/// What other members changed in the last sync.
final NotifierProvider<Posted<Activity>, List<Activity>> activityProvider =
    NotifierProvider<Posted<Activity>, List<Activity>>(Posted<Activity>.new);

/// Titles of the payments that lost the period chosen for them.
final NotifierProvider<Posted<String>, List<String>> releasedPinsProvider =
    NotifierProvider<Posted<String>, List<String>>(Posted<String>.new);

typedef RemoteEdit = ({String spaceId, DateTime at});

class RemoteEditController extends Notifier<RemoteEdit?> {
  @override
  RemoteEdit? build() => null;

  void mark(String spaceId) => state = (spaceId: spaceId, at: DateTime.now());
}

/// When another member's change last reached a Space here.
final NotifierProvider<RemoteEditController, RemoteEdit?> remoteEditProvider =
    NotifierProvider<RemoteEditController, RemoteEdit?>(
      RemoteEditController.new,
    );

/// More conflicts than this show as a count: each message stays for 5 s.
const int _conflictsOneByOne = 3;

/// Conflicts always show, one by one or as a count. Other changes show for the
/// open Space unless it is quiet, one by one or as a count.
void showActivity(
  BuildContext context,
  WidgetRef ref,
  List<Activity> batch, {
  required void Function(CalendarDate day) onShow,
}) {
  final String locale = context.locale.toString();
  final String? open = ref.read(currentSpaceIdProvider);
  final Set<String> quiet = ref.read(quietSpacesProvider);
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  String nameOf(Activity a) => a.who ?? tr('members.noName');

  void toast(String message, CalendarDate? day) => messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 5),
      persist: false,
      action: day == null
          ? null
          : SnackBarAction(
              label: tr('activity.show'),
              onPressed: () => onShow(day),
            ),
    ),
  );

  final List<Activity> conflicts = <Activity>[
    for (final Activity a in batch)
      if (a.change.conflict != null) a,
  ];
  if (conflicts.length > _conflictsOneByOne) {
    toast(
      tr(
        'activity.manyConflicts',
        namedArgs: <String, String>{'count': '${conflicts.length}'},
      ),
      null,
    );
    conflicts.clear();
  }
  for (final Activity a in conflicts) {
    final RemoteChange c = a.change;
    toast(
      tr(
        'activity.${c.conflict!.name}',
        namedArgs: <String, String>{
          'title': c.title,
          'who': nameOf(a),
          'theirs': _time(c.theirs, locale),
          'mine': c.mine == null ? '' : _time(c.mine!, locale),
        },
      ),
      c.spaceId == open ? c.date : null,
    );
  }

  final List<Activity> news = <Activity>[
    for (final Activity a in batch)
      if (a.change.conflict == null &&
          a.change.spaceId == open &&
          !quiet.contains(open))
        a,
  ];
  if (news.isEmpty) return;
  if (news.length > 1) {
    toast(
      plural(
        'activity.many',
        news.length,
        namedArgs: <String, String>{
          'who': <String>{for (final Activity a in news) nameOf(a)}.join(', '),
        },
      ),
      null,
    );
    return;
  }

  final RemoteChange c = news.single.change;
  final String what = context.entryLine(
    c.title,
    c.amount,
    c.date,
    currencyCode: ref.read(spaceByIdProvider(c.spaceId))?.currencyCode,
  );
  toast(
    tr(
      'activity.${c.kind.name}${c.income ? 'Income' : 'Payment'}',
      namedArgs: <String, String>{'who': nameOf(news.single), 'what': what},
    ),
    c.date,
  );
}

/// The time alone for today, with the day otherwise.
String _time(DateTime at, String locale) {
  final DateTime local = at.toLocal();
  final DateTime now = DateTime.now();
  final bool today =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  return (today ? DateFormat.Hm(locale) : DateFormat.MMMd(locale).add_Hm())
      .format(local);
}

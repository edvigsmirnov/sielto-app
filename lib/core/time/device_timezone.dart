import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:sielto/core/time/space_clock.dart';

/// The IANA zone this device is in; null when the platform names none that
/// [SpaceClock] knows. Read again on each visit: the device may travel.
final FutureProvider<String?> deviceTimezoneProvider =
    FutureProvider.autoDispose<String?>((Ref ref) => deviceTimezone());

Future<String?> deviceTimezone() async {
  try {
    final String name = (await FlutterTimezone.getLocalTimezone()).identifier;
    return SpaceClock.isKnownTimezone(name) ? name : null;
  } on Exception {
    return null;
  }
}

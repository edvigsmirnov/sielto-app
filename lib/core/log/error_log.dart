import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis_auth/googleapis_auth.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sielto/core/log/database_errors.dart';
import 'package:sqlite3/common.dart' show SqliteException;
import 'package:supabase/supabase.dart';

const int _maxEntries = 500;

File? _file;

/// Call before anything can fail; until then failures leave no record.
/// [directory] is for tests.
Future<void> openErrorLog({Directory? directory}) async {
  final Directory dir = directory ?? await getApplicationSupportDirectory();
  _file = File(p.join(dir.path, 'errors.log'));
}

/// Adds a line with the time, [action] and the kind of [error] to the log on
/// this device. The text of an error never goes in, since it can quote what
/// the user entered. [action] and [detail] are therefore fixed texts of the
/// app. The same failure in a row counts once.
void logFailure(
  String action,
  Object error, {
  String? detail,
  StackTrace? stack,
}) {
  if (kDebugMode) debugPrint('$action: $error');
  final File? file = _file;
  if (file == null) return;
  final Object cause = databaseCause(error);
  final String entry = <String>[
    '$action:',
    '${cause.runtimeType}',
    ?detail ?? _codeOf(cause),
    if (stack != null) ..._appFrames(stack),
  ].join(' ');
  final List<String> entries = failures();
  if (entries.isNotEmpty && entries.last.endsWith(' $entry')) return;
  final String time = DateTime.now().toIso8601String().substring(0, 19);
  entries.add('$time $entry');
  try {
    file.writeAsStringSync(
      '${entries.skip(max(0, entries.length - _maxEntries)).join('\n')}\n',
    );
  } on FileSystemException {
    // A full disk: the failure itself is still shown where it happened.
  }
}

/// The logged failures, the last one at the end.
List<String> failures() {
  try {
    return _file?.readAsLinesSync() ?? <String>[];
  } on FileSystemException {
    return <String>[];
  }
}

String? _codeOf(Object error) => switch (error) {
  SqliteException(:final int extendedResultCode) => '$extendedResultCode',
  // Errors the server raises on purpose carry a fixed name as the message.
  PostgrestException(code: 'P0001', :final String message) => message,
  PostgrestException(:final String? code) => code,
  AuthException(:final String? code, :final String? statusCode) =>
    code ?? statusCode,
  PlatformException(:final String code) => code,
  LocalAuthException(:final LocalAuthExceptionCode code) => code.name,
  GoogleSignInException(:final GoogleSignInExceptionCode code) => code.name,
  ServerRequestFailedException(:final int statusCode) => '$statusCode',
  SocketException(:final OSError? osError) ||
  FileSystemException(:final OSError? osError) => osError?.errorCode.toString(),
  _ => null,
};

/// The first places in the app's own code, such as `startup.dart:97`.
Iterable<String> _appFrames(StackTrace stack) =>
    RegExp(r'package:sielto/\S*?([^/\s]+\.dart:\d+)')
        .allMatches('$stack')
        .take(3)
        .map((RegExpMatch frame) => frame.group(1)!);

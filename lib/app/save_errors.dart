// Drift exports the wrapper of a database error from this library only.
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sqlite3/common.dart' show SqlError, SqliteException;

/// The messages of the whole app, for errors that no page handles.
final GlobalKey<ScaffoldMessengerState> appMessenger =
    GlobalKey<ScaffoldMessengerState>();

/// For `PlatformDispatcher.onError`: says that the database refused a save.
/// Returns false, so every error still reaches the log.
bool reportUncaughtError(Object error, StackTrace _) {
  // The database runs in another isolate, which wraps its errors.
  final Object cause = error is DriftRemoteException
      ? error.remoteCause
      : error;
  if (cause is SqliteException) {
    appMessenger.currentState?.say(
      tr(
        cause.resultCode == SqlError.SQLITE_FULL
            ? 'common.saveFailedFull'
            : 'common.saveFailed',
      ),
    );
  }
  return false;
}

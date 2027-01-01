import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/log/database_errors.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sqlite3/common.dart' show SqlError, SqliteException;

/// The messages of the whole app, for errors that no page handles.
final GlobalKey<ScaffoldMessengerState> appMessenger =
    GlobalKey<ScaffoldMessengerState>();

/// For `PlatformDispatcher.onError`: records the error, and says when the
/// database refused a save. Returns false, so every error still reaches the
/// console.
bool reportUncaughtError(Object error, StackTrace stack) {
  logFailure('not handled', error, stack: stack);
  final Object cause = databaseCause(error);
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

/// For `FlutterError.onError`.
void reportWidgetError(FlutterErrorDetails details) {
  logFailure('draw', details.exception, stack: details.stack);
  FlutterError.presentError(details);
}

/// Records why a page shows that its data could not be loaded.
final class LoadErrorObserver extends ProviderObserver {
  const LoadErrorObserver();

  @override
  void providerDidFail(
    ProviderObserverContext context,
    Object error,
    StackTrace stackTrace,
  ) => logFailure('load', error, stack: stackTrace);
}

// Drift exports the wrapper of a database error from this library only.
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;

/// The error behind [error]: the database runs in another isolate, which wraps
/// its errors. Any other error comes back as it is.
Object databaseCause(Object error) =>
    error is DriftRemoteException ? error.remoteCause : error;

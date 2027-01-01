import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/backup/drive_backups.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/log/error_log.dart';
import 'package:sielto/core/network/timed_client.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/features/security/key_manager.dart';

/// OAuth clients of the Sielto Google Cloud project. The Android client is
/// matched by package name and signing key, so it has no id here.
abstract final class GoogleClients {
  static const String web =
      '674408649367-nuir51j8klmh3ujai2nhng8np54724o3.apps.googleusercontent.com';
  static const String desktop =
      '674408649367-bksgu30oehq6icpdq6ppe42o6jns3ido.apps.googleusercontent.com';

  /// Kept out of the public source; passed with --dart-define.
  static const String desktopSecret = String.fromEnvironment(
    'SIELTO_GOOGLE_DESKTOP_SECRET',
  );
}

/// Android always; desktop only in builds that carry the client secret.
bool get driveSupported =>
    Platform.isAndroid ||
    ((Platform.isWindows || Platform.isLinux) &&
        GoogleClients.desktopSecret.isNotEmpty);

/// Sign-in: `google_sign_in` on Android, a loopback OAuth flow on desktop.
class DriveAuth {
  const DriveAuth({this.storage = secureStorage});

  static const String _credentials = 'drive_credentials';
  static const List<String> _scopes = <String>[DriveBackups.scope];
  static Future<void>? _initialized;

  /// The latest sign-in that [storage] refused, kept until the app closes.
  /// Static, since each use creates its own [DriveAuth].
  static AccessCredentials? _unstored;

  /// How long the app waits for the consent in the browser.
  static const Duration consentLimit = Duration(minutes: 5);

  /// The address that Google calls after a refusal, while the app waits.
  static Uri? _refusal;

  final FlutterSecureStorage storage;

  static ClientId get _desktopId =>
      ClientId(GoogleClients.desktop, GoogleClients.desktopSecret);

  /// Null when Drive is not authorized and [interactive] is false. Throws
  /// [UserConsentException] when the user cancelled the sign-in.
  /// [onAwaitsBrowser] tells when [cancelConsent] has an effect.
  Future<http.Client?> client({
    required bool interactive,
    void Function({required bool awaits})? onAwaitsBrowser,
  }) async {
    if (Platform.isAndroid) {
      await (_initialized ??= GoogleSignIn.instance.initialize(
        serverClientId: GoogleClients.web,
      ));
      final GoogleSignInAuthorizationClient authorization =
          GoogleSignIn.instance.authorizationClient;
      GoogleSignInClientAuthorization? granted = await authorization
          .authorizationForScopes(_scopes);
      if (granted == null && interactive) {
        try {
          granted = await authorization.authorizeScopes(_scopes);
        } on GoogleSignInException catch (e) {
          if (e.code != GoogleSignInExceptionCode.canceled) rethrow;
          throw UserConsentException('cancelled');
        }
      }
      if (granted == null) return null;
      return authenticatedClient(
        TimedClient(),
        AccessCredentials(
          AccessToken(
            'Bearer',
            granted.accessToken,
            DateTime.now().toUtc().add(const Duration(minutes: 50)),
          ),
          null,
          _scopes,
        ),
      );
    }

    AccessCredentials? credentials = await _read();
    if (credentials != null && credentials.accessToken.hasExpired) {
      credentials = await _refresh(credentials);
    }
    if (credentials == null) {
      if (!interactive) return null;
      final Timer limit = Timer(consentLimit, cancelConsent);
      try {
        credentials = await obtainAccessCredentialsViaUserConsent(
          _desktopId,
          _scopes,
          TimedClient(),
          (String url) {
            _refusal = _refusalOf(Uri.parse(url));
            onAwaitsBrowser?.call(awaits: true);
            openBrowser(url);
          },
        );
      } finally {
        limit.cancel();
        _refusal = null;
        onAwaitsBrowser?.call(awaits: false);
      }
      await _write(credentials);
    }
    final AutoRefreshingAuthClient client = autoRefreshingClient(
      _desktopId,
      credentials,
      TimedClient(),
    );
    client.credentialUpdates.listen(_write);
    return client;
  }

  /// Null when Google no longer accepts the sign-in, such as after the user
  /// withdrew the access there.
  Future<AccessCredentials?> _refresh(AccessCredentials expired) async {
    final TimedClient client = TimedClient();
    try {
      final AccessCredentials fresh = await refreshCredentials(
        _desktopId,
        expired,
        client,
      );
      await _write(fresh);
      return fresh;
    } on ServerRequestFailedException catch (e) {
      if (e.statusCode != HttpStatus.badRequest) rethrow;
      return null;
    } finally {
      client.close();
    }
  }

  Future<void> disconnect() async {
    if (Platform.isAndroid) {
      await GoogleSignIn.instance.disconnect();
      return;
    }
    _unstored = null;
    try {
      await storage.delete(key: _credentials);
    } on Exception {
      // No keyring: nothing was stored.
    }
  }

  Future<AccessCredentials?> _read() async {
    if (_unstored != null) return _unstored;
    try {
      final String? raw = await storage.read(key: _credentials);
      return raw == null
          ? null
          : AccessCredentials.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Exception catch (e) {
      logFailure('read the Drive sign-in', e);
      return null;
    }
  }

  Future<void> _write(AccessCredentials credentials) async {
    try {
      await storage.write(
        key: _credentials,
        value: jsonEncode(credentials.toJson()),
      );
      _unstored = null;
    } on Exception catch (e) {
      logFailure('store the Drive sign-in', e);
      // No keyring: the sign-in lasts for this run.
      _unstored = credentials;
    }
  }

  static Uri _refusalOf(Uri consentPage) {
    final Map<String, String> query = consentPage.queryParameters;
    return Uri.parse(query['redirect_uri']!).replace(
      queryParameters: <String, String>{
        'state': query['state']!,
        'error': 'access_denied',
      },
    );
  }

  /// Ends the wait for the browser. The sign-in package offers no way to stop
  /// it, so this gives the answer that a refusal on Google's page gives.
  static Future<void> cancelConsent() async {
    final Uri? refusal = _refusal;
    if (refusal == null) return;
    // A proxy of the system cannot reach this address of the device itself.
    final HttpClient client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      await (await client.getUrl(refusal)).close();
    } on IOException {
      // The wait ended by itself in the meantime.
    } finally {
      client.close(force: true);
    }
  }

  @visibleForTesting
  static void Function(String url) openBrowser = _openBrowser;

  static void _openBrowser(String url) {
    if (Platform.isWindows) {
      Process.run('rundll32', <String>['url.dll,FileProtocolHandler', url]);
    } else {
      Process.run('xdg-open', <String>[url]);
    }
  }
}

/// Null [email] when Drive backup is off. [failed] while the latest try did not
/// get through. [awaitsBrowser] while the sign-in there can be cancelled.
typedef DriveState = ({
  String? email,
  DateTime? lastBackup,
  bool busy,
  bool awaitsBrowser,
  bool failed,
});

enum DriveOutcome { done, cancelled, failed }

/// Daily snapshot: checked at start and on every resume, since neither
/// desktop nor this build schedules background work.
class DriveController extends Notifier<DriveState> with WidgetsBindingObserver {
  static const Duration interval = Duration(hours: 24);

  LocalSettings get _settings => ref.read(localSettingsProvider);

  @override
  DriveState build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() => WidgetsBinding.instance.removeObserver(this));
    final LocalSettings settings = ref.watch(localSettingsProvider);
    Future<void>.microtask(_autoBackUp);
    return (
      email: settings.driveEmail,
      lastBackup: settings.driveLastBackup,
      busy: false,
      awaitsBrowser: false,
      failed: false,
    );
  }

  void _setBusy({bool awaitsBrowser = false}) => state = (
    email: state.email,
    lastBackup: state.lastBackup,
    busy: true,
    awaitsBrowser: awaitsBrowser,
    failed: state.failed,
  );

  void _setIdle({String? email, DateTime? lastBackup, bool failed = false}) =>
      state = (
        email: email ?? state.email,
        lastBackup: lastBackup ?? state.lastBackup,
        busy: false,
        awaitsBrowser: false,
        failed: failed,
      );

  Future<http.Client?> _client({required bool interactive}) =>
      const DriveAuth().client(
        interactive: interactive,
        onAwaitsBrowser: ({required bool awaits}) =>
            _setBusy(awaitsBrowser: awaits),
      );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_autoBackUp());
  }

  /// Signs in and makes the first snapshot. Done when Drive is connected; the
  /// state tells whether that snapshot got through.
  Future<DriveOutcome> connect() async {
    if (state.busy || ref.read(offlineModeProvider)) return DriveOutcome.failed;
    _setBusy();
    final String email;
    try {
      final http.Client? client = await _client(interactive: true);
      if (client == null) {
        _setIdle();
        return DriveOutcome.failed;
      }
      email = await DriveBackups(client).accountEmail() ?? 'Google Drive';
    } on Exception catch (e) {
      _setIdle();
      return e is UserConsentException
          ? DriveOutcome.cancelled
          : DriveOutcome.failed;
    }
    await _settings.setDriveEmail(email);
    _setIdle(email: email);
    await backUp(interactive: true);
    return DriveOutcome.done;
  }

  Future<void> disconnect() async {
    await const DriveAuth().disconnect();
    await _settings.setDriveEmail(null);
    await _settings.setDriveLastBackup(null);
    state = (
      email: null,
      lastBackup: null,
      busy: false,
      awaitsBrowser: false,
      failed: false,
    );
  }

  /// Failed also when Drive is off, the sign-in is gone, the Recovery Key is
  /// not at hand, or fully offline mode is on.
  Future<DriveOutcome> backUp({required bool interactive}) async {
    if (state.email == null || state.busy || ref.read(offlineModeProvider)) {
      return DriveOutcome.failed;
    }
    // Before the first await, so that the start, a resume and a tap do not
    // upload side by side.
    _setBusy();
    DateTime? made;
    bool cancelled = false;
    try {
      made = await _upload(interactive: interactive);
    } on UserConsentException {
      cancelled = true;
    } on Exception catch (e) {
      logFailure('back up to Drive', e);
      // The state below shows it.
    } finally {
      _setIdle(lastBackup: made, failed: made == null);
    }
    if (cancelled) return DriveOutcome.cancelled;
    return made == null ? DriveOutcome.failed : DriveOutcome.done;
  }

  /// When the snapshot was made. Null without a Recovery Key or a sign-in.
  Future<DateTime?> _upload({required bool interactive}) async {
    final String? recoveryKey = await ref
        .read(keyManagerProvider)
        .storedRecoveryKey();
    if (recoveryKey == null) return null;
    final http.Client? client = await _client(interactive: interactive);
    if (client == null) return null;
    final Uint8List bytes = await ref
        .read(repositoriesProvider)
        .backup
        .sealed(recoveryKey);
    final DateTime now = DateTime.now();
    await DriveBackups(client)
        .upload(bytes, now, device: await _settings.driveDevice());
    await _settings.setDriveLastBackup(now);
    return now;
  }

  Future<void> _autoBackUp() async {
    if (state.email == null) return;
    if (state.lastBackup case final DateTime last) {
      final Duration age = DateTime.now().difference(last);
      // A negative age comes from a clock that was ahead.
      if (!age.isNegative && age < interval) return;
    }
    await backUp(interactive: false);
  }
}

final NotifierProvider<DriveController, DriveState> driveProvider =
    NotifierProvider<DriveController, DriveState>(DriveController.new);

/// Drive behind a sign-in, which the user is asked for when there is none.
final Provider<Future<DriveBackups> Function()> openDriveProvider =
    Provider<Future<DriveBackups> Function()>(
      (Ref ref) => () async {
        final http.Client? client = await const DriveAuth().client(
          interactive: true,
        );
        if (client == null) throw const DriveException(401);
        return DriveBackups(client);
      },
    );

/// The snapshots in Drive while a page shows them. Apart from
/// [DriveController], since a restore also runs without a database.
class DriveSnapshotsController extends AsyncNotifier<List<DriveSnapshot>> {
  late DriveBackups _drive;

  @override
  Future<List<DriveSnapshot>> build() async {
    // Leaving the page gives up the sign-in it asked for.
    ref.onDispose(DriveAuth.cancelConsent);
    _drive = await ref.watch(openDriveProvider)();
    return _drive.list();
  }

  Future<Uint8List> download(DriveSnapshot snapshot) =>
      _drive.download(snapshot.id);
}

final AsyncNotifierProvider<DriveSnapshotsController, List<DriveSnapshot>>
driveSnapshotsProvider =
    AsyncNotifierProvider.autoDispose<
      DriveSnapshotsController,
      List<DriveSnapshot>
    >(
      DriveSnapshotsController.new,
      // Another try would open the browser again.
      retry: (_, _) => null,
    );

/// Snapshots in Drive; pops with the chosen one's bytes.
class DriveSnapshotsPage extends ConsumerStatefulWidget {
  const DriveSnapshotsPage({super.key});

  @override
  ConsumerState<DriveSnapshotsPage> createState() => _DriveSnapshotsPageState();
}

class _DriveSnapshotsPageState extends ConsumerState<DriveSnapshotsPage> {
  bool _failed = false;
  bool _downloading = false;

  Future<void> _pick(DriveSnapshot snapshot) async {
    setState(() => _downloading = true);
    try {
      final Uint8List bytes = await ref
          .read(driveSnapshotsProvider.notifier)
          .download(snapshot);
      if (mounted) Navigator.of(context).pop(bytes);
    } on Exception catch (e) {
      logFailure('download from Drive', e);
      if (mounted) {
        setState(() {
          _downloading = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(driveSnapshotsProvider, (
      _,
      AsyncValue<List<DriveSnapshot>> next,
    ) {
      if (next.error is UserConsentException) Navigator.of(context).pop();
    });
    final AsyncValue<List<DriveSnapshot>> loaded = ref.watch(
      driveSnapshotsProvider,
    );
    final List<DriveSnapshot>? snapshots = loaded.value;
    final String locale = context.locale.toString();
    return Scaffold(
      backgroundColor: context.sage.surface,
      appBar: sageAppBar(context, title: Text(tr('drive.snapshotsTitle'))),
      body: _failed || loaded.hasError
          ? Center(child: Text(tr('drive.failed')))
          : snapshots == null || _downloading
          ? const Center(child: LeafLoader())
          : snapshots.isEmpty
          ? Center(child: Text(tr('drive.none')))
          : ListView(
              children: <Widget>[
                for (final DriveSnapshot s in snapshots)
                  ListTile(
                    leading: const Icon(Icons.cloud_outlined),
                    title: Text(
                      DateFormat.yMMMd(locale)
                          .add_Hm()
                          .format(s.createdAt.toLocal()),
                    ),
                    subtitle: Text(
                      tr(
                        'drive.kb',
                        args: <String>['${(s.size / 1024).ceil()}'],
                      ),
                    ),
                    onTap: () => _pick(s),
                  ),
              ],
            ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/format/device_region.dart';
import 'package:uuid/uuid.dart';

enum FeedDensity {
  /// Title and amount.
  compact,

  /// Adds the category.
  standard,

  /// Title, amount, category and the start of the note.
  spacious,
}

/// Device-local settings, never uploaded. In shared_preferences so the theme
/// is readable before the database opens.
class LocalSettings {
  LocalSettings._(this._prefs, this._userId);

  static const Uuid _uuid = Uuid();

  static const String _keyUserId = 'user_id';
  static const String _keyName = 'nickname';
  static const String _keyUploadedName = 'uploaded_nickname';
  static const String _keyThemeMode = 'theme_mode';
  static const String _keyFeedDensity = 'feed_density';
  static const String _keyCurrencyCode = 'currency_code';
  static const String _keyCurrentSpaceId = 'current_space_id';
  static const String _keyDefaultCountry = 'default_country_code';
  static const String _keyHolidayRegion = 'holiday_region';
  static const String _keyHolidayConsent = 'holiday_fetch_consent';
  static const String _keyOfflineMode = 'fully_offline';
  static const String _keyControlsAtBottom = 'controls_at_bottom';
  static const String _keyThreeColumns = 'three_columns';
  static const String _keyFeedColumns = 'feed_columns';
  static const String _keyColumnWidths = 'column_widths';
  static const String _keyCompactSidebar = 'compact_sidebar';
  static const String _keyAppLock = 'app_lock_enabled';
  static const String _keyAppLockBiometric = 'app_lock_biometric';
  static const String _keyBlockScreenshots = 'block_screenshots';
  static const String _keyBackupPlateClosed = 'backup_plate_closed';
  static const String _keyDriveEmail = 'drive_email';
  static const String _keyDriveLastBackup = 'drive_last_backup';
  static const String _keyDriveDevice = 'drive_device';
  static const String _keyJoinedAccount = 'joined_account';
  static const String _keyVanished = 'vanished_spaces';
  static const String _keyDeletingCloud = 'deleting_cloud_data';
  static const String _keyQuiet = 'quiet_spaces';
  static const String _keyRetention = 'retention_noticed';
  static const String _keyUpdateChecks = 'update_checks';
  static const String _keyUpdateLastCheck = 'update_last_check';
  static const String _keyUpdateLatest = 'update_latest';
  static const String _keyUpdateDismissed = 'update_dismissed';

  final SharedPreferences _prefs;

  /// Generated at first install; author of every edit.
  String get userId => _userId;
  String _userId;

  /// Takes the user id of the account that linked this device.
  Future<void> adoptUserId(String id) async {
    await _prefs.setString(_keyUserId, id);
    _userId = id;
  }

  static String newUserId() => _uuid.v4();

  /// A new identity, as on a fresh install.
  Future<void> startOver({String? userId}) async {
    await adoptUserId(userId ?? newUserId());
    await _prefs.remove(_keyJoinedAccount);
    await setUploadedName(null);
  }

  /// Creates the user id on first launch.
  static Future<LocalSettings> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    String? id = prefs.getString(_keyUserId);
    if (id == null) {
      id = _uuid.v4();
      await prefs.setString(_keyUserId, id);
    }
    return LocalSettings._(prefs, id);
  }

  /// This device joined through another one, so the Recovery Key already
  /// exists.
  bool get joinedAccount => _prefs.getBool(_keyJoinedAccount) ?? false;

  Future<void> setJoinedAccount() => _prefs.setBool(_keyJoinedAccount, true);

  /// The cloud data was asked to be deleted, with no answer yet: own Spaces
  /// stay here if this device then turns out to be unlinked.
  bool get deletingCloudData => _prefs.getBool(_keyDeletingCloud) ?? false;

  Future<void> setDeletingCloudData({required bool value}) =>
      _prefs.setBool(_keyDeletingCloud, value);

  /// Shared Spaces that left the cloud, waiting for keep or delete.
  List<String> get vanishedSpaces =>
      _prefs.getStringList(_keyVanished) ?? <String>[];

  Future<void> setVanishedSpaces(List<String> ids) =>
      _prefs.setStringList(_keyVanished, ids);

  /// Spaces whose changes by others show no toast here.
  List<String> get quietSpaces => _prefs.getStringList(_keyQuiet) ?? <String>[];

  Future<void> setQuietSpaces(List<String> ids) =>
      _prefs.setStringList(_keyQuiet, ids);

  /// `space:user` pairs whose 90-day notice the creator has had.
  List<String> get retentionNoticed =>
      _prefs.getStringList(_keyRetention) ?? <String>[];

  Future<void> setRetentionNoticed(List<String> keys) =>
      _prefs.setStringList(_keyRetention, keys);

  /// Null when skipped at onboarding.
  String? get name => _prefs.getString(_keyName);

  Future<void> setName(String? value) async {
    final String? trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await _prefs.remove(_keyName);
      return;
    }
    await _prefs.setString(_keyName, trimmed);
  }

  /// The name this device last sent to the cloud.
  String? get uploadedName => _prefs.getString(_keyUploadedName);

  Future<void> setUploadedName(String? value) => value == null
      ? _prefs.remove(_keyUploadedName)
      : _prefs.setString(_keyUploadedName, value);

  ThemeMode get themeMode =>
      _readEnum(_keyThemeMode, ThemeMode.values) ?? ThemeMode.system;

  Future<void> setThemeMode(ThemeMode mode) =>
      _prefs.setString(_keyThemeMode, mode.name);

  FeedDensity get feedDensity =>
      _readEnum(_keyFeedDensity, FeedDensity.values) ?? FeedDensity.standard;

  Future<void> setFeedDensity(FeedDensity density) =>
      _prefs.setString(_keyFeedDensity, density.name);

  /// Default currency for new Spaces. Null until onboarding sets it.
  String? get currencyCode => _prefs.getString(_keyCurrencyCode);

  /// [currencyCode], else the device region's.
  String currencyFor(Locale language) =>
      currencyCode ?? DeviceRegion.currency(language);

  Future<void> setCurrencyCode(String code) =>
      _prefs.setString(_keyCurrencyCode, code);

  /// Cleared when that Space is gone.
  String? get currentSpaceId => _prefs.getString(_keyCurrentSpaceId);

  Future<void> setCurrentSpaceId(String? id) async {
    if (id == null) {
      await _prefs.remove(_keyCurrentSpaceId);
      return;
    }
    await _prefs.setString(_keyCurrentSpaceId, id);
  }

  /// Holiday country for Spaces without their own. Null ignores holidays.
  String? get defaultCountryCode => _prefs.getString(_keyDefaultCountry);

  Future<void> setDefaultCountryCode(String? code) async {
    if (code == null || code.trim().isEmpty) {
      await _prefs.remove(_keyDefaultCountry);
      return;
    }
    await _prefs.setString(_keyDefaultCountry, code.trim().toUpperCase());
  }

  /// A region of the default country, such as `DE-BY`. Null: nationwide only.
  String? get holidayRegion => _prefs.getString(_keyHolidayRegion);

  Future<void> setHolidayRegion(String? code) async {
    if (code == null || code.trim().isEmpty) {
      await _prefs.remove(_keyHolidayRegion);
      return;
    }
    await _prefs.setString(_keyHolidayRegion, code.trim().toUpperCase());
  }

  /// Null means not asked yet.
  bool? get holidayFetchAllowed => _prefs.getBool(_keyHolidayConsent);

  Future<void> setHolidayFetchAllowed({required bool? allowed}) async {
    if (allowed == null) {
      await _prefs.remove(_keyHolidayConsent);
      return;
    }
    await _prefs.setBool(_keyHolidayConsent, allowed);
  }

  /// When true, nothing reaches the network.
  bool get fullyOffline => _prefs.getBool(_keyOfflineMode) ?? false;

  Future<void> setFullyOffline({required bool value}) =>
      _prefs.setBool(_keyOfflineMode, value);

  /// The PIN itself is in secure storage.
  bool get appLockEnabled => _prefs.getBool(_keyAppLock) ?? false;

  Future<void> setAppLockEnabled({required bool value}) =>
      _prefs.setBool(_keyAppLock, value);

  bool get appLockBiometric => _prefs.getBool(_keyAppLockBiometric) ?? false;

  Future<void> setAppLockBiometric({required bool value}) =>
      _prefs.setBool(_keyAppLockBiometric, value);

  /// Android only.
  bool get blockScreenshots => _prefs.getBool(_keyBlockScreenshots) ?? true;

  Future<void> setBlockScreenshots({required bool value}) =>
      _prefs.setBool(_keyBlockScreenshots, value);

  /// The Dashboard's no-backup plate, closed for good.
  bool get backupPlateClosed => _prefs.getBool(_keyBackupPlateClosed) ?? false;

  Future<void> setBackupPlateClosed() =>
      _prefs.setBool(_keyBackupPlateClosed, true);

  /// Null when Google Drive backup is off.
  String? get driveEmail => _prefs.getString(_keyDriveEmail);

  Future<void> setDriveEmail(String? email) => email == null
      ? _prefs.remove(_keyDriveEmail)
      : _prefs.setString(_keyDriveEmail, email);

  DateTime? get driveLastBackup {
    final String? raw = _prefs.getString(_keyDriveLastBackup);
    return raw == null ? null : DateTime.parse(raw);
  }

  Future<void> setDriveLastBackup(DateTime? at) => at == null
      ? _prefs.remove(_keyDriveLastBackup)
      : _prefs.setString(_keyDriveLastBackup, at.toUtc().toIso8601String());

  /// Marks this device's snapshots in Drive. Not [userId], which linked devices
  /// share.
  Future<String> driveDevice() async {
    final String? known = _prefs.getString(_keyDriveDevice);
    if (known != null) return known;
    final String created = _uuid.v4();
    await _prefs.setString(_keyDriveDevice, created);
    return created;
  }

  /// Update checks at each start. Null means not asked yet.
  bool? get updateChecks => _prefs.getBool(_keyUpdateChecks);

  Future<void> setUpdateChecks({required bool value}) =>
      _prefs.setBool(_keyUpdateChecks, value);

  DateTime? get updateLastCheck {
    final String? raw = _prefs.getString(_keyUpdateLastCheck);
    return raw == null ? null : DateTime.parse(raw);
  }

  Future<void> setUpdateLastCheck(DateTime at) =>
      _prefs.setString(_keyUpdateLastCheck, at.toUtc().toIso8601String());

  /// The newest release found, as JSON.
  String? get updateLatest => _prefs.getString(_keyUpdateLatest);

  Future<void> setUpdateLatest(String? json) => json == null
      ? _prefs.remove(_keyUpdateLatest)
      : _prefs.setString(_keyUpdateLatest, json);

  /// The version whose Dashboard plate was closed.
  String? get updateDismissed => _prefs.getString(_keyUpdateDismissed);

  Future<void> setUpdateDismissed(String version) =>
      _prefs.setString(_keyUpdateDismissed, version);

  /// The one-column sidebar shows icons only.
  bool get compactSidebar => _prefs.getBool(_keyCompactSidebar) ?? false;

  Future<void> setCompactSidebar({required bool value}) =>
      _prefs.setBool(_keyCompactSidebar, value);

  /// The three-column layout as stored: widths, then collapsed flags.
  List<String>? get columnsLayout => _prefs.getStringList(_keyColumnWidths);

  Future<void> setColumnsLayout(List<String>? values) => values == null
      ? _prefs.remove(_keyColumnWidths)
      : _prefs.setStringList(_keyColumnWidths, values);

  /// The Feed table's column widths and hidden columns, as JSON.
  String? get feedColumns => _prefs.getString(_keyFeedColumns);

  Future<void> setFeedColumns(String json) =>
      _prefs.setString(_keyFeedColumns, json);

  /// Wide windows show Dashboard, Feed and Calendar side by side.
  bool get threeColumns => _prefs.getBool(_keyThreeColumns) ?? true;

  Future<void> setThreeColumns({required bool value}) =>
      _prefs.setBool(_keyThreeColumns, value);

  /// Screens with period controls above the bottom bar.
  Set<ControlsScreen> get controlsAtBottom {
    final List<String>? names = _prefs.getStringList(_keyControlsAtBottom);
    if (names == null) return const <ControlsScreen>{ControlsScreen.calendar};
    return <ControlsScreen>{
      for (final ControlsScreen s in ControlsScreen.values)
        if (names.contains(s.name)) s,
    };
  }

  Future<void> setControlsAtBottom(Set<ControlsScreen> screens) =>
      _prefs.setStringList(_keyControlsAtBottom, <String>[
        for (final ControlsScreen s in screens) s.name,
      ]);

  /// Stored by name, not index.
  T? _readEnum<T extends Enum>(String key, List<T> values) {
    final String? name = _prefs.getString(key);
    if (name == null) return null;
    for (final T value in values) {
      if (value.name == name) return value;
    }
    return null;
  }
}

enum ControlsScreen { dashboard, feed, calendar }

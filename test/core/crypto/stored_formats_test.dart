// The real key settings are slow on purpose and share the CPU with other tests.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/backup/backup_file.dart';
import 'package:sielto/core/crypto/database_key.dart';
import 'package:sielto/core/crypto/key_store.dart';
import 'package:sielto/core/sync/device_link.dart';
import 'package:sielto/features/security/pin_store.dart';

/// Stored once by the app with its real key settings. Users hold files and
/// entries of this form, so a failing test means they would be locked out:
/// keep reading the old form instead of storing new values here.
const String _databaseKey = '8RyP/URa096jUwIy0ouT/J0e4W4w2iKnSjY1SdyqZZc=';
const String _recoveryKey = 'ABCD-EFGH';
const Map<String, String> _secureStorage = <String, String>{
  'envelope_a_wrapping_key': 'jb+MU5T4Tu7e7dlY9YlYJ5P73GVCFdx6gK6bHGpDCeA=',
  'app_lock_pin':
      'XVD6unxOFzU941dYpg0Y6w==:I5mQ02dGWbNo6M9VmMH1AuHBTimTBnvB1SvJnEO0rYk=',
};
const String _envelopeA =
    'djFO1IN5pBYFS7HM5JDASMgeTLRoeVuFuDh6NJ6A3BA5IijN8OBIeTtAqaoc8+XK/F0gBaqn'
    'HudOsxBDuak=';
const String _envelopeB =
    'hbfuE4wmDL6snBUZaeTKYXYxM1Gy+dS+vXD7eMJthexIgbHR5+HWoYQ0EP8yNZEkTfXT90vF'
    '1b8tk9/SLJBpKbZR5ByxxdoQqJ+u1Xs6';
const String _backup =
    'U0lFTFRPQksB5hyYemqhWjq57JyzaP/f5MefbJhpdPCmxtyEdxJQA6hl460B0A8mOoplEQp2'
    'q5iwe7P6BfTf6a/XJr8RQq3mJuoR//iahjY0e7XpVpB1ZDwQm9PGwA==';
const String _handedOverKey =
    '0dSbqxUpzk7tqw6hJTLK/vylhNns7ddMsX0+M+F7RRo90Cl2XmIMGlqLTETauwnVtlDLAQjz'
    'ROwPeVTvbHyi47z7Hezl';

void main() {
  late Directory directory;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues(
      Map<String, String>.of(_secureStorage),
    );
    directory = Directory.systemTemp.createTempSync('sielto_formats_');
  });

  tearDown(() => directory.deleteSync(recursive: true));

  test('the stored envelope opens with the stored wrapping key', () async {
    final DatabaseKeyManager manager = DatabaseKeyManager(directory: directory);
    manager.envelopeAFile.writeAsBytesSync(base64Decode(_envelopeA));

    final DatabaseKey key = await manager.resolve(firstRun: false);

    expect(base64Encode(key.bytes), _databaseKey);
  });

  test('the stored envelope opens with the Recovery Key', () async {
    final DatabaseKeyManager manager = DatabaseKeyManager(directory: directory);
    manager.envelopeBFile.writeAsBytesSync(base64Decode(_envelopeB));

    final DatabaseKey key = await manager.recover(_recoveryKey);

    expect(base64Encode(key.bytes), _databaseKey);
  });

  test('the stored PIN is accepted', () async {
    final DateTime now = DateTime.utc(2026, 9, 30, 12);

    expect(await const PinStore().check('1234', now), isNull);
  });

  test('the stored backup opens with the Recovery Key', () async {
    final Map<String, Object?> contents = await BackupFile.open(
      base64Decode(_backup),
      _recoveryKey,
    );

    expect(contents, <String, Object?>{'title': 'Household'});
  });

  test('a Recovery Key sealed for a device opens there', () async {
    final SimpleKeyPair device = await X25519().newKeyPairFromSeed(
      List<int>.generate(32, (int i) => i),
    );

    expect(await DeviceLink.open(_handedOverKey, device), _recoveryKey);
  });
}

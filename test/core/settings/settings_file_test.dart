import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/settings/settings_file.dart';

void main() {
  const String whole = '{"flutter.app_lock":true}';
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('sielto_settings_');
    file = File('${dir.path}/shared_preferences.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> start() => repairSettingsFile(directory: dir);

  for (final (String damage, String content) in <(String, String)>[
    ('cut', '{"flutter.app'),
    ('empty', ''),
  ]) {
    test('settings that are $damage come back from the last start', () async {
      file.writeAsStringSync(whole);
      await start();
      file.writeAsStringSync(content);

      await start();

      expect(file.readAsStringSync(), whole);
    });
  }

  test('cut settings without a copy are left out', () async {
    file.writeAsStringSync('{"flutter.app');

    await start();

    expect(file.existsSync(), isFalse);
  });

  test('whole settings stay as they are', () async {
    file.writeAsStringSync(whole);
    await start();
    file.writeAsStringSync('{"flutter.app_lock":false}');

    await start();

    expect(file.readAsStringSync(), '{"flutter.app_lock":false}');
  });
}

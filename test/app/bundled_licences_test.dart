import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The licence file that Flutter bundles and the About page lists.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> licences;

  setUpAll(() async {
    final ByteData packed = await rootBundle.load('NOTICES.Z');
    final String notices = utf8.decode(
      gzip.decode(Uint8List.sublistView(packed)),
    );
    licences = <String, String>{
      for (final String entry in notices.split('\n${'-' * 80}\n'))
        if (entry.indexOf('\n\n') case final int split when split >= 0)
          for (final String name in entry.substring(0, split).split('\n'))
            name: entry.substring(split + 2),
    };
  });

  for (final (String library, String line) in <(String, String)>[
    ('SQLCipher', 'Copyright (c) 2025, ZETETIC LLC'),
    ('OpenSSL', 'Version 2.0, January 2004'),
  ]) {
    test('the licence of $library is bundled under its name', () {
      expect(licences[library], contains(line));
    });
  }
}

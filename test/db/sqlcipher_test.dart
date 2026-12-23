import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/crypto/database_key.dart';
import 'package:sqlite3/sqlite3.dart';

/// SQLCipher is linked and checks the key: plain SQLite ignores `PRAGMA key`.
void main() {
  late Directory dir;
  late String path;

  Database openKeyed(String at, DatabaseKey key) {
    final Database db = sqlite3.open(at);
    addTearDown(db.close);
    db.execute('PRAGMA key = ${key.toPragmaLiteral()}');
    return db;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('budget_sqlcipher_');
    path = '${dir.path}/test.sqlite';
  });

  tearDown(() {
    // Windows may keep a lock; a stale temp directory is ignored.
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // ignored
    }
  });

  test('SQLCipher is the linked build', () {
    // Plain SQLite has no cipher_version.
    final Database db = sqlite3.openInMemory();
    addTearDown(db.close);
    final ResultSet result = db.select('PRAGMA cipher_version');
    expect(result, isNotEmpty, reason: 'not a SQLCipher build');
  });

  test('a different key does not open the database', () {
    final Database first = openKeyed(path, DatabaseKey.generate());
    first.execute('CREATE TABLE secret (note TEXT NOT NULL)');
    first.close();

    final Database second = openKeyed(path, DatabaseKey.generate());
    expect(
      () => second.select('SELECT * FROM secret'),
      throwsA(isA<SqliteException>()),
    );
  });
}

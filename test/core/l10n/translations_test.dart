import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// en and ru dictionaries have the same keys.
void main() {
  const Set<String> pluralCategories = <String>{
    'zero',
    'one',
    'two',
    'few',
    'many',
    'other',
  };

  Map<String, dynamic> read(String locale) {
    final String raw = File('assets/translations/$locale.json')
        .readAsStringSync();
    return json.decode(raw) as Map<String, dynamic>;
  }

  bool isPluralNode(Map<String, dynamic> node) =>
      node.isNotEmpty && node.keys.every(pluralCategories.contains);

  /// A plural block counts as one leaf.
  void collect(Map<String, dynamic> node, String prefix, Set<String> out) {
    if (isPluralNode(node)) {
      out.add('$prefix (plural)');
      return;
    }
    for (final MapEntry<String, dynamic> entry in node.entries) {
      final String path = prefix.isEmpty ? entry.key : '$prefix.${entry.key}';
      final Object? value = entry.value;
      if (value is Map<String, dynamic>) {
        collect(value, path, out);
      } else {
        out.add(path);
      }
    }
  }

  Set<String> keysOf(String locale) {
    final Set<String> out = <String>{};
    collect(read(locale), '', out);
    return out;
  }

  void forEachString(
    Map<String, dynamic> node,
    String prefix,
    void Function(String path, String value) visit,
  ) {
    for (final MapEntry<String, dynamic> entry in node.entries) {
      final String path = prefix.isEmpty ? entry.key : '$prefix.${entry.key}';
      final Object? value = entry.value;
      if (value is Map<String, dynamic>) {
        forEachString(value, path, visit);
      } else if (value is String) {
        visit(path, value);
      }
    }
  }

  test('en and ru cover the same keys', () {
    final Set<String> en = keysOf('en');
    final Set<String> ru = keysOf('ru');
    expect(ru.difference(en), isEmpty, reason: 'in ru but not en');
    expect(en.difference(ru), isEmpty, reason: 'in en but not ru');
  });

  test('ru plurals carry every category Russian needs', () {
    final Map<String, dynamic> ru = read('ru');
    final List<Map<String, dynamic>> blocks = <Map<String, dynamic>>[];
    void walk(Map<String, dynamic> node) {
      if (isPluralNode(node)) {
        blocks.add(node);
        return;
      }
      for (final Object? value in node.values) {
        if (value is Map<String, dynamic>) walk(value);
      }
    }

    walk(ru);
    expect(blocks, isNotEmpty, reason: 'no plural block to check');
    for (final Map<String, dynamic> block in blocks) {
      expect(
        block.keys,
        containsAll(<String>['one', 'few', 'many', 'other']),
        reason: 'Russian resolves one/few/many; other is the fallback',
      );
    }
  });

  test('pubspec declares the dictionaries as assets', () {
    // Asset paths the app loads exist.
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('- assets/translations/'),
    );
  });

  test('no empty strings', () {
    for (final String locale in <String>['en', 'ru']) {
      forEachString(read(locale), '', (String path, String value) {
        expect(value.trim(), isNotEmpty, reason: '$locale:$path is empty');
      });
    }
  });

  test('every text is used in lib', () {
    // The Feed joins these two from separate strings.
    const Set<String> joinedKeys = <String>{
      'feed.emptyBudget',
      'feed.emptyDesktopBudget',
    };
    // `$x` or `${...}`, with at most one pair of braces inside.
    const String part = r'\$\w+|\$\{(?:[^{}]|\{[^{}]*\})*\}';
    final RegExp interpolation = RegExp(part);
    final RegExp literal = RegExp("'([a-zA-Z](?:[\\w.]|$part)*)'");

    final Set<String> exact = <String>{...joinedKeys};
    final Set<String> patterns = <String>{};
    for (final File file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      for (final RegExpMatch match in literal.allMatches(
        file.readAsStringSync(),
      )) {
        final String key = match.group(1)!;
        if (!key.contains('.')) continue;
        if (interpolation.hasMatch(key)) {
          patterns.add(
            key.split(interpolation).map(RegExp.escape).join(r'\w+'),
          );
        } else {
          exact.add(key);
        }
      }
    }
    final RegExp composed = RegExp('^(?:${patterns.join('|')})\$');

    final List<String> unused = <String>[
      for (final String leaf in keysOf('en'))
        if (leaf.replaceFirst(' (plural)', '') case final String key
            when !exact.contains(key) && !composed.hasMatch(key))
          key,
    ];
    expect(unused, isEmpty);
  });

  test('one kind of quotation mark and apostrophe per language', () {
    final Map<String, RegExp> foreignMarks = <String, RegExp>{
      'en': RegExp('[“”‘’«»]'),
      'ru': RegExp('[“”‘’"]'),
    };
    final List<String> found = <String>[];
    for (final MapEntry<String, RegExp> marks in foreignMarks.entries) {
      forEachString(read(marks.key), '', (String path, String value) {
        if (marks.value.hasMatch(value)) found.add('${marks.key}:$path');
      });
    }
    expect(found, isEmpty);
  });
}

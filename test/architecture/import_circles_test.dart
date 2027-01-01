import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final RegExp _appImport = RegExp(
  "^(?:import|export) 'package:sielto/([^']+)'",
  multiLine: true,
);

/// The files of `lib/` that each file of `lib/` imports or exports.
Map<String, Set<String>> _importsByFile() {
  final Map<String, Set<String>> imports = <String, Set<String>>{
    for (final FileSystemEntity entry in Directory(
      'lib',
    ).listSync(recursive: true))
      if (entry is File && entry.path.endsWith('.dart'))
        entry.uri.path.substring('lib/'.length): <String>{
          for (final RegExpMatch match in _appImport.allMatches(
            entry.readAsStringSync(),
          ))
            match.group(1)!,
        },
  };
  if (!imports.containsKey('main.dart')) {
    throw StateError('lib/main.dart not found from ${Directory.current.path}');
  }
  return imports;
}

/// `features/feed` for a file in it or below it, `app` for a file in `app/`.
String _folderOf(String file) {
  final List<String> parts = file.split('/');
  return parts.length > 2 ? '${parts[0]}/${parts[1]}' : parts.first;
}

Map<String, Set<String>> _byFolder(Map<String, Set<String>> importsByFile) {
  final Map<String, Set<String>> folders = <String, Set<String>>{};
  importsByFile.forEach((String file, Set<String> imports) {
    final String folder = _folderOf(file);
    folders
        .putIfAbsent(folder, () => <String>{})
        .addAll(imports.map(_folderOf).where((String to) => to != folder));
  });
  return folders;
}

/// Every group whose members all reach each other through [links].
Set<Set<String>> _circlesIn(Map<String, Set<String>> links) {
  Set<String> reachableFrom(String start) {
    final Set<String> reached = <String>{};
    final List<String> open = <String>[start];
    while (open.isNotEmpty) {
      for (final String next in links[open.removeLast()] ?? <String>{}) {
        if (reached.add(next)) open.add(next);
      }
    }
    return reached;
  }

  final Map<String, Set<String>> reach = <String, Set<String>>{
    for (final String node in links.keys) node: reachableFrom(node),
  };
  final Set<String> grouped = <String>{};
  final Set<Set<String>> circles = <Set<String>>{};
  for (final String node in links.keys) {
    if (grouped.contains(node) || !reach[node]!.contains(node)) continue;
    final Set<String> circle = <String>{
      for (final String other in reach[node]!)
        if (reach[other]?.contains(node) ?? false) other,
    };
    grouped.addAll(circle);
    circles.add(circle);
  }
  return circles;
}

void main() {
  final Map<String, Set<String>> importsByFile = _importsByFile();

  test('no files import each other in a circle', () {
    expect(_circlesIn(importsByFile), isEmpty);
  });

  test('app, core and domain import no feature', () {
    expect(<String>{
      for (final MapEntry<String, Set<String>> file in importsByFile.entries)
        if (!file.key.startsWith('features/') && file.key != 'main.dart')
          for (final String imported in file.value)
            if (imported.startsWith('features/')) '${file.key} -> $imported',
    }, isEmpty);
  });

  test('folders import each other in a circle only where accepted', () {
    expect(_circlesIn(_byFolder(importsByFile)), <Set<String>>{
      // Screens open each other, as the Feed opens the expense form.
      <String>{
        'features/backup',
        'features/calendar',
        'features/dashboard',
        'features/devices',
        'features/feed',
        'features/incomes',
        'features/members',
        'features/overdue',
        'features/payments',
        'features/security',
        'features/settings',
        'features/shell',
        'features/spaces',
        'features/sync',
      },
      // The theme and the settings read sizes from core/ui/layout.dart, which
      // imports nothing of the app.
      <String>{'core/settings', 'core/theme', 'core/ui'},
    });
  });
}

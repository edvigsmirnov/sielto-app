import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// On Windows and Linux every changed setting rewrites one file in place, so a
/// full disk or a power cut leaves it cut or empty, and a cut file cannot be
/// read. Puts back the copy of the last start then, else keeps a new copy.
/// Call before anything reads a setting. [directory] is for tests.
Future<void> repairSettingsFile({Directory? directory}) async {
  if (!Platform.isWindows && !Platform.isLinux) return;
  final Directory dir = directory ?? await getApplicationSupportDirectory();
  final File file = File(p.join(dir.path, 'shared_preferences.json'));
  if (!file.existsSync()) return;
  final File copy = File('${file.path}.copy');
  try {
    if (_isWhole(file)) {
      file.copySync('${copy.path}.tmp').renameSync(copy.path);
    } else if (copy.existsSync()) {
      copy.copySync(file.path);
    } else {
      file.deleteSync();
    }
  } on FileSystemException {
    // The start goes on with the file as it is.
  }
}

bool _isWhole(File file) {
  try {
    return jsonDecode(file.readAsStringSync()) is Map<String, Object?>;
  } on FormatException {
    return false;
  }
}

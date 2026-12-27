import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Cache local des aperçus (photos/PDF ouverts) et des miniatures.
class AppCache {
  static Future<List<Directory>> _dirs() async {
    final t = (await getTemporaryDirectory()).path;
    return [Directory('$t/preview'), Directory('$t/thumbs')];
  }

  static Future<int> size() async {
    var total = 0;
    for (final d in await _dirs()) {
      if (!await d.exists()) continue;
      await for (final e in d.list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            total += await e.length();
          } catch (_) {}
        }
      }
    }
    return total;
  }

  static Future<void> clear() async {
    for (final d in await _dirs()) {
      try {
        if (await d.exists()) await d.delete(recursive: true);
      } catch (_) {}
    }
  }
}

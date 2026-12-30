import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';

/// המקום שכל תוסף תופס בדיסק — ל-`plugin.getStorageUsage`. מחזיר גדלים
/// בלבד, בלי נתיבים, שמות קבצים או תוכן.
class PluginStorageUsage {
  static final PluginStorageUsage instance = PluginStorageUsage();

  Future<Map<String, Object?>>? _running;

  /// סריקה אחת בכל רגע: בקשה שמגיעה באמצע מקבלת את התוצאה שלה.
  Future<Map<String, Object?>> read(PluginRegistryRepository repository) {
    if (_running case final running?) return running;
    final scan = _measure(repository);
    _running = scan;
    scan.whenComplete(() => _running = null).ignore();
    return scan;
  }

  Future<Map<String, Object?>> _measure(
    PluginRegistryRepository repository,
  ) async {
    final plugins = await repository.getAllPlugins();
    final storageBytes = await repository.getKVBytesByPlugin();
    final roots = [
      for (final plugin in plugins)
        (
          // תיקיית פיתוח שייכת למפתח, ויכולה להכיל אלפי קבצים שאינם בחבילה.
          package: plugin.isDevelopment ? null : plugin.installPath,
          data: await AppPaths.getPluginDataPath(plugin.pluginId),
        ),
    ];
    final sizes = await _scan(roots);
    return {
      'plugins': [
        for (final (index, plugin) in plugins.indexed)
          {
            'pluginId': plugin.pluginId,
            'packageBytes': sizes[index].package,
            'dataBytes': sizes[index].data,
            'storageBytes': storageBytes[plugin.pluginId] ?? 0,
          },
      ],
    };
  }

  static Future<List<({int? package, int? data})>> _scan(
    List<({String? package, String data})> roots,
  ) => Isolate.run(
    () => [
      for (final root in roots)
        (
          package: root.package == null ? null : directoryBytes(root.package!),
          data: directoryBytes(root.data),
        ),
    ],
    debugName: 'PluginStorageUsage',
  );
}

/// סכום גודל הקבצים תחת [path]. תיקייה שאינה קיימת היא 0; תיקייה שאי אפשר
/// לקרוא היא null. קישורים אינם נספרים ואין מעבר דרכם.
@visibleForTesting
int? directoryBytes(String path) {
  var total = 0;
  final pending = [Directory(path)];
  while (pending.isNotEmpty) {
    final directory = pending.removeLast();
    final List<FileSystemEntity> entries;
    try {
      entries = directory.listSync(followLinks: false);
    } on FileSystemException {
      if (!directory.existsSync()) continue;
      return null;
    }
    for (final entry in entries) {
      if (entry is Directory) {
        pending.add(entry);
      } else if (entry is File) {
        final stat = entry.statSync();
        // קובץ שנמחק בזמן הסריקה מוחזר כ-notFound עם גודל שלילי.
        if (stat.type == FileSystemEntityType.file) total += stat.size;
      }
    }
  }
  return total;
}

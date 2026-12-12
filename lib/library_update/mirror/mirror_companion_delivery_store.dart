import 'dart:convert';
import 'dart:io';

import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:path/path.dart' as p;

/// הסימונים שנמסרו או נראו מהכונן לכל פריט נלווה (digest, ובהיעדרו תג).
/// קובץ פגום נקרא כריק: הצעה חוזרת עדיפה על כשל.
class MirrorCompanionDeliveryStore {
  MirrorCompanionDeliveryStore({Future<String> Function()? dataRootProvider})
    : _dataRoot = dataRootProvider ?? AppPaths.getDataRootPath;

  static const String deliveredFileName = 'mirror_delivered_companions.json';

  /// הישנים נשכחים; כונן ישן מזה לא יזוהה כנמסר.
  static const int maxMarkersPerItem = 20;

  final Future<String> Function() _dataRoot;

  Future<File> _file() async =>
      File(p.join(await _dataRoot(), deliveredFileName));

  Future<List<String>> read(CompanionItem item) async =>
      (await _readAll())[item.name] ?? const [];

  Future<void> record(CompanionItem item, String marker) async {
    final all = await _readAll();
    final markers = all[item.name] ?? (all[item.name] = []);
    if (markers.lastOrNull == marker) return;
    markers.remove(marker);
    markers.add(marker);
    if (markers.length > maxMarkersPerItem) {
      markers.removeRange(0, markers.length - maxMarkersPerItem);
    }
    final target = await _file();
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(jsonEncode(all), flush: true);
    await tmp.rename(target.path);
  }

  /// קובץ ישן עם סימון בודד כמחרוזת נקרא כרשימה של איבר אחד.
  Future<Map<String, List<String>>> _readAll() async {
    try {
      final decoded = jsonDecode(await (await _file()).readAsString());
      if (decoded is! Map) return {};
      return {
        for (final MapEntry(:key, :value) in decoded.entries)
          if (key is String)
            if (_markersOf(value) case final markers when markers.isNotEmpty)
              key: markers,
      };
    } on FileSystemException {
      return {};
    } on FormatException {
      return {};
    }
  }

  static List<String> _markersOf(Object? value) => switch (value) {
    final String marker when marker.isNotEmpty => [marker],
    final List<Object?> list => [
      for (final marker in list)
        if (marker is String && marker.isNotEmpty) marker,
    ],
    _ => [],
  };
}

import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_manifest_validator.dart';
import 'package:path/path.dart' as p;

/// תיקון התקנה ניידת שגרסה קודמת כבר העבירה את רשומת השורש שלה,
/// אך השאירה במסד את הנתיב המוחלט של החבילה.
///
/// רץ ב-isolate של פתיחת המסד, לפני שמפורסמת רשימת התוספים. מסיק רק את
/// המבנה שמנוהל בידי המתקין, ורק כשאותו release והמניפסט המלא קיימים ביעד.
/// נתיבי פיתוח, כתובות רשת, נתיבים חיצוניים והרשאות אינם מועברים מכאן.
void recoverPortablePackagedPluginPaths(Database db, String newRoot) {
  db.execute('BEGIN IMMEDIATE');
  try {
    final rows = db.select(
      'SELECT plugin_id, install_path, version, entrypoint_path, manifest_json '
      "FROM plugin_installation WHERE source_type = 'packaged' ORDER BY plugin_id",
    );
    for (final row in rows) {
      final recovered = _verifiedCurrentPackage(
        newRoot: newRoot,
        pluginId: row['plugin_id'] as String,
        installPath: row['install_path'] as String,
        version: row['version'] as String,
        entrypoint: row['entrypoint_path'] as String,
        manifestJson: row['manifest_json'] as String,
      );
      if (recovered == null) continue;
      db.execute(
        'UPDATE plugin_installation SET install_path = ? WHERE plugin_id = ?',
        [recovered, row['plugin_id']],
      );
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
}

String? _verifiedCurrentPackage({
  required String newRoot,
  required String pluginId,
  required String installPath,
  required String version,
  required String entrypoint,
  required String manifestJson,
}) {
  if (!PluginManifestValidator.isValidPluginId(pluginId) ||
      !p.isAbsolute(installPath)) {
    return null;
  }
  final normalized = p.normalize(installPath);
  final release = p.basename(normalized);
  final knownRelease =
      release == 'current' ||
      (release.startsWith('.release-') && release.length > '.release-'.length);
  if (!knownRelease || p.basename(p.dirname(normalized)) != pluginId) {
    return null;
  }
  final installed = p.dirname(p.dirname(normalized));
  final plugins = p.dirname(installed);
  final oldRoot = p.dirname(plugins);
  if (!p.equals(p.basename(installed), 'installed') ||
      !p.equals(p.basename(plugins), 'plugins') ||
      !p.equals(p.basename(oldRoot), p.basename(newRoot)) ||
      p.equals(oldRoot, newRoot)) {
    return null;
  }
  final candidate = p.join(newRoot, 'plugins', 'installed', pluginId, release);
  final entry = p.normalize(p.join(candidate, entrypoint));
  if (p.isAbsolute(entrypoint) || !p.isWithin(candidate, entry)) return null;
  try {
    // גבולות לקסיקליים אינם מספיקים כשחבילה או אחד מקבציה הם קישור סמלי.
    final canonicalRoot = Directory(newRoot).resolveSymbolicLinksSync();
    final canonicalPackage = Directory(candidate).resolveSymbolicLinksSync();
    if (!p.isWithin(canonicalRoot, canonicalPackage)) return null;
    final canonicalManifest = File(
      p.join(candidate, 'manifest.json'),
    ).resolveSymbolicLinksSync();
    final canonicalEntry = File(entry).resolveSymbolicLinksSync();
    if (!p.isWithin(canonicalPackage, canonicalManifest) ||
        !p.isWithin(canonicalPackage, canonicalEntry)) {
      return null;
    }
    // השחזור האוטומטי אינו קורא קובץ לא מוגבל במהלך פתיחת המסד.
    const maxManifestBytes = 1024 * 1024;
    final file = File(canonicalManifest).openSync();
    late final List<int> bytes;
    try {
      bytes = file.readSync(maxManifestBytes + 1);
    } finally {
      file.closeSync();
    }
    if (bytes.length > maxManifestBytes) return null;
    final manifest = PluginManifest.fromJson(
      (jsonDecode(utf8.decode(bytes)) as Map).cast<String, dynamic>(),
    );
    if (manifest.id != pluginId ||
        manifest.version != version ||
        manifest.entrypoint != entrypoint ||
        !const DeepCollectionEquality().equals(
          manifest.toJson(),
          jsonDecode(manifestJson),
        ) ||
        !File(canonicalEntry).existsSync()) {
      return null;
    }
    return candidate;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

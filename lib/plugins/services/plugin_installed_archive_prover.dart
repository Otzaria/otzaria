import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/services/plugin_archive_extractor.dart';
import 'package:otzaria/plugins/services/plugin_download_service.dart';
import 'package:otzaria/plugins/services/plugin_installation_lock.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:path/path.dart' as p;

/// משלים רישום ארכיון להתקנה שנעשתה בלעדיו: מוריד מהחנות את הארכיון שהאסימון
/// החתום מעיד עליו, ורושם אותו רק אם הקבצים המותקנים זהים לתוכנו.
class PluginInstalledArchiveProver {
  PluginInstalledArchiveProver(this._store, this._downloads);

  final PluginTrustStore _store;
  final PluginDownloadService _downloads;

  Future<void> prove(
    PluginUnrecordedInstall install, {
    required Uri archiveUri,
  }) async {
    final artifact = install.claim.artifact;
    final archivePath = await _downloads.downloadPluginArchive(
      archiveUri,
      storeOnly: true,
    );
    try {
      // בתוך הנעילה: עדכון או שחזור מקבילים לא יחליפו את הקבצים בזמן ההשוואה.
      await PluginInstallationLock.run(install.pluginId, () async {
        if (_store.hasRecord(install.pluginId)) return;
        final installPath = install.installPath;
        final result = await _compareInIsolate(archivePath, installPath);
        if (result.sha256 != artifact.sha256) return;
        if (result.matches) {
          await _store.recordInstall(
            install.pluginId,
            artifact,
            installPath: installPath,
            storeToken: install.token,
          );
        } else {
          await _store.recordMismatch(install);
        }
      });
    } finally {
      await _downloads.cleanupDownloadedArchive(archivePath);
    }
  }

  // סטטי: closure בתוך prove היה לוכד את המאגר, שאי אפשר לשלוח ל-isolate.
  static Future<({String sha256, bool matches})> _compareInIsolate(
    String archivePath,
    String installPath,
  ) => Isolate.run(() => _compareInstalledFiles(archivePath, installPath));

  /// ה-SHA-256 של הארכיון, והאם [installPath] מכיל בדיוק את הקבצים שבו.
  static Future<({String sha256, bool matches})> _compareInstalledFiles(
    String archivePath,
    String installPath,
  ) async {
    final extracted = await Directory.systemTemp.createTemp('otz_plugin_');
    try {
      final sha256 = await extractPluginArchiveSnapshot(
        archivePath,
        extracted.path,
      );
      return (
        sha256: sha256,
        matches: await _sameFiles(extracted, Directory(installPath)),
      );
    } finally {
      await extracted.delete(recursive: true);
    }
  }

  static Future<bool> _sameFiles(Directory expected, Directory actual) async {
    if (!await actual.exists()) return false;
    final expectedFiles = await _filesOf(expected);
    final actualFiles = await _filesOf(actual);
    if (expectedFiles == null ||
        actualFiles == null ||
        !setEquals(expectedFiles, actualFiles)) {
      return false;
    }
    for (final path in expectedFiles) {
      final a = File(p.join(expected.path, path));
      final b = File(p.join(actual.path, path));
      if (await a.length() != await b.length()) return false;
      if (!listEquals(await a.readAsBytes(), await b.readAsBytes())) {
        return false;
      }
    }
    return true;
  }

  /// נתיבי הקבצים יחסית ל-[root]; `null` כשיש בו קישור סימבולי.
  static Future<Set<String>?> _filesOf(Directory root) async {
    final files = <String>{};
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is Link) return null;
      if (entity is File) files.add(p.relative(entity.path, from: root.path));
    }
    return files;
  }
}

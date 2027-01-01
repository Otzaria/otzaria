import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_archive_extractor.dart';
import 'package:otzaria/plugins/services/plugin_download_service.dart';
import 'package:otzaria/plugins/services/plugin_installation_lock.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:path/path.dart' as p;

/// משלים רישום ארכיון להתקנה שנעשתה בלעדיו: מוריד מהחנות את הארכיון שהאסימון
/// החתום מעיד עליו, ורושם אותו רק אם הקבצים המותקנים ושורת ההתקנה השמורה
/// זהים לתוכנו.
class PluginInstalledArchiveProver {
  PluginInstalledArchiveProver(
    this._store,
    this._downloads, {
    required this._readPlugin,
  });

  final PluginTrustStore _store;
  final PluginDownloadService _downloads;
  final Future<InstalledPlugin?> Function(String pluginId) _readPlugin;

  Future<void> prove(
    PluginUnrecordedInstall install, {
    required Uri archiveUri,
  }) async {
    if (!await _rowMatchesManifest(install)) return;
    final artifact = install.claim.artifact;
    final archivePath = await _downloads.downloadPluginArchive(
      archiveUri,
      storeOnly: true,
      // לא ממתינים ל-WiFi ברקע; הבדיקה המקוונת הבאה תנסה שוב.
      onWaitingForWifi: _downloads.dispose,
    );
    try {
      // בתוך הנעילה: עדכון או שחזור מקבילים לא יחליפו את הקבצים בזמן ההשוואה.
      await PluginInstallationLock.run(install.pluginId, () async {
        if (_store.hasRecord(install.pluginId)) return;
        if (!await _rowMatchesManifest(install)) return;
        final installPath = install.installPath;
        final matches = await _compareInIsolate(
          archivePath,
          artifact.sha256,
          installPath,
        );
        if (matches == null) return;
        if (matches) {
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

  /// השם, ההרשאות והתרומות נטענים מהשורה השמורה, שגיבוי ערוך יכול לזייף
  /// גם כשהקבצים מקוריים.
  Future<bool> _rowMatchesManifest(PluginUnrecordedInstall install) async {
    final plugin = await _readPlugin(install.pluginId);
    if (plugin == null || plugin.installPath != install.installPath) {
      return false;
    }
    final file = File(p.join(install.installPath, 'manifest.json'));
    if (!await file.exists()) return false;
    final manifest = PluginManifest.fromJson(
      Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map),
    );
    return manifest.id == install.pluginId &&
        manifest.version == install.claim.artifact.version &&
        plugin.version == manifest.version &&
        plugin.name == manifest.name &&
        plugin.entrypointPath == manifest.entrypoint &&
        plugin.iconPath == manifest.icon &&
        jsonEncode(plugin.manifest.toJson()) == jsonEncode(manifest.toJson());
  }

  // סטטי: closure בתוך prove היה לוכד את המאגר, שאי אפשר לשלוח ל-isolate.
  static Future<bool?> _compareInIsolate(
    String archivePath,
    String archiveSha256,
    String installPath,
  ) => Isolate.run(
    () => _compareInstalledFiles(archivePath, archiveSha256, installPath),
  );

  /// האם [installPath] מכיל בדיוק את קובצי הארכיון; `null` כשהארכיון אינו זה
  /// שנחתם, ואז הוא גם אינו מחולץ.
  static Future<bool?> _compareInstalledFiles(
    String archivePath,
    String archiveSha256,
    String installPath,
  ) async {
    final digest = await sha256.bind(File(archivePath).openRead()).first;
    if (digest.toString() != archiveSha256) return null;
    final extracted = await Directory.systemTemp.createTemp('otz_plugin_');
    try {
      await extractPluginArchive(archivePath, extracted.path);
      return await _sameFiles(extracted, Directory(installPath));
    } finally {
      await extracted.delete(recursive: true);
    }
  }

  static Future<bool> _sameFiles(Directory expected, Directory actual) async {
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

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/migration/database/database_compaction.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import 'library_access_gate.dart';

/// מכווץ את `seforim.db` באמצעות `VACUUM INTO` ברקע (ללא חסימת קריאה),
/// ומחליף את הקובץ הקיים תחת נעילה בלעדית קצרה.
class LibraryDbCompactionService {
  static const int _minHeadroomBytes = 64 * 1024 * 1024;
  static const int _desktopCacheSizeKib = 262144;
  static const int _mobileCacheSizeKib = 65536;
  static const int _forceMinFreePages = 256;
  static const double _forceMinFreeRatio = 0.0;
  static const int _forceMinFreeBytes = 1024 * 1024;

  final LibraryAccessGate accessGate;
  final Future<DiskSpaceInfo> Function(String path) diskSpaceProvider;
  final Future<T> Function<T>(Future<T> Function() action) enqueueDbOperation;
  final void Function(String from, String to) renameFile;
  final String? tempDirectoryPath;
  final int minFreePages;
  final double minFreeRatio;
  final int minFreeBytes;
  final int cacheSizeKib;

  LibraryDbCompactionService({
    LibraryAccessGate? accessGate,
    Future<DiskSpaceInfo> Function(String path)? diskSpaceProvider,
    Future<T> Function<T>(Future<T> Function() action)? enqueueDbOperation,
    void Function(String from, String to)? renameFile,
    this.tempDirectoryPath,
    this.minFreePages = 256,
    this.minFreeRatio = 0.10,
    this.minFreeBytes = 128 * 1024 * 1024,
    int? cacheSizeKib,
  }) : accessGate = accessGate ?? LibraryAccessGate.instance,
       diskSpaceProvider = diskSpaceProvider ?? getDiskSpaceInfo,
       enqueueDbOperation =
           enqueueDbOperation ?? DatabaseLibraryProvider.operationQueue.enqueue,
       renameFile = renameFile ?? _defaultRenameFile,
       cacheSizeKib =
           cacheSizeKib ??
           ((Platform.isAndroid || Platform.isIOS)
               ? _mobileCacheSizeKib
               : _desktopCacheSizeKib);

  static void _defaultRenameFile(String from, String to) {
    File(from).renameSync(to);
  }

  /// מכווץ את [dbPath] אם יש כדאיות ומספיק מקום בדיסק; מחזיר האם הוחלף בפועל.
  ///
  /// כיווץ הוא אופטימיזציה בלבד — כל כשל מתועד ומחזיר `false` מבלי להפיל
  /// את תהליך העדכון.
  Future<bool> compactIfNeeded(
    String dbPath, {
    bool force = false,
    void Function()? onCompacting,
  }) async {
    String? tempPath;
    try {
      final assessment = await assessDatabaseCompaction(
        dbPath,
        minFreePages: force ? _forceMinFreePages : minFreePages,
        minFreeRatio: force ? _forceMinFreeRatio : minFreeRatio,
        minFreeBytes: force ? _forceMinFreeBytes : minFreeBytes,
      );
      if (assessment == null || !assessment.needsCompaction) {
        return false;
      }

      if (!await _hasEnoughDiskSpace(dbPath, assessment)) {
        return false;
      }

      final sourceVersion = (await const LocalDbVersionReader().readInIsolate(
        dbPath,
      )).dbVersion;

      onCompacting?.call();

      // VACUUM INTO רץ על חיבור read-only כדי לא לחסום קריאה בזמן הכיווץ.
      tempPath = await vacuumIntoTempFile(dbPath, cacheSizeKib: cacheSizeKib);
      if (tempPath == null) {
        return false;
      }

      final resolvedTempPath = tempPath;
      final tempFile = File(resolvedTempPath);
      if (!tempFile.existsSync()) {
        return false;
      }
      final tempBytes = tempFile.lengthSync();
      if (tempBytes <= 0 || tempBytes >= assessment.fileBytes) {
        return false;
      }
      if (!force && assessment.fileBytes - tempBytes < minFreeBytes) {
        return false;
      }

      final compactedVersion =
          (await const LocalDbVersionReader().readInIsolate(resolvedTempPath))
              .dbVersion;
      if (compactedVersion != sourceVersion) {
        return false;
      }

      await enqueueDbOperation(() {
        return accessGate.runExclusive<void>(
          dbPath: dbPath,
          body: (scope) async {
            final backupPath = '$dbPath.compact.bak';
            _deleteFileQuietly(backupPath);
            final hasOriginal = File(dbPath).existsSync();
            if (hasOriginal) {
              renameFile(dbPath, backupPath);
            }
            try {
              renameFile(resolvedTempPath, dbPath);
            } catch (_) {
              if (hasOriginal && File(backupPath).existsSync()) {
                try {
                  renameFile(backupPath, dbPath);
                } catch (_) {}
              }
              rethrow;
            }
            scope.markDbReplaced();
            _deleteFileQuietly(backupPath);
            _deleteSidecarsQuietly(dbPath);
          },
        );
      });
      return true;
    } catch (error, stackTrace) {
      _logNonFatalError(error, stackTrace);
      return false;
    } finally {
      if (tempPath != null) {
        _deleteWithSidecarsQuietly(tempPath);
      }
    }
  }

  Future<bool> _hasEnoughDiskSpace(
    String dbPath,
    CompactionAssessment assessment,
  ) async {
    final resolvedTempDir =
        tempDirectoryPath ??
        sqlite3.sqlite3.tempDirectory ??
        Directory.systemTemp.path;
    final headroom = math.max(
      _minHeadroomBytes,
      (assessment.estimatedCompactedBytes * 0.05).round(),
    );
    final singleRequired = assessment.estimatedCompactedBytes + headroom;
    final dbSpace = await diskSpaceProvider(p.dirname(dbPath));
    final tempSpace = await diskSpaceProvider(resolvedTempDir);

    if (dbSpace.volumeId != null && dbSpace.volumeId == tempSpace.volumeId) {
      final combinedRequired =
          2 * assessment.estimatedCompactedBytes + headroom;
      return dbSpace.freeBytes < 0 || dbSpace.freeBytes >= combinedRequired;
    }

    if (dbSpace.freeBytes >= 0 && dbSpace.freeBytes < singleRequired) {
      return false;
    }
    if (tempSpace.freeBytes >= 0 && tempSpace.freeBytes < singleRequired) {
      return false;
    }
    return true;
  }

  static void _deleteSidecarsQuietly(String basePath) {
    for (final suffix in const ['-wal', '-shm']) {
      _deleteFileQuietly('$basePath$suffix');
    }
  }

  static void _deleteWithSidecarsQuietly(String basePath) {
    _deleteFileQuietly(basePath);
    _deleteSidecarsQuietly(basePath);
  }

  static void _deleteFileQuietly(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  static void _logNonFatalError(Object error, StackTrace stackTrace) {
    debugPrint('[LibraryDbCompactionService] compaction failed: $error');
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library DB compaction failed',
        error: error,
        stackTrace: stackTrace,
      );
    } catch (_) {}
  }
}

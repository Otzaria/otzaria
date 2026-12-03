import 'package:otzaria/core/download_network_policy.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/directory_writability.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria/utils/file/download_space.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/empty_library/services/archive_size_probe.dart';
import 'package:otzaria/empty_library/services/library_space_estimate.dart'
    show estimatedDatabaseExtractedSize, isSameVolume, withSafetyMargin;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    hide StreamingPatchDownloader;

import '../services/library_access_gate.dart';
import '../services/library_db_compaction_service.dart';
import '../services/library_db_locks.dart';
import '../services/library_runtime_refresh_service.dart';
import '../services/streaming_patch_downloader.dart';
import '../services/update_sqlite_setup.dart';

/// שלבי תהליך העדכון — לתצוגת הודעות למשתמש.
enum LibraryUpdatePhase {
  checking,
  downloading,
  verifying,
  applying,
  refreshing,
  done,
}

/// מצב התקדמות שמדווח במהלך העדכון.
class LibraryUpdateProgress {
  final LibraryUpdatePhase phase;
  final int stepIndex;
  final int totalSteps;
  final int? bytesDownloaded;
  final int? bytesTotal;

  /// תת-שלב גולמי בתוך ה-apply (מ-`PatchApplier.onStage`), לתצוגה מפורטת.
  final String? stage;
  final bool waitingForWifi;

  /// יחס התקדמות (0..1) בתוך שלבי ה-apply הארוכים (שורות ב-upserts/deletes,
  /// בתים באימות ה-hash); null כשאין מדידה לשלב.
  final double? applyProgress;

  const LibraryUpdateProgress({
    required this.phase,
    this.stepIndex = 0,
    this.totalSteps = 0,
    this.bytesDownloaded,
    this.bytesTotal,
    this.stage,
    this.waitingForWifi = false,
    this.applyProgress,
  });
}

typedef LibraryUpdateProgressCallback = void Function(
  LibraryUpdateProgress progress,
);

/// נורה סינכרונית ברגע שבו ה-DB המלא החדש כבר החליף את הישן ואין עוד נקודת
/// ביטול בטוחה. המאזין חייב לבצע עבודה סינכרונית וקלה בלבד.
typedef FullDbReplacedCallback = void Function();

typedef FullDbExtractor = Future<void> Function(
  String archivePath,
  String outputPath, {
  required int maxOutputBytes,
  bool Function()? isCancelled,
  void Function(double progress)? onProgress,
});

/// אין מספיק מקום פנוי בדיסק לעדכון (הורדה מלאה או צעד דלתא) — נבדק לפני
/// תחילת ההורדה.
class LibraryUpdateDiskSpaceException implements Exception {
  final String message;
  const LibraryUpdateDiskSpaceException(this.message);

  @override
  String toString() => message;
}

class _FullDbValidationFailure extends StateError {
  _FullDbValidationFailure(super.message);
}

/// הרשאות הספרייה אינן מאפשרות את העדכון.
class LibraryUpdateReadOnlyException implements Exception {
  final String dir;
  const LibraryUpdateReadOnlyException(this.dir);

  @override
  String toString() =>
      'אין לתוכנה הרשאת כתיבה לתיקיית הספרייה, ולכן אי אפשר לעדכן אותה.'
      '\n\nהתיקייה: $dir\n\nהעבר את הספרייה למיקום שניתן לכתוב אליו, '
      'או בטל את סימון "קריאה בלבד" של התיקייה ושל קובצי הספרייה.';
}

/// מסד הספרייה נעול על ידי חיבור אחר, והצעד לא נכתב אליו. קובץ ה-patch שהורד
/// נשמר לניסיון הבא.
class LibraryUpdateDatabaseBusyException implements Exception {
  /// `write-lock` — לא הושגה נעילת כתיבה לפני ההחלה; `apply` — נכשלה בתוכה.
  final String stage;
  final int? primaryCode;
  final int? extendedCode;

  /// החריגה המקורית של SQLite.
  final Object? cause;

  const LibraryUpdateDatabaseBusyException({
    required this.stage,
    this.primaryCode,
    this.extendedCode,
    this.cause,
  });

  @override
  String toString() =>
      'LibraryUpdateDatabaseBusyException(stage: $stage, '
      'code: $primaryCode/$extendedCode, cause: $cause)';
}

/// תוצאת מסלול דלתא ברמת האפליקציה.
///
/// מעבר למזהי הספרים, נשמר גם האם השתנו טבלאות שלא ניתן למפות לספרים
/// מסוימים. במקרה כזה נדרש reconcile מלא של אינדקס החיפוש.
class LibraryDeltaApplyResult {
  final Set<int> changedBookIds;
  final bool requiresFullIndexRefresh;
  final int appliedSteps;

  const LibraryDeltaApplyResult({
    this.changedBookIds = const {},
    this.requiresFullIndexRefresh = false,
    this.appliedSteps = 0,
  });

  bool get hasDatabaseChanges => appliedSteps > 0;

  LibraryDeltaApplyResult addStep(PatchApplyResult step) =>
      LibraryDeltaApplyResult(
        changedBookIds: {...changedBookIds, ...step.booksTouched},
        requiresFullIndexRefresh:
            requiresFullIndexRefresh || step.hasChangesOutsideBooksTouched,
        appliedSteps: appliedSteps + 1,
      );
}

/// העדכון הוחל בהצלחה, אך בבדיקה שאחרי ה-commit נמצאו טבלאות שאף צעד לא נגע
/// בהן ותוכנן סוטה מהצפוי — הספרייה המקומית אינה זהה לגרסה הרשמית.
class LibraryDeltaContentDriftException implements Exception {
  final List<String> driftedTables;
  final LibraryDeltaApplyResult appliedResult;

  const LibraryDeltaContentDriftException({
    required this.driftedTables,
    required this.appliedResult,
  });

  @override
  String toString() =>
      'LibraryDeltaContentDriftException(${driftedTables.join(', ')})';
}

/// כשל אחרי שלפחות צעד דלתא אחד כבר הושלם ונכתב ל-DB.
///
/// מדווח ל-BLoC על כל הצעדים שנשמרו, כולל כשהכשל הוא ברענון שאחרי השמירה.
class PartiallyAppliedLibraryDeltaException implements Exception {
  final Object cause;
  final LibraryDeltaApplyResult appliedResult;
  final Object? refreshError;

  const PartiallyAppliedLibraryDeltaException({
    required this.cause,
    required this.appliedResult,
    this.refreshError,
  });

  @override
  String toString() =>
      'PartiallyAppliedLibraryDeltaException('
      '${appliedResult.appliedSteps} steps): $cause'
      '${refreshError == null ? '' : '; refresh failed: $refreshError'}';
}

/// ממשק שירות עדכון הספרייה — מאפשר ל-BLoC להיבדק מול מימוש מזויף.
abstract interface class LibraryUpdateService {
  Future<LibraryUpdatePlan> checkForUpdate({required bool allowPrerelease});

  /// מחזיר את השינויים שהוחלו — לריענון הספרייה ואינדקס החיפוש.
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  });
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  });

  /// האם נשמר קובץ חלקי שהורדה חוזרת של [plan] תמשיך ממנו.
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan);
}

/// מתזמר את כל תהליך עדכון הספרייה: התאוששות, בדיקת עדכון, הורדה, החלת
/// patches (אטומית, ב-Isolate), וריענון runtime.
class LibraryUpdateRepository implements LibraryUpdateService {
  final LibraryUpdateDiscovery discovery;
  final LibraryUpdatePlanner planner;
  final LocalDbVersionReader versionReader;
  final PatchDownloader downloader;
  final LibraryDbRecoveryService recovery;
  final LibraryRuntimeRefreshService refreshService;
  final FullDbExtractor fullDbExtractor;
  final int maxFullDbBytes;

  /// סוגר את הספרייה בתהליך לפני החלפת קובץ המסד.
  final LibraryAccessGate accessGate;
  final LibraryDbCompactionService compactionService;

  /// ניתנים להזרקה לצורך בדיקות.
  final String Function() dbPathProvider;
  final Future<String> Function() dataRootProvider;
  final String Function() nowTimestamp;
  final Future<DiskSpaceInfo> Function(String dirPath) diskSpaceProvider;
  final Future<PatchApplier> Function() applierProvider;
  final Future<void> Function() sqliteTempDirectoryInitializer;
  final Future<int?> Function(ReleaseAsset) fullDbSizeProbe;
  final bool isAndroid;
  final LibraryUpdateLockPolicy lockPolicy;

  LibraryUpdateRepository({
    required this.discovery,
    this.planner = const LibraryUpdatePlanner(
      supportedDbSchemaVersion: DatabaseConstants.readableDbSchemaVersion,
    ),
    this.versionReader = const LocalDbVersionReader(),
    required this.downloader,
    this.recovery = const LibraryDbRecoveryService(),
    this.refreshService = const LibraryRuntimeRefreshService(),
    FullDbExtractor? fullDbExtractor,
    this.maxFullDbBytes = kDefaultMaxExtractedBytes,
    LibraryAccessGate? accessGate,
    String Function()? dbPathProvider,
    Future<String> Function()? dataRootProvider,
    String Function()? nowTimestamp,
    Future<DiskSpaceInfo> Function(String dirPath)? diskSpaceProvider,
    Future<PatchApplier> Function()? applierProvider,
    Future<void> Function()? sqliteTempDirectoryInitializer,
    Future<int?> Function(ReleaseAsset)? fullDbSizeProbe,
    bool? isAndroid,
    this.lockPolicy = const LibraryUpdateLockPolicy(),
    LibraryDbCompactionService? compactionService,
  }) : isAndroid = isAndroid ?? Platform.isAndroid,
       fullDbSizeProbe = fullDbSizeProbe ?? _probeReleaseDbSize,
       dbPathProvider = dbPathProvider ?? DatabaseConstants.getDatabasePath,
       dataRootProvider = dataRootProvider ?? AppPaths.getDataRootPath,
       nowTimestamp = nowTimestamp ?? (() => DateTime.now().toIso8601String()),
       fullDbExtractor = fullDbExtractor ?? _defaultFullDbExtractor,
       accessGate = accessGate ?? LibraryAccessGate.instance,
       diskSpaceProvider = diskSpaceProvider ?? getDiskSpaceInfo,
       compactionService =
           compactionService ??
           LibraryDbCompactionService(
             accessGate: accessGate,
             diskSpaceProvider: diskSpaceProvider,
           ),
       applierProvider =
           applierProvider ??
           (() => LibraryUpdateSqliteSetup.instance.prepareApplier()),
       sqliteTempDirectoryInitializer =
           sqliteTempDirectoryInitializer ??
           _installSqliteTempDirectoryWhenQuiesced {
    if (maxFullDbBytes <= 0) {
      throw ArgumentError.value(maxFullDbBytes, 'maxFullDbBytes');
    }
  }

  static Future<void> _installSqliteTempDirectoryWhenQuiesced() async {
    final setup = LibraryUpdateSqliteSetup.instance;
    if (!setup.hasPendingTempDirectoryInstall) return;
    await SqliteDataProvider.instance.closeForExternalWrite();
    try {
      setup.installTempDirectoryWhenQuiesced();
    } finally {
      await SqliteDataProvider.instance.reopenAfterExternalWrite();
    }
  }

  static Future<int?> _probeReleaseDbSize(ReleaseAsset asset) {
    final split = asset.split;
    final url = split != null && split.parts.isNotEmpty
        ? split.parts.first.downloadUrl
        : asset.downloadUrl;
    return probeZstdFrameContentSize(url);
  }

  /// גודל הקובץ, או null כשהוא חסר/ריק — ה-planner מתעלם מגודל לא ידוע.
  /// אסינכרוני: stat סינכרוני כאן תוקע את הממשק לשניות בדיסק עמוס (#6396).
  static Future<int?> _fileSizeOrNull(String path) async {
    try {
      final size = await File(path).length();
      return size > 0 ? size : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _defaultFullDbExtractor(
    String archivePath,
    String outputPath, {
    required int maxOutputBytes,
    bool Function()? isCancelled,
    void Function(double progress)? onProgress,
  }) {
    return ZstdStreamExtractor.extractToFile(
      archivePath,
      outputPath,
      maxOutputBytes: maxOutputBytes,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );
  }

  /// פתיחת המסד חוסמת עשרות ms ויותר, וב-Windows ה-UI isolate הוא ה-platform thread.
  /// static: ה-closure של Isolate.run לוכד את כל ה-scope, ו-this אינו sendable.
  static Future<LocalDbVersion> _readLocalVersion(
    LocalDbVersionReader reader,
    String dbPath,
  ) => Isolate.run(() => reader.read(dbPath));

  /// בודק אם יש עדכון זמין ומחזיר את התוכנית.
  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async {
    final dbPath = dbPathProvider();
    // ממסד פגום אין גרסה אמינה; בלי גרסה המתכנן בוחר הורדה מלאה.
    final local = DbReadWorker.corruptDatabaseDetected.value
        ? const LocalDbVersion(
            dbVersion: 0,
            schemaVersion: null,
            hasVersionMeta: false,
          )
        : await _readLocalVersion(versionReader, dbPath);
    final result = await discovery.discover(allowPrerelease: allowPrerelease);
    return planner.plan(
      localDbSizeBytes: await _fileSizeOrNull(dbPath),
      localVersion: local.dbVersion,
      localSchemaVersion: local.schemaVersion,
      hasLocalVersionMeta: local.hasVersionMeta,
      latestVersion: result.latestVersion,
      latestDbSchemaVersion: result.latestDbSchemaVersion,
      edges: result.edges,
      latestFullDbAsset: result.latestFullDbAsset,
      latestReleaseTag: result.latestReleaseTag,
    );
  }

  /// מבצע תוכנית דלתא: לכל step — הורדה, החלה אטומית, וריענון בסיום.
  ///
  /// כל apply רץ ב-Isolate (חוסם ~דקה עם חישוב hash) בתוך operationQueue, עם
  /// סגירת ה-DO לכתיבה חיצונית וגיבוי/שחזור.
  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) => _withUpdateLocks(
    (dbPath, cacheDir) => _applyDeltaPlan(
      plan,
      dbPath: dbPath,
      cacheDir: cacheDir,
      onProgress: onProgress,
      isCancelled: isCancelled,
    ),
    isCancelled: isCancelled,
  );

  Future<LibraryDeltaApplyResult> _applyDeltaPlan(
    LibraryUpdatePlan plan, {
    required String dbPath,
    required Directory cacheDir,
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (_hasWindowsReadOnlyAttribute(dbPath)) {
      throw LibraryUpdateReadOnlyException(p.dirname(dbPath));
    }
    // סך-הבתים של ה-hash מהריצה הקודמת — total מדויק למד ההתקדמות (גודל
    // הקובץ הוא הערכת-יתר של ~25%). בריצה הראשונה נופלים לגודל הקובץ.
    final hintFile = File(p.join(cacheDir.path, 'verify_total_bytes.txt'));
    var verifyTotalHint = await _readIntQuietly(hintFile);
    var lastVerifyDone = 0;

    // רמז בתים לכל טבלה — נדרש כשהמניפסט מאפשר אימות חלקי, שאז ה-total הוא
    // סכום הטבלאות המאומתות בלבד ולא גודל הקובץ.
    final tableBytesFile = File(
      p.join(cacheDir.path, 'verify_table_bytes.json'),
    );
    var verifyTableBytes = await _readTableBytesQuietly(tableBytesFile);

    // הטבלאות שאף צעד לא אימת — מועמדות לבדיקת סטייה אחרי סיום השרשרת.
    Set<String>? deferredIntersection;
    DeltaManifest? lastAppliedManifest;

    var result = const LibraryDeltaApplyResult();
    final runId = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final steps = plan.deltaSteps;
    // לפני בדיקת המקום: patch של תוכנית אחרת שנשאר בקאש תופס גיגה-בייטים
    // שבלעדיהם הבדיקה תיכשל, והניקוי שבסוף לא היה מגיע לעולם.
    await _deleteStalePatchFiles(cacheDir, steps);
    // מכינים את הנתיב כעת; מתקינים אותו רק אחרי השהיית חיבורי SQLite.
    final applier = await applierProvider();
    var sqliteTempDirectoryInitialized = false;
    try {
      for (var i = 0; i < steps.length; i++) {
        final step = steps[i];
        void report(
          LibraryUpdatePhase phase, {
          String? stage,
          bool waitingForWifi = false,
          int? bytesDownloaded,
          int? bytesTotal,
          double? applyProgress,
        }) => onProgress?.call(
          LibraryUpdateProgress(
            phase: phase,
            stepIndex: i,
            totalSteps: steps.length,
            bytesDownloaded: bytesDownloaded,
            bytesTotal: bytesTotal,
            stage: stage,
            waitingForWifi: waitingForWifi,
            applyProgress: applyProgress,
          ),
        );
        void reportVerify(int done, int total) => report(
          LibraryUpdatePhase.verifying,
          applyProgress: _fraction(done, total),
        );

        final patchFile = step.manifest.patchFiles.first;
        final url = step.patchFileUrls[patchFile.file];
        if (url == null) {
          throw StateError('חסר URL להורדת ${patchFile.file}');
        }

        final reusablePatchPath = downloader is StreamingPatchDownloader
            ? await (downloader as StreamingPatchDownloader)
                  .findReusableExtracted(
                    patchFile: patchFile,
                    destDir: cacheDir,
                    isCancelled: isCancelled,
                    onVerifyProgress: reportVerify,
                  )
            : null;

        // נבדק לכל צעד בנפרד: ה-patch נמחק בסיום, ולכן שיא הצרכן
        // הוא צעד בודד.
        await _ensureDiskSpaceForDeltaStep(
          cacheDir: cacheDir,
          patchFile: patchFile,
          dbDir: p.dirname(dbPath),
          reusableExtracted: reusablePatchPath != null,
        );

        report(LibraryUpdatePhase.downloading);
        final patchPath =
            reusablePatchPath ??
            await DownloadNetworkPolicy.instance.runResumable<String>(
              () => downloader.downloadAndExtract(
                patchFile: patchFile,
                downloadUrl: url,
                destDir: cacheDir,
                isCancelled: isCancelled,
                onProgress: (downloaded, total) => report(
                  LibraryUpdatePhase.downloading,
                  bytesDownloaded: downloaded,
                  bytesTotal: total,
                ),
                // אימות patch פרוס של כמה GB נמשך עשרות שניות — בלי מד הוא נראה קפוא.
                onVerifyProgress: reportVerify,
              ),
              checkCancelled: () => _throwIfCancelled(isCancelled),
              onWaiting: () =>
                  report(LibraryUpdatePhase.downloading, waitingForWifi: true),
            );

        var keepPatch = false;
        try {
          // ביטול בדיוק אחרי החילוץ ולפני ההחלה — עוצרים לפני שנוגעים ב-DB.
          _throwIfCancelled(isCancelled);
          report(LibraryUpdatePhase.applying);
          // מד השורות מדווח בלי שם שלב; ה-onStage האחרון הוא השלב שבו הוא נמדד
          // ('upserts' או 'deletes'), וה-BLoC גוזר ממנו את ההודעה.
          String? currentStage;
          final stepResult = await _applyStepInQueue(
            applier: applier,
            initializeSqliteTempDirectory: () async {
              if (sqliteTempDirectoryInitialized) return;
              await sqliteTempDirectoryInitializer();
              sqliteTempDirectoryInitialized = true;
            },
            dbPath: dbPath,
            patchPath: patchPath,
            step: step,
            runId: runId,
            stepIndex: i,
            totalSteps: steps.length,
            isCancelled: isCancelled,
            verifyTotalBytesHint: verifyTotalHint,
            verifyTableBytesHint: verifyTableBytes,
            onStage: (stage) {
              currentStage = stage;
              report(LibraryUpdatePhase.applying, stage: stage);
            },
            onApplyProgress: (rowsDone, rowsTotal) => report(
              LibraryUpdatePhase.applying,
              stage: currentStage,
              applyProgress: _fraction(rowsDone, rowsTotal),
            ),
            onVerifyProgress: (done, total) {
              lastVerifyDone = done;
              report(
                LibraryUpdatePhase.applying,
                stage: 'verifyToHash',
                applyProgress: _fraction(done, total),
              );
            },
          );
          result = result.addStep(stepResult);
          lastAppliedManifest = step.manifest;
          final deferred = stepResult.deferredTables.toSet();
          final previousDeferred = deferredIntersection;
          deferredIntersection = previousDeferred == null
              ? deferred
              : previousDeferred.intersection(deferred);
          if (stepResult.verifyTableBytes.isNotEmpty) {
            final mergedTableBytes = {
              ...?verifyTableBytes,
              ...stepResult.verifyTableBytes,
            };
            verifyTableBytes = mergedTableBytes;
            await _writeTableBytesQuietly(tableBytesFile, mergedTableBytes);
          }
          // באימות מלא הדיווח האחרון הוא ה-total המדויק לריצה הבאה.
          if (lastVerifyDone > 0 && deferred.isEmpty) {
            verifyTotalHint = lastVerifyDone;
            await _writeIntQuietly(hintFile, lastVerifyDone);
          }
        } on LibraryUpdateDatabaseBusyException {
          // ה-patch אומת, והנעילה זמנית; הניסיון הבא משתמש בו בלי הורדה מחדש.
          keepPatch = true;
          rethrow;
        } finally {
          // מנקה גם בכשל apply, לא רק בהצלחה.
          if (!keepPatch) await _deleteQuietlyAsync(patchPath);
        }
      }
    } catch (error, stackTrace) {
      if (!result.hasDatabaseChanges) rethrow;
      // הצעדים שכבר הושלמו נשארים ב-DB גם אם צעד מאוחר נכשל. מרעננים את
      // ה-runtime לפני שמחזירים שליטה ל-BLoC, ושומרים את פרטי השינוי כדי
      // שסירוב ל-fallback לא ישאיר קטלוג ואינדקס ישנים.
      onProgress?.call(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
      );
      Object? refreshError;
      try {
        await refreshService.refreshAfterDbUpdate();
      } catch (error) {
        // אסור שכשל ריענון יסתיר את העובדה שכבר נכתבו צעדים או את סיבת
        // הכשל המקורית; ה-BLoC עדיין יוכל להציע fallback ולרענן אחרי ההחלטה.
        refreshError = error;
      }
      final drifted = await _verifyDeferredTables(
        applier: applier,
        dbPath: dbPath,
        manifest: lastAppliedManifest,
        deferred: deferredIntersection,
        tableBytesHint: verifyTableBytes,
        onProgress: onProgress,
      );
      _throwIfContentDrifted(drifted, result);
      Error.throwWithStackTrace(
        PartiallyAppliedLibraryDeltaException(
          cause: error,
          appliedResult: result,
          refreshError: refreshError,
        ),
        stackTrace,
      );
    }

    onProgress?.call(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
    );
    try {
      await refreshService.refreshAfterDbUpdate();
    } catch (error, stackTrace) {
      if (!result.hasDatabaseChanges) rethrow;
      Error.throwWithStackTrace(
        PartiallyAppliedLibraryDeltaException(
          cause: error,
          appliedResult: result,
          refreshError: error,
        ),
        stackTrace,
      );
    }

    // אחרי שחיבור ה-RO נפתח מחדש והריענון הסתיים — מעבר קריאה
    // בלבד, בלי תור פעולות, כך שניתן להמשיך לקרוא בזמן הבדיקה.
    final drifted = await _verifyDeferredTables(
      applier: applier,
      dbPath: dbPath,
      manifest: lastAppliedManifest,
      deferred: deferredIntersection,
      tableBytesHint: verifyTableBytes,
      onProgress: onProgress,
    );

    _throwIfContentDrifted(drifted, result);

    if (result.hasDatabaseChanges) {
      await compactionService.compactIfNeeded(
        dbPath,
        onCompacting: () => onProgress?.call(
          const LibraryUpdateProgress(
            phase: LibraryUpdatePhase.applying,
            stage: 'compact',
          ),
        ),
      );
    }

    onProgress?.call(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.done),
    );
    return result;
  }

  void _throwIfContentDrifted(
    List<String> drifted,
    LibraryDeltaApplyResult result,
  ) {
    if (drifted.isEmpty) return;
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update: content drift in untouched tables',
        error: 'tables: ${drifted.join(', ')}',
      );
    } catch (_) {}
    throw LibraryDeltaContentDriftException(
      driftedTables: drifted,
      appliedResult: result,
    );
  }

  /// בודק את הטבלאות שאף צעד לא נגע בהן מול ה-hash של הצעד האחרון, ומחזיר
  /// את אלה שסטו. כשל בבדיקה עצמה אינו הופך עדכון תקין לשגיאה.
  Future<List<String>> _verifyDeferredTables({
    required PatchApplier applier,
    required String dbPath,
    required DeltaManifest? manifest,
    required Set<String>? deferred,
    required Map<String, int>? tableBytesHint,
    LibraryUpdateProgressCallback? onProgress,
  }) async {
    final expected = manifest?.toTableContentHashes;
    if (manifest == null || expected == null) return const [];
    if (deferred == null || deferred.isEmpty) return const [];
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'verifyDeferred',
      ),
    );
    try {
      return await _verifyTablesInIsolateWithProgress(
        applier: applier,
        dbPath: dbPath,
        schemaVersion: manifest.toSchemaVersion,
        expected: expected,
        tables: deferred.toList(),
        tableBytesHint: tableBytesHint,
        onVerifyProgress: (done, total) => onProgress?.call(
          LibraryUpdateProgress(
            phase: LibraryUpdatePhase.applying,
            stage: 'verifyDeferred',
            applyProgress: _fraction(done, total),
          ),
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('Deferred table verification failed: $error\n$stackTrace');
      try {
        ErrorLogFile.appendInBackground(
          title: 'Library Update: deferred verification failed',
          error: error,
          stackTrace: stackTrace,
        );
      } catch (_) {}
      return const [];
    }
  }

  /// מוחק patch-ים מחולצים של תוכניות אחרות שנשארו בקאש מריצה שנקטעה;
  /// הקבצים של התוכנית הנוכחית נשמרים לשימוש חוזר.
  Future<void> _deleteStalePatchFiles(
    Directory cacheDir,
    List<PatchEdge> steps,
  ) async {
    final planFiles = <String>{
      for (final step in steps)
        for (final patch in step.manifest.patchFiles)
          extractedPatchFileName(patch.file),
    };
    try {
      if (!await cacheDir.exists()) return;
      await for (final entity in cacheDir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.startsWith('patch-') || !name.endsWith('.db')) continue;
        if (planFiles.contains(name)) continue;
        await _deleteQuietlyAsync(entity.path);
      }
    } catch (_) {}
  }

  /// בדיקה מקדימה חלקית: ACL של קובץ המסד מתגלה רק בעת ההחלה או ההחלפה.
  Future<void> _ensureDbDirectoryWritable(String dbPath) async {
    final dir = p.dirname(dbPath);
    if (!await isDirectoryWritable(dir)) {
      throw LibraryUpdateReadOnlyException(dir);
    }
  }

  // ב-Windows ביט הכתיבה משקף את מאפיין "קריאה בלבד" שחוסם דלתא.
  // החלפה מלאה מזיזה את הקובץ לגיבוי ב-rename, שמותר גם כשהמאפיין מוגדר.
  static bool _hasWindowsReadOnlyAttribute(String path) {
    if (!Platform.isWindows) return false;
    final stat = FileStat.statSync(path);
    return stat.type == FileSystemEntityType.file && stat.mode & 0x80 == 0;
  }

  static bool _isPermissionError(FileSystemException error) =>
      (Platform.isWindows ? const {5, 19} : const {1, 13, 30}).contains(
        error.osError?.errorCode,
      );

  /// זורק [LibraryUpdateDiskSpaceException] אם אין מקום ל-patch של הצעד:
  /// בקאש — הדחוס והמחולץ; ליד ה-DB — ה-WAL של טרנזקציית ההחלה היחידה.
  Future<void> _ensureDiskSpaceForDeltaStep({
    required Directory cacheDir,
    required PatchFileEntry patchFile,
    required String dbDir,
    required bool reusableExtracted,
  }) async {
    await cacheDir.create(recursive: true);
    int cacheNeeded = 0;
    if (!reusableExtracted) {
      final partial = File(p.join(cacheDir.path, patchFile.file));
      final resumed = await _resumablePatchBytes(partial, patchFile);
      cacheNeeded =
          (patchFile.size - resumed).clamp(0, patchFile.size) +
          patchFile.uncompressedSize;
    }
    // כל דף שה-patch נוגע בו נכתב ל-WAL פעם אחת — נפח ה-patch הוא האומדן.
    final walNeeded = patchFile.uncompressedSize;

    final cacheInfo = await diskSpaceProvider(cacheDir.path);
    final dbInfo = await diskSpaceProvider(dbDir);
    String gb(int bytes) => (bytes / (1 << 30)).toStringAsFixed(1);

    final sameVolume = isSameVolume(
      cacheDir.path,
      cacheInfo,
      dbDir,
      dbInfo,
      isAndroid: isAndroid,
    );
    if (sameVolume) {
      final needed = cacheNeeded + walNeeded;
      if (cacheInfo.freeBytes >= 0 && cacheInfo.freeBytes < needed) {
        throw LibraryUpdateDiskSpaceException(
          'אין מספיק מקום פנוי בכונן: נדרש ~${gb(needed)}GB להורדת עדכון '
          'הדלתא ולהחלתו, פנוי ${gb(cacheInfo.freeBytes)}GB',
        );
      }
      return;
    }
    if (cacheInfo.freeBytes >= 0 && cacheInfo.freeBytes < cacheNeeded) {
      throw LibraryUpdateDiskSpaceException(
        'אין מספיק מקום פנוי להורדת עדכון הדלתא: נדרש ~${gb(cacheNeeded)}GB, '
        'פנוי ${gb(cacheInfo.freeBytes)}GB',
      );
    }
    if (dbInfo.freeBytes >= 0 && dbInfo.freeBytes < walNeeded) {
      throw LibraryUpdateDiskSpaceException(
        'אין מספיק מקום פנוי להחלת עדכון הדלתא: נדרש ~${gb(walNeeded)}GB '
        'ליד הספרייה, פנוי ${gb(dbInfo.freeBytes)}GB',
      );
    }
  }

  Future<int> _resumablePatchBytes(
    File partial,
    PatchFileEntry patchFile,
  ) async {
    try {
      if (!await partial.exists()) return 0;
      final length = await partial.length();
      final sidecar = File(PatchDownloader.resumeSidecarPath(partial.path));
      if (!await sidecar.exists()) return 0;
      final lines = (await sidecar.readAsString()).split('\n');
      if (lines.first != patchFile.sha256) return 0;
      if (length == patchFile.size) return length;
      if (length <= 0 || length > patchFile.size || lines.length < 2) return 0;
      final etag = lines[1].trim();
      return etag.isNotEmpty && !etag.startsWith('W/') ? length : 0;
    } catch (_) {
      return 0;
    }
  }

  /// מבצע הורדה מלאה: מוריד את `seforim.db.zst`, מחלץ בזרימה ליד ה-DB,
  /// מאמת (quick_check + גרסה), ומחליף אטומית את ה-DB הישן.
  ///
  /// נקרא רק אחרי אישור מפורש של המשתמש (ההורדה גדולה — ~1.1GB).
  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) => _withUpdateLocks(
    (dbPath, cacheDir) => _applyFullDownload(
      plan,
      dbPath: dbPath,
      cacheDir: cacheDir,
      onProgress: onProgress,
      onDbReplaced: onDbReplaced,
      isCancelled: isCancelled,
    ),
    isCancelled: isCancelled,
  );

  Future<T> _withUpdateLocks<T>(
    Future<T> Function(String dbPath, Directory cacheDir) action, {
    bool Function()? isCancelled,
  }) async {
    _throwIfCancelled(isCancelled);
    final dbPath = dbPathProvider();
    await _ensureDbDirectoryWritable(dbPath);
    final cacheDir = Directory(
      p.join(await dataRootProvider(), 'library_update_cache'),
    );
    await cacheDir.create(recursive: true);
    _throwIfCancelled(isCancelled);
    // נועלים גם את המסד וגם את הקאש עד סיום ה-workers והניקוי.
    return withFileOperationLock(
      dbPath,
      () => withFileOperationLock(
        p.join(cacheDir.path, 'update-pipeline'),
        () async {
          _throwIfCancelled(isCancelled);
          return action(dbPath, cacheDir);
        },
      ),
    );
  }

  Future<void> _applyFullDownload(
    LibraryUpdatePlan plan, {
    required String dbPath,
    required Directory cacheDir,
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    final asset = plan.fullDbAsset;
    if (asset == null) {
      throw StateError('אין DB מלא בתוכנית');
    }
    await _deleteStalePatchFiles(cacheDir, const []);
    final archivePath = p.join(cacheDir.path, 'seforim.db.zst');
    final sidecarPath = PatchDownloader.resumeSidecarPath(archivePath);
    // מחולץ ליד ה-DB (אותו filesystem) כדי שה-rename יהיה אטומי.
    final newDbPath = '$dbPath.new';
    final resumeToken = _fullDbResumeToken(asset);
    final frameSize = await fullDbSizeProbe(asset);
    _throwIfCancelled(isCancelled);
    final extractedDbSize = withSafetyMargin(
      estimatedDatabaseExtractedSize(asset.size, firstFrameSize: frameSize),
    );
    await ensureDiskSpaceForFullDownload(
      archivePath: archivePath,
      extractedDbSize: extractedDbSize,
      archiveSpace: await additionalDownloadSpace(
        destPath: archivePath,
        identity: resumeToken,
        size: asset.size,
        split: asset.split,
      ),
      dbDir: p.dirname(dbPath),
    );

    try {
      onProgress?.call(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.downloading),
      );
      await DownloadNetworkPolicy.instance.runResumable(
        () => downloader.downloadReleaseAssetToFile(
          asset: asset,
          destPath: archivePath,
          // קושר את הקובץ החלקי ל-release — מונע resume על ארכיון מגרסה אחרת.
          resumeToken: resumeToken,
          isCancelled: isCancelled,
          onProgress: (downloaded, total) => onProgress?.call(
            LibraryUpdateProgress(
              phase: LibraryUpdatePhase.downloading,
              bytesDownloaded: downloaded,
              bytesTotal: total,
            ),
          ),
        ),
        checkCancelled: () => _throwIfCancelled(isCancelled),
        onWaiting: () => onProgress?.call(
          const LibraryUpdateProgress(
            phase: LibraryUpdatePhase.downloading,
            waitingForWifi: true,
          ),
        ),
      );
      _throwIfCancelled(isCancelled);

      onProgress?.call(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.applying),
      );
      await _deleteDbWithSidecarsQuietlyAsync(newDbPath);
      try {
        await fullDbExtractor(
          archivePath,
          newDbPath,
          maxOutputBytes: maxFullDbBytes,
          isCancelled: isCancelled,
          onProgress: (progress) => onProgress?.call(
            LibraryUpdateProgress(
              phase: LibraryUpdatePhase.applying,
              applyProgress: progress,
            ),
          ),
        );
      } on FormatException {
        // רק קלט פגום מחייב הורדה מחדש; ביטול וכשל דיסק משמרים את הארכיון.
        await _deleteDownloadStateQuietly(archivePath, sidecarPath);
        rethrow;
      }
      _throwIfCancelled(isCancelled);
      if (await File(newDbPath).length() > maxFullDbBytes) {
        throw ZstdOutputLimitExceeded(maxFullDbBytes);
      }

      onProgress?.call(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.verifying),
      );
      // האימות הכבד (quick_check על ~5.5GB) רץ ב-isolate כדי לא לחסום UI.
      try {
        _throwIfCancelled(isCancelled);
        await _verifyFullDbInIsolate(newDbPath, plan.targetVersion);
      } catch (error) {
        if (error is _FullDbValidationFailure ||
            (error is sqlite3.SqliteException &&
                const {11, 26}.contains(error.resultCode))) {
          await _deleteDownloadStateQuietly(archivePath, sidecarPath);
        }
        rethrow;
      }
      _throwIfCancelled(isCancelled);

      await _replaceDbInQueue(
        dbPath: dbPath,
        newDbPath: newDbPath,
        plan: plan,
        isCancelled: isCancelled,
        onDbReplaced: onDbReplaced,
      );
      await _deleteDownloadStateQuietly(archivePath, sidecarPath);

      onProgress?.call(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
      );
      await refreshService.refreshAfterDbUpdate();

      onProgress?.call(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.done),
      );
    } catch (_) {
      // הארכיון החלקי נשמר בכוונה — ההורדה תתחדש ממנו בניסיון הבא.
      await _deleteDbWithSidecarsQuietlyAsync(newDbPath);
      rethrow;
    }
  }

  static String _fullDbResumeToken(ReleaseAsset asset) =>
      '${asset.downloadUrl}|${asset.size}|${asset.id ?? ''}|${asset.updatedAt ?? ''}';

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async {
    final cacheDir = p.join(await dataRootProvider(), 'library_update_cache');
    final asset = plan.fullDbAsset;
    if (plan.kind == LibraryUpdatePlanKind.fullDownload && asset != null) {
      return hasReusableDownload(
        destPath: p.join(cacheDir, 'seforim.db.zst'),
        identity: _fullDbResumeToken(asset),
        size: asset.size,
        split: asset.split,
      );
    }
    for (final step in plan.deltaSteps) {
      final patchFile = step.manifest.patchFiles.first;
      final partial = File(p.join(cacheDir, patchFile.file));
      if (await _resumablePatchBytes(partial, patchFile) > 0) return true;
    }
    return false;
  }

  /// מוחק קובץ DB יחד עם קובצי ה-wal/-shm שלו — בלעדיהם בדיקת ה-DB שהורד
  /// מותירה `seforim.db.new-wal`/`-shm` יתומים לצד הספרייה לתמיד.
  void _deleteDbWithSidecarsQuietly(String dbPath) {
    _deleteQuietly(dbPath);
    _deleteQuietly('$dbPath-wal');
    _deleteQuietly('$dbPath-shm');
  }

  /// זורק [LibraryUpdateDiskSpaceException] אם אין מקום להורדה ולחילוץ.
  /// מקום פנוי לא-ידוע (freeBytes==-1) אינו חוסם — עדיף לנסות מלחסום בטעות.
  @visibleForTesting
  Future<void> ensureDiskSpaceForFullDownload({
    required String archivePath,
    required DownloadSpace archiveSpace,
    required String dbDir,
    required int extractedDbSize,
  }) async {
    final archiveInfo = await diskSpaceProvider(p.dirname(archivePath));
    final extractInfo = await diskSpaceProvider(dbDir);
    String gb(int bytes) => (bytes / (1 << 30)).toStringAsFixed(1);

    final sameVolume = isSameVolume(
      p.dirname(archivePath),
      archiveInfo,
      dbDir,
      extractInfo,
      isAndroid: isAndroid,
    );
    if (sameVolume) {
      final needed = math.max(
        archiveSpace.peak,
        archiveSpace.retained + extractedDbSize,
      );
      if (archiveInfo.freeBytes >= 0 && archiveInfo.freeBytes < needed) {
        throw LibraryUpdateDiskSpaceException(
          'אין מספיק מקום פנוי בכונן: נדרש ~${gb(needed)}GB להורדה ולחילוץ '
          'הספרייה, פנוי ${gb(archiveInfo.freeBytes)}GB',
        );
      }
      return;
    }
    if (archiveInfo.freeBytes >= 0 &&
        archiveInfo.freeBytes < archiveSpace.peak) {
      throw LibraryUpdateDiskSpaceException(
        'אין מספיק מקום פנוי להורדת הספרייה: נדרש ~${gb(archiveSpace.peak)}GB, '
        'פנוי ${gb(archiveInfo.freeBytes)}GB',
      );
    }
    if (extractInfo.freeBytes >= 0 && extractInfo.freeBytes < extractedDbSize) {
      throw LibraryUpdateDiskSpaceException(
        'אין מספיק מקום פנוי לחילוץ הספרייה: '
        'נדרש ~${gb(extractedDbSize)}GB, '
        'פנוי ${gb(extractInfo.freeBytes)}GB',
      );
    }
  }

  Future<void> _deleteDownloadStateQuietly(
    String dataPath,
    String sidecarPath,
  ) async {
    await _deleteQuietlyAsync(dataPath);
    // אם מחיקת הארכיון נכשלה, ה-sidecar עדיין נחוץ כדי לאמת/לחדש אותו.
    if (!await File(dataPath).exists()) await _deleteQuietlyAsync(sidecarPath);
  }

  Future<void> _deleteDbWithSidecarsQuietlyAsync(String path) async {
    await _deleteQuietlyAsync(path);
    await _deleteQuietlyAsync('$path-wal');
    await _deleteQuietlyAsync('$path-shm');
  }

  Future<void> _deleteQuietlyAsync(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // שומרים את השגיאה המקורית; התקנה משתמשת רק ב-staging שאומת.
    }
  }

  void _throwIfCancelled(bool Function()? isCancelled) {
    if (isCancelled != null && isCancelled()) {
      throw const PatchDownloadCancelled();
    }
  }

  /// מוודא שה-DB שחולץ תקין (quick_check) ובגרסה הצפויה לפני החלפה.
  /// static כדי שירוץ ב-Isolate (הפתיחה read-only — אין כתיבה לאימות).
  static void _verifyFullDb(String newDbPath, int? expectedVersion) {
    final db = sqlite3.sqlite3.open(newDbPath, mode: sqlite3.OpenMode.readOnly);
    try {
      final check = db.select('PRAGMA quick_check');
      final result = check.isEmpty ? '' : check.first.values.first?.toString();
      if (result != 'ok') {
        throw _FullDbValidationFailure(
          'בדיקת תקינות ה-DB שהורד נכשלה: $result',
        );
      }
    } finally {
      db.close();
    }
    final local = const LocalDbVersionReader().read(newDbPath);
    if (expectedVersion != null && local.dbVersion != expectedVersion) {
      throw _FullDbValidationFailure(
        'גרסת ה-DB שהורד (${local.dbVersion}) אינה הגרסה הצפויה '
        '($expectedVersion)',
      );
    }
    final schema = local.schemaVersion;
    const readable = DatabaseConstants.readableDbSchemaVersion;
    if (schema != null && schema > readable) {
      throw _FullDbValidationFailure(
        'ה-DB שהורד בסכמה $schema, חדשה מהנתמכת ($readable) — '
        'נדרש עדכון אפליקציה',
      );
    }
  }

  Future<void> _replaceDbInQueue({
    required String dbPath,
    required String newDbPath,
    required LibraryUpdatePlan plan,
    bool Function()? isCancelled,
    FullDbReplacedCallback? onDbReplaced,
  }) {
    return DatabaseLibraryProvider.operationQueue.enqueue(() async {
      // ייתכן שהפעולה המתינה זמן רב מאחורי כתיבה אחרת. ביטול שהגיע בזמן
      // ההמתנה חייב לעצור לפני סגירת ה-runtime ולפני יצירת גיבוי כבד.
      _throwIfCancelled(isCancelled);
      Future<void>? backupCleanup;
      // rename על מסד פתוח נכשל ב-Windows.
      final replacement = accessGate.runExclusive<void>(
        dbPath: dbPath,
        body: (scope) async {
          var recoveryStarted = false;
          try {
            _throwIfCancelled(isCancelled);
            recoveryStarted = true;
            await recovery.beginApply(
              dbPath: dbPath,
              fromVersion: plan.localVersion,
              toVersion: plan.targetVersion ?? 0,
              timestamp: nowTimestamp(),
            );
            // מכאן עד ה-rename אין await, ולכן ביטול נבדק מיד אחרי יצירת הגיבוי.
            _throwIfCancelled(isCancelled);
            _deleteDbWithSidecarsQuietly(dbPath);
            File(newDbPath).renameSync(dbPath);
            _deleteQuietly('$newDbPath-wal');
            _deleteQuietly('$newDbPath-shm');
            final cleanup = recovery.finishSuccessAsync(dbPath);
            cleanup.ignore();
            backupCleanup = cleanup;
          } catch (error) {
            // לפני beginApply אין לפעולה הזו artifacts משלה; rollback בשלב הזה
            // עלול לגעת בטעות בגיבוי ישן שאינו שייך לריצה הנוכחית.
            if (recoveryStarted) await recovery.rollback(dbPath);
            if (error is FileSystemException && _isPermissionError(error)) {
              throw LibraryUpdateReadOnlyException(p.dirname(dbPath));
            }
            rethrow;
          }

          scope.markDbReplaced();
          DbReadWorker.corruptDatabaseDetected.value = false;
          // מסמנים את נקודת האל-חזור לפני ה-await של reopen. כך ה-BLoC חוסם
          // Cancel/Reset גם אם הפתיחה מחדש או ריענון ה-runtime נמשכים/נכשלים.
          try {
            onDbReplaced?.call();
          } catch (error, stackTrace) {
            // ההודעה למאזין היא best-effort אחרי השלמת ההחלפה.
            debugPrint(
              'Full DB replacement callback failed: $error\n$stackTrace',
            );
          }
        },
      );
      // פותחים את המסד לפני ההמתנה לניקוי, שעדיין מוגן בתור ובנעילות.
      await replacement.whenComplete(() => backupCleanup);
    });
  }

  Future<PatchApplyResult> _applyStepInQueue({
    required PatchApplier applier,
    required Future<void> Function() initializeSqliteTempDirectory,
    required String dbPath,
    required String patchPath,
    required PatchEdge step,
    required String runId,
    required int stepIndex,
    required int totalSteps,
    bool Function()? isCancelled,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
    void Function(String stage)? onStage,
    void Function(int done, int total)? onVerifyProgress,
    void Function(int rowsDone, int rowsTotal)? onApplyProgress,
  }) {
    return DatabaseLibraryProvider.operationQueue.enqueue(() async {
      await initializeSqliteTempDirectory();
      _throwIfCancelled(isCancelled);
      final report = LibraryUpdateLockReport(
        runId: runId,
        fromVersion: step.fromVersion,
        toVersion: step.toVersion,
        stepIndex: stepIndex,
        totalSteps: totalSteps,
        dbPath: dbPath,
      );
      final journalTimeout = lockPolicy.journalModeBusyTimeout;
      // WAL מאפשר לקוראים להמשיך לקרוא את ה-snapshot שלפני העדכון בזמן
      // שהאיזולייט כותב — בלי לסגור את חיבור ה-RO (שחסם פתיחת ספרים לדקות).
      // קריאה ארוכה חוסמת את ההמרה, ולכן סוגרים את הקוראים רק לרגע ההמרה.
      var walAttempt = await LibraryDbLocks.setJournalMode(
        dbPath,
        'WAL',
        journalTimeout,
      );
      report.walAttempts.add(walAttempt);
      final readersClosed = walAttempt.failure != null;
      if (readersClosed) {
        await SqliteDataProvider.instance.closeForExternalWrite();
        walAttempt = await LibraryDbLocks.setJournalMode(
          dbPath,
          'WAL',
          journalTimeout,
        );
        report.walAttempts.add(walAttempt);
      }
      final walFailure = walAttempt.failure;
      final concurrentReads = walFailure == null;
      if (walFailure != null) {
        // הקוראים נשארים סגורים למשך הכתיבה (המסלול הישן).
        _logJournalModeFailure(
          'WAL',
          walFailure,
          details: report.toDetails(applyStarted: false),
        );
      }
      SqliteDataProvider.instance.keepWalJournal = concurrentReads;
      if (concurrentReads && readersClosed) {
        try {
          await SqliteDataProvider.instance.reopenAfterExternalWrite();
        } catch (_) {
          SqliteDataProvider.instance.keepWalJournal = false;
          rethrow;
        }
      }
      Object? failure;
      LibraryUpdateDatabaseBusyException? busyFailure;
      var applyStarted = false;
      final applyTimer = Stopwatch()..start();
      try {
        // PatchApplier פותח transaction רגיל, שתופס נעילת כתיבה רק בכתיבה
        // הראשונה; לכן במסלול ללא WAL מוודאים מראש שאפשר לתפוס אותה.
        if (!concurrentReads) {
          await _requireWriteLock(dbPath, report, isCancelled);
        }
        _throwIfCancelled(isCancelled);
        // ללא גיבוי מלא: ה-apply עטוף ב-transaction יחיד של SQLite, אז קריסה
        // באמצע מתגלגלת אחורה אוטומטית — ה-DB תמיד נשאר תקין (מקור או יעד).
        applyStarted = true;
        await recovery.beginApply(
          dbPath: dbPath,
          fromVersion: step.fromVersion,
          toVersion: step.toVersion,
          timestamp: nowTimestamp(),
          createBackup: false,
        );
        final booksTouched = await _applyPatchInIsolate(
          applier: applier,
          dbPath: dbPath,
          patchPath: patchPath,
          manifest: step.manifest,
          verifyTotalBytesHint: verifyTotalBytesHint,
          verifyTableBytesHint: verifyTableBytesHint,
          onStage: (stage) {
            report.lastStage = stage;
            onStage?.call(stage);
          },
          onVerifyProgress: onVerifyProgress,
          onApplyProgress: onApplyProgress,
        );
        DbReadWorker.clearBookCacheIfRunning();
        recovery.finishSuccess(dbPath);
        return booksTouched;
      } catch (error, stackTrace) {
        failure = error;
        report.applyElapsedMs = applyTimer.elapsedMilliseconds;
        if (applyStarted) {
          report.rollbackResult = await _rollbackQuietly(dbPath);
        }
        if (error is sqlite3.SqliteException && error.resultCode == 8) {
          throw LibraryUpdateReadOnlyException(p.dirname(dbPath));
        }
        final sqliteError = sqliteBusyCause(error);
        busyFailure = switch (error) {
          LibraryUpdateDatabaseBusyException() => error,
          _ when sqliteError != null => LibraryUpdateDatabaseBusyException(
            stage: 'apply',
            primaryCode: sqliteError.resultCode,
            extendedCode: sqliteError.extendedResultCode,
            cause: sqliteError,
          ),
          _ => null,
        };
        final busy = busyFailure;
        if (busy == null) rethrow;
        await _collectBusyDiagnostics(dbPath, patchPath, busy, report);
        Error.throwWithStackTrace(busy, stackTrace);
      } finally {
        SqliteDataProvider.instance.keepWalJournal = false;
        Object? cleanupError;
        StackTrace? cleanupStack;
        try {
          if (concurrentReads) {
            // היציאה מ-WAL דורשת שאין חיבורים אחרים — סוגרים לרגע את ה-RO,
            // אחרת ההמרה נתקעת על מלוא ה-busy_timeout ונכשלת.
            try {
              // השער נשאר סגור גם בכישלון: שחרור הקוראים לפני המעבר ל-DELETE
              // היה פותח אותם מחדש ומכשיל את המעבר.
              await SqliteDataProvider.instance.closeForExternalWrite(
                releaseOnFailure: false,
              );
            } on DbReadWorkerNotReleased catch (error) {
              // העדכון כבר נשמר; worker תקוע רק מונע את החזרה ל-DELETE.
              _logJournalModeFailure('DELETE', error.message);
            }
            final revert = await LibraryDbLocks.setJournalMode(
              dbPath,
              'DELETE',
              journalTimeout,
            );
            if (revert.failure != null) {
              _logJournalModeFailure('DELETE', revert.failure!);
            }
          }
        } catch (error, stackTrace) {
          cleanupError = error;
          cleanupStack = stackTrace;
        }
        try {
          await SqliteDataProvider.instance.reopenAfterExternalWrite();
          report.reopenResult = 'ok';
        } catch (error, stackTrace) {
          report.reopenResult = 'failed: ${error.runtimeType}';
          cleanupError ??= error;
          cleanupStack ??= stackTrace;
        }
        final busy = busyFailure;
        if (busy != null) _logBusyFailure(busy, report);
        if (cleanupError != null) {
          // כשל ההחלה המקורי הוא הסיבה שהמשתמש צריך לראות; ניקוי שנכשל אחריו
          // נרשם בלבד.
          if (failure == null) {
            Error.throwWithStackTrace(cleanupError, cleanupStack!);
          }
          _logUpdateCleanupFailure(cleanupError);
        }
      }
    });
  }

  /// מוודא שאף חיבור אחר לא מחזיק את המסד, בניסיונות חוזרים מוגבלים. נכשל
  /// רק על SQLITE_BUSY: שגיאה אחרת (הרשאות, קובץ פגום) מתגלה ב-apply עצמו.
  Future<void> _requireWriteLock(
    String dbPath,
    LibraryUpdateLockReport report,
    bool Function()? isCancelled,
  ) async {
    final policy = lockPolicy;
    for (var attempt = 1; ; attempt++) {
      // עדיין לפני כל שינוי במסד, ולכן ביטול כאן בטוח.
      _throwIfCancelled(isCancelled);
      final timer = Stopwatch()..start();
      try {
        await LibraryDbLocks.acquireExclusiveWriteLock(
          dbPath,
          policy.writeLockBusyTimeout,
        );
        report.writeLockAttempts.add((
          acquired: true,
          code: null,
          extendedCode: null,
          elapsedMs: timer.elapsedMilliseconds,
        ));
        return;
      } on sqlite3.SqliteException catch (error, stackTrace) {
        _throwIfCancelled(isCancelled);
        report.writeLockAttempts.add((
          acquired: false,
          code: error.resultCode,
          extendedCode: error.extendedResultCode,
          elapsedMs: timer.elapsedMilliseconds,
        ));
        if (error.resultCode != sqliteBusyCode) return;
        if (attempt >= policy.writeLockAttempts) {
          Error.throwWithStackTrace(
            LibraryUpdateDatabaseBusyException(
              stage: 'write-lock',
              primaryCode: error.resultCode,
              extendedCode: error.extendedResultCode,
              cause: error,
            ),
            stackTrace,
          );
        }
      }
      await Future<void>.delayed(policy.writeLockRetryDelay);
    }
  }

  /// rollback שנכשל אינו מחליף את הכשל המקורי של ההחלה.
  Future<String> _rollbackQuietly(String dbPath) async {
    try {
      await recovery.rollback(dbPath);
      return 'ok';
    } catch (error) {
      _logUpdateCleanupFailure(error);
      return 'failed: ${error.runtimeType}';
    }
  }

  Future<void> _collectBusyDiagnostics(
    String dbPath,
    String patchPath,
    LibraryUpdateDatabaseBusyException busy,
    LibraryUpdateLockReport report,
  ) async {
    report.failureStage = busy.stage;
    try {
      report.afterFailureProbe = await LibraryDbLocks.probeAfterFailure(
        dbPath: dbPath,
        patchPath: patchPath,
      );
      report.dbVersionAfter = (await _readLocalVersion(
        versionReader,
        dbPath,
      )).dbVersion;
    } catch (_) {
      // האבחון הוא best-effort ואינו מחליף את שגיאת הנעילה.
    }
  }

  void _logBusyFailure(
    LibraryUpdateDatabaseBusyException busy,
    LibraryUpdateLockReport report,
  ) {
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update: database busy',
        error: describeSqliteError(busy.cause ?? busy),
        details: report.toDetails(),
      );
    } catch (_) {}
  }

  void _logUpdateCleanupFailure(Object error) {
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update: cleanup after failed apply',
        error: error,
      );
    } catch (_) {}
  }

  // ב-release אין debugPrint, ורק errors.txt יכול להסביר למה פתיחת ספרים
  // נחסמה בזמן העדכון (נסיגה לסגירת חיבור ה-RO).
  void _logJournalModeFailure(
    String mode,
    String reason, {
    Map<String, String?> details = const {},
  }) {
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update: journal_mode=$mode failed',
        error: reason,
        details: details,
      );
    } catch (_) {}
  }

  // מאזין לתת-שלבי ה-apply דרך ReceivePort ומעביר ל-onStage (רץ ב-main isolate).
  // ה-onStage עצמו אסור שייכנס ל-scope של ה-Isolate.run (ראה [_runApplyIsolate]).
  static Future<PatchApplyResult> _applyPatchInIsolate({
    required PatchApplier applier,
    required String dbPath,
    required String patchPath,
    required DeltaManifest manifest,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
    void Function(String stage)? onStage,
    void Function(int done, int total)? onVerifyProgress,
    void Function(int rowsDone, int rowsTotal)? onApplyProgress,
  }) async {
    final port = ReceivePort();
    final sub = port.listen((msg) {
      // String=שם תת-שלב (onStage); (int,int)=בתים באימות ה-hash;
      // ('apply',int,int)=שורות שהוחלו ב-upserts/deletes.
      if (msg is String) {
        onStage?.call(msg);
      } else if (msg is (int, int)) {
        onVerifyProgress?.call(msg.$1, msg.$2);
      } else if (msg is (String, int, int) && msg.$1 == _applyProgressTag) {
        onApplyProgress?.call(msg.$2, msg.$3);
      }
    });
    try {
      return await _runApplyIsolate(
        applier: applier,
        dbPath: dbPath,
        patchPath: patchPath,
        manifest: manifest,
        verifyTotalBytesHint: verifyTotalBytesHint,
        verifyTableBytesHint: verifyTableBytesHint,
        sendPort: port.sendPort,
      );
    } finally {
      await sub.cancel();
      port.close();
    }
  }

  // ה-Isolate.run מבודד כאן: closure לוכד את כל ה-scope של המתודה (גם פרמטרים
  // שאינם בשימוש), לכן המתודה מקבלת *רק* ערכים sendable. onStage/onProgress
  // נשארים ב-caller — אחרת הם גוררים את ה-bloc הלא-sendable ל-spawn.
  static Future<PatchApplyResult> _runApplyIsolate({
    required PatchApplier applier,
    required String dbPath,
    required String patchPath,
    required DeltaManifest manifest,
    required SendPort sendPort,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
  }) {
    return Isolate.run(
      () => applier.apply(
        dbPath: dbPath,
        patchPath: patchPath,
        manifest: manifest,
        verifyTotalBytesHint: verifyTotalBytesHint,
        verifyTableBytesHint: verifyTableBytesHint,
        // האימות החלקי הוא opt-in ב-updater: הריפוזיטורי משלים אותו במעבר
        // read-only על deferredTables אחרי ה-commit (ראו _verifyDeferredTables).
        enablePartialTableVerification: true,
        // verifyFromHash=false: verifyToHash אחרי ה-apply הוא הערובה האמיתית —
        // אם המקור שונה, ה-toHash ייכשל וה-transaction יתגלגל אחורה. הבדיקה
        // המקדימה רק כפילה קריאה של כל ה-DB (5.5GB) לחינם.
        verifyFromHash: false,
        // checkForeignKeys=false: התאמת ה-hash של הטבלאות שנגעו בהן ל-DB
        // הקנוני שוללת הפרות שה-patch יצר; הטבלאות האחרות נבדקות במעבר
        // deferred שאחרי ה-commit. כך נמנעת סריקת FK מלאה נוספת.
        checkForeignKeys: false,
        onStage: (stage) => sendPort.send(stage),
        onVerifyProgress: (done, total) => sendPort.send((done, total)),
        onApplyProgress: (rowsDone, rowsTotal) =>
            sendPort.send((_applyProgressTag, rowsDone, rowsTotal)),
      ),
    );
  }

  // כמו [_applyPatchInIsolate]: ה-callback נשאר ב-caller, ל-isolate נכנסים
  // ערכים sendable בלבד.
  static Future<List<String>> _verifyTablesInIsolateWithProgress({
    required PatchApplier applier,
    required String dbPath,
    required int schemaVersion,
    required Map<String, String> expected,
    required List<String> tables,
    Map<String, int>? tableBytesHint,
    void Function(int done, int total)? onVerifyProgress,
  }) async {
    final port = ReceivePort();
    final sub = port.listen((msg) {
      if (msg is (int, int)) onVerifyProgress?.call(msg.$1, msg.$2);
    });
    try {
      return await _runVerifyTablesIsolate(
        applier: applier,
        dbPath: dbPath,
        schemaVersion: schemaVersion,
        expected: expected,
        tables: tables,
        tableBytesHint: tableBytesHint,
        sendPort: port.sendPort,
      );
    } finally {
      await sub.cancel();
      port.close();
    }
  }

  static Future<List<String>> _runVerifyTablesIsolate({
    required PatchApplier applier,
    required String dbPath,
    required int schemaVersion,
    required Map<String, String> expected,
    required List<String> tables,
    required SendPort sendPort,
    Map<String, int>? tableBytesHint,
  }) {
    return Isolate.run(
      () => applier.verifyTableHashes(
        dbPath: dbPath,
        schemaVersion: schemaVersion,
        expected: expected,
        tables: tables,
        tableBytesHint: tableBytesHint,
        onProgress: (done, total) => sendPort.send((done, total)),
      ),
    );
  }

  /// מבדיל את הודעות התקדמות ה-apply מהודעות אימות ה-hash באותו SendPort.
  static const String _applyProgressTag = 'apply';

  // static מאותה סיבה כמו [_applyPatchInIsolate] — מונע לכידת `this`.
  static Future<void> _verifyFullDbInIsolate(
    String newDbPath,
    int? expectedVersion,
  ) {
    return Isolate.run(() => _verifyFullDb(newDbPath, expectedVersion));
  }

  void _deleteQuietly(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  static double? _fraction(int done, int total) =>
      total > 0 ? (done / total).clamp(0.0, 1.0) : null;

  static Future<int?> _readIntQuietly(File file) async {
    try {
      if (!await file.exists()) return null;
      final value = int.tryParse((await file.readAsString()).trim());
      return (value != null && value > 0) ? value : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeIntQuietly(File file, int value) async {
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString('$value');
    } catch (_) {}
  }

  static Future<Map<String, int>?> _readTableBytesQuietly(File file) async {
    try {
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      final result = <String, int>{};
      decoded.forEach((key, value) {
        if (key is String && value is int && value > 0) result[key] = value;
      });
      return result.isEmpty ? null : result;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeTableBytesQuietly(
    File file,
    Map<String, int> value,
  ) async {
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(value));
    } catch (_) {}
  }
}

import 'package:otzaria/search/seforim/seforim_backend.dart'
    show SeforimBackend;
import 'package:otzaria/core/download_network_policy.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/diagnostics/native_incident_context.dart';
import 'package:otzaria/core/directory_writability.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/migration/database/database_compaction.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria/utils/file/download_space.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/empty_library/services/archive_size_probe.dart';
import 'package:otzaria/empty_library/services/library_space_estimate.dart'
    show
        estimatedDatabaseExtractedSize,
        exceedsFat32FileLimit,
        fat32MaxFileBytes,
        isSameVolume,
        withSafetyMargin;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    hide StreamingPatchDownloader;

import 'library_chain_verification.dart';
import 'library_update_pipeline.dart';
import 'library_update_plans.dart';
import '../services/library_access_gate.dart';
import '../services/library_db_locks.dart';
import '../services/library_runtime_refresh_service.dart';
import '../services/library_update_timings.dart';
import '../services/streaming_patch_downloader.dart';
import '../services/update_sqlite_setup.dart';

export 'library_update_pipeline.dart' show LibraryUpdatePipeline;
export 'library_update_plans.dart';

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

  /// `true` מהרגע שהריצה סיימה לקרוא ממקורה (הכונן) ולא תקרא ממנו עוד.
  /// עדכון מהרשת אינו מדווח אותו לעולם.
  final bool sourceReleased;

  const LibraryUpdateProgress({
    required this.phase,
    this.stepIndex = 0,
    this.totalSteps = 0,
    this.bytesDownloaded,
    this.bytesTotal,
    this.stage,
    this.waitingForWifi = false,
    this.applyProgress,
    this.sourceReleased = false,
  });

  LibraryUpdateProgress copyWith({bool? sourceReleased}) =>
      LibraryUpdateProgress(
        phase: phase,
        stepIndex: stepIndex,
        totalSteps: totalSteps,
        bytesDownloaded: bytesDownloaded,
        bytesTotal: bytesTotal,
        stage: stage,
        waitingForWifi: waitingForWifi,
        applyProgress: applyProgress,
        sourceReleased: sourceReleased ?? this.sourceReleased,
      );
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

/// מחלץ DB מלא מפוצל ישירות מחלקיו, ובודק את גודל הארכיון ואת ה-sha256 שלו.
typedef FullDbPartsExtractor = Future<void> Function(
  List<String> archivePaths,
  String outputPath, {
  required int expectedSize,
  required String expectedSha256,
  required int maxOutputBytes,
  bool Function()? isCancelled,
  void Function(double progress)? onProgress,
});

/// כונן הספרייה אינו יכול להחזיק את המסד המחולץ בהורדה מלאה.
class LibraryUpdateFileSizeLimitException implements Exception {
  final String message;
  const LibraryUpdateFileSizeLimitException(this.message);

  @override
  String toString() => message;
}

/// אין מספיק מקום לעדכון הספרייה (הורדה מלאה או צעד דלתא).
class LibraryUpdateDiskSpaceException implements Exception {
  final String message;
  const LibraryUpdateDiskSpaceException(this.message);

  @override
  String toString() => message;
}

/// SQLite דיווח SQLITE_FULL בהחלה על כרך מוגבל בגודל קובץ.
class LibraryUpdateFat32SpaceException extends LibraryUpdateDiskSpaceException {
  final sqlite3.SqliteException cause;

  const LibraryUpdateFat32SpaceException(this.cause)
    : super(LibraryMessages.updateFat32SpaceError);

  @override
  String toString() => '$message (${describeSqliteError(cause)})';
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

  /// [steps] הוא מספר הצעדים שתוצאה אחת מכסה (מקטע טרנזקציה).
  LibraryDeltaApplyResult addStep(PatchApplyResult step, {int steps = 1}) =>
      LibraryDeltaApplyResult(
        changedBookIds: {...changedBookIds, ...step.booksTouched},
        requiresFullIndexRefresh:
            requiresFullIndexRefresh || step.hasChangesOutsideBooksTouched,
        appliedSteps: appliedSteps + steps,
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

  /// הצעדים שהוחלו לא אומתו ב-hash: האימות היחיד של השרשרת היה בצעד האחרון.
  final bool appliedStepsUnverified;

  const PartiallyAppliedLibraryDeltaException({
    required this.cause,
    required this.appliedResult,
    this.refreshError,
    this.appliedStepsUnverified = false,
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
  final LibraryUpdatePlans plans;
  final LocalDbVersionReader versionReader;
  final PatchDownloader downloader;
  final LibraryDbRecoveryService recovery;

  /// סימון `<db>.unverified`: תוכן ה-DB לא אומת ב-hash (שרשרת מאומתת-בסוף).
  final OfflineLibraryDbRecoveryService unverifiedMarker;
  final LibraryRuntimeRefreshService refreshService;
  final FullDbExtractor fullDbExtractor;
  final FullDbPartsExtractor fullDbPartsExtractor;
  final int maxFullDbBytes;

  /// סוגר את הספרייה בתהליך לפני החלפת קובץ המסד.
  final LibraryAccessGate accessGate;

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

  /// מדיניות הכנת ה-patches של הריצה; המקור קובע אותה, לא הריפוזיטורי.
  final LibraryUpdatePipeline pipeline;

  LibraryUpdateRepository({
    required this.plans,
    this.versionReader = const LocalDbVersionReader(),
    required this.downloader,
    this.recovery = const LibraryDbRecoveryService(),
    this.unverifiedMarker = const OfflineLibraryDbRecoveryService(),
    this.refreshService = const LibraryRuntimeRefreshService(),
    FullDbExtractor? fullDbExtractor,
    FullDbPartsExtractor? fullDbPartsExtractor,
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
    this.pipeline = LibraryUpdatePipeline.sequential,
  }) : isAndroid = isAndroid ?? Platform.isAndroid,
       fullDbSizeProbe = fullDbSizeProbe ?? probeReleaseDbSize,
       dbPathProvider = dbPathProvider ?? DatabaseConstants.getDatabasePath,
       dataRootProvider = dataRootProvider ?? AppPaths.getDataRootPath,
       nowTimestamp = nowTimestamp ?? (() => DateTime.now().toIso8601String()),
       fullDbExtractor = fullDbExtractor ?? _defaultFullDbExtractor,
       fullDbPartsExtractor =
           fullDbPartsExtractor ?? ZstdStreamExtractor.extractPartsToFile,
       accessGate = accessGate ?? LibraryAccessGate.instance,
       diskSpaceProvider = diskSpaceProvider ?? getDiskSpaceInfo,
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

  /// גודל ה-DB המחולץ מכותרת ה-zstd של הנכס, דרך [client] אם ניתן.
  static Future<int?> probeReleaseDbSize(
    ReleaseAsset asset, {
    http.Client? client,
  }) {
    final split = asset.split;
    final url = split != null && split.parts.isNotEmpty
        ? split.parts.first.downloadUrl
        : asset.downloadUrl;
    return probeZstdFrameContentSize(url, client: client);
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
    final plan = await plans.plan(
      local: local,
      localDbSizeBytes: await _fileSizeOrNull(dbPath),
      allowPrerelease: allowPrerelease,
    );
    if (plan.kind == LibraryUpdatePlanKind.none &&
        await File(unverifiedMarker.unverifiedMarkerPathFor(dbPath)).exists()) {
      return LibraryUpdatePlan.blocked(
        localVersion: plan.localVersion,
        targetVersion: plan.targetVersion,
        reason: LibraryMessages.libraryUpdateUnverifiedNoUpdate,
      );
    }
    return plan;
  }

  bool get _stagesCompressedCopy {
    final current = downloader;
    return current is! StreamingPatchDownloader || current.stagesCompressedCopy;
  }

  Future<T> _runDownload<T>(
    Future<T> Function() download, {
    required bool Function()? isCancelled,
    required void Function() onWaiting,
  }) {
    final current = downloader;
    if (current is StreamingPatchDownloader && !current.usesNetwork) {
      return download();
    }
    return DownloadNetworkPolicy.instance.runResumable<T>(
      download,
      checkCancelled: () => _throwIfCancelled(isCancelled),
      onWaiting: onWaiting,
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
  }) => _withTimings(
    (timings) => _withUpdateLocks(
      (dbPath, cacheDir) => _applyDeltaPlan(
        plan,
        dbPath: dbPath,
        cacheDir: cacheDir,
        timings: timings,
        progress: LibraryUpdateRunProgress(onProgress),
        isCancelled: isCancelled,
      ),
      isCancelled: isCancelled,
    ),
  );

  /// מריץ [body], ובמראה רושם בסופה את משכי השלבים גם בכשל או בביטול.
  Future<T> _withTimings<T>(
    Future<T> Function(LibraryUpdateTimings timings) body,
  ) async {
    final timings = LibraryUpdateTimings();
    var outcome = 'completed';
    try {
      return await body(timings);
    } on PatchDownloadCancelled {
      outcome = 'cancelled';
      rethrow;
    } catch (error) {
      outcome = 'failed: ${error.runtimeType}';
      rethrow;
    } finally {
      // errors.txt מצורף לדיווחי באגים, ולכן עדכון מהרשת אינו כותב אליו.
      if (pipeline == LibraryUpdatePipeline.overlapped) {
        timings.writeToLog(outcome);
      }
    }
  }

  Future<LibraryDeltaApplyResult> _applyDeltaPlan(
    LibraryUpdatePlan plan, {
    required String dbPath,
    required Directory cacheDir,
    required LibraryUpdateTimings timings,
    required LibraryUpdateRunProgress progress,
    bool Function()? isCancelled,
  }) async {
    if (_hasWindowsReadOnlyAttribute(dbPath)) {
      throw LibraryUpdateReadOnlyException(p.dirname(dbPath));
    }
    // סך-הבתים של ה-hash מהריצה הקודמת — total מדויק למד ההתקדמות (גודל
    // הקובץ הוא הערכת-יתר של ~25%). בריצה הראשונה נופלים לגודל הקובץ.
    final hintFile = File(p.join(cacheDir.path, 'verify_total_bytes.txt'));
    final verifyTotalHint = await _readIntQuietly(hintFile);

    // רמז בתים לכל טבלה — נדרש כשהמניפסט מאפשר אימות חלקי, שאז ה-total הוא
    // סכום הטבלאות המאומתות בלבד ולא גודל הקובץ.
    final tableBytesFile = File(
      p.join(cacheDir.path, 'verify_table_bytes.json'),
    );
    final verifyTableBytes = await _readTableBytesQuietly(tableBytesFile);

    final steps = plan.deltaSteps;
    timings.describe(
      'plan: ${plan.kind.name} ${plan.localVersion}->${plan.targetVersion}, '
      '${steps.length} steps, pipeline=${pipeline.name}, '
      'download=${plan.totalDownloadSize}B, '
      'extracted=${plan.deltaUncompressedBytes}B',
    );
    // שרשרת קודמת נקטעה לפני שאומתה: הצעד הראשון מאמת גם את מצב ההתחלה.
    final startsUnverified = await File(
      unverifiedMarker.unverifiedMarkerPathFor(dbPath),
    ).exists();
    final markerVersion = unverifiedMarker.unverifiedVersion(dbPath);
    final startState = startsUnverified
        ? 'unverified (marker v${markerVersion ?? '?'})'
        : 'trusted';
    timings.describe(
      'verification: ${pipeline.chainVerification.name}, '
      'start state: $startState',
    );
    // לפני בדיקת המקום: patch של תוכנית אחרת שנשאר בקאש תופס גיגה-בייטים
    // שבלעדיהם הבדיקה תיכשל, והניקוי שבסוף לא היה מגיע לעולם.
    await _deleteStalePatchFiles(cacheDir, steps);
    final dbInfo = await diskSpaceProvider(p.dirname(dbPath));
    // לפני הצעדים: אחריהם הכונן של עדכון בלי רשת עשוי להיות מנותק.
    final fullDb = plan.fullDbAsset;
    final freshDbBytes = fullDb == null ? null : await fullDbSizeProbe(fullDb);
    // מכינים את הנתיב כעת; מתקינים אותו רק אחרי השהיית חיבורי SQLite.
    final run = _DeltaRun(
      steps: steps,
      dbPath: dbPath,
      cacheDir: cacheDir,
      applier: await applierProvider(),
      maxDatabaseBytes: dbInfo.supportsLargeFiles ? null : fat32MaxFileBytes,
      timings: timings,
      progress: progress,
      isCancelled: isCancelled,
      verification: pipeline.chainVerification,
      startsUnverified: startsUnverified,
      hintFile: hintFile,
      tableBytesFile: tableBytesFile,
      verifyTotalHint: verifyTotalHint,
      verifyTableBytes: verifyTableBytes,
      freshDbBytes: freshDbBytes,
    );
    try {
      try {
        if (run.verification == LibraryChainVerification.perTransaction) {
          for (var start = 0; start < steps.length;) {
            final size = await _chunkSizeForDiskSpace(run, start);
            await _runChunk(run, start, start + size);
            start += size;
          }
        } else {
          for (var i = 0; i < steps.length; i++) {
            await _runStep(run, i);
          }
        }
      } finally {
        // כל יציאה מהלולאה עוצרת את ההבאה שברקע וממתינה לה, כדי שלא תמשיך
        // לכתוב לקאש אחרי שהריצה חזרה.
        final dropped = await run.pending?.patch.discard(_deleteQuietlyAsync);
        if (dropped != null && StagedPatch.isWorthLogging(dropped)) {
          timings.describe(
            'prefetched patch dropped with its error: ${dropped.runtimeType}',
          );
        }
      }
    } catch (error, stackTrace) {
      if (!run.result.hasDatabaseChanges) rethrow;
      await _failAfterAppliedSteps(run, error, stackTrace);
    }
    return _finishRun(run);
  }

  /// מקטע של הצעדים [start] עד [end]: מביא את כל ה-patches שלו לקאש, ואז מחיל
  /// אותם בטרנזקציה אחת. כשל או ביטול לפני ההחלה משאירים את מה שהובא.
  Future<void> _runChunk(_DeltaRun run, int start, int end) async {
    final patchPaths = <String>[];
    for (var i = start; i < end; i++) {
      _throwIfCancelled(run.isCancelled);
      patchPaths.add(
        await run.timings.measure(
          'step ${i + 1}/${run.steps.length} fetch',
          () => _stageStepPatch(
            cacheDir: run.cacheDir,
            dbPath: run.dbPath,
            step: run.steps[i],
            report: _stepReport(run, i),
            isCancelled: run.isCancelled,
          ),
        ),
      );
    }
    _throwIfCancelled(run.isCancelled);
    var keepPatches = false;
    try {
      await _applyChunk(run, start, patchPaths);
    } on LibraryUpdateDatabaseBusyException {
      // הנעילה זמנית; הניסיון הבא משתמש ב-patches בלי הורדה מחדש.
      keepPatches = true;
      rethrow;
    } finally {
      if (!keepPatches) {
        for (final path in patchPaths) {
          await _deleteQuietlyAsync(path);
        }
      }
    }
  }

  LibraryUpdateStepProgress _stepReport(_DeltaRun run, int i) =>
      LibraryUpdateStepProgress(
        sink: run.progress.call,
        stepIndex: i,
        totalSteps: run.steps.length,
      );

  /// כמה צעדים מ-[start] נכנסים במקטע אחד לפי המקום הפנוי, לפחות אחד. צעד בודד
  /// נבדק אחר כך כרגיל, ולכן מקום שמספיק לעדכון צעד-אחר-צעד אינו נכשל כאן.
  Future<int> _chunkSizeForDiskSpace(_DeltaRun run, int start) async {
    final maxSize = math.min(
      kMaxPatchesPerTransaction,
      run.steps.length - start,
    );
    if (maxSize <= 1) return 1;
    final dbDir = p.dirname(run.dbPath);
    final cacheInfo = await diskSpaceProvider(run.cacheDir.path);
    final dbInfo = await diskSpaceProvider(dbDir);
    final sameVolume = isSameVolume(
      run.cacheDir.path,
      cacheInfo,
      dbDir,
      dbInfo,
      isAndroid: isAndroid,
    );
    bool fits(DiskSpaceInfo info, int needed) =>
        info.freeBytes < 0 || info.freeBytes >= needed;
    for (var size = maxSize; size > 1; size--) {
      final files = [
        for (var i = start; i < start + size; i++)
          run.steps[i].manifest.patchFiles.first,
      ];
      final extracted = files.fold<int>(
        0,
        (sum, f) => sum + f.uncompressedSize,
      );
      final compressed = _stagesCompressedCopy
          ? files.map((f) => f.size).reduce(math.max)
          : 0;
      // כל ה-patches חולצו יחד בקאש, וכל דף שהם נוגעים בו נכתב ל-WAL פעם אחת.
      final cacheNeeded = extracted + compressed;
      final ok = sameVolume
          ? fits(cacheInfo, cacheNeeded + extracted)
          : fits(cacheInfo, cacheNeeded) && fits(dbInfo, extracted);
      if (ok) return size;
    }
    return 1;
  }

  /// מחיל את ה-patches של המקטע שמתחיל ב-[start] בטרנזקציה אחת.
  Future<void> _applyChunk(
    _DeltaRun run,
    int start,
    List<String> patchPaths,
  ) async {
    final chunk = run.steps.sublist(start, start + patchPaths.length);
    final verification = stepVerification(
      mode: run.verification,
      manifest: chunk.last.manifest,
      isFirst: start == 0,
      isLast: true,
      startsUnverified: run.startsUnverified,
    );
    var report = _stepReport(run, start);
    report(LibraryUpdatePhase.applying);
    String? currentStage;
    final label = chunk.length == 1
        ? 'step ${start + 1}/${run.steps.length}'
        : 'steps ${start + 1}-${start + chunk.length}/${run.steps.length}';
    final stageClock = run.timings.stageClock('$label apply');
    final applyTimer = Stopwatch()..start();
    final PatchApplyResult chunkResult;
    try {
      chunkResult = await _applyStepInQueue(
        applier: run.applier,
        maxDatabaseBytes: run.maxDatabaseBytes,
        initializeSqliteTempDirectory: () async {
          if (run.sqliteTempDirectoryInitialized) return;
          await sqliteTempDirectoryInitializer();
          run.sqliteTempDirectoryInitialized = true;
        },
        dbPath: run.dbPath,
        patches: [
          for (var i = 0; i < chunk.length; i++)
            (patchPath: patchPaths[i], manifest: chunk[i].manifest),
        ],
        fromVersion: chunk.first.fromVersion,
        toVersion: chunk.last.toVersion,
        verification: verification,
        runId: run.runId,
        stepIndex: start,
        totalSteps: run.steps.length,
        timings: run.timings,
        isCancelled: run.isCancelled,
        verifyTotalBytesHint: run.verifyTotalHint,
        verifyTableBytesHint: run.verifyTableBytes,
        onStepStart: (i) {
          report = _stepReport(run, start + i);
          report(LibraryUpdatePhase.applying, stage: currentStage);
        },
        onStage: (stage) {
          currentStage = stage;
          stageClock.enter(stage);
          report(LibraryUpdatePhase.applying, stage: stage);
        },
        onApplyProgress: (rowsDone, rowsTotal) => report(
          LibraryUpdatePhase.applying,
          stage: currentStage,
          applyProgress: _fraction(rowsDone, rowsTotal),
        ),
        onVerifyProgress: (done, total) {
          run.lastVerifyDone = done;
          report(
            LibraryUpdatePhase.applying,
            stage: currentStage ?? 'verifyToHash',
            applyProgress: _fraction(done, total),
          );
        },
      );
    } finally {
      stageClock.close();
      run.timings.record('$label apply (total)', applyTimer.elapsed);
    }
    await _recordAppliedStep(
      run,
      chunk.last,
      chunkResult,
      steps: chunk.length,
    );
  }

  /// צעד אחד: קבלת ה-patch, החלתו, וניקויו (נשמר רק כשהמסד היה נעול).
  Future<void> _runStep(_DeltaRun run, int i) async {
    final prefetched = run.pending;
    run.pending = null;
    final report =
        prefetched?.progress ??
        LibraryUpdateStepProgress(
          sink: run.progress.call,
          stepIndex: i,
          totalSteps: run.steps.length,
        );
    final patchPath = await _takeStepPatch(run, i, prefetched?.patch, report);
    var keepPatch = false;
    try {
      await _applyStep(run, i, patchPath, report);
    } on LibraryUpdateDatabaseBusyException {
      // ה-patch אומת, והנעילה זמנית; הניסיון הבא משתמש בו בלי הורדה מחדש.
      keepPatch = true;
      rethrow;
    } finally {
      // מנקה גם בכשל apply, לא רק בהצלחה.
      if (!keepPatch) await _deleteQuietlyAsync(patchPath);
    }
  }

  /// ה-patch של צעד [i]: זה שהובא מראש ([prefetched]), או הבאה רגילה.
  Future<String> _takeStepPatch(
    _DeltaRun run,
    int i,
    StagedPatch? prefetched,
    LibraryUpdateStepProgress report,
  ) async {
    final label = 'step ${i + 1}/${run.steps.length}';
    final step = run.steps[i];
    String? staged;
    if (prefetched != null) {
      // מכאן ההתקדמות של ההבאה מוצגת, והצעד הקודם כבר הסתיים.
      report.muted = false;
      report(LibraryUpdatePhase.downloading);
      final waited = Stopwatch()..start();
      try {
        staged = await prefetched.take();
      } finally {
        run.timings.record('$label waited for prefetch', waited.elapsed);
      }
      if (staged != null) {
        try {
          // ה-patch כבר תופס את מקומו, וההחלה מוסיפה את ה-WAL שלה.
          await _ensureDiskSpaceForDeltaStep(
            cacheDir: run.cacheDir,
            patchFile: step.manifest.patchFiles.first,
            dbDir: p.dirname(run.dbPath),
            reusableExtracted: true,
          );
        } catch (_) {
          await _deleteQuietlyAsync(staged);
          rethrow;
        }
      }
    }
    return staged ??
        await run.timings.measure(
          '$label fetch',
          () => _stageStepPatch(
            cacheDir: run.cacheDir,
            dbPath: run.dbPath,
            step: step,
            report: report,
            isCancelled: run.isCancelled,
          ),
        );
  }

  /// מחיל את [patchPath] של צעד [i], ותוך כדי כך מתחיל להביא את הבא.
  Future<void> _applyStep(
    _DeltaRun run,
    int i,
    String patchPath,
    LibraryUpdateStepProgress report,
  ) async {
    final step = run.steps[i];
    final label = 'step ${i + 1}/${run.steps.length}';
    final overlapped = pipeline == LibraryUpdatePipeline.overlapped;
    final verification = run.verificationFor(i);
    // צעד שאינו מאמת לא מדווח בתים, ואסור שישאיר את הספירה של קודמו.
    if (run.verification == LibraryChainVerification.onceOnLastStep) {
      run.lastVerifyDone = 0;
    }
    // ביטול בדיוק אחרי החילוץ ולפני ההחלה — עוצרים לפני שנוגעים ב-DB.
    _throwIfCancelled(run.isCancelled);
    report(LibraryUpdatePhase.applying);
    if (_shouldPrefetch(run.steps, i)) {
      run.pending = _prefetchStep(
        steps: run.steps,
        index: i + 1,
        cacheDir: run.cacheDir,
        dbPath: run.dbPath,
        timings: run.timings,
        progress: run.progress,
        isCancelled: run.isCancelled,
      );
    } else if (overlapped && i == run.steps.length - 1) {
      // הצעדים הקודמים הוחלו וה-patch האחרון חולץ במלואו: הכונן אינו נקרא עוד.
      run.progress.releaseSource();
    }
    // מד השורות מדווח בלי שם שלב; ה-onStage האחרון הוא השלב שבו הוא נמדד
    // ('upserts' או 'deletes'), וה-BLoC גוזר ממנו את ההודעה.
    String? currentStage;
    final stageClock = run.timings.stageClock('$label apply');
    final applyTimer = Stopwatch()..start();
    final PatchApplyResult stepResult;
    try {
      stepResult = await _applyStepInQueue(
        applier: run.applier,
        maxDatabaseBytes: run.maxDatabaseBytes,
        initializeSqliteTempDirectory: () async {
          if (run.sqliteTempDirectoryInitialized) return;
          await sqliteTempDirectoryInitializer();
          run.sqliteTempDirectoryInitialized = true;
        },
        dbPath: run.dbPath,
        patches: [(patchPath: patchPath, manifest: step.manifest)],
        fromVersion: step.fromVersion,
        toVersion: step.toVersion,
        verification: verification,
        runId: run.runId,
        stepIndex: i,
        totalSteps: run.steps.length,
        timings: run.timings,
        isCancelled: run.isCancelled,
        verifyTotalBytesHint: run.verifyTotalHint,
        verifyTableBytesHint: run.verifyTableBytes,
        onStage: (stage) {
          currentStage = stage;
          stageClock.enter(stage);
          report(LibraryUpdatePhase.applying, stage: stage);
        },
        onApplyProgress: (rowsDone, rowsTotal) => report(
          LibraryUpdatePhase.applying,
          stage: currentStage,
          applyProgress: _fraction(rowsDone, rowsTotal),
        ),
        onVerifyProgress: (done, total) {
          run.lastVerifyDone = done;
          report(
            LibraryUpdatePhase.applying,
            stage: currentStage ?? 'verifyToHash',
            applyProgress: _fraction(done, total),
          );
        },
      );
    } finally {
      stageClock.close();
      run.timings.record('$label apply (total)', applyTimer.elapsed);
    }
    if (verification.toHash &&
        run.verification == LibraryChainVerification.onceOnLastStep) {
      run.timings.describe('verify (last step, full)');
    }
    await _recordAppliedStep(run, step, stepResult);
  }

  Future<void> _recordAppliedStep(
    _DeltaRun run,
    PatchEdge step,
    PatchApplyResult stepResult, {
    int steps = 1,
  }) async {
    run.result = run.result.addStep(stepResult, steps: steps);
    final deferred = stepResult.deferredTables.toSet();
    if (run.verification == LibraryChainVerification.perTransaction) {
      run.lastAppliedManifest = step.manifest;
      final previousDeferred = run.deferredIntersection;
      run.deferredIntersection = previousDeferred == null
          ? deferred
          : previousDeferred.intersection(deferred);
    }
    if (stepResult.verifyTableBytes.isNotEmpty) {
      final mergedTableBytes = {
        ...?run.verifyTableBytes,
        ...stepResult.verifyTableBytes,
      };
      run.verifyTableBytes = mergedTableBytes;
      await _writeTableBytesQuietly(run.tableBytesFile, mergedTableBytes);
    }
    // באימות מלא הדיווח האחרון הוא ה-total המדויק לריצה הבאה.
    if (run.lastVerifyDone > 0 && deferred.isEmpty) {
      run.verifyTotalHint = run.lastVerifyDone;
      await _writeIntQuietly(run.hintFile, run.lastVerifyDone);
    }
  }

  /// צעד נכשל אחרי שצעדים קודמים כבר נכתבו: מרענן ומדווח עליהם. תמיד זורק.
  Future<Never> _failAfterAppliedSteps(
    _DeltaRun run,
    Object error,
    StackTrace stackTrace,
  ) async {
    // הצעדים שכבר הושלמו נשארים ב-DB גם אם צעד מאוחר נכשל. מרעננים את
    // ה-runtime לפני שמחזירים שליטה ל-BLoC, ושומרים את פרטי השינוי כדי
    // שסירוב ל-fallback לא ישאיר קטלוג ואינדקס ישנים.
    run.progress(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
    );
    Object? refreshError;
    try {
      await run.timings.measure(
        'refresh',
        () => refreshService.refreshAfterDbUpdate(),
      );
    } catch (failure) {
      // אסור שכשל ריענון יסתיר את העובדה שכבר נכתבו צעדים או את סיבת
      // הכשל המקורית; ה-BLoC עדיין יוכל להציע fallback ולרענן אחרי ההחלטה.
      refreshError = failure;
    }
    final drifted = await _verifyRunDeferredTables(run);
    _throwIfContentDrifted(drifted, run.result);
    Error.throwWithStackTrace(
      PartiallyAppliedLibraryDeltaException(
        cause: error,
        appliedResult: run.result,
        refreshError: refreshError,
        appliedStepsUnverified:
            run.verification == LibraryChainVerification.onceOnLastStep,
      ),
      stackTrace,
    );
  }

  Future<LibraryDeltaApplyResult> _finishRun(_DeltaRun run) async {
    run.progress(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
    );
    try {
      await run.timings.measure(
        'refresh',
        () => refreshService.refreshAfterDbUpdate(),
      );
    } catch (error, stackTrace) {
      if (!run.result.hasDatabaseChanges) rethrow;
      Error.throwWithStackTrace(
        PartiallyAppliedLibraryDeltaException(
          cause: error,
          appliedResult: run.result,
          refreshError: error,
        ),
        stackTrace,
      );
    }

    // אחרי שחיבור ה-RO נפתח מחדש והריענון הסתיים — מעבר קריאה
    // בלבד, בלי תור פעולות, כך שניתן להמשיך לקרוא בזמן הבדיקה.
    final drifted = await _verifyRunDeferredTables(run);
    _throwIfContentDrifted(drifted, run.result);
    if (run.result.hasDatabaseChanges) await _compactIfSwollen(run);

    run.progress(const LibraryUpdateProgress(phase: LibraryUpdatePhase.done));
    return run.result;
  }

  /// מחליף ספרייה מנופחת בעותק צפוף; הקוראים נסגרים רק להחלפה.
  /// כשל אינו מכשיל עדכון שכבר נשמר, ועותק שנקטע נמחק בעלייה הבאה.
  Future<void> _compactIfSwollen(_DeltaRun run) async {
    final fresh = run.freshDbBytes;
    if (fresh == null) return;
    final dbPath = run.dbPath;
    final before = await File(dbPath).stat();
    // העתקת הקובץ כולו משתלמת רק כשהבזבוז ניכר.
    if (before.size < fresh * 1.08) return;
    // rename על קישור היה מחליף אותו בקובץ נפרד.
    if (await FileSystemEntity.isLink(dbPath)) return;
    final space = await diskSpaceProvider(p.dirname(dbPath));
    if (space.freeBytes < withSafetyMargin(fresh)) return;

    run.progress(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'compact',
      ),
    );
    final copyPath = '$dbPath.new';
    await run.timings.measure(
      'compact',
      () => DatabaseLibraryProvider.operationQueue.enqueue(() async {
        try {
          // תוכנה אחרת שמחזיקה את הקובץ תכשיל את ההחלפה; בודקים לפני ההעתקה.
          await accessGate.runExclusive<void>(
            dbPath: dbPath,
            body: (_) async {},
          );
          final changeCounter = await _databaseChangeCounter(dbPath);
          await _deleteQuietlyAsync(copyPath);
          await writeCompactLibraryCopy(dbPath, copyPath);
          await accessGate.runExclusive<void>(
            dbPath: dbPath,
            body: (scope) async {
              // תוכנה אחרת כתבה בזמן ההעתקה, או שנשאר יומן של הקובץ הישן.
              final now = await File(dbPath).stat();
              if (now.modified != before.modified ||
                  now.size != before.size ||
                  await _databaseChangeCounter(dbPath) != changeCounter ||
                  await File('$dbPath-wal').exists() ||
                  await File('$dbPath-journal').exists()) {
                return;
              }
              File(copyPath).renameSync(dbPath);
              scope.markDbReplaced();
            },
          );
        } catch (error, stackTrace) {
          // כשהדיסק התמלא, בלי זה לא נשאר מקום גם לרישום השגיאה.
          await _deleteQuietlyAsync(copyPath);
          ErrorLogFile.appendInBackground(
            title: 'Library Update: compaction skipped',
            error: error,
            stackTrace: stackTrace,
          );
        } finally {
          await _deleteQuietlyAsync(copyPath);
        }
      }),
    );
  }

  // SQLite מגדיל את המונה גם כשכתיבה אינה משנה גודל או חותמת זמן בדיסק.
  static Future<int> _databaseChangeCounter(String path) async {
    final file = await File(path).open();
    try {
      await file.setPosition(24);
      final bytes = await file.read(4);
      return bytes.buffer
          .asByteData(bytes.offsetInBytes, bytes.length)
          .getUint32(0);
    } finally {
      await file.close();
    }
  }

  Future<List<String>> _verifyRunDeferredTables(_DeltaRun run) =>
      _verifyDeferredTables(
        applier: run.applier,
        dbPath: run.dbPath,
        manifest: run.lastAppliedManifest,
        deferred: run.deferredIntersection,
        tableBytesHint: run.verifyTableBytes,
        timings: run.timings,
        onProgress: run.progress.call,
      );

  /// מביא ומחלץ את ה-patch של [step] לקאש. עם [besideApplying] ללא מקום לשני
  /// ה-patches זורק [LibraryUpdateDiskSpaceException].
  Future<String> _stageStepPatch({
    required Directory cacheDir,
    required String dbPath,
    required PatchEdge step,
    required LibraryUpdateStepProgress report,
    PatchFileEntry? besideApplying,
    bool Function()? isCancelled,
  }) async {
    final patchFile = step.manifest.patchFiles.first;
    final url = step.patchFileUrls[patchFile.file];
    if (url == null) {
      throw StateError('חסר URL להורדת ${patchFile.file}');
    }
    void reportVerify(int done, int total) => report(
      LibraryUpdatePhase.verifying,
      applyProgress: _fraction(done, total),
    );

    final reusablePatchPath = downloader is StreamingPatchDownloader
        ? await (downloader as StreamingPatchDownloader).findReusableExtracted(
            patchFile: patchFile,
            destDir: cacheDir,
            isCancelled: isCancelled,
            onVerifyProgress: reportVerify,
          )
        : null;

    // נבדק לכל patch לפי המקום הפנוי באותו רגע; גודל המקטע כבר נבחר לפי המקום.
    await _ensureDiskSpaceForDeltaStep(
      cacheDir: cacheDir,
      patchFile: patchFile,
      dbDir: p.dirname(dbPath),
      reusableExtracted: reusablePatchPath != null,
      besideApplying: besideApplying,
    );

    report(LibraryUpdatePhase.downloading);
    return reusablePatchPath ??
        await _runDownload<String>(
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
          isCancelled: isCancelled,
          onWaiting: () =>
              report(LibraryUpdatePhase.downloading, waitingForWifi: true),
        );
  }

  /// האם ה-patch של הצעד שאחרי [index] מובא בזמן שהצעד [index] מוחל.
  bool _shouldPrefetch(List<PatchEdge> steps, int index) {
    if (pipeline != LibraryUpdatePipeline.overlapped) return false;
    if (index + 1 >= steps.length) return false;
    final current = steps[index].manifest.patchFiles.first;
    final next = steps[index + 1].manifest.patchFiles.first;
    // שני צעדים על אותו קובץ מחולץ היו דורסים זה את זה.
    return extractedPatchFileName(current.file) !=
        extractedPatchFileName(next.file);
  }

  /// מתחיל להביא את הצעד [index] ברקע. ההתקדמות שלו מושתקת עד שהצעד מגיע,
  /// ואי-הוכחת מקום לשני ה-patches מבטלת את ההבאה (הצעד יובא אז כרגיל).
  ({StagedPatch patch, LibraryUpdateStepProgress progress}) _prefetchStep({
    required List<PatchEdge> steps,
    required int index,
    required Directory cacheDir,
    required String dbPath,
    required LibraryUpdateTimings timings,
    required LibraryUpdateRunProgress progress,
    bool Function()? isCancelled,
  }) {
    final label = 'step ${index + 1}/${steps.length}';
    final stepProgress = LibraryUpdateStepProgress(
      sink: progress.call,
      stepIndex: index,
      totalSteps: steps.length,
      muted: true,
    );
    final applying = steps[index - 1].manifest.patchFiles.first;
    final patch = StagedPatch((staged) async {
      final timer = Stopwatch()..start();
      try {
        final path = await _stageStepPatch(
          cacheDir: cacheDir,
          dbPath: dbPath,
          step: steps[index],
          report: stepProgress,
          besideApplying: applying,
          isCancelled: () => staged.aborted || (isCancelled?.call() ?? false),
        );
        timings.record('$label prefetch (copy+extract)', timer.elapsed);
        return path;
      } on LibraryUpdateDiskSpaceException {
        timings.describe('$label prefetch skipped: space for two not proven');
        return null;
      }
    });
    return (patch: patch, progress: stepProgress);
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
    required LibraryUpdateTimings timings,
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
      return await timings.measure(
        'deferred verification',
        () => _verifyTablesInIsolateWithProgress(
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

  /// זורק [LibraryUpdateDiskSpaceException] אם אין מקום ל-patch של הצעד.
  /// [besideApplying]: הבאה בצד החלה — כולל ה-WAL שלה, ומקום לא ידוע אינו הוכחה.
  Future<void> _ensureDiskSpaceForDeltaStep({
    required Directory cacheDir,
    required PatchFileEntry patchFile,
    required String dbDir,
    required bool reusableExtracted,
    PatchFileEntry? besideApplying,
  }) async {
    await cacheDir.create(recursive: true);
    int cacheNeeded = 0;
    if (!reusableExtracted) {
      final partial = File(p.join(cacheDir.path, patchFile.file));
      final resumed = await _resumablePatchBytes(partial, patchFile);
      final compressed = _stagesCompressedCopy
          ? (patchFile.size - resumed).clamp(0, patchFile.size)
          : 0;
      cacheNeeded = compressed + patchFile.uncompressedSize;
    }
    // כל דף שה-patch נוגע בו נכתב ל-WAL פעם אחת — נפח ה-patch הוא האומדן.
    final walNeeded = besideApplying == null ? patchFile.uncompressedSize : 0;
    // בלי גודל ה-DB: beginApply עם createBackup:false הוא rename ולא העתקה.
    final runningWal = besideApplying?.uncompressedSize ?? 0;

    final cacheInfo = await diskSpaceProvider(cacheDir.path);
    final dbInfo = await diskSpaceProvider(dbDir);
    String gb(int bytes) => (bytes / (1 << 30)).toStringAsFixed(1);
    if (besideApplying != null &&
        (cacheInfo.freeBytes < 0 || dbInfo.freeBytes < 0)) {
      throw const LibraryUpdateDiskSpaceException(
        LibraryMessages.libraryPrefetchSpaceUnknown,
      );
    }

    final sameVolume = isSameVolume(
      cacheDir.path,
      cacheInfo,
      dbDir,
      dbInfo,
      isAndroid: isAndroid,
    );
    if (sameVolume) {
      final needed = cacheNeeded + walNeeded + runningWal;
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
  }) => _withTimings(
    (timings) => _withUpdateLocks(
      (dbPath, cacheDir) => _applyFullDownload(
        plan,
        dbPath: dbPath,
        cacheDir: cacheDir,
        timings: timings,
        progress: LibraryUpdateRunProgress(onProgress),
        onDbReplaced: onDbReplaced,
        isCancelled: isCancelled,
      ),
      isCancelled: isCancelled,
    ),
  );

  Future<T> _withUpdateLocks<T>(
    Future<T> Function(String dbPath, Directory cacheDir) action, {
    bool Function()? isCancelled,
  }) => NativeIncidentContext.track(IncidentActivity.libraryUpdate, () async {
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
          // the index's cross-program update lock (Kitvei HaKodesh shares
          // the index): one updater at a time.
          final lock = await SeforimBackend.takeUpdateLock();
          try {
            return await action(dbPath, cacheDir);
          } finally {
            lock?.release();
          }
        },
      ),
    );
  });

  Future<void> _applyFullDownload(
    LibraryUpdatePlan plan, {
    required String dbPath,
    required Directory cacheDir,
    required LibraryUpdateTimings timings,
    required LibraryUpdateRunProgress progress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    final asset = plan.fullDbAsset;
    if (asset == null) {
      throw StateError('אין DB מלא בתוכנית');
    }
    timings.describe(
      'plan: ${plan.kind.name} ${plan.localVersion}->${plan.targetVersion}, '
      'pipeline=${pipeline.name}, archive=${asset.size}B, '
      'followUpDelta=${plan.followUpDelta != null}',
    );
    await _deleteStalePatchFiles(cacheDir, const []);
    final archivePath = p.join(cacheDir.path, 'seforim.db.zst');
    final sidecarPath = PatchDownloader.resumeSidecarPath(archivePath);
    // מחולץ ליד ה-DB (אותו filesystem) כדי שה-rename יהיה אטומי.
    final newDbPath = '$dbPath.new';
    final resumeToken = _fullDbResumeToken(asset);
    final split = asset.split;
    // ארכיון מפוצל: החלקים המאומתים נקראים ישירות בחילוץ, בלי עותק מחובר.
    List<String>? parts;
    Future<void> discardDownload() => split != null
        ? PatchDownloader.invalidateSplitParts(archivePath)
        : _deleteDownloadStateQuietly(archivePath, sidecarPath);
    final frameSize = await fullDbSizeProbe(asset);
    _throwIfCancelled(isCancelled);
    final extractedDbSize = withSafetyMargin(
      estimatedDatabaseExtractedSize(asset.size, firstFrameSize: frameSize),
    );
    await ensureDiskSpaceForFullDownload(
      archivePath: archivePath,
      extractedDbSize: extractedDbSize,
      firstFrameSize: frameSize,
      archiveSpace: await additionalDownloadSpace(
        downloader: downloader,
        destPath: archivePath,
        identity: resumeToken,
        size: asset.size,
        url: asset.downloadUrl,
        sha256: switch (asset.digest) {
          final digest? when digest.startsWith('sha256:') => digest.substring(
            'sha256:'.length,
          ),
          _ => null,
        },
        split: asset.split,
      ),
      dbDir: p.dirname(dbPath),
    );

    try {
      progress(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.downloading),
      );
      await timings.measure(
        'archive download',
        () => _runDownload<void>(
          () async {
            void onProgress(int downloaded, int? total) => progress(
              LibraryUpdateProgress(
                phase: LibraryUpdatePhase.downloading,
                bytesDownloaded: downloaded,
                bytesTotal: total,
              ),
            );
            if (split != null) {
              parts = await downloader.downloadSplitParts(
                split: split,
                destPath: archivePath,
                resumeToken: resumeToken,
                isCancelled: isCancelled,
                onProgress: onProgress,
              );
              return;
            }
            await downloader.downloadReleaseAssetToFile(
              asset: asset,
              destPath: archivePath,
              // קושר את הקובץ החלקי ל-release — מונע resume על ארכיון מגרסה אחרת.
              resumeToken: resumeToken,
              isCancelled: isCancelled,
              onProgress: onProgress,
            );
          },
          isCancelled: isCancelled,
          onWaiting: () => progress(
            const LibraryUpdateProgress(
              phase: LibraryUpdatePhase.downloading,
              waitingForWifi: true,
            ),
          ),
        ),
      );
      _throwIfCancelled(isCancelled);
      // התוכנית עם followUpDelta ממשיכה לקרוא patches מהמקור.
      if (pipeline == LibraryUpdatePipeline.overlapped &&
          plan.followUpDelta == null) {
        progress.releaseSource();
      }

      progress(const LibraryUpdateProgress(phase: LibraryUpdatePhase.applying));
      await _deleteDbWithSidecarsQuietlyAsync(newDbPath);
      try {
        void onApply(double fraction) => progress(
          LibraryUpdateProgress(
            phase: LibraryUpdatePhase.applying,
            applyProgress: fraction,
          ),
        );
        final sources = parts;
        await timings.measure(
          'extract',
          () => split != null && sources != null
              ? fullDbPartsExtractor(
                  sources,
                  newDbPath,
                  expectedSize: split.size,
                  expectedSha256: split.sha256,
                  maxOutputBytes: maxFullDbBytes,
                  isCancelled: isCancelled,
                  onProgress: onApply,
                )
              : fullDbExtractor(
                  archivePath,
                  newDbPath,
                  maxOutputBytes: maxFullDbBytes,
                  isCancelled: isCancelled,
                  onProgress: onApply,
                ),
        );
      } on Exception catch (e) {
        // רק קלט פגום מחייב הורדה מחדש; ביטול וכשל דיסק משמרים את הארכיון.
        // בארכיון מפוצל גם גודל/sha256 של השלם נבדקים כאן: בתי החלקים
        // נשמרים, וכל חלק מאומת מחדש בניסיון הבא.
        if (e is FormatException ||
            (split != null && e is PatchDownloadException)) {
          await discardDownload();
        }
        rethrow;
      }
      _throwIfCancelled(isCancelled);
      if (await File(newDbPath).length() > maxFullDbBytes) {
        throw ZstdOutputLimitExceeded(maxFullDbBytes);
      }

      progress(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.verifying),
      );
      // האימות הכבד (quick_check על ~5.5GB) רץ ב-isolate כדי לא לחסום UI.
      try {
        _throwIfCancelled(isCancelled);
        await timings.measure(
          'quick_check verification',
          () => _verifyFullDbInIsolate(newDbPath, plan.targetVersion),
        );
      } catch (error) {
        if (error is _FullDbValidationFailure ||
            (error is sqlite3.SqliteException &&
                const {11, 26}.contains(error.resultCode))) {
          await discardDownload();
        }
        rethrow;
      }
      _throwIfCancelled(isCancelled);

      await timings.measure(
        'replace database',
        () => _replaceDbInQueue(
          dbPath: dbPath,
          newDbPath: newDbPath,
          plan: plan,
          isCancelled: isCancelled,
          onDbReplaced: onDbReplaced,
        ),
      );
      await _deleteDownloadStateQuietly(archivePath, sidecarPath);
      if (split != null) await PatchDownloader.deleteSplitDownload(archivePath);

      progress(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
      );
      await timings.measure(
        'refresh',
        () => refreshService.refreshAfterDbUpdate(),
      );

      progress(const LibraryUpdateProgress(phase: LibraryUpdatePhase.done));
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
    int? firstFrameSize,
  }) async {
    final extractInfo = await diskSpaceProvider(dbDir);
    // חריגה כבר ב-frame הראשון מוכיחה שהמסד לא ייכנס בכונן.
    if (!extractInfo.supportsLargeFiles &&
        exceedsFat32FileLimit(firstFrameSize)) {
      throw const LibraryUpdateFileSizeLimitException(
        'כונן הספרייה מפורמט ב-FAT32. גודל קובץ הספרייה המעודכן חורג ממגבלת '
        '4GiB לקובץ. יש להעביר את הספרייה לכונן NTFS או exFAT.',
      );
    }
    final archiveInfo = await diskSpaceProvider(p.dirname(archivePath));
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
            // ה-DB המלא אומת (quick_check וארכיון מאומת); הסימון כבר מיותר.
            unverifiedMarker.clearUnverified(dbPath);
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
    required int? maxDatabaseBytes,
    required Future<void> Function() initializeSqliteTempDirectory,
    required String dbPath,
    required List<({String patchPath, DeltaManifest manifest})> patches,
    required int fromVersion,
    required int toVersion,
    required StepVerification verification,
    required String runId,
    required int stepIndex,
    required int totalSteps,
    required LibraryUpdateTimings timings,
    bool Function()? isCancelled,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
    void Function(int index)? onStepStart,
    void Function(String stage)? onStage,
    void Function(int done, int total)? onVerifyProgress,
    void Function(int rowsDone, int rowsTotal)? onApplyProgress,
  }) {
    final label = patches.length == 1
        ? 'step ${stepIndex + 1}/$totalSteps'
        : 'steps ${stepIndex + 1}-${stepIndex + patches.length}/$totalSteps';
    final queueTimer = Stopwatch()..start();
    return DatabaseLibraryProvider.operationQueue.enqueue(() async {
      timings.record('$label apply queue wait', queueTimer.elapsed);
      await initializeSqliteTempDirectory();
      _throwIfCancelled(isCancelled);
      final report = LibraryUpdateLockReport(
        runId: runId,
        fromVersion: fromVersion,
        toVersion: toVersion,
        stepIndex: stepIndex,
        totalSteps: totalSteps,
        dbPath: dbPath,
      );
      final journalTimeout = lockPolicy.journalModeBusyTimeout;
      // WAL מאפשר לקוראים להמשיך לקרוא את ה-snapshot שלפני העדכון בזמן
      // שהאיזולייט כותב — בלי לסגור את חיבור ה-RO (שחסם פתיחת ספרים לדקות).
      // קריאה ארוכה חוסמת את ההמרה, ולכן סוגרים את הקוראים רק לרגע ההמרה.
      var walAttempt = await timings.measure(
        '$label journal_mode=WAL',
        () => LibraryDbLocks.setJournalMode(dbPath, 'WAL', journalTimeout),
      );
      report.walAttempts.add(walAttempt);
      final readersClosed = walAttempt.failure != null;
      if (readersClosed) {
        await timings.measure(
          '$label closeForExternalWrite (WAL retry)',
          () => SqliteDataProvider.instance.closeForExternalWrite(),
        );
        walAttempt = await timings.measure(
          '$label journal_mode=WAL (retry)',
          () => LibraryDbLocks.setJournalMode(dbPath, 'WAL', journalTimeout),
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
          await timings.measure(
            '$label reopenAfterExternalWrite (WAL)',
            () => SqliteDataProvider.instance.reopenAfterExternalWrite(),
          );
        } catch (_) {
          SqliteDataProvider.instance.keepWalJournal = false;
          rethrow;
        }
      }
      Object? failure;
      LibraryUpdateDatabaseBusyException? busyFailure;
      var applyStarted = false;
      var markerWritten = false;
      var markerExistedBefore = false;
      final applyTimer = Stopwatch()..start();
      try {
        // PatchApplier פותח transaction רגיל, שתופס נעילת כתיבה רק בכתיבה
        // הראשונה; לכן במסלול ללא WAL מוודאים מראש שאפשר לתפוס אותה.
        if (!concurrentReads) {
          await timings.measure(
            '$label write lock',
            () => _requireWriteLock(dbPath, report, isCancelled),
          );
        }
        _throwIfCancelled(isCancelled);
        // ללא גיבוי מלא: ה-apply עטוף ב-transaction יחיד של SQLite, אז קריסה
        // באמצע מתגלגלת אחורה אוטומטית — ה-DB תמיד נשאר תקין (מקור או יעד).
        applyStarted = true;
        await timings.measure(
          '$label recovery.beginApply',
          () => recovery.beginApply(
            dbPath: dbPath,
            fromVersion: fromVersion,
            toVersion: toVersion,
            timestamp: nowTimestamp(),
            createBackup: false,
          ),
        );
        // נכתב לפני ההחלה, כדי לכסות גם קריסה אחרי ה-COMMIT; כשל בכתיבה עוצר
        // את הצעד לפני שה-DB משתנה.
        if (verification.leavesUnverified) {
          final markerPath = unverifiedMarker.unverifiedMarkerPathFor(dbPath);
          markerExistedBefore = await File(markerPath).exists();
          markerWritten = true;
          await timings.measure(
            '$label mark unverified',
            () => _markUnverified(markerPath, toVersion),
          );
        }
        final booksTouched = await timings.measure(
          '$label PatchApplier isolate',
          () => _applyPatchInIsolate(
            applier: applier,
            maxDatabaseBytes: maxDatabaseBytes,
            dbPath: dbPath,
            patches: patches,
            verification: verification,
            verifyTotalBytesHint: verifyTotalBytesHint,
            verifyTableBytesHint: verifyTableBytesHint,
            onStepStart: onStepStart,
            onStage: (stage) {
              report.lastStage = stage;
              onStage?.call(stage);
            },
            onVerifyProgress: onVerifyProgress,
            onApplyProgress: onApplyProgress,
          ),
        );
        DbReadWorker.clearBookCacheIfRunning();
        if (verification.clearsUnverified) {
          await _deleteQuietlyAsync(
            unverifiedMarker.unverifiedMarkerPathFor(dbPath),
          );
        }
        recovery.finishSuccess(dbPath);
        return booksTouched;
      } catch (error, stackTrace) {
        failure = error;
        report.applyElapsedMs = applyTimer.elapsedMilliseconds;
        if (applyStarted) {
          report.rollbackResult = await _rollbackQuietly(dbPath);
        }
        if (markerWritten && !markerExistedBefore) {
          await _clearMarkerIfNotAdvanced(dbPath, fromVersion);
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
        await _collectBusyDiagnostics(
          dbPath,
          patches.first.patchPath,
          busy,
          report,
        );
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
              await timings.measure(
                '$label closeForExternalWrite (leave WAL)',
                () => SqliteDataProvider.instance.closeForExternalWrite(
                  releaseOnFailure: false,
                ),
              );
            } on LibraryDbNotReleased catch (error) {
              // העדכון כבר נשמר; קורא תקוע (worker הקריאה או איתור המקורות)
              // רק מונע את החזרה ל-DELETE.
              _logJournalModeFailure('DELETE', error.message);
            }
            final revert = await timings.measure(
              '$label journal_mode=DELETE',
              () => LibraryDbLocks.setJournalMode(
                dbPath,
                'DELETE',
                journalTimeout,
              ),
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
          await timings.measure(
            '$label reopenAfterExternalWrite',
            () => SqliteDataProvider.instance.reopenAfterExternalWrite(),
          );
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

  /// בפורמט של `markUnverified` במנוע, אך אסינכרוני: flush סינכרוני על דיסק
  /// איטי חוסם את ה-UI בזמן שה-patch הבא מחולץ.
  Future<void> _markUnverified(String markerPath, int version) {
    final marker = File(markerPath);
    return marker.writeAsString(jsonEncode({'version': version}), flush: true);
  }

  /// צעד שנכשל כשה-DB נשאר בגרסת ההתחלה לא השאיר תוכן לא מאומת. ההכרעה לפי
  /// הגרסה בלבד, ולא לפי סוג הכשל.
  Future<void> _clearMarkerIfNotAdvanced(String dbPath, int fromVersion) async {
    try {
      final local = await _readLocalVersion(versionReader, dbPath);
      if (local.dbVersion != fromVersion) return;
      final marker = unverifiedMarker.unverifiedMarkerPathFor(dbPath);
      await _deleteQuietlyAsync(marker);
    } catch (_) {
      // לא ברור מה מצב ה-DB: הסימון נשאר, והריצה הבאה תאמת.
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
    required int? maxDatabaseBytes,
    required String dbPath,
    required List<({String patchPath, DeltaManifest manifest})> patches,
    required StepVerification verification,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
    void Function(int index)? onStepStart,
    void Function(String stage)? onStage,
    void Function(int done, int total)? onVerifyProgress,
    void Function(int rowsDone, int rowsTotal)? onApplyProgress,
  }) async {
    final port = ReceivePort();
    final sub = port.listen((msg) {
      // String=שם תת-שלב (onStage); (int,int)=בתים באימות ה-hash;
      // ('apply',int,int)=שורות שהוחלו ב-upserts/deletes; ('step',int)=תחילת צעד.
      if (msg is String) {
        onStage?.call(msg);
      } else if (msg is (int, int)) {
        onVerifyProgress?.call(msg.$1, msg.$2);
      } else if (msg is (String, int) && msg.$1 == _stepTag) {
        onStepStart?.call(msg.$2);
      } else if (msg is (String, int, int) && msg.$1 == _applyProgressTag) {
        onApplyProgress?.call(msg.$2, msg.$3);
      }
    });
    try {
      return await _runApplyIsolate(
        applier: applier,
        maxDatabaseBytes: maxDatabaseBytes,
        dbPath: dbPath,
        patches: patches,
        verifyFromHash: verification.fromHash,
        verifyToHash: verification.toHash,
        partialVerification: verification.partial,
        verifyTotalBytesHint: verifyTotalBytesHint,
        verifyTableBytesHint: verifyTableBytesHint,
        sendPort: port.sendPort,
      );
    } on sqlite3.SqliteException catch (error, stackTrace) {
      if (maxDatabaseBytes == null || error.resultCode != 13) rethrow;
      Error.throwWithStackTrace(
        LibraryUpdateFat32SpaceException(error),
        stackTrace,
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
    required int? maxDatabaseBytes,
    required String dbPath,
    required List<({String patchPath, DeltaManifest manifest})> patches,
    required bool verifyFromHash,
    required bool verifyToHash,
    required bool partialVerification,
    required SendPort sendPort,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
  }) {
    return Isolate.run(
      () => applier.applyChain(
        dbPath: dbPath,
        steps: patches,
        maxDatabaseBytes: maxDatabaseBytes,
        verifyTotalBytesHint: verifyTotalBytesHint,
        verifyTableBytesHint: verifyTableBytesHint,
        // האימות החלקי הוא opt-in ב-updater: במסלול perTransaction הריפוזיטורי
        // משלים אותו במעבר read-only על deferredTables אחרי ה-commit.
        enablePartialTableVerification: partialVerification,
        // verifyFromHash רק כשהריצה מתחילה ממסד לא מאומת: אחרת verifyToHash
        // הוא הערובה, וכשל בו מגלגל את ה-transaction אחורה.
        verifyFromHash: verifyFromHash,
        verifyToHash: verifyToHash,
        // checkForeignKeys=false: התאמת ה-hash של הטבלאות שנגעו בהן ל-DB
        // הקנוני שוללת הפרות שה-patch יצר; הטבלאות האחרות נבדקות במעבר
        // deferred (perTransaction) או נשענות על התחלה מהימנה. אין סריקת FK מלאה.
        checkForeignKeys: false,
        onStepStart: (index) => sendPort.send((_stepTag, index)),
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
  static const String _stepTag = 'step';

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

/// מצב ריצת דלתא אחת, המשותף לצעדיה.
class _DeltaRun {
  _DeltaRun({
    required this.steps,
    required this.dbPath,
    required this.cacheDir,
    required this.applier,
    required this.maxDatabaseBytes,
    required this.timings,
    required this.progress,
    required this.isCancelled,
    required this.verification,
    required this.startsUnverified,
    required this.hintFile,
    required this.tableBytesFile,
    required this.verifyTotalHint,
    required this.verifyTableBytes,
    required this.freshDbBytes,
  }) : runId = DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  final List<PatchEdge> steps;
  final String dbPath;
  final Directory cacheDir;
  final PatchApplier applier;
  final int? maxDatabaseBytes;
  final LibraryUpdateTimings timings;
  final LibraryUpdateRunProgress progress;
  final bool Function()? isCancelled;
  final LibraryChainVerification verification;

  /// המסד שהריצה התחילה ממנו סומן כלא-מאומת (שרשרת קודמת נקטעה).
  final bool startsUnverified;
  final File hintFile;
  final File tableBytesFile;

  /// גודל אותה גרסה בהורדה מלאה, אם ידוע.
  final int? freshDbBytes;
  final String runId;

  int? verifyTotalHint;
  Map<String, int>? verifyTableBytes;
  var lastVerifyDone = 0;
  var sqliteTempDirectoryInitialized = false;
  var result = const LibraryDeltaApplyResult();

  /// הטבלאות שאף צעד לא אימת — מועמדות לבדיקת סטייה אחרי סיום השרשרת.
  /// רק ב-[LibraryChainVerification.perTransaction].
  Set<String>? deferredIntersection;
  DeltaManifest? lastAppliedManifest;

  StepVerification verificationFor(int index) => stepVerification(
    mode: verification,
    manifest: steps[index].manifest,
    isFirst: index == 0,
    isLast: index == steps.length - 1,
    startsUnverified: startsUnverified,
  );

  /// ה-patch של הצעד הבא, שמובא בזמן שהנוכחי מוחל (רק ב-overlapped).
  ({StagedPatch patch, LibraryUpdateStepProgress progress})? pending;
}

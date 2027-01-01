import 'package:otzaria/utils/http_redirect_download.dart';
import 'package:otzaria/core/download_http_client.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/last_request_recorder.dart';
import 'package:otzaria/core/messages/common_messages.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:bloc/bloc.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/diagnostics/native_incident_context.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/foreground_work.dart';
import 'package:otzaria/core/user_temp_name.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:file_picker/file_picker.dart';
import 'package:otzaria/utils/text/byte_size_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/empty_library/bloc/empty_library_event.dart';
import 'package:otzaria/empty_library/bloc/empty_library_state.dart';
import 'package:otzaria/empty_library/services/android_storage_service.dart';
import 'package:otzaria/empty_library/services/library_package/library_package.dart';
import 'package:otzaria/empty_library/services/library_package/library_package_extractor.dart';
import 'package:otzaria/empty_library/services/library_package/library_package_importer.dart';
import 'package:otzaria/empty_library/services/library_package/library_source.dart';
import 'package:otzaria/empty_library/services/archive_size_probe.dart';
import 'package:otzaria/empty_library/services/library_space_estimate.dart';
import 'package:otzaria/library_update/services/library_access_gate.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/utils/download_eta_estimator.dart';
import 'package:otzaria/utils/download_sidecar.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria/utils/file/download_space.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:otzaria/utils/file/tar_zst_extractor.dart';
import 'package:otzaria/utils/file/zstd_patch_decoder.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as path;
import 'package:http/http.dart' as http;
import 'package:seforim_library_updater/seforim_library_updater.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

typedef LibraryDownloadExtractor = Future<void> Function(
  String archivePath,
  String outputPath,
  void Function(double progress)? onProgress, {
  required int maxOutputBytes,
  bool Function()? isCancelled,
});

/// מחלץ ארכיון מפוצל ישירות מחלקיו ([archivePaths] לפי הסדר), ובודק באותה
/// קריאה את גודל הארכיון כולו ואת ה-sha256 שלו.
typedef LibraryPartsExtractor = Future<void> Function(
  List<String> archivePaths,
  String outputPath, {
  required int expectedSize,
  required String expectedSha256,
  void Function(double progress)? onProgress,
  required int maxOutputBytes,
  bool Function()? isCancelled,
});

typedef LibraryDatabaseVerifier = Future<void> Function(
  String dbPath, {
  required bool verifyLibrarySchema,
});

class EmptyLibraryBloc extends Bloc<EmptyLibraryEvent, EmptyLibraryState> {
  static const Duration _defaultDownloadConnectTimeout = Duration(seconds: 20);
  static const Duration _downloadStallTimeout = Duration(seconds: 60);

  EmptyLibraryBloc({
    http.Client? httpClient,
    LibraryDownloadExtractor? extractCompressedDatabase,
    LibraryPartsExtractor? extractCompressedParts,
    LibraryDownloadExtractor? extractTarArchive,
    LibraryDatabaseVerifier? verifyDatabase,
    this.maxExtractedBytes = kDefaultMaxExtractedBytes,
    this._defaultLibraryPathOverride,
    this.downloadConnectTimeout = _defaultDownloadConnectTimeout,
    this.downloadSpaceChecker,
    Future<DiskSpaceInfo> Function(String dirPath)? diskSpaceProvider,
    LibraryAccessGate? accessGate,
    LibraryPackageImporter? packageImporter,
    ForegroundWork? foregroundWork,
    void Function(String title, Object error, StackTrace stackTrace)? logError,
  }) : _httpClient = LastRequestRecorder(httpClient ?? http.Client()),
       _logErrorOverride = logError,
       _foregroundWork = foregroundWork ?? ForegroundWork.instance,
       _diskSpaceProvider = diskSpaceProvider ?? getDiskSpaceInfo,
       _accessGate = accessGate ?? LibraryAccessGate.instance,
       _packageImporter =
           packageImporter ??
           LibraryPackageImporter(maxOutputBytes: maxExtractedBytes),
       _extractCompressedDatabase = extractCompressedDatabase ?? _extractZst,
       _extractCompressedParts =
           extractCompressedParts ?? ZstdStreamExtractor.extractPartsToFile,
       _extractTarArchive = extractTarArchive ?? _extractTarZst,
       _verifyDatabase = verifyDatabase ?? _verifyDatabaseOffThread,
       super(
         const EmptyLibraryInitial(downloadDisabledReason: 'בודק מקום פנוי...'),
       ) {
    if (maxExtractedBytes <= 0) {
      throw ArgumentError.value(maxExtractedBytes, 'maxExtractedBytes');
    }
    HttpClientRegistry.register(_httpClient.close);
    on<UseLibraryInPlaceRequested>(_onUseLibraryInPlaceRequested);
    on<DownloadLibraryRequested>(_onDownloadLibraryRequested);
    on<ImportLibraryFolderRequested>(_onImportLibraryFolderRequested);
    on<ImportLibraryPackageRequested>(_onImportLibraryPackageRequested);
    on<CancelLibraryImportRequested>((_, _) {
      _activeImportCancel?.cancel();
      if (state
          case EmptyLibraryExtracting(cancellable: true) ||
              EmptyLibraryDownloading(cancellable: true)) {
        _downloadCancelled = true;
      }
    });
    on<UpdateLibraryRequested>(_onUpdateLibraryRequested);
    on<CheckDiskSpaceRequested>(_onCheckDiskSpaceRequested);
    on<StorageLocationSelected>(_onStorageLocationSelected);
    // בודקים שהאחסון זמין. בדיקת המקום עצמה כוללת את קבצי ההמשך.
    add(CheckDiskSpaceRequested());
  }

  final LastRequestRecorder _httpClient;
  final Duration downloadConnectTimeout;
  final Future<String?> Function(int? downloadSize)? downloadSpaceChecker;
  final Future<DiskSpaceInfo> Function(String dirPath) _diskSpaceProvider;
  final int maxExtractedBytes;

  /// מוודא שהמסד שוחרר לפני הזזתו לגיבוי: מסד פתוח אינו זז ב-Windows.
  final LibraryAccessGate _accessGate;
  final LibraryPackageImporter _packageImporter;

  /// דגל הביטול של פריסת חבילה שרצה כעת.
  ZstdCancelFlag? _activeImportCancel;

  /// שירות חזית שמגן על ההורדה מפני מגבלות עבודה ברקע באנדרואיד.
  final ForegroundWork _foregroundWork;

  /// רישום כשל הורדה ל-errors.txt — ההודעה למשתמש קצרה.
  final void Function(String title, Object error, StackTrace stackTrace)?
  _logErrorOverride;

  void _logError(String title, Object error, StackTrace st) {
    final override = _logErrorOverride;
    if (override != null) {
      override(title, error, st);
      return;
    }
    debugPrint('[EmptyLibrary] $title: $error');
    try {
      ErrorLogFile.appendInBackground(
        title: title,
        error: error,
        stackTrace: st,
        // שגיאות TLS ורשת של dart:io אינן מציינות את השרת.
        details: {'Last HTTP request': _httpClient.lastRequestForLog},
      );
    } catch (_) {}
  }

  /// המערכת עצרה את שירות החזית — ההורדה נעצרת כמו בביטול.
  bool _foregroundTimedOut = false;
  bool _downloadCancelled = false;
  bool _closing = false;

  bool get _isDownloadCancelled =>
      _closing || _foregroundTimedOut || _downloadCancelled;

  void _checkDownloadCancelled() {
    if (_isDownloadCancelled) throw const PatchDownloadCancelled();
  }

  /// נכסי ההורדה האחרונה — לבדיקת קובץ חלקי אחרי כשל.
  List<_DownloadAsset> _downloadAssets = const [];

  /// תיקיית קבצי ההורדה של ההורדה האחרונה (ראה [libraryDownloadDir]).
  String _downloadDir = '';

  Future<String> _downloadDirFor(String libraryPath) async {
    final temp = Directory.systemTemp.path;
    final dir = await libraryDownloadDir(
      libraryPath,
      systemTemp: temp,
      isAndroid: Platform.isAndroid,
      volumeOf: (dirPath) async => (await _diskSpaceProvider(dirPath)).volumeId,
    );
    _checkDownloadCancelled();
    if (Platform.isAndroid || dir == temp) return dir;
    try {
      final directory = Directory(dir);
      switch (await FileSystemEntity.type(dir, followLinks: false)) {
        case FileSystemEntityType.notFound:
          await directory.create();
        case FileSystemEntityType.directory:
          // create על תיקייה קיימת לא בודק אם היא ניתנת לכתיבה.
          await (await directory.createTemp('.write-test-')).delete();
        default:
          return temp;
      }
      return dir;
    } on FileSystemException {
      return temp;
    }
  }

  String _downloadPathOf(_DownloadAsset asset) =>
      path.join(_downloadDir, asset.tempFileName);
  final LibraryDownloadExtractor _extractCompressedDatabase;
  final LibraryPartsExtractor _extractCompressedParts;
  final LibraryDownloadExtractor _extractTarArchive;
  final LibraryDatabaseVerifier _verifyDatabase;

  // סיבת השבתת כפתור ההורדה — נשמרת כ-instance field כדי להישמר בין state transitions
  String? _downloadDisabledReason = 'בודק מקום פנוי...';
  final String? _defaultLibraryPathOverride;

  /// מצביע על ספרייה קיימת בלי להעתיק דבר — מאמת שיש seforim.db בתיקייה
  /// ושומר אותה כנתיב הספרייה.
  Future<void> _onUseLibraryInPlaceRequested(
    UseLibraryInPlaceRequested event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    emit(EmptyLibraryLoading(selectedPath: event.folderPath));
    await _handleDirectorySelection(event.folderPath, emit);
  }

  /// מייבא את נכסי הספרייה הגולמיים שזוהו בתיקייה (ראה [scanRawLibraryAssets]).
  Future<void> _onImportLibraryFolderRequested(
    ImportLibraryFolderRequested event,
    Emitter<EmptyLibraryState> emit,
  ) => _replaceLibrarySafely(
    emit,
    targetPath: event.targetPath,
    backupPath: event.backupExistingPath,
    validateSources: () => _validateReplacementSources(
      event.targetPath,
      event.backupExistingPath,
      [
        for (final asset in event.assets.assets.values) ...[
          if (asset.directoryPath case final source?)
            (path: source, directory: true),
          for (final part in asset.parts)
            if (asset.folder.localPath(part.entry) case final source?)
              (path: source, directory: false),
        ],
      ],
    ),
    body: () => _importRawAssets(event.assets, event.targetPath, emit),
    onError: (e) => _error(
      errorMessage: packageImportErrorMessage(e, assistantFiles: false),
      selectedPath: event.targetPath,
    ),
  );

  /// מריץ ייבוא שמחליף את הספרייה. עם [backupPath] (עדכון במקום) המסד מושעה
  /// בתהליך, ה-DB הישן מגובה, ומשוחזר אם [body] לא הסתיים בבחירת ספרייה.
  Future<void> _replaceLibrarySafely(
    Emitter<EmptyLibraryState> emit, {
    required String targetPath,
    required String? backupPath,
    required Future<void> Function() validateSources,
    required Future<void> Function() body,
    required EmptyLibraryState Function(Object error) onError,
    Future<void> Function()? afterReplacement,
  }) => NativeIncidentContext.track(IncidentActivity.libraryUpdate, () async {
    try {
      // Includes the files opened as locks, so validation precedes acquisition.
      await validateSources();
      await _withLibraryOperationLocks(targetPath, () async {
        await validateSources();
        await _replaceLibrarySafelyLocked(
          emit,
          backupPath: backupPath,
          body: body,
          onError: onError,
          afterReplacement: afterReplacement,
        );
      }, previousPath: backupPath);
    } catch (error) {
      emit(onError(error));
    }
  });

  static Future<void> _validateReplacementSources(
    String target,
    String? backupPath,
    List<({String path, bool directory})> sources, {
    List<String> additionalPaths = const [],
  }) async {
    final managed = [
      stagingDirFor(target),
      '${_dbPathIn(target)}.lock',
      path.join(_tempRoot, 'library-acquisition.lock'),
      ...additionalPaths,
      if (backupPath != null) ...[
        stagingDirFor(backupPath),
        '${_dbPathIn(backupPath)}.lock',
        for (final suffix in _dbFileSuffixes) ...[
          '${_dbPathIn(backupPath)}$suffix',
          '${_dbTempPathFor(_dbPathIn(backupPath))}$suffix',
        ],
        dbBackupDirPath,
      ],
    ];
    // Recovery also removes legacy backup directories carrying timestamps.
    if (backupPath != null && await Directory(_tempRoot).exists()) {
      await for (final entry in Directory(_tempRoot).list()) {
        if (entry is Directory &&
            path.basename(entry.path).startsWith('otzaria_db_backup')) {
          managed.add(entry.path);
        }
      }
    }
    await LibraryPackageImporter.verifySourceSeparation(managed, sources);
  }

  Future<void> _replaceLibrarySafelyLocked(
    Emitter<EmptyLibraryState> emit, {
    required String? backupPath,
    required Future<void> Function() body,
    required EmptyLibraryState Function(Object error) onError,
    Future<void> Function()? afterReplacement,
  }) => IndexingRepository.withIndexingSuspended(
    () => _replaceLibraryWithIndexingStopped(
      emit,
      backupPath: backupPath,
      body: body,
      onError: onError,
      afterReplacement: afterReplacement,
    ),
  );

  Future<void> _replaceLibraryWithIndexingStopped(
    Emitter<EmptyLibraryState> emit, {
    required String? backupPath,
    required Future<void> Function() body,
    required EmptyLibraryState Function(Object error) onError,
    Future<void> Function()? afterReplacement,
  }) async {
    emit(const EmptyLibraryLoading());
    String? backupDir;
    var writeSessionStarted = false;
    LibrarySuspension? suspension;
    try {
      if (backupPath != null) {
        suspension = await _accessGate.suspendAll();
        await SqliteDataProvider.instance.closeForExternalWrite();
        writeSessionStarted = true;
        await _accessGate.verifyReleased(_dbPathIn(backupPath));
        backupDir = await _backupDatabaseFiles(backupPath);
      }
      await body();
      if (backupDir != null) {
        if (state is EmptyLibraryDirectorySelected) {
          await _cleanupCommittedImport(
            'גיבוי המסד',
            () => _discardBackupDir(backupDir!),
          );
        } else {
          await _restoreDatabaseFiles(backupDir, backupPath!);
        }
      }
    } catch (e) {
      if (backupDir != null) {
        await _restoreDatabaseFiles(backupDir, backupPath!);
      }
      emit(onError(e));
    } finally {
      if (writeSessionStarted) {
        await SqliteDataProvider.instance.reopenAfterExternalWrite(
          reopenDatabase: false,
        );
      }
      await afterReplacement?.call();
      await clearFilePickerCache();
      if (suspension != null) {
        await _accessGate.resumeAll(
          suspension,
          dbReplaced: state is EmptyLibraryDirectorySelected,
        );
      }
    }
  }

  /// מייבא את קובצי הספרייה (ואופציונלית האינדקס) שמסייע ההורדה הכין.
  Future<void> _onImportLibraryPackageRequested(
    ImportLibraryPackageRequested event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    var indexReleased = false;
    await _replaceLibrarySafely(
      emit,
      targetPath: event.targetPath,
      backupPath: event.backupExistingPath,
      validateSources: () async {
        final indexTarget = event.packages.index == null
            ? null
            : await LibraryPackageImporter.indexTargetFor(event.targetPath);
        await _validateReplacementSources(
          event.targetPath,
          event.backupExistingPath,
          [
            for (final package in [
              event.packages.library,
              ?event.packages.index,
            ])
              for (final part in package.parts)
                if (event.packages.folder.localPath(part.entry)
                    case final source?)
                  (path: source, directory: false),
          ],
          additionalPaths: [
            if (indexTarget != null)
              LibraryPackageImporter.indexStagingRootFor(
                event.targetPath,
                indexTarget,
              ),
          ],
        );
      },
      body: () => _importLibraryPackage(
        event.packages,
        event.targetPath,
        emit,
        onIndexReleased: () => indexReleased = true,
      ),
      afterReplacement: () async {
        // פתיחה מחדש חייבת לראות גם את המסד שהוחזר בכשל, לפני חידוש החלונות.
        if (indexReleased) {
          await _packageImporter.reopenIndex().catchError(
            (Object e) => debugPrint('[EmptyLibrary] פתיחת האינדקס נכשלה: $e'),
          );
        }
      },
      onError: (e) => _error(
        // באנדרואיד החבילה מגיעה בדרך כלל מכרכי ה-ZIP שהורדו, לא מהמסייע.
        errorMessage: packageImportErrorMessage(
          e,
          assistantFiles: !Platform.isAndroid,
        ),
        selectedPath: event.packages.folder.displayName,
      ),
    );
  }

  /// פריסה ל-staging (ניתנת לביטול), בדיקת ה-DB, החלפת האינדקס והעברת
  /// הספרים ליעד. כשל לפני ההעברה אינו נוגע ביעד.
  Future<void> _importLibraryPackage(
    LibraryPackageSet packages,
    String target,
    Emitter<EmptyLibraryState> emit, {
    required VoidCallback onIndexReleased,
  }) async {
    void report(String message, double progress, {bool cancellable = true}) =>
        emit(
          EmptyLibraryExtracting(
            selectedPath: target,
            progress: progress,
            message: message,
            cancellable: cancellable,
          ),
        );

    report('בודק מקום פנוי...', 0, cancellable: false);
    final indexTarget = packages.index == null
        ? null
        : await LibraryPackageImporter.indexTargetFor(target);
    await _packageImporter.checkSpace(packages, target, indexTarget);

    if (_closing) throw const LibraryImportCancelled();
    final cancel = ZstdCancelFlag();
    _activeImportCancel = cancel;
    final StagedLibraryPackage staged;
    try {
      staged = await _packageImporter.stage(
        packages: packages,
        booksTarget: target,
        indexTarget: indexTarget,
        cancel: cancel,
        onProgress: (kind, done, total) => report(
          '${kind == LibraryPackageKind.searchIndex ? 'מאמת ופורס את אינדקס החיפוש' : 'מאמת ופורס את הספרייה'}\n'
          '${formatMegabytesProgressHebrew(done, total)}',
          total > 0 ? (done / total).clamp(0.0, 1.0) : 0,
        ),
      );
    } finally {
      _activeImportCancel = null;
      cancel.dispose();
    }

    final hasIndex = indexTarget != null && staged.indexDir != null;
    final previousSettings = {
      for (final key in [
        SettingsRepository.keyIndexPath,
        SettingsRepository.keyLibraryPath,
        SettingsRepository.keyLibraryFolderName,
        SettingsRepository.keyDbEffectivePath,
      ])
        key: Settings.getValue<String>(key),
    };
    Future<void> rollback() async {
      if (hasIndex) await _packageImporter.rollbackIndex(indexTarget);
      for (final entry in previousSettings.entries) {
        if (Settings.getValue<String>(entry.key) != entry.value) {
          await Settings.setValue<String?>(entry.key, entry.value);
        }
      }
    }

    try {
      report('מעביר את הספרייה למקומה...', 1, cancellable: false);
      final stagedDb = _dbPathIn(staged.booksDir);
      if (!await File(stagedDb).exists()) {
        throw FormatException(
          'בספרייה שהורדה חסר ${DatabaseConstants.databaseFileName}',
        );
      }
      await _checkDbSchemaOffThread(stagedDb);
      if (_closing) throw const LibraryImportCancelled();
      final imported = {
        ...await _presentComponents(staged.booksDir),
        if (hasIndex) LibraryComponent.searchIndex,
      };
      if (hasIndex) {
        onIndexReleased();
        await _packageImporter.installIndex(staged, indexTarget);
      }
      try {
        if (!await promoteStagedImport(staged.booksDir, target)) {
          imported.remove(LibraryComponent.talmudBavli);
        }
        if (hasIndex) {
          await Settings.setValue<String>(
            SettingsRepository.keyIndexPath,
            indexTarget,
          );
        }
        await _handleDirectorySelection(target, emit, imported: imported);
      } catch (_) {
        await rollback();
        rethrow;
      }
      if (state is EmptyLibraryDirectorySelected) {
        if (hasIndex) {
          await _cleanupCommittedImport(
            'גיבוי האינדקס',
            () => _packageImporter.commitIndex(indexTarget),
          );
        }
      } else {
        await rollback();
      }
    } finally {
      if (state is EmptyLibraryDirectorySelected) {
        await _cleanupCommittedImport(
          'תיקיית הפריסה הזמנית',
          () => _packageImporter.discard(staged),
        );
      } else {
        await _packageImporter.discard(staged);
      }
    }
  }

  // אחרי אישור הספרייה ניקוי אינו יכול להחזיר עסקה שגיבוייה כבר נמחקו.
  static Future<void> _cleanupCommittedImport(
    String name,
    Future<void> Function() cleanup,
  ) async {
    try {
      await cleanup();
    } catch (e) {
      debugPrint('[EmptyLibrary] ניקוי $name נכשל: $e');
    }
  }

  Future<void> _checkDbSchemaOffThread(String dbPath) =>
      _verifyDatabase(dbPath, verifyLibrarySchema: true);

  /// הודעה למשתמש על כשל בייבוא; [assistantFiles] — הקבצים הוכנו במסייע ההורדה.
  @visibleForTesting
  static String packageImportErrorMessage(
    Object error, {
    bool assistantFiles = true,
  }) {
    final prepareAgain = assistantFiles
        ? 'יש להכין את התיקייה מחדש במסייע ההורדה.'
        : 'יש לוודא שכל הקבצים הועתקו במלואם לתיקייה ולנסות שוב.';
    return switch (error) {
      LibraryImportCancelled() => 'הייבוא בוטל. הספרייה לא שונתה.',
      InsufficientSpaceException() => '$error',
      PathAccessException(:final path) =>
        'אין לתוכנה הרשאת קריאה לקובץ $path. '
            'יש לבחור את התיקייה שוב, או להעתיק את הקבצים לתיקייה אחרת.',
      FileSystemException(osError: OSError(errorCode: 28 || 112)) =>
        'אין מספיק מקום פנוי לפריסת הספרייה. יש לפנות מקום ולנסות שוב.',
      FormatException(:final message) =>
        'ייבוא הספרייה נכשל: $message\n$prepareAgain',
      PlatformException(:final message) =>
        'קריאת הקבצים מהתיקייה שנבחרה נכשלה: $message',
      _ => 'שגיאה בייבוא הספרייה: $error',
    };
  }

  /// פריסת הנכסים ל-staging (ניתנת לביטול), בדיקת ה-DB והעברה ליעד —
  /// seforim.db אחרון. כשל לפני ההעברה אינו נוגע ביעד.
  Future<void> _importRawAssets(
    RawLibraryScan raw,
    String target,
    Emitter<EmptyLibraryState> emit,
  ) async {
    void report(String message, double progress, {bool cancellable = true}) =>
        emit(
          EmptyLibraryExtracting(
            selectedPath: target,
            progress: progress,
            message: message,
            cancellable: cancellable,
          ),
        );

    report('בודק מקום פנוי...', 0, cancellable: false);
    final importsDb = raw.assets.containsKey(LibraryComponent.libraryDb);
    // ייבוא נלווים בלבד מותר רק אל ספרייה שכבר יש בה מסד.
    if (!importsDb && !await File(_dbPathIn(target)).exists()) {
      throw FormatException(
        'לא נמצא ${DatabaseConstants.databaseFileName} '
        '(או הגרסה הדחוסה שלו) בתיקייה שנבחרה',
      );
    }
    await _packageImporter.checkRawSpace(raw, target);

    if (_closing) throw const LibraryImportCancelled();
    final cancel = ZstdCancelFlag();
    _activeImportCancel = cancel;
    String? staging;
    final imported = raw.assets.keys.toSet();
    try {
      staging = await _packageImporter.stageRaw(
        raw: raw,
        booksTarget: target,
        cancel: cancel,
        onProgress: (component, done, total) => report(
          '${_extractTitle(component)}\n'
          '${formatMegabytesProgressHebrew(done, total)}',
          total > 0 ? (done / total).clamp(0.0, 1.0) : 0,
        ),
      );
      if (importsDb) await _checkDbSchemaOffThread(_dbPathIn(staging));
      if (Pointer<Uint8>.fromAddress(cancel.address).value != 0) {
        throw const LibraryImportCancelled();
      }
      report('מעביר את הספרייה למקומה...', 1, cancellable: false);
      if (!await promoteStagedImport(staging, target)) {
        imported.remove(LibraryComponent.talmudBavli);
      }
    } finally {
      _activeImportCancel = null;
      cancel.dispose();
      if (staging != null) await _packageImporter.discardRaw(staging);
    }
    await _handleDirectorySelection(target, emit, imported: imported);
  }

  static String _extractTitle(LibraryComponent component) =>
      switch (component) {
        LibraryComponent.libraryDb => 'מחלץ את ספריית הספרים',
        LibraryComponent.talmudBavli => 'מחלץ את ספרי התלמוד הבבלי',
        LibraryComponent.catalog => 'מחלץ את קטלוג אוצר החכמה',
        LibraryComponent.lexicon => 'מעתיק את המילון לחיפוש המקורב',
        LibraryComponent.searchIndex => 'פורס את אינדקס החיפוש',
      };

  /// רכיבי הספרייה הקיימים בתיקיית הספרים [booksDir] (בלי האינדקס).
  static Future<Set<LibraryComponent>> _presentComponents(
    String booksDir,
  ) async => {
    if (await File(_dbPathIn(booksDir)).exists()) LibraryComponent.libraryDb,
    if (await Directory(
      path.join(booksDir, DatabaseConstants.talmudBavliFolderName),
    ).exists())
      LibraryComponent.talmudBavli,
    if (await File(
      path.join(booksDir, DatabaseConstants.externalCatalogDatabaseFileName),
    ).exists())
      LibraryComponent.catalog,
    if (await File(
      path.join(booksDir, DatabaseConstants.lexicalDatabaseFileName),
    ).exists())
      LibraryComponent.lexicon,
  };

  /// שמות קבצי ה-DB שמגובים/מועתקים בעדכון ספרייה (seforim.db והלוואי שלו).
  static const _dbFileSuffixes = ['', '-shm', '-wal', '-journal'];

  /// עדכון ספרייה קיימת עם גיבוי בטוח: ה-DB הישן מגובה לתיקייה זמנית, נמחק
  /// לצמיתות רק בהצלחה ומשוחזר בכישלון, וביניהם הספרייה מורדת מחדש.
  Future<void> _onUpdateLibraryRequested(
    UpdateLibraryRequested event,
    Emitter<EmptyLibraryState> emit,
  ) => NativeIncidentContext.track(IncidentActivity.libraryUpdate, () async {
    try {
      await _withLibraryOperationLocks(
        event.targetPath,
        () => _updateLibraryLocked(event, emit),
        previousPath: event.existingLibraryPath,
      );
    } catch (error) {
      emit(_error(errorMessage: 'שגיאה בעדכון הספרייה: $error'));
    }
  });

  Future<void> _updateLibraryLocked(
    UpdateLibraryRequested event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    _httpClient.forget();
    final target = event.targetPath;
    emit(EmptyLibraryLoading(selectedPath: target));
    String? backupDir;
    var writeSessionStarted = false;
    LibrarySuspension? suspension;
    try {
      suspension = await _accessGate.suspendAll();
      await SqliteDataProvider.instance.closeForExternalWrite();
      writeSessionStarted = true;
      await _accessGate.verifyReleased(_dbPathIn(event.existingLibraryPath));
      backupDir = await _backupDatabaseFiles(event.existingLibraryPath);
      await _downloadLibrary(target, emit);
      // הצלחה = state סופי DirectorySelected; אחרת (כשל שקט) משחזרים.
      if (state is EmptyLibraryDirectorySelected) {
        if (backupDir != null) await _discardBackupDir(backupDir);
        DbReadWorker.corruptDatabaseDetected.value = false;
      } else if (backupDir != null) {
        await _restoreDatabaseFiles(backupDir, event.existingLibraryPath);
      }
    } catch (e, st) {
      _logError('Library Redownload Error', e, st);
      if (backupDir != null) {
        await _restoreDatabaseFiles(backupDir, event.existingLibraryPath);
      }
      emit(
        _error(
          errorMessage: await _downloadFailureMessage(
            e,
            LibraryMessages.libraryDownloadFailed,
          ),
        ),
      );
    } finally {
      if (writeSessionStarted) {
        await SqliteDataProvider.instance.reopenAfterExternalWrite(
          reopenDatabase: false,
        );
      }
      if (suspension != null) {
        await _accessGate.resumeAll(
          suspension,
          dbReplaced: state is EmptyLibraryDirectorySelected,
        );
      }
    }
  }

  static String _dbPathIn(String dir) =>
      path.join(dir, DatabaseConstants.databaseFileName);

  /// שומר את ה-staging והגיבוי עד סיום הפריסה, ההתקנה והניקוי גם בין חלונות.
  static Future<T> _withLibraryOperationLocks<T>(
    String target,
    Future<T> Function() action, {
    String? previousPath,
    bool createDirectories = true,
  }) async {
    final previous = previousPath == null
        ? null
        : path.normalize(path.absolute(previousPath));
    final directories = {
      path.normalize(path.absolute(target)),
      ?previous,
    }.toList()..sort();
    for (final directory in directories) {
      if (createDirectories && directory != previous) {
        await Directory(directory).create(recursive: true);
      } else if (!await Directory(directory).exists()) {
        // A removed volume must not be recreated on a different filesystem.
        throw FileSystemException(
          'Library directory is unavailable',
          directory,
        );
      }
    }
    await Directory(_tempRoot).create(recursive: true);
    Future<T> lockAt(int index) => index == directories.length
        ? withFileOperationLock(
            path.join(_tempRoot, 'library-acquisition'),
            action,
          )
        : withFileOperationLock(
            _dbPathIn(directories[index]),
            () => lockAt(index + 1),
          );
    return lockAt(0);
  }

  /// שם הקובץ הזמני שאליו נכתב ה-DB לפני ההעברה לשם הסופי.
  static String _dbTempPathFor(String finalPath) => '$finalPath.new';

  /// מוחק את [dbPath] ואת לוואיו (shm/wal/journal), בשקט.
  static Future<void> _deleteDbFamily(String dbPath) async {
    for (final suffix in _dbFileSuffixes) {
      final f = File('$dbPath$suffix');
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }

  /// כותב את ה-DB דרך שם זמני באותה תיקייה ומעביר אותו לשם הסופי רק בסיום
  /// מוצלח. הריגת התהליך באמצע משאירה שארית `.new` ולא DB חלקי בשם האמיתי —
  /// שאחרת נראה תקין ומאבד את הגיבוי היחיד.
  Future<void> _writeDbAtomically(
    String finalPath,
    Future<void> Function(String tempPath) write, {
    bool verifySchema = true,
    int? maxOutputBytes,
    bool Function()? isCancelled,
  }) async {
    void checkCancelled() {
      if (isCancelled?.call() ?? false) throw const PatchDownloadCancelled();
    }

    checkCancelled();
    final tempPath = _dbTempPathFor(finalPath);
    await _deleteDbFamily(tempPath);
    try {
      await write(tempPath);
      checkCancelled();
      if (maxOutputBytes != null &&
          await File(tempPath).length() > maxOutputBytes) {
        throw ZstdOutputLimitExceeded(maxOutputBytes);
      }
      await _verifyDatabase(tempPath, verifyLibrarySchema: verifySchema);
      checkCancelled();
      for (final suffix in _dbFileSuffixes.where((s) => s.isNotEmpty)) {
        final sidecar = File('$finalPath$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      // Once sidecar replacement starts, finish the commit before accepting
      // cancellation; the installed database must not be left without its WAL.
      File(tempPath).renameSync(finalPath);
    } catch (_) {
      await _deleteDbFamily(tempPath);
      rethrow;
    }
  }

  /// מסד בסכמה חדשה מזו שהגרסה קוראת היה מחליף את הספרייה ונכשל בכל ספר.
  @visibleForTesting
  static void requireReadableDbSchema(String dbPath) {
    final schema = const LocalDbVersionReader().read(dbPath).schemaVersion;
    const readable = DatabaseConstants.readableDbSchemaVersion;
    if (schema != null && schema > readable) {
      throw UnsupportedDbSchemaException(schema, readable);
    }
  }

  static Future<void> _verifyDatabaseOffThread(
    String dbPath, {
    required bool verifyLibrarySchema,
  }) => Isolate.run(
    () => requireHealthyDatabase(
      dbPath,
      verifyLibrarySchema: verifyLibrarySchema,
    ),
  );

  /// SQLite תקין ללא metadata של סכמה נשאר נתמך; קובץ פגום אינו מתפרסם.
  @visibleForTesting
  static void requireHealthyDatabase(
    String dbPath, {
    bool verifyLibrarySchema = true,
  }) {
    if (File(dbPath).lengthSync() == 0) {
      throw const FormatException('מסד הנתונים שהתקבל ריק');
    }
    try {
      final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
      try {
        // Avoid mapping the entire library and bound SQLite's page cache while
        // checking large databases in the worker isolate.
        db.execute('PRAGMA mmap_size=0');
        db.execute('PRAGMA cache_size=-8192');
        final check = db.select('PRAGMA quick_check');
        if (check.length != 1 || check.first.values.first != 'ok') {
          throw const FormatException('בדיקת תקינות מסד הנתונים נכשלה');
        }
      } finally {
        db.close();
      }
    } on sqlite3.SqliteException catch (error) {
      if (error.resultCode == sqlite3.SqlError.SQLITE_CORRUPT ||
          error.resultCode == sqlite3.SqlError.SQLITE_NOTADB) {
        throw const FormatException('מסד הנתונים שהתקבל פגום');
      }
      rethrow;
    }
    if (verifyLibrarySchema) requireReadableDbSchema(dbPath);
  }

  static String? _tempRootOverride;

  /// בסיס התיקיות הזמניות של הגיבוי. הגיבוי הוא שם קבוע אחד, ולכן ריצת טסטים
  /// שנהרגה הייתה דולפת לריצה הבאה — כל טסט מזריק תיקייה משלו.
  @visibleForTesting
  static set tempRootOverride(String? value) => _tempRootOverride = value;

  static String get _tempRoot => _tempRootOverride ?? Directory.systemTemp.path;

  /// תיקיית הביניים שאליה נפרס ייבוא: אחות ליעד, ולכן על אותו התקן —
  /// תנאי ל-rename אטומי בהעברה ממנה.
  @visibleForTesting
  static String stagingDirFor(String target) => '$target.import';

  /// מוחק קובץ/תיקייה/קישור בנתיב, בשקט.
  static Future<void> _deleteEntity(String entityPath) async {
    for (final entity in [
      Directory(entityPath),
      File(entityPath),
      Link(entityPath),
    ]) {
      try {
        if (await entity.exists()) {
          await entity.delete(recursive: true);
          return;
        }
      } catch (_) {}
    }
  }

  /// מעביר את תוכן [from] אל [to] ב-rename (תיקיות אחיות ⇒ אותו התקן), דורס
  /// פריטים מתנגשים; תיקייה שכבר קיימת ביעד ממוזגת רקורסיבית ולא נמחקת.
  static Future<void> _renameEntriesOver(
    String from,
    String to, {
    Set<String> skip = const {},
  }) async {
    await Directory(to).create(recursive: true);
    await for (final entity in Directory(from).list(followLinks: false)) {
      final name = path.basename(entity.path);
      if (skip.contains(name)) continue;
      final dest = path.join(to, name);
      if (entity is Directory && await Directory(dest).exists()) {
        await _renameEntriesOver(entity.path, dest);
        await entity.delete(recursive: true);
        continue;
      }
      await _deleteEntity(dest);
      await entity.rename(dest);
    }
  }

  /// מעביר ייבוא שחולץ ל-[staging] אל [target]. seforim.db עובר אחרון, ולכן
  /// הופעתו ביעד משמעה שהייבוא הושלם. מחזיר אם ניתן להחליף את התלמוד.
  @visibleForTesting
  static Future<bool> promoteStagedImport(String staging, String target) async {
    final dbName = DatabaseConstants.databaseFileName;
    final family = {for (final s in _dbFileSuffixes) '$dbName$s'};
    final talmudName = DatabaseConstants.talmudBavliFolderName;
    final lexicalName = DatabaseConstants.lexicalDatabaseFileName;
    final installsDictionary = await File(path.join(staging, lexicalName))
        .exists();
    final canReplaceTalmud = await _recoverLegacyTalmudReplacement(target);
    await _renameEntriesOver(
      staging,
      target,
      skip: {
        ...family,
        '$talmudName.replaced',
        if (!canReplaceTalmud) talmudName,
      },
    );
    if (installsDictionary) {
      await MagicDictionaryDownloader.writeFileDigestMarker(
        path.join(target, lexicalName),
      );
    }
    final stagedDb = File(path.join(staging, dbName));
    if (!await stagedDb.exists()) return canReplaceTalmud;
    await _deleteDbFamily(path.join(target, dbName));
    for (final suffix in _dbFileSuffixes.where((s) => s.isNotEmpty)) {
      final sidecar = File(path.join(staging, '$dbName$suffix'));
      if (await sidecar.exists()) {
        await sidecar.rename(path.join(target, '$dbName$suffix'));
      }
    }
    await stagedDb.rename(path.join(target, dbName));
    return canReplaceTalmud;
  }

  /// תיקיית הגיבוי הזמני של ה-DB בזמן עדכון. שם קבוע: ריצה שנהרגה באמצע
  /// משאירה גיבוי יתום (כל ה-DB), ושם ייחודי לכל ריצה היה מצבר עותק על עותק.
  /// פרטית למשתמש ([userTempName]): בלינוקס /tmp משותף לכל המשתמשים.
  static String get dbBackupDirPath =>
      path.join(_tempRoot, userTempName(_dbBackupDirName));

  static const _dbBackupDirName = 'otzaria_db_backup';

  /// גיבוי שלנו: השם הנוכחי, או שם של גרסה קודמת (בלי uid, או עם timestamp).
  /// גיבוי של משתמש אחר (`otzaria_db_backup-<uid>`) אינו שלנו לשחזר או למחוק.
  static bool _isOwnDbBackupName(String name) =>
      name == path.basename(dbBackupDirPath) ||
      name == _dbBackupDirName ||
      name.startsWith('${_dbBackupDirName}_');

  /// משחזר גיבוי PDF יתום. בהתנגשות משאיר את שני העותקים במקומם.
  static Future<bool> _recoverLegacyTalmudReplacement(
    String libraryPath, {
    bool onlyIfTargetMissing = false,
  }) async {
    final target = path.join(
      libraryPath,
      DatabaseConstants.talmudBavliFolderName,
    );
    try {
      final previous = '$target.replaced';
      final previousType = await FileSystemEntity.type(
        previous,
        followLinks: false,
      );
      final targetType = await FileSystemEntity.type(
        target,
        followLinks: false,
      );
      if (previousType == FileSystemEntityType.notFound) {
        return targetType == FileSystemEntityType.notFound ||
            targetType == FileSystemEntityType.directory;
      }
      if (previousType != FileSystemEntityType.directory) return false;
      if (targetType == FileSystemEntityType.notFound) {
        await Directory(previous).rename(target);
        return true;
      }
      if (onlyIfTargetMissing || targetType != FileSystemEntityType.directory) {
        return false;
      }
      final missing = <(FileSystemEntity, String)>[];
      if (!await _planLegacyTalmudRecovery(previous, target, missing)) {
        return false;
      }
      for (final (entity, destination) in missing) {
        if (await FileSystemEntity.type(destination, followLinks: false) !=
            FileSystemEntityType.notFound) {
          return false;
        }
        await entity.rename(destination);
      }
      await Directory(previous).delete(recursive: true);
      return true;
    } on FileSystemException catch (error) {
      debugPrint('[EmptyLibrary] שחזור גיבוי התלמוד נדחה: $error');
      return false;
    }
  }

  static Future<bool> _planLegacyTalmudRecovery(
    String from,
    String to,
    List<(FileSystemEntity, String)> missing,
  ) async {
    await for (final entity in Directory(from).list(followLinks: false)) {
      final destination = path.join(to, path.basename(entity.path));
      final type = await FileSystemEntity.type(destination, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        missing.add((entity, destination));
      } else if (entity is Directory &&
          type == FileSystemEntityType.directory) {
        if (!await _planLegacyTalmudRecovery(
          entity.path,
          destination,
          missing,
        )) {
          return false;
        }
      } else if (entity is File && type == FileSystemEntityType.file) {
        if (await entity.length() != await File(destination).length() ||
            !await _sameLegacyPdfContents(entity.path, destination)) {
          return false;
        }
      } else if (entity is Link && type == FileSystemEntityType.link) {
        if (await entity.target() != await Link(destination).target()) {
          return false;
        }
      } else {
        return false;
      }
    }
    return true;
  }

  static Future<bool> _sameLegacyPdfContents(String first, String second) =>
      Isolate.run(
        () async =>
            await sha256OfFileFast(first) == await sha256OfFileFast(second),
      );

  /// מטפל בגיבויים יתומים מריצות שנהרגו (השם הקבוע וגם שמות ישנים עם
  /// timestamp): אם בספרייה [dir] אין seforim.db — מחזיר אותו מהגיבוי שבו
  /// הקובץ החדש ביותר; כל שאר הגיבויים נמחקים. נקרא בעלייה ולפני כל גיבוי חדש.
  ///
  /// [onlyIfDbMissing] — לעלייה: כש-seforim.db קיים נמחק רק הגיבוי בשם הקבוע,
  /// בלי לסרוק את כל תיקיית ה-temp; שמות ישנים נמחקים לפני הגיבוי הבא.
  static Future<void> recoverOrphanedDbBackup(
    String dir, {
    bool onlyIfDbMissing = false,
  }) => _withLibraryOperationLocks(
    dir,
    () => _recoverOrphanedDbBackupLocked(dir, onlyIfDbMissing: onlyIfDbMissing),
    createDirectories: false,
  );

  static Future<void> _recoverOrphanedDbBackupLocked(
    String dir, {
    bool onlyIfDbMissing = false,
  }) async {
    await _restoreOrphanedDbBackup(dir, onlyIfDbMissing: onlyIfDbMissing);
    // השוואת קובצי PDF קיימים יכולה להמתין עד להחלפתם.
    await _recoverLegacyTalmudReplacement(
      dir,
      onlyIfTargetMissing: onlyIfDbMissing,
    );
  }

  static Future<void> _restoreOrphanedDbBackup(
    String dir, {
    required bool onlyIfDbMissing,
  }) async {
    final dbName = DatabaseConstants.databaseFileName;
    // כתיבה שנהרגה באמצע משאירה `.new` בגודל ה-DB המלא; אין ממנו המשך,
    // וכך גם תיקיית הביניים של ייבוא שנקטע.
    await _deleteDbFamily(_dbTempPathFor(path.join(dir, dbName)));
    await _deleteEntity(stagingDirFor(dir));
    final dbMissing = !await File(path.join(dir, dbName)).exists();
    if (onlyIfDbMissing && !dbMissing) {
      await _deleteEntity(dbBackupDirPath);
      return;
    }
    // list ולא listSync: סריקת temp (אלפי פריטים) חוסמת את ה-isolate הראשי.
    final backups = await Directory(_tempRoot)
        .list()
        .where((e) => e is Directory)
        .cast<Directory>()
        .where((d) => _isOwnDbBackupName(path.basename(d.path)))
        .toList();
    if (backups.isEmpty) return;
    Directory? newest;
    if (dbMissing) {
      DateTime? newestTime;
      for (final backup in backups) {
        final db = File(path.join(backup.path, dbName));
        if (!await db.exists()) continue;
        final modified = await db.lastModified();
        if (newestTime == null || modified.isAfter(newestTime)) {
          newest = backup;
          newestTime = modified;
        }
      }
    }
    // ההחזרה קודמת למחיקה: אם היא נכשלת (הספרייה על כונן שהוסר) הגיבויים
    // נשארים על הדיסק במקום להימחק בלי שה-DB חזר.
    if (newest != null) await _restoreDatabaseFiles(newest.path, dir);
    for (final backup in backups) {
      if (backup.path == newest?.path) continue;
      // ב-Linux /tmp משותף לכל המשתמשים: גיבוי של משתמש אחר אינו שלנו למחוק,
      // ובלי הדילוג הזה כשל ההרשאה היה מפיל כל עדכון ספרייה.
      try {
        await _discardBackupDir(backup.path);
      } on FileSystemException catch (e) {
        debugPrint(
          '[EmptyLibrary] דילוג על גיבוי שאינו נגיש: ${backup.path} ($e)',
        );
      }
    }
  }

  /// מעביר את seforim.db (ולוואיו) מ-[dir] לתיקיית גיבוי זמנית. מחזיר את נתיב
  /// תיקיית הגיבוי, או null אם אין seforim.db לגבות.
  Future<String?> _backupDatabaseFiles(String dir) async {
    await _recoverOrphanedDbBackupLocked(dir);
    final dbFile = File(path.join(dir, DatabaseConstants.databaseFileName));
    if (!await dbFile.exists()) return null;
    final backup = await Directory(dbBackupDirPath).create(recursive: true);
    // גיבוי אטומי: אם הזזת קובץ נכשלת באמצע (seforim.db כבר הוזז אך לוואי לא),
    // מחזירים את מה שכבר הוזז ואז זורקים — אחרת הספרייה נשארת בלי DB ראשי.
    try {
      for (final suffix in _dbFileSuffixes) {
        final f = File('${dbFile.path}$suffix');
        if (await f.exists()) {
          await _moveFile(
            f,
            path.join(
              backup.path,
              '${DatabaseConstants.databaseFileName}$suffix',
            ),
          );
        }
      }
    } catch (_) {
      await _restoreDatabaseFiles(backup.path, dir);
      rethrow;
    }
    return backup.path;
  }

  /// מעביר קובץ בלי לפרסם עותק חלקי גם כשהנתיבים נמצאים בכרכים שונים.
  static Future<void> _moveFile(File file, String destPath) async {
    try {
      await file.rename(destPath);
      return;
    } on FileSystemException catch (error) {
      final crossDevice = Platform.isWindows ? 17 : 18;
      if (error.osError?.errorCode != crossDevice) rethrow;
    }
    final staging = await Directory(path.dirname(destPath))
        .createTemp('.otzaria-db-copy-');
    try {
      final copy = await file.copy(
        path.join(staging.path, path.basename(destPath)),
      );
      await copy.rename(destPath);
      await file.delete();
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException catch (_) {}
    }
  }

  /// עותקים שהבורר יצר במטמון בגרסאות קודמות הכפילו את נפח הספרייה על
  /// המכשיר (issue #1360); נמחקים בסוף כל ייבוא, גם בכשל.
  static Future<void> clearFilePickerCache() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {}
  }

  /// משחזר את קבצי ה-DB מתיקיית הגיבוי חזרה אל [dir] (דורס אם קיים).
  static Future<void> _restoreDatabaseFiles(
    String backupDir,
    String dir,
  ) async {
    for (final suffix in _dbFileSuffixes) {
      final name = '${DatabaseConstants.databaseFileName}$suffix';
      final backupFile = File(path.join(backupDir, name));
      if (await backupFile.exists()) {
        await _moveFile(backupFile, path.join(dir, name));
      }
    }
    await _discardBackupDir(backupDir);
  }

  static Future<void> _discardBackupDir(String backupDir) async {
    final d = Directory(backupDir);
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// [imported] — הרכיבים שהייבוא התקין; אז המצב הסופי נושא דוח רכיבים.
  Future<void> _handleDirectorySelection(
    String directoryPath,
    Emitter<EmptyLibraryState> emit, {
    Set<LibraryComponent>? imported,
  }) async {
    try {
      final directory = Directory(directoryPath);
      if (!await directory.exists()) {
        emit(
          _error(
            errorMessage: 'התיקייה לא קיימת: $directoryPath',
            selectedPath: directoryPath,
          ),
        );
        return;
      }

      // מחפש את המסד בתיקייה שנבחרה (ללא חיפוש עמוק)
      final dbFilePath = path.join(
        directoryPath,
        DatabaseConstants.databaseFileName,
      );
      final dbFile = File(dbFilePath);

      if (!await dbFile.exists()) {
        emit(
          _error(
            errorMessage:
                'לא נמצא מסד הנתונים ${DatabaseConstants.databaseFileName} בתיקייה שנבחרה.',
            selectedPath: directoryPath,
          ),
        );
        return;
      }

      await Settings.setValue(SettingsRepository.keyLibraryPath, directoryPath);
      await Settings.setValue(SettingsRepository.keyLibraryFolderName, '');
      // נקה override קודם אם קיים
      await Settings.setValue(SettingsRepository.keyDbEffectivePath, '');

      final present = imported == null
          ? null
          : await _presentComponents(directoryPath);
      if (imported?.contains(LibraryComponent.libraryDb) == true) {
        DbReadWorker.corruptDatabaseDetected.value = false;
      }
      emit(
        EmptyLibraryDirectorySelected(
          selectedPath: directoryPath,
          importReport: imported == null
              ? null
              : LibraryImportReport(
                  imported: imported,
                  // האינדקס נבנה בתוכנה כשאינו בחבילה, ולכן אינו רכיב חסר.
                  missing: {
                    for (final component in LibraryComponent.values)
                      if (component != LibraryComponent.searchIndex &&
                          component != LibraryComponent.talmudBavli &&
                          !imported.contains(component) &&
                          !present!.contains(component))
                        component,
                  },
                ),
        ),
      );
    } catch (e) {
      emit(
        _error(
          errorMessage: 'שגיאה בבדיקת התיקייה: $e',
          selectedPath: directoryPath,
        ),
      );
    }
  }

  /// בודק זמינות אחסון, ואחרי זיהוי הנכסים וקבצי ההמשך גם מקום פנוי.
  Future<String?> _checkSpaceForDownload({
    DownloadSpace? downloadSpace,
    List<_DownloadAsset>? assets,
    String? libraryPath,
    String? downloadDir,
  }) async {
    final checker = downloadSpaceChecker;
    if (checker != null) return checker(downloadSpace?.peak);

    // הספרייה שמורה על כרטיס SD שאינו זמין כרגע — הורדה חדשה תיצור ספרייה
    // כפולה באחסון הפנימי, לכן חוסמים ומסבירים.
    final sdRoot = Platform.isAndroid
        ? Settings.getValue<String>(SettingsRepository.keyAndroidLibraryRoot)
        : null;
    if (sdRoot != null &&
        sdRoot.isNotEmpty &&
        !await Directory(sdRoot).exists()) {
      return 'הספרייה שלך שמורה על כרטיס SD שאינו זמין כעת.\n'
          'יש להכניס את הכרטיס ולהפעיל מחדש את האפליקציה.';
    }

    if (assets == null || downloadSpace == null) return null;
    final sizes = <ArchiveSize>[];
    int? largestFile;
    for (final asset in assets) {
      final knownCompressed = asset.compressedSize > 0;
      final compressed = knownCompressed
          ? asset.compressedSize
          : asset.measuredSize.compressed;
      final contentSize = asset.isCompressed
          ? await _probeArchiveContentSize(asset)
          : (knownCompressed ? compressed : null);
      final measuredSize = knownCompressed
          ? null
          : asset.measuredSize.extracted;
      final extracted = asset.isMainDb
          ? estimatedDatabaseExtractedSize(
              compressed,
              firstFrameSize: contentSize ?? measuredSize,
            )
          : extractedSizeOf(
              compressed,
              archiveContentSize: contentSize ?? measuredSize,
              fallbackRatio: _fallbackExpansion(asset),
            );
      sizes.add((compressed: compressed, extracted: extracted));
      // גם כותרת ה-frame הראשון לבדה מספיקה להוכיח חריגה ממגבלת קובץ.
      if (!asset.isTar && contentSize != null) {
        largestFile = math.max(largestFile ?? 0, contentSize);
      }
    }

    final target =
        libraryPath ??
        _defaultLibraryPathOverride ??
        await AppPaths.getDefaultLibraryPath();

    if (Platform.isAndroid &&
        exceedsFat32FileLimit(largestFile) &&
        !await AndroidStorageService.volumeSupportsLargeFiles(target)) {
      return 'כרטיס ה-SD מפורמט ב-FAT32, שאינו תומך בקבצים מעל 4GB — '
          'וקובץ הספרייה (${formatMegabytesLtr(largestFile!, fractionDigits: 0)}) '
          'גדול מכך.\n'
          'יש לבחור באחסון הפנימי, או לפרמט את הכרטיס ל-exFAT.';
    }

    final tempPath = downloadDir ?? await _downloadDirFor(target);
    final temp = await _diskSpaceProvider(tempPath);
    final library = await _diskSpaceProvider(target);
    final sameVolume = isSameVolume(
      tempPath,
      temp,
      target,
      library,
      isAndroid: Platform.isAndroid,
    );
    // שיא החיבור מסתיים לפני החילוץ; רק הארכיונים המחוברים נשארים לחילוץ.
    return insufficientSpaceMessage([
      if (sameVolume)
        VolumeSpaceNeed(
          label: 'הורדה וחילוץ הספרייה',
          volumeId: library.volumeId,
          requiredBytes: withSafetyMargin(
            math.max(
              downloadSpace.peak,
              downloadSpace.retained + peakExtractionGrowth(sizes),
            ),
          ),
          freeBytes: library.freeBytes,
        )
      else ...[
        VolumeSpaceNeed(
          label: 'קבצי ההורדה הזמניים',
          volumeId: null,
          requiredBytes: withSafetyMargin(downloadSpace.peak),
          freeBytes: temp.freeBytes,
        ),
        VolumeSpaceNeed(
          label: 'תיקיית הספרייה',
          volumeId: null,
          requiredBytes: withSafetyMargin(
            sizes.fold<int>(0, (sum, s) => sum + s.extracted),
          ),
          freeBytes: library.freeBytes,
        ),
      ],
    ]);
  }

  static double _fallbackExpansion(_DownloadAsset asset) {
    if (asset.isTar) return ExpansionFallback.pdfArchive;
    if (asset.outputFileName ==
        DatabaseConstants.externalCatalogDatabaseFileName) {
      return ExpansionFallback.catalog;
    }
    return ExpansionFallback.database;
  }

  /// ה-DB גדול ומפוצל: קוראים רק כותרת 18 בייטים של החלק הראשון.
  /// לנכסים קטנים אחרים בודקים כרגיל את כל ה-frames.
  Future<int?> _probeArchiveContentSize(_DownloadAsset asset) async {
    if (asset.isMainDb) {
      final split = asset.split;
      final url = split != null && split.parts.isNotEmpty
          ? split.parts.first.downloadUrl
          : asset.resolvedUrl ?? asset.url;
      return probeZstdFrameContentSize(
        url,
        client: _httpClient,
        timeout: downloadConnectTimeout,
      );
    }
    if (asset.split != null ||
        asset.compressedSize <= 0 ||
        asset.compressedSize > zstdSizeProbeMaxBytes) {
      return null;
    }
    final url = asset.resolvedUrl;
    if (url == null) return null;
    try {
      final response = await sendGetFollowingRedirects(
        createDownloadClient(_httpClient),
        Uri.parse(url),
        headers: {'Range': 'bytes=0-${asset.compressedSize - 1}'},
        stallTimeout: downloadConnectTimeout,
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.listen((_) {}).cancel();
        return null;
      }
      return await readZstdArchiveContentSize(
        response.stream,
        compressedSize: asset.compressedSize,
      ).timeout(downloadConnectTimeout);
    } catch (_) {
      return null;
    }
  }

  Future<void> _onCheckDiskSpaceRequested(
    CheckDiskSpaceRequested event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    _downloadDisabledReason = await _checkSpaceForDownload();
    if (state is EmptyLibraryInitial) {
      emit(
        EmptyLibraryInitial(downloadDisabledReason: _downloadDisabledReason),
      );
    } else if (state is EmptyLibraryError) {
      emit(
        _error(
          errorMessage: state.errorMessage,
          selectedPath: state.selectedPath,
        ),
      );
    }
  }

  /// שומר את מיקום האחסון שנבחר ומריץ מחדש את בדיקת המקום הפנוי עבור היעד
  /// החדש (הורדה וחילוץ ינותבו לשם דרך getDefaultLibraryPath).
  Future<void> _onStorageLocationSelected(
    StorageLocationSelected event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    await AppPaths.setAndroidLibraryRoot(event.libraryRoot);
    _downloadDisabledReason = await _checkSpaceForDownload();
    emit(EmptyLibraryInitial(downloadDisabledReason: _downloadDisabledReason));
  }

  /// מייצר EmptyLibraryError תמיד עם downloadDisabledReason הנוכחי.
  EmptyLibraryError _error({String? errorMessage, String? selectedPath}) =>
      EmptyLibraryError(
        errorMessage: errorMessage,
        selectedPath: selectedPath,
        downloadDisabledReason: _downloadDisabledReason,
      );

  Future<void> _onDownloadLibraryRequested(
    DownloadLibraryRequested event,
    Emitter<EmptyLibraryState> emit,
  ) => NativeIncidentContext.track(IncidentActivity.libraryUpdate, () async {
    _httpClient.forget();
    emit(EmptyLibraryLoading(selectedPath: event.targetPath));
    try {
      final libraryPath =
          event.targetPath ??
          _defaultLibraryPathOverride ??
          await AppPaths.getDefaultLibraryPath();
      await _withLibraryOperationLocks(libraryPath, () async {
        if (await File(_dbPathIn(libraryPath)).exists()) {
          // A retry may target an existing installation even from the setup
          // screen. Retain its full SQLite family until every asset succeeds.
          await _updateLibraryLocked(
            UpdateLibraryRequested(
              targetPath: libraryPath,
              existingLibraryPath: libraryPath,
            ),
            emit,
          );
        } else {
          await _downloadLibrary(libraryPath, emit);
        }
      });
    } catch (e, st) {
      _logError('Library Download Error', e, st);
      // קבצי ה-temp נשמרים בכוונה — ישמשו ל-resume בניסיון הבא
      emit(
        EmptyLibraryError(
          errorMessage: await _downloadFailureMessage(
            e,
            LibraryMessages.libraryDownloadFailed,
          ),
        ),
      );
    }
  });

  /// תעודת השרת נדחתה, גם כשמנגנון ה-retry של ההורדה עטף את השגיאה.
  @visibleForTesting
  static bool isCertificateRejected(Object error) =>
      _certificateFailure(error) != null;

  static String? _certificateFailure(Object error) {
    final cause = error is PatchNetworkException ? error.cause : error;
    final message = cause is HandshakeException ? cause.osError?.message : null;
    return message != null && message.contains('CERTIFICATE_VERIFY_FAILED')
        ? message
        : null;
  }

  /// הבטחת המשך רק כשההורדה נקטעה (רשת או מכסת הרקע) ונשמר קובץ חלקי.
  Future<String> _downloadFailureMessage(Object error, String fallback) async {
    if (error is LibraryDbNotReleased) return error.message;
    if (error is LibrarySuspendFailed) return error.message;
    final certificateFailure = _certificateFailure(error);
    if (certificateFailure != null) {
      // תעודה פגה מצביעה בדרך כלל על שעון מחשב שגוי או תעודת סינון ישנה.
      return certificateFailure.contains('certificate has expired')
          ? LibraryMessages.libraryDownloadCertificateExpired
          : LibraryMessages.libraryDownloadCertificateRejected;
    }
    if (error is _LibraryReleaseTransportFailure) {
      return LibraryMessages.invalidLibraryReleaseResponse;
    }
    if (error case FormatException(source: final String source)
        when source.trimLeft().startsWith('<')) {
      return LibraryMessages.invalidLibraryReleaseResponse;
    }
    final osCode = error is FileSystemException
        ? error.osError?.errorCode
        : null;
    // קודי Win32 ו-errno חופפים, אבל משמעותם שונה.
    if (Platform.isWindows ? osCode == 112 || osCode == 39 : osCode == 28) {
      return LibraryMessages.libraryDownloadDiskFull;
    }
    final cause = error is PatchDownloadCancelled && _foregroundTimedOut
        ? LibraryMessages.backgroundTimeLimitReached
        : error is PatchDownloadCancelled && _downloadCancelled
        ? 'הפעולה בוטלה'
        : PatchDownloader.isTransientNetworkError(error)
        ? LibraryMessages.updateNetworkInterrupted
        : null;
    if (cause != null &&
        await _hasReusableAssets(_downloadAssets, _downloadDir)) {
      return '${LibraryMessages.downloadPausedResumable}\n$cause';
    }
    return fallback;
  }

  /// מוריד ומחלץ את חבילת הספרייה המלאה אל [libraryPath]. זורק בכשל אמיתי;
  /// כשל מקום פנוי פולט שגיאה ומחזיר בלי DirectorySelected (לבדיקת המצב אצל הקורא).
  Future<void> _downloadLibrary(
    String libraryPath,
    Emitter<EmptyLibraryState> emit,
  ) async {
    _foregroundTimedOut = false;
    _downloadCancelled = false;
    _checkDownloadCancelled();
    _downloadAssets = const [];
    _downloadDir = await _downloadDirFor(libraryPath);
    _checkDownloadCancelled();
    _foregroundWork.acquire(
      this,
      notice: (
        channelName: LibraryMessages.libraryDownloadNotificationChannel,
        title: LibraryMessages.libraryDownloadNotificationTitle,
        text: LibraryMessages.libraryDownloadNotificationText,
      ),
      onTimeout: () => _foregroundTimedOut = true,
      userInitiated: true,
    );
    try {
      final latestAsset = await _fetchLatestDatabaseAsset();

      // ה-API מוסר את הנכס המועדף ואת ה-digest שלו; בכשל — כתובת ה-latest.
      MagicDictionaryRelease? lexicalRelease;
      try {
        lexicalRelease = await MagicDictionaryDownloader(client: _httpClient)
            .fetchLatestRelease();
      } catch (e) {
        debugPrint('איתור release של המילון נכשל: $e');
      }

      // שלושת הקבצים מורדים יחד ואז מחולצים יחד. פס ההתקדמות בשני השלבים
      // מתייחס לסכום שלושתם; רק כותרת המשנה משתנה לפי הקובץ הנוכחי.
      final assets = <_DownloadAsset>[
        _DownloadAsset(
          url: latestAsset.downloadUrl,
          measuredSize: measuredDatabaseArchive,
          tempFileName: 'otzaria_${latestAsset.assetName}',
          downloadTitle: 'מוריד את ספריית אוצריא',
          extractTitle: 'מחלץ את ספריית אוצריא',
          isTar: false,
          outputFileName: DatabaseConstants.databaseFileName,
          isMainDb: true,
          split: latestAsset.split,
          sha256: latestAsset.sha256,
        ),
        _DownloadAsset(
          url: 'https://github.com/Otzaria/otzar-HB_catalog/releases/latest/download/otzar-HB_catalog.db.zst',
          measuredSize: measuredCatalogArchive,
          tempFileName: 'otzaria_otzar-HB_catalog.db.zst',
          downloadTitle: 'מוריד את הקטלוגים',
          extractTitle: 'מחלץ את הקטלוגים',
          isTar: false,
          outputFileName: DatabaseConstants.externalCatalogDatabaseFileName,
        ),
        // מילון החיפוש המקורב — אינו דחוס ו-best-effort: כשל אינו חוסם כניסה
        // לספרייה (החיפוש המקורב יפעל ללא הרחבה מורפולוגית).
        _DownloadAsset(
          url:
              lexicalRelease?.downloadUrl.toString() ??
              'https://github.com/Otzaria/SeforimMagicIndexer/releases/latest/download/${DatabaseConstants.lexicalReleaseAssetFileNames.first}',
          measuredSize: measuredLexicalArchive,
          tempFileName: 'otzaria_lexical.db',
          downloadTitle: 'מוריד מילון לחיפוש המקורב',
          extractTitle: 'מתקין מילון לחיפוש המקורב',
          isTar: false,
          outputFileName: DatabaseConstants.lexicalDatabaseFileName,
          isCompressed: false,
          optional: true,
          sha256: lexicalRelease?.sha256,
        ),
      ];
      _downloadAssets = assets;

      emit(
        const EmptyLibraryDownloading(progress: 0.0, message: 'מתחבר לשרת...'),
      );

      // פתרון redirect-ים מראש (package:http מאבד את ה-Range בעת redirect) +
      // קריאת גודל כל קובץ דחוס, לחישוב פס התקדמות וזמן משוער מאוחדים.
      for (final asset in assets) {
        if (asset.skipped) continue;
        final split = asset.split;
        if (split != null) {
          // גודל וזהות של נכס מפוצל באים מהמניפסט; לכל חלק כתובת משלו.
          asset.compressedSize = split.size;
          asset.identity = 'split|${split.sha256}';
          continue;
        }
        try {
          final resolved = await _resolveRedirectWithSize(asset.url);
          asset.resolvedUrl = resolved.url;
          asset.compressedSize = resolved.size;
          asset.identity = resolved.identity;
          asset.releaseTag = resolved.releaseTag;
        } catch (e) {
          if (!asset.optional) rethrow;
          debugPrint('פתרון כתובת ${asset.tempFileName} (אופציונלי) נכשל: $e');
          asset.skipped = true;
        }
      }
      final grandTotal = assets.fold<int>(
        0,
        (sum, a) => sum + a.compressedSize,
      );

      // הנכסים מורדים לפי הסדר; ארכיון מפוצל נשמר בחלקיו עד החילוץ.
      final activeAssets = assets.where((asset) => !asset.skipped).toList();
      final location = await selectLibraryDownloadDir(
        preferredDir: _downloadDir,
        legacyDir: Directory.systemTemp.path,
        hasReusable: (directory) => _hasReusableAssets(activeAssets, directory),
        checkSpace: (directory) async => _checkSpaceForDownload(
          downloadSpace: await _downloadSpaceForAssets(activeAssets, directory),
          assets: activeAssets,
          libraryPath: libraryPath,
          downloadDir: directory,
        ),
      );
      _checkDownloadCancelled();
      if (location.spaceError case final spaceError?) {
        emit(_error(errorMessage: spaceError));
        return;
      }
      _downloadDir = location.directory;

      // יצירת תיקיית הספרייה אם לא קיימת
      final libraryDir = Directory(libraryPath);
      if (!await libraryDir.exists()) {
        await libraryDir.create(recursive: true);
      }
      await Directory(_downloadDir).create(recursive: true);

      // שלב 1 — הורדת כל הקבצים יחד (פס וזמן משוער מאוחדים). הזמן המשוער כולל
      // גם את החיבור והחילוץ שאחרי ההורדה.
      final eta = _EtaLine(
        grandTotal > 0 && activeAssets.every((a) => a.compressedSize > 0)
            ? (DownloadEtaEstimator()..planPhases([
                for (final asset in activeAssets) asset.extractPhase,
              ]))
            : null,
      );
      // בלי דיווחי התקדמות (תקיעה, חיבור חלקים) השורה עדיין מתעדכנת.
      final etaTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!emit.isDone) eta.refresh?.call();
      });
      try {
        await _downloadAndExtractAssets(
          assets: assets,
          grandTotal: grandTotal,
          libraryPath: libraryPath,
          eta: eta,
          emit: emit,
        );
      } finally {
        etaTicker.cancel();
      }
      _checkDownloadCancelled();

      emit(
        const EmptyLibraryExtracting(
          selectedPath: '',
          progress: 1.0,
          message: 'החילוץ הושלם',
        ),
      );

      await Settings.setValue(SettingsRepository.keyLibraryPath, libraryPath);
      await Settings.setValue(SettingsRepository.keyLibraryFolderName, '');
      // ניקוי override Android — ה-DB החדש נמצא ישירות בספרייה
      await Settings.setValue(SettingsRepository.keyDbEffectivePath, '');

      if (!_accessGate.isSuspending) {
        DbReadWorker.corruptDatabaseDetected.value = false;
      }
      emit(EmptyLibraryDirectorySelected(selectedPath: libraryPath));
    } finally {
      _foregroundWork.release(this);
    }
  }

  Future<DownloadSpace> _downloadSpaceForAssets(
    List<_DownloadAsset> assets,
    String directory,
  ) async {
    final downloader = _createDownloader();
    DownloadSpace total = (peak: 0, retained: 0);
    for (final asset in assets) {
      final measuredBytes = asset.measuredSize.compressed;
      final space = asset.compressedSize > 0
          ? await additionalDownloadSpace(
              downloader: downloader,
              destPath: path.join(directory, asset.tempFileName),
              identity: asset.identity!,
              size: asset.compressedSize,
              url: asset.resolvedUrl ?? asset.url,
              sha256: asset.sha256,
              split: asset.split,
            )
          : (peak: measuredBytes, retained: measuredBytes);
      total = (
        peak: math.max(total.peak, total.retained + space.peak),
        retained: total.retained + space.retained,
      );
    }
    return total;
  }

  static Future<bool> _hasReusableAssets(
    List<_DownloadAsset> assets,
    String directory,
  ) async {
    for (final asset in assets) {
      final identity = asset.identity;
      if (asset.skipped || identity == null) continue;
      if (await hasReusableDownload(
        destPath: path.join(directory, asset.tempFileName),
        identity: identity,
        size: asset.compressedSize,
        split: asset.split,
      )) {
        return true;
      }
    }
    return false;
  }

  Future<void> _downloadAndExtractAssets({
    required List<_DownloadAsset> assets,
    required int grandTotal,
    required String libraryPath,
    required _EtaLine eta,
    required Emitter<EmptyLibraryState> emit,
  }) async {
    var downloadedBase = 0;
    for (final asset in assets) {
      _checkDownloadCancelled();
      if (!asset.skipped) {
        try {
          await _downloadAsset(
            asset: asset,
            cumulativeBase: downloadedBase,
            grandTotal: grandTotal,
            eta: eta,
            emit: emit,
          );
        } catch (e) {
          eta.estimator?.endPhase();
          if (e is PatchDownloadCancelled) rethrow;
          if (!asset.optional) rethrow;
          debugPrint('הורדת ${asset.tempFileName} (אופציונלי) נכשלה: $e');
          asset.skipped = true;
          eta.estimator?.dropPhase(asset.extractPhase.id);
        }
      }
      downloadedBase += asset.compressedSize;
      // נכס אופציונלי שדולג/נכשל לא פלט את המשקל שלו — משלימים את הפס כדי
      // שלא ייתקע מתחת ל-100% לפני המעבר לחילוץ (best-effort: שקוף למשתמש).
      if (asset.skipped && grandTotal > 0) {
        emit(
          EmptyLibraryDownloading(
            progress: (downloadedBase / grandTotal).clamp(0.0, 1.0),
            message: asset.downloadTitle,
          ),
        );
      }
    }

    eta.estimator?.finishDownload();

    // שלב 2 — חילוץ כל הקבצים יחד (פס מאוחד, משוקלל לפי הגודל הדחוס)
    var extractBase = 0;
    for (final asset in assets) {
      _checkDownloadCancelled();
      if (!asset.skipped) {
        try {
          await _extractAsset(
            asset: asset,
            weightBase: extractBase,
            totalWeight: grandTotal,
            outputDir: libraryPath,
            eta: eta,
            emit: emit,
          );
        } catch (e) {
          if (e is PatchDownloadCancelled) rethrow;
          if (!asset.optional) rethrow;
          debugPrint('חילוץ ${asset.tempFileName} (אופציונלי) נכשל: $e');
          asset.skipped = true;
        } finally {
          eta.estimator?.endPhase();
        }
      }
      extractBase += asset.compressedSize;
    }
  }

  /// מוריד קובץ דחוס יחיד (עם resume) ומדווח התקדמות מאוחדת על פני כל
  /// הקבצים: [cumulativeBase] = סכום הגדלים הדחוסים של הקבצים שכבר הורדו
  /// במלואם, [grandTotal] = סך הגדלים הדחוסים של כל הקבצים.
  Future<void> _downloadAsset({
    required _DownloadAsset asset,
    required int cumulativeBase,
    required int grandTotal,
    required _EtaLine eta,
    required Emitter<EmptyLibraryState> emit,
  }) async {
    final tempPath = _downloadPathOf(asset);
    final tempFile = File(tempPath);
    final identity = asset.identity ??=
        '${asset.resolvedUrl}|${asset.compressedSize}';

    // הבייטים שהיו כבר על הדיסק כשההורדה חודשה (0 = הורדה חדשה). נקבע סופית
    // אחרי טיפול בקוד התגובה, ומשמש להצגת חיווי "ממשיך הורדה".
    var resumeFromBytes = await _reusableDownloadOffset(
      tempFile,
      identity,
      asset.compressedSize,
    );

    final split = asset.split;
    // סופי החלקים (פרט לאחרון): אחרי כל אחד יש שקט ידוע עד תחילת החלק הבא.
    final partEnds = <int>{};
    if (split != null) {
      var end = 0;
      for (final part in split.parts.take(split.parts.length - 1)) {
        partEnds.add(end += part.size);
      }
    }
    var downloadedBytes = 0;
    var sawProgress = false;
    var postDownloadStarted = false;
    // תחילת האימות הרץ (צירוף הטווחים ו-sha256 של חלק או של הקובץ); null
    // כשאין אימות מדווח כעת.
    int? verifyFrom;

    // מדווח התקדמות מאוחדת לפי הבייטים שהורדו עד כה בקובץ הנוכחי.
    void emitProgress() {
      if (grandTotal <= 0) {
        emit(
          EmptyLibraryDownloading(progress: 0.0, message: asset.downloadTitle),
        );
        return;
      }
      final cumulative = cumulativeBase + downloadedBytes;
      final etaText = eta.estimator?.statusText();
      final etaLine = etaText != null ? '\n$etaText' : '';
      final resumeLine = resumeFromBytes > 0
          ? '\nממשיך הורדה מ-${formatMegabytesLtr(resumeFromBytes)}'
          : '';
      emit(
        EmptyLibraryDownloading(
          progress: (cumulative / grandTotal).clamp(0.0, 1.0),
          message:
              '${asset.downloadTitle}$resumeLine\n'
              '${formatMegabytesProgressHebrew(cumulative, grandTotal)}$etaLine',
        ),
      );
    }

    // המונה כולל בייטים שכבר היו על הדיסק; המעריך מבחין בהם לפי הקפיצה.
    void onProgress(int downloaded) {
      final firstReport = !sawProgress;
      sawProgress = true;
      downloadedBytes = downloaded;
      final estimator = eta.estimator;
      if (verifyFrom != null) {
        verifyFrom = null;
        estimator?.endPhase();
      }
      if (estimator != null) {
        // הקובץ השלם לא אומת ומורד מחדש — חוזרים למצב הורדה רגיל.
        if (postDownloadStarted && downloaded < asset.compressedSize) {
          postDownloadStarted = false;
          estimator.endPhase();
        }
        estimator.addProgress(cumulativeBase + downloaded, grandTotal);
        if (!postDownloadStarted && downloaded >= asset.compressedSize) {
          postDownloadStarted = true;
          if (firstReport && (split != null || asset.sha256 != null)) {
            // קובץ שכבר היה שלם על הדיסק מאומת ממנו בלי דיווח התקדמות.
            estimator.startPhase(asset.hashPhase, tracksProgress: false);
          } else {
            estimator.pause();
          }
        } else if (partEnds.contains(downloaded)) {
          estimator.pause();
        }
      }
      emitProgress();
    }

    // בלי זה הפס עומד והזמן הנותר קפוא לאורך כל האימות (בחלק של ~2GB: עשרות
    // שניות). [total] בנכס מפוצל הוא גודל הארכיון כולו, ו-[verified] נמדד
    // מתחילתו.
    void onVerifyProgress(int verified, int total) {
      final estimator = eta.estimator;
      final from = verifyFrom;
      if (from == null) {
        // בדיווח מפוצל total הוא גודל הארכיון, אך האימות מתבצע לחלק יחיד.
        final phaseEnd = split == null
            ? total
            : partEnds.firstWhere(
                (end) => end >= verified,
                orElse: () => split.size,
              );
        if (phaseEnd <= verified || partEnds.contains(verified)) {
          emitProgress();
          return;
        }
        verifyFrom = verified;
        estimator?.startPhase(
          EtaPhase(asset.hashPhase.id, EtaPhaseKind.hash, phaseEnd - verified),
        );
      }
      estimator?.phaseProgress(verified - (from ?? verified));
      emitProgress();
    }

    eta.refresh = emitProgress;
    eta.estimator?.pause();

    // מנקה sidecar מהפורמט המקומי הישן. מכאן ואילך PatchDownloader מנהל
    // Range/If-Range, אימות 206/416, גודל, timeout וסגירת משאבים במקום אחד.
    await deleteDownloadSidecar(tempPath);
    final downloader = _createDownloader();
    await DownloadNetworkPolicy.instance.runResumable(
      () async {
        if (split != null) {
          // החלקים הם הארכיון: החילוץ קורא אותם ישירות, בלי עותק מחובר.
          asset.sourcePaths = await downloader.downloadSplitParts(
            split: split,
            destPath: tempPath,
            resumeToken: identity,
            onProgress: (downloaded, _) => onProgress(downloaded),
            onVerifyProgress: onVerifyProgress,
            isCancelled: () => _isDownloadCancelled,
          );
        } else {
          await downloader.downloadToFile(
            url: asset.resolvedUrl!,
            destPath: tempPath,
            expectedSize: asset.compressedSize > 0
                ? asset.compressedSize
                : null,
            expectedSha256: asset.sha256,
            resumeToken: identity,
            onProgress: (downloaded, _) => onProgress(downloaded),
            onVerifyProgress: onVerifyProgress,
            isCancelled: () => _isDownloadCancelled,
          );
        }
      },
      checkCancelled: _checkDownloadCancelled,
      onWaiting: () {
        eta.estimator?.pause();
        emit(
          EmptyLibraryDownloading(
            progress: grandTotal > 0
                ? ((cumulativeBase + downloadedBytes) / grandTotal).clamp(
                    0.0,
                    1.0,
                  )
                : 0,
            message: CommonMessages.waitingForWifi,
            cancellable: true,
          ),
        );
      },
    );
    eta.estimator
      ?..endPhase()
      ..pause();
  }

  /// המוריד של ההתקנה; גם אומדן המקום נשען עליו, כדי שתכנית הטווחים תהיה זהה.
  PatchDownloader _createDownloader() => PatchDownloader(
    decompress: (_) async => null,
    httpClient: createDownloadClient(_httpClient),
    connectTimeout: downloadConnectTimeout,
    stallTimeout: _downloadStallTimeout,
  );

  Future<int> _reusableDownloadOffset(
    File file,
    String identity,
    int expectedSize,
  ) async {
    return reusableDownloadBytes(file.path, identity, expectedSize);
  }

  /// מחלץ קובץ דחוס יחיד ומדווח התקדמות מאוחדת, משוקללת לפי הגודל הדחוס
  /// ([weightBase] = סכום הגדלים של הקבצים שכבר חולצו, [totalWeight] = סך
  /// הכול). החילוץ מדווח לפי בייטים דחוסים שנקראו, ולכן שקלול לפי הגודל
  /// הדחוס נותן פס התקדמות לינארי ומדויק על פני שלושת הקבצים.
  Future<void> _extractAsset({
    required _DownloadAsset asset,
    required int weightBase,
    required int totalWeight,
    required String outputDir,
    required _EtaLine eta,
    required Emitter<EmptyLibraryState> emit,
  }) async {
    final tempPath = _downloadPathOf(asset);
    var assetProgress = 0.0;

    void emitProgress() {
      final combined = totalWeight > 0
          ? ((weightBase + asset.compressedSize * assetProgress) / totalWeight)
                .clamp(0.0, 1.0)
          : assetProgress;
      final etaText = eta.estimator?.statusText();
      emit(
        EmptyLibraryExtracting(
          selectedPath: tempPath,
          progress: combined,
          cancellable: true,
          message: etaText != null
              ? '${asset.extractTitle}\n$etaText'
              : asset.extractTitle,
        ),
      );
    }

    void report(double progress) {
      assetProgress = progress;
      eta.estimator?.phaseProgress((asset.compressedSize * progress).round());
      emitProgress();
    }

    eta.estimator?.startPhase(asset.extractPhase, tracksProgress: true);
    eta.refresh = emitProgress;
    report(0.0);
    _checkDownloadCancelled();

    try {
      if (asset.isTar) {
        await _extractTalmudDownload(
          tempPath,
          outputDir,
          report,
          asset.sha256 ?? asset.releaseTag,
        );
      } else if (!asset.isCompressed) {
        // קובץ לא דחוס (lexical.db) — מועתק מ-temp ליעד ללא חילוץ.
        final outputPath = path.join(outputDir, asset.outputFileName!);
        String? digest;
        await _writeDbAtomically(
          outputPath,
          (staged) async {
            digest = await _copyDownloadedFile(tempPath, staged, report);
            if (asset.sha256 != null && digest != asset.sha256) {
              throw const FormatException('SHA-256 של הקובץ המועתק אינו תואם');
            }
          },
          verifySchema: false,
          maxOutputBytes: maxExtractedBytes,
          isCancelled: () => _isDownloadCancelled,
        );
        // בלי סימון גרסה, בדיקת העדכון הבאה תוריד את המילון מחדש בכל הפעלה.
        final version = asset.sha256 ?? asset.releaseTag ?? digest;
        if (asset.outputFileName == DatabaseConstants.lexicalDatabaseFileName) {
          if (version != null) {
            await MagicDictionaryDownloader.writeVersionMarker(
              outputPath,
              version,
            );
          } else {
            await MagicDictionaryDownloader.writeFileDigestMarker(outputPath);
          }
        }
        report(1.0);
      } else {
        final outputPath = path.join(outputDir, asset.outputFileName!);

        if (asset.isMainDb) {
          // הסגירה משחררת את ה-handle של seforim.db לפני מחיקתו והחלפתו;
          // מחיקת shm/wal (בתוך ההעברה האטומית) מונעת מ-SQLite לקרוא WAL ישן.
          await SqliteDataProvider.instance.dispose();
        }
        final split = asset.split;
        final parts = asset.sourcePaths;
        await _writeDbAtomically(
          outputPath,
          (dbTempPath) => split != null && parts != null
              ? _extractCompressedParts(
                  parts,
                  dbTempPath,
                  expectedSize: split.size,
                  expectedSha256: split.sha256,
                  onProgress: report,
                  maxOutputBytes: maxExtractedBytes,
                  isCancelled: () => _isDownloadCancelled,
                )
              : _extractCompressedDatabase(
                  tempPath,
                  dbTempPath,
                  report,
                  maxOutputBytes: maxExtractedBytes,
                  isCancelled: () => _isDownloadCancelled,
                ),
          verifySchema: asset.isMainDb,
          maxOutputBytes: maxExtractedBytes,
          isCancelled: () => _isDownloadCancelled,
        );
      }
    } on Exception catch (e) {
      if (asset.split != null) {
        // גודל/sha256 של השלם, פענוח או בדיקת התקינות נכשלו: בתי החלקים
        // נשמרים, אך הניסיון הבא מאמת כל חלק מחדש ומוריד רק חלק פגום — כמו
        // כשל חיבור החלקים עד כה.
        if (e is FormatException || e is PatchDownloadException) {
          await PatchDownloader.invalidateSplitParts(tempPath);
        }
      } else if (e is FormatException) {
        // חילוץ שנכשל על קובץ שלם (פגום/franken) משאיר temp שיגרום לדילוג על
        // ההורדה בניסיון הבא ולולאה אינסופית — מוחקים כדי לכפות הורדה מחדש.
        await deleteDownloadWithSidecars(tempPath);
      }
      rethrow;
    }

    // מחיקת קובץ ה-temp (או חלקי הנכס המפוצל) לאחר חילוץ מוצלח.
    if (asset.split != null) {
      await PatchDownloader.deleteSplitDownload(tempPath);
    }
    await deleteDownloadWithSidecars(tempPath);
  }

  Future<String> _copyDownloadedFile(
    String source,
    String output,
    void Function(double) onProgress,
  ) async {
    _checkDownloadCancelled();
    final sourceFile = File(source);
    final expected = await sourceFile.length();
    if (expected > maxExtractedBytes) {
      throw ZstdOutputLimitExceeded(maxExtractedBytes);
    }
    final hash = Sha256Stream();
    RandomAccessFile? target;
    var written = 0;
    try {
      final out = target = await File(output).open(mode: FileMode.write);
      await for (final bytes in sourceFile.openRead()) {
        _checkDownloadCancelled();
        if (bytes.length > maxExtractedBytes - written) {
          throw ZstdOutputLimitExceeded(maxExtractedBytes);
        }
        if (bytes.length > expected - written) {
          throw const FormatException('קובץ המקור השתנה בזמן ההעתקה');
        }
        await out.writeFrom(bytes);
        hash.add(bytes);
        written += bytes.length;
        onProgress(expected == 0 ? 1 : written / expected);
        _checkDownloadCancelled();
      }
      if (written != expected) {
        throw const FormatException('קובץ המקור השתנה בזמן ההעתקה');
      }
      await out.flush();
      _checkDownloadCancelled();
      return hash.close();
    } finally {
      await target?.close();
      hash.dispose();
    }
  }

  Future<void> _extractTalmudDownload(
    String archive,
    String outputDir,
    void Function(double) onProgress,
    String? version,
  ) async {
    final staging = await Directory(outputDir).createTemp('.talmud-extract-');
    try {
      await _extractTarArchive(
        archive,
        staging.path,
        onProgress,
        maxOutputBytes: maxExtractedBytes,
        isCancelled: () => _isDownloadCancelled,
      );
      _checkDownloadCancelled();
      final entries = await staging.list(followLinks: false).toList();
      final name = DatabaseConstants.talmudBavliFolderName;
      if (entries.length != 1 ||
          entries.single is! Directory ||
          path.basename(entries.single.path) != name) {
        throw const FormatException('ארכיון התלמוד מכיל תיקיית שורש לא צפויה');
      }
      await _writeTalmudVersionMarker(staging.path, version);
      final target = Directory(path.join(outputDir, name));
      final previous = Directory('${target.path}.replaced');
      if (!await _recoverLegacyTalmudReplacement(outputDir)) return;
      final hadPrevious = await target.exists();
      if (hadPrevious) {
        await CompanionAssetsService.preserveTalmudEntries(
          target.list(followLinks: false),
          Directory(path.join(staging.path, name)),
          maxOutputBytes: maxExtractedBytes,
          isCancelled: () => _isDownloadCancelled,
        );
      }
      _checkDownloadCancelled();
      final expectedTargetType = hadPrevious
          ? FileSystemEntityType.directory
          : FileSystemEntityType.notFound;
      if (FileSystemEntity.typeSync(previous.path, followLinks: false) !=
              FileSystemEntityType.notFound ||
          FileSystemEntity.typeSync(target.path, followLinks: false) !=
              expectedTargetType) {
        return;
      }
      if (hadPrevious) target.renameSync(previous.path);
      try {
        Directory(path.join(staging.path, name)).renameSync(target.path);
      } catch (_) {
        if (hadPrevious) previous.renameSync(target.path);
        rethrow;
      }
      if (hadPrevious) await _deleteEntity(previous.path);
    } finally {
      await _deleteEntity(staging.path);
    }
  }

  /// כותב את זיהוי הגרסה (digest או תג) לתיקיית התלמוד שחולצה. בלי הסימון,
  /// בדיקת העדכון הבאה מחתימה את הזיהוי העדכני גם על התקנה ישנה — והעדכון ידולג.
  /// כשל כתיבה מכשיל את החילוץ בכוונה — הצלחה שקטה בלי סימון מחזירה את הבאג.
  static Future<void> _writeTalmudVersionMarker(
    String outputDir,
    String? versionStamp,
  ) async {
    if (versionStamp == null) return;
    final talmudDir = path.join(
      outputDir,
      DatabaseConstants.talmudBavliFolderName,
    );
    // אין ליצור את התיקייה: תיקייה עם סימון בלבד תיראה כהתקנה קיימת ומעודכנת.
    if (!await Directory(talmudDir).exists()) return;
    await File(DatabaseConstants.talmudBavliVersionFilePath(talmudDir))
        .writeAsString(versionStamp);
  }

  /// חילוץ `.zst` יחיד (ל-DB) דרך השירות המשותף. עוטף כדי להתאים לחתימת
  /// ה-positional של [_extractCompressedDatabase].
  static Future<void> _extractZst(
    String archivePath,
    String outputPath,
    void Function(double progress)? onProgress, {
    required int maxOutputBytes,
    bool Function()? isCancelled,
  }) => ZstdStreamExtractor.extractToFile(
    archivePath,
    outputPath,
    onProgress: onProgress,
    maxOutputBytes: maxOutputBytes,
    isCancelled: isCancelled,
  );

  static Future<void> _extractTarZst(
    String archivePath,
    String outputDir,
    void Function(double progress)? onProgress, {
    required int maxOutputBytes,
    bool Function()? isCancelled,
  }) => extractTarZstToDir(
    archivePath,
    outputDir,
    onProgress: onProgress,
    maxOutputBytes: maxOutputBytes,
    isCancelled: isCancelled,
  );

  /// עוקב אחרי redirects ידנית ומחזיר את ה-URL הסופי, גודל הקובץ
  /// (Content-Length) ו-[identity] המקשר שריד temp לגרסה המרוחקת. נדרש כי
  /// package:http מאבד את ה-Range header בעת redirect; הגודל משמש לפס התקדמות
  /// וזמן משוער מאוחדים. [identity] = `<etag>|<size>` (fallback: last-modified,
  /// ואז ה-URL הסופי). מחזיר size=0 אם השרת לא סיפק Content-Length, ואת תג
  /// ה-release אם הופיע באחד מנתיבי ה-redirect.
  Future<({String url, int size, String identity, String? releaseTag})>
  _resolveRedirectWithSize(String url) async {
    var current = Uri.parse(url);
    String? releaseTag;
    const maxRedirects = 5;
    for (var i = 0; i <= maxRedirects; i++) {
      releaseTag = releaseTagFromUrl(current.path) ?? releaseTag;
      final request = http.Request('HEAD', current)..followRedirects = false;
      final response = await _httpClient
          .send(request)
          .timeout(downloadConnectTimeout);
      if (response.statusCode >= 300 && response.statusCode < 400) {
        final location = response.headers['location'];
        try {
          await response.stream.listen((_) {}).cancel();
        } catch (_) {}
        if (location == null || location.isEmpty) {
          throw Exception('redirect ללא Location: $current');
        }
        // תמיכה ב-Location יחסי
        current = current.resolve(location);
        continue;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        try {
          await response.stream.listen((_) {}).cancel();
        } catch (_) {}
        throw Exception('HEAD נכשל (${response.statusCode}): $current');
      }
      final size = response.contentLength ?? 0;
      final tag =
          response.headers['etag'] ??
          response.headers['last-modified'] ??
          current.toString();
      try {
        await response.stream.listen((_) {}).cancel();
      } catch (_) {}
      return (
        url: current.toString(),
        size: size,
        identity: '$tag|$size',
        releaseTag: releaseTag,
      );
    }
    throw Exception('יותר מדי redirects: $url');
  }

  /// מחלץ את תג ה-release מתוך נתיב הורדה של GitHub — שרשרת ה-redirect של
  /// `releases/latest/download` עוברת דרך `releases/download/<tag>/<file>`.
  @visibleForTesting
  static String? releaseTagFromUrl(String urlPath) {
    return RegExp(r'/releases/download/([^/]+)/').firstMatch(urlPath)?.group(1);
  }

  Future<DatabaseReleaseAsset> _fetchLatestDatabaseAsset() async {
    final http.Response response;
    try {
      response = await _httpClient
          .get(
            Uri.parse(
              'https://api.github.com/repos/Otzaria/SeforimLibrary/releases/latest',
            ),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'X-GitHub-Api-Version': '2022-11-28',
            },
          )
          .timeout(downloadConnectTimeout);
    } catch (error, stack) {
      if (error is! SocketException && error is! http.ClientException) rethrow;
      // Reclassify metadata transport failures; retain the original stack.
      Error.throwWithStackTrace(_LibraryReleaseTransportFailure(error), stack);
    }

    if (response.statusCode != 200) {
      throw Exception('שגיאה בקבלת הרליס האחרון: ${response.statusCode}');
    }

    final page = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (page.trimLeft().startsWith('<')) {
      // בדרך כלל דף חסימה של מסנן או פרוקסי; הכותרת והשרת מזהים אותו בדוח.
      final title = RegExp(
        r'<title[^>]*>([^<]{0,120})',
        caseSensitive: false,
      ).firstMatch(page)?.group(1)?.trim();
      throw FormatException(
        'HTML instead of release JSON '
        '(Content-Type: ${response.headers['content-type']}, '
        'Server: ${response.headers['server']}, title: $title)',
        page,
      );
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw Exception('מבנה תשובת GitHub אינו תקין');
    }

    final asset = parseLatestDatabaseAsset(decoded);
    if (asset == null) {
      throw Exception(
        'לא נמצאה ספרייה שאפשר להוריד. נסו לעדכן את התוכנה לגרסה האחרונה ולנסות שוב',
      );
    }
    if (!asset.isSplitManifest) return asset;

    final release = LibraryRelease.fromJson(decoded);
    final resolved =
        await GithubLibraryReleaseClient(
          httpClient: _httpClient,
          timeout: downloadConnectTimeout,
        ).resolveSplitAsset(
          release,
          release.assetByName('${asset.assetName}$kSplitManifestSuffix')!,
        );
    return DatabaseReleaseAsset(
      assetName: asset.assetName,
      downloadUrl: asset.downloadUrl,
      split: resolved.split,
      sha256: resolved.split?.sha256,
    );
  }

  @visibleForTesting
  /// מחלץ מתוך JSON של רליס את קובץ ה-DB הדחוס של הספרייה.
  static DatabaseReleaseAsset? parseLatestDatabaseAsset(
    Map<String, dynamic> releaseJson,
  ) {
    final assets = releaseJson['assets'];
    if (assets is! List) {
      return null;
    }

    final urlsByName = <String, String>{};
    final hashesByName = <String, String>{};
    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) {
        continue;
      }

      final name = asset['name']?.toString() ?? '';
      final downloadUrl = asset['browser_download_url']?.toString() ?? '';
      if (downloadUrl.isNotEmpty) urlsByName[name] = downloadUrl;
      final digest = asset['digest'];
      if (digest is String &&
          RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest)) {
        hashesByName[name] = digest.substring('sha256:'.length).toLowerCase();
      }
    }

    // הסכמה הגבוהה ביותר שהגרסה הזו קוראת; ארכיון בסכמה חדשה יותר מדולג.
    // DB מעל מגבלת GitHub מתפרסם כחלקים ומניפסט; קובץ יחיד גובר באותה סכמה.
    for (final name in DatabaseConstants.supportedDatabaseArchiveFileNames) {
      final downloadUrl = urlsByName[name];
      if (downloadUrl != null) {
        return DatabaseReleaseAsset(
          assetName: name,
          downloadUrl: downloadUrl,
          sha256: hashesByName[name],
        );
      }
      final manifestUrl = urlsByName['$name$kSplitManifestSuffix'];
      if (manifestUrl != null) {
        return DatabaseReleaseAsset(
          assetName: name,
          downloadUrl: manifestUrl,
          isSplitManifest: true,
        );
      }
    }

    return null;
  }

  @override
  Future<void> close() {
    _closing = true;
    _downloadCancelled = true;
    _activeImportCancel?.cancel();
    _foregroundWork.release(this);
    HttpClientRegistry.unregister(_httpClient.close);
    _httpClient.close();
    return super.close();
  }
}

class _LibraryReleaseTransportFailure implements Exception {
  _LibraryReleaseTransportFailure(this.cause);

  final Object cause;

  @override
  String toString() => cause.toString();
}

/// מתאר קובץ דחוס יחיד בחבילת ההורדה הראשונית (ספרייה / תלמוד / קטלוגים).
/// שלושת הקבצים מורדים יחד ואז מחולצים יחד, עם פס התקדמות מאוחד.
class _DownloadAsset {
  _DownloadAsset({
    required this.url,
    required this.measuredSize,
    required this.tempFileName,
    required this.downloadTitle,
    required this.extractTitle,
    required this.isTar,
    this.outputFileName,
    this.isMainDb = false,
    this.isCompressed = true,
    this.optional = false,
    this.sha256,
    this.split,
  });

  /// כתובת ההורדה (לפני פתרון redirect).
  final String url;
  final ArchiveSize measuredSize;

  /// שם קובץ ה-temp הקבוע (נשמר בין ניסיונות לצורך resume).
  final String tempFileName;

  /// כותרת המשנה המוצגת בזמן ההורדה.
  final String downloadTitle;

  /// כותרת המשנה המוצגת בזמן החילוץ.
  final String extractTitle;

  /// `true` → tar.zst שמחולץ לתיקיית היעד. `false` → .zst לקובץ יחיד.
  final bool isTar;

  /// שם קובץ היעד לחילוץ (נדרש כש-[isTar] = false).
  final String? outputFileName;

  /// האם זהו seforim.db הראשי — דורש סגירת SqliteDataProvider ומחיקת
  /// קבצי WAL/SHM ישנים לפני החילוץ.
  final bool isMainDb;

  /// `false` → הקובץ אינו דחוס (lexical.db); בשלב החילוץ הוא רק מועתק ליעד.
  final bool isCompressed;

  /// `true` → best-effort: כשל בהורדה/חילוץ אינו מפיל את כל התהליך.
  final bool optional;

  /// sha256 של הנכס מה-API — לאימות ההורדה ולסימון גרסת התלמוד והמילון.
  final String? sha256;

  EtaPhase get hashPhase =>
      EtaPhase('hash:$tempFileName', EtaPhaseKind.hash, compressedSize);

  EtaPhase get extractPhase => EtaPhase(
    'extract:$tempFileName',
    isCompressed ? EtaPhaseKind.extract : EtaPhaseKind.copy,
    compressedSize,
  );

  /// החלקים כשהנכס מפוצל; אז הם מורדים ליד קובץ ה-temp ומחולצים ישירות.
  final SplitAsset? split;

  /// הקבצים שהשרשור שלהם הוא הארכיון של נכס מפוצל (נקבע בזמן ההורדה).
  List<String>? sourcePaths;

  /// ה-URL הסופי לאחר פתרון redirect (נקבע בזמן ריצה).
  String? resolvedUrl;

  /// גודל הקובץ הדחוס בבייטים (נקבע בזמן ריצה מ-Content-Length).
  int compressedSize = 0;

  /// מזהה גרסת הקובץ המרוחק (`<etag>|<size>`), לקישור שריד ה-temp לגרסה.
  String? identity;

  /// תג ה-release שחולץ משרשרת ה-redirect — לכתיבת סימון גרסת המילון.
  String? releaseTag;

  /// סומן לדילוג לאחר כשל best-effort (resolve/download) — מונע ניסיון חילוץ.
  bool skipped = false;
}

/// מייצג asset של DB דחוס מתוך GitHub Release.
class DatabaseReleaseAsset {
  const DatabaseReleaseAsset({
    required this.assetName,
    required this.downloadUrl,
    this.isSplitManifest = false,
    this.split,
    this.sha256,
  });

  final String assetName;

  /// כתובת הקובץ, או כתובת מניפסט הפיצול כשה-DB מפוצל.
  final String downloadUrl;

  /// [downloadUrl] היא מניפסט פיצול שעוד לא פוענח ל-[split].
  final bool isSplitManifest;

  /// החלקים, כשה-DB מתפרסם בחלקים מתחת למגבלת GitHub.
  final SplitAsset? split;

  /// SHA-256 של הארכיון הדחוס, כשה-release או מניפסט החלקים מספק אותו.
  final String? sha256;
}

/// ה-DB שנבחר חדש מהסכמה שהגרסה הזו קוראת.
class UnsupportedDbSchemaException implements Exception {
  final int schemaVersion;
  final int readableSchemaVersion;

  const UnsupportedDbSchemaException(
    this.schemaVersion,
    this.readableSchemaVersion,
  );

  @override
  String toString() =>
      'ספריית הספרים בסכמה $schemaVersion, חדשה מזו שהגרסה הזו קוראת '
      '($readableSchemaVersion) — נדרש עדכון של התוכנה';
}

/// הזמן המשוער של עבודת ההורדה, ורענון השורה של השלב הנוכחי מהטיימר.
class _EtaLine {
  _EtaLine(this.estimator);

  /// null כשגודל הכולל או גודל אחד הקבצים אינו ידוע — אז אין זמן משוער.
  final DownloadEtaEstimator? estimator;
  void Function()? refresh;
}

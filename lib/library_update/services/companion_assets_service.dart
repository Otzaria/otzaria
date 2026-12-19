import 'package:otzaria/core/download_http_client.dart';
import 'package:otzaria/core/local_source_client.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/library_messages.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/update_error_log.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/utils/download_sidecar.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

enum CompanionAssetPhase { checking, downloading, extracting, applying }

typedef CompanionAssetStatusCallback = void Function(
  String message,
  CompanionAssetPhase phase,
);

enum CompanionItem {
  catalog,
  dictionary,
  biographies,
  authorLinks,
  semanticVectors,
}

/// מכריע לכל פריט אם [CompanionAssetsService] רשאי לגעת בו. בלי שער — כל
/// פריט עובר את בדיקת הגרסה של המוריד שלו.
abstract interface class CompanionItemGate {
  /// זורק [CompanionSourceUnreadable] כשהמקור עצמו אינו נקרא. [isCancelled]
  /// קוטע גם קריאות פתוחות מהמקור בזמן הפריט.
  Future<bool> offers(CompanionItem item, {bool Function()? isCancelled});

  /// נקרא אחרי כל פריט שהוצע ומסתיים כשאין קריאה פתוחה מהמקור. זורק
  /// [CompanionSourceUnreadable] כשהמקור נכשל באמצע, גם אם המוריד בלע.
  Future<void> checkSource(CompanionItem item);
}

/// המקור (למשל הכונן) לא נקרא — להבדיל מפריט שאינו בו.
class CompanionSourceUnreadable implements Exception {
  const CompanionSourceUnreadable(this.cause);

  final Object cause;

  @override
  String toString() => 'CompanionSourceUnreadable: $cause';
}

/// הפריט לא עודכן מסיבה שהמשתמש צריך לשמוע: [message] מוצגת בסוף הריצה.
class CompanionItemFailed implements Exception {
  const CompanionItemFailed(this.message, this.cause);

  final String message;
  final Object cause;

  @override
  String toString() => 'CompanionItemFailed: $cause';
}

/// כשלי פריט וביטול שה-[CompanionAssetsService] מדווח בעצמו, ולכן עוברים הלאה.
bool isCompanionControlFlow(Object error) =>
    error is CompanionSourceUnreadable ||
    error is CompanionItemFailed ||
    error is http.RequestAbortedException;

/// עדכון וקטורי החיפוש הסמנטי מהמקור (`true` כשהותקן סט); מחכים לסיומו לפני
/// שחרור המקור.
typedef CompanionSemanticVectorsRun = Future<bool> Function({
  CompanionAssetStatusCallback? onStatus,
  void Function(int received, int? total)? onDownloadProgress,
  required bool Function() isCancelled,
});

class CompanionAssetsService {
  static const Duration _downloadConnectTimeout = Duration(seconds: 20);
  static const Duration _downloadStallTimeout = Duration(seconds: 60);

  final http.Client Function() _clientFactory;
  final ExternalCatalogRepository Function() _catalogRepository;
  final MagicDictionaryDownloader Function() _dictionaryFactory;
  final BiographiesDownloader Function() _biographiesFactory;
  final int maxExtractedBytes;
  final VoidCallback _invalidateExternalBooksCache;
  final void Function(String? libraryTag)? _scheduleSemanticVectorsUpdate;
  final CompanionItemGate? _itemGate;
  final CompanionSemanticVectorsRun? _semanticVectorsFromMirror;

  CompanionAssetsService({
    http.Client Function()? clientFactory,
    ExternalCatalogRepository Function()? catalogRepository,
    MagicDictionaryDownloader Function()? dictionaryFactory,
    BiographiesDownloader Function()? biographiesFactory,
    this.maxExtractedBytes = kDefaultMaxExtractedBytes,
    VoidCallback? invalidateExternalBooksCache,
    this._scheduleSemanticVectorsUpdate,
    this._itemGate,
    this._semanticVectorsFromMirror,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _catalogRepository =
           catalogRepository ?? (() => ExternalCatalogRepository.instance),
       _dictionaryFactory =
           dictionaryFactory ??
           (() => MagicDictionaryDownloader(
             aroundReplace:
                 TantivyDataProvider.instance.replaceMagicDictionaryDetached,
           )),
       _biographiesFactory = biographiesFactory ?? BiographiesDownloader.new,
       _invalidateExternalBooksCache =
           invalidateExternalBooksCache ??
           (() => DataRepository.instance.notifyHebrewBooksChanged(
             catalogUpdated: true,
           ));

  /// האם הפריט `semanticVectors` מחובר לשירות.
  @visibleForTesting
  bool get hasSemanticVectorsFromMirror => _semanticVectorsFromMirror != null;

  /// מעדכן את הפריטים הנלווים; `true` כשהקטלוג הותקן (נדרש ריענון ספרייה).
  /// ה-callbacks מדווחים מקור שלא נקרא, פריט שנכשל ופריט שעודכן.
  Future<bool> verifyAndUpdate({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function()? isCancelled,
    String? libraryReleaseTag,
    void Function()? onSourceUnreadable,
    void Function(String message)? onItemFailed,
    void Function(String message)? onItemUpdated,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;
    var libraryChanged = false;
    // מקור שנקטע (כונן שנשלף) מדווח פעם אחת, ואין ממשיכים לקרוא ממנו.
    var sourceLost = false;
    Future<T?> gated<T>(CompanionItem item, Future<T> Function() body) async {
      if (sourceLost) return null;
      return _gated(item, body, cancelled, () {
        sourceLost = true;
        onSourceUnreadable?.call();
      }, onItemFailed);
    }

    try {
      final updated = await gated(
        CompanionItem.catalog,
        () => _ensureCatalog(onStatus, onDownloadProgress, cancelled),
      );
      if (updated ?? false) libraryChanged = true;
    } catch (e, st) {
      _logFailure('catalog', e, st);
    }
    if (cancelled()) return libraryChanged;

    try {
      await gated(
        CompanionItem.dictionary,
        () => _ensureDictionary(onStatus, onDownloadProgress, cancelled),
      );
    } catch (e, st) {
      _logFailure('dictionary', e, st);
    }
    if (cancelled()) return libraryChanged;

    try {
      await gated(
        CompanionItem.biographies,
        () => _ensureBiographies(onStatus, cancelled),
      );
    } catch (e, st) {
      _logFailure('biographies', e, st);
    }
    if (cancelled()) return libraryChanged;

    try {
      await gated(
        CompanionItem.authorLinks,
        () => _ensureAuthorLinks(onStatus, cancelled),
      );
    } catch (e, st) {
      _logFailure('author links', e, st);
    }

    final semanticFromMirror = _semanticVectorsFromMirror;
    if (semanticFromMirror != null && !cancelled()) {
      try {
        final updated = await gated(
          CompanionItem.semanticVectors,
          () => semanticFromMirror(
            onStatus: onStatus,
            onDownloadProgress: onDownloadProgress,
            isCancelled: cancelled,
          ),
        );
        if (updated ?? false) {
          onItemUpdated?.call(LibraryMessages.mirrorSemanticUpdated);
        }
      } catch (e, st) {
        _logFailure('semantic vectors', e, st);
      }
    }

    // וקטורי החיפוש הסמנטי (~1.6GB) יורדים ברקע, מחוץ למד ההתקדמות של העדכון.
    try {
      _scheduleSemanticVectorsUpdate?.call(libraryReleaseTag);
    } catch (e, st) {
      logUpdateIssue(
        'Companion assets: semantic vectors schedule failed',
        e,
        st,
      );
    }
    return libraryChanged;
  }

  /// ביטול אינו כשל: לא נרשם ב-errors.txt.
  static void _logFailure(String item, Object error, StackTrace stackTrace) {
    if (error is PatchDownloadCancelled ||
        error is http.RequestAbortedException) {
      return;
    }
    logUpdateIssue('Companion assets: $item update failed', error, stackTrace);
  }

  /// מריץ את [body] רק כשהשער מציע את [item], ובודק אחריו (גם בכשל) שהמקור
  /// לא נכשל באמצע הקריאה. כשל מקור או כשל פריט מדווחים ומחזירים `null`.
  Future<T?> _gated<T>(
    CompanionItem item,
    Future<T> Function() body,
    bool Function() cancelled,
    void Function() onSourceUnreadable,
    void Function(String message)? onItemFailed,
  ) async {
    final gate = _itemGate;
    if (gate == null) return body();
    Future<({R? value, bool failed})> guarded<R>(
      Future<R> Function() step,
    ) async {
      try {
        return (value: await step(), failed: false);
      } on CompanionSourceUnreadable catch (e, stackTrace) {
        ErrorLogFile.appendInBackground(
          title: 'Companion source unreadable ($item)',
          error: e,
          stackTrace: stackTrace,
        );
        onSourceUnreadable();
      } on CompanionItemFailed catch (e, stackTrace) {
        ErrorLogFile.appendInBackground(
          title: 'Companion item failed ($item)',
          error: e,
          stackTrace: stackTrace,
        );
        onItemFailed?.call(e.message);
      }
      return (value: null, failed: true);
    }

    final offered = await guarded(
      () => gate.offers(item, isCancelled: cancelled),
    );
    if (offered.value != true) return null;
    final run = await guarded(() async {
      try {
        return await body();
      } catch (_) {
        // כשל בקריאת המקור גובר על כל שגיאה שהמוריד הפיק ממנו.
        await gate.checkSource(item);
        rethrow;
      }
    });
    if (run.failed) return null;
    await guarded(() => gate.checkSource(item));
    return run.value;
  }

  Future<void> _ensureDictionary(
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function() cancelled,
  ) async {
    onStatus?.call('בודק מילון חיפוש', CompanionAssetPhase.checking);
    final downloader = _dictionaryFactory();
    try {
      // ensureLatest מדווח 1.0 גם כשהמילון כבר מעודכן — לא מציגים "מוריד".
      var announced = false;
      await downloader.ensureLatest(
        checkCancelled: () {
          if (cancelled()) throw const PatchDownloadCancelled();
        },
        onWaitingForWifi: () => onStatus?.call(
          CommonMessages.waitingForWifi,
          CompanionAssetPhase.downloading,
        ),
        onProgress: (progress) {
          if (progress >= 1.0) return;
          if (!announced) {
            announced = true;
            onStatus?.call(
              'מוריד מילון לחיפוש המקורב',
              CompanionAssetPhase.downloading,
            );
          }
          onDownloadProgress?.call((progress * 10000).round(), 10000);
        },
      );
    } finally {
      downloader.dispose();
    }
  }

  Future<void> _ensureBiographies(
    CompanionAssetStatusCallback? onStatus,
    bool Function() cancelled,
  ) async {
    onStatus?.call('בודק נתוני ביוגרפיות', CompanionAssetPhase.checking);
    final biographies = _biographiesFactory();
    try {
      void checkCancelled() {
        if (cancelled()) throw const PatchDownloadCancelled();
      }

      void onWaitingForWifi() => onStatus?.call(
        CommonMessages.waitingForWifi,
        CompanionAssetPhase.downloading,
      );

      await biographies.ensureLatest(
        checkCancelled: checkCancelled,
        onWaitingForWifi: onWaitingForWifi,
      );
    } finally {
      biographies.dispose();
    }
  }

  Future<void> _ensureAuthorLinks(
    CompanionAssetStatusCallback? onStatus,
    bool Function() cancelled,
  ) async {
    final biographies = _biographiesFactory();
    try {
      await biographies.refreshAuthorLinks(
        checkCancelled: () {
          if (cancelled()) throw const PatchDownloadCancelled();
        },
        onWaitingForWifi: () => onStatus?.call(
          CommonMessages.waitingForWifi,
          CompanionAssetPhase.downloading,
        ),
      );
    } finally {
      biographies.dispose();
    }
  }

  /// מוריד ל-[destPath] עם resume לפי [resumeIdentity], אימות SHA-256 וגודל,
  /// התקדמות וביטול; זורק את חריגות `PatchDownloader` בכשל.
  Future<void> downloadVerifiedFile({
    required String url,
    required String destPath,
    required String resumeIdentity,
    int? expectedSize,
    String? expectedSha256,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
    void Function()? onWaitingForWifi,
  }) async {
    final client = _clientFactory();
    try {
      await _downloadToFile(
        client,
        url,
        destPath,
        resumeIdentity,
        expectedSize ?? 0,
        expectedSha256,
        onProgress,
        isCancelled ?? () => false,
        onWaitingForWifi: onWaitingForWifi,
      );
    } finally {
      client.close();
    }
  }

  /// מוחק קובץ שהורד ב-[downloadVerifiedFile] יחד עם קובצי הצד של ה-resume.
  static Future<void> discardDownload(String destPath) async {
    final file = File(destPath);
    await file.delete().catchError((_) => file);
    await deleteDownloadSidecar(destPath);
    final resume = File(PatchDownloader.resumeSidecarPath(destPath));
    await resume.delete().catchError((_) => resume);
  }

  /// משמר פריטים חסרים ב-staging לפני החלפה, במגבלת הפלט וביטול בין נתחים.
  static Future<void> preserveTalmudEntries(
    Stream<FileSystemEntity> entries,
    Directory staged, {
    required int maxOutputBytes,
    required bool Function() isCancelled,
    void Function(int received, int? total)? onProgress,
  }) async {
    void checkCancelled() {
      if (isCancelled()) throw const PatchDownloadCancelled();
    }

    checkCancelled();
    var stagedBytes = 0;
    await for (final entry in staged.list(
      recursive: true,
      followLinks: false,
    )) {
      checkCancelled();
      if (entry is File) {
        final size = await entry.length();
        if (size > maxOutputBytes - stagedBytes) {
          throw ZstdOutputLimitExceeded(maxOutputBytes);
        }
        stagedBytes += size;
      }
    }
    var copied = 0;
    Future<void> preserve(FileSystemEntity source, String destination) async {
      checkCancelled();
      final destinationType = await FileSystemEntity.type(
        destination,
        followLinks: false,
      );
      if (source is Directory) {
        if (destinationType != FileSystemEntityType.notFound &&
            destinationType != FileSystemEntityType.directory) {
          throw StateError('קובץ בארכיון מתנגש בתיקייה קיימת');
        }
        await Directory(destination).create(recursive: true);
        await for (final child in source.list(followLinks: false)) {
          await preserve(child, p.join(destination, p.basename(child.path)));
        }
      } else if (destinationType == FileSystemEntityType.notFound) {
        if (source is File) {
          final expected = await source.length();
          if (expected > maxOutputBytes - stagedBytes) {
            throw ZstdOutputLimitExceeded(maxOutputBytes);
          }
          checkCancelled();
          final output = await File(destination).open(mode: FileMode.writeOnly);
          try {
            var read = 0;
            await for (final bytes in source.openRead()) {
              checkCancelled();
              if (bytes.length > expected - read) {
                throw StateError('קובץ קיים השתנה בזמן ההעתקה');
              }
              if (bytes.length > maxOutputBytes - stagedBytes) {
                throw ZstdOutputLimitExceeded(maxOutputBytes);
              }
              await output.writeFrom(bytes);
              read += bytes.length;
              stagedBytes += bytes.length;
              copied += bytes.length;
              onProgress?.call(copied, null);
              checkCancelled();
            }
            if (read != expected) {
              throw StateError('קובץ קיים השתנה בזמן ההעתקה');
            }
            await output.flush();
            checkCancelled();
          } finally {
            await output.close();
          }
        } else if (source is Link) {
          await Link(destination).create(await source.target());
        }
      }
      checkCancelled();
    }

    // משלימים רק לאחר החילוץ, כדי שהארכיון לא יעקוב אחרי קישורים קיימים.
    await for (final entry in entries) {
      checkCancelled();
      await preserve(entry, p.join(staged.path, p.basename(entry.path)));
    }
  }

  Future<void> _downloadToFile(
    http.Client client,
    String url,
    String destPath,
    String identity,
    int expectedSize,
    String? expectedSha256,
    void Function(int received, int? total)? onProgress,
    bool Function() cancelled, {
    void Function()? onWaitingForWifi,
  }) async {
    // מסיר sidecar מהפורמט המקומי הישן. PatchDownloader משתמש ב-.resume
    // ושומר בו גם ETag חזק, כך שכל המשך נשלח עם If-Range ונמנע frankenfile.
    await deleteDownloadSidecar(destPath);
    final downloader = PatchDownloader(
      decompress: (_) async => null,
      httpClient: createDownloadClient(client),
      connectTimeout: callerTimeout(client, _downloadConnectTimeout),
      stallTimeout: callerTimeout(client, _downloadStallTimeout),
      networkRetryDelays: retryDelays(
        client,
        PatchDownloader.defaultNetworkRetryDelays,
      ),
    );
    await runDownload(
      client,
      () => downloader.downloadToFile(
        url: url,
        destPath: destPath,
        expectedSize: expectedSize > 0 ? expectedSize : null,
        expectedSha256: expectedSha256,
        resumeToken: identity,
        onProgress: onProgress,
        isCancelled: cancelled,
      ),
      checkCancelled: () {
        if (cancelled()) throw const PatchDownloadCancelled();
      },
      onWaiting: onWaitingForWifi,
    );
  }

  // ── קטלוג otzar-HB ────────────────────────────────────────────────────

  /// מחזיר `true` כשהקטלוג הורד או עודכן בפועל.
  Future<bool> _ensureCatalog(
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function() cancelled,
  ) async {
    final repository = _catalogRepository();
    void waitingForWifi() => onStatus?.call(
      CommonMessages.waitingForWifi,
      CompanionAssetPhase.downloading,
    );
    void extractionProgress(double progress) {
      onStatus?.call('מחלץ את הקטלוגים', CompanionAssetPhase.extracting);
      onDownloadProgress?.call((progress * 10000).round(), 10000);
    }

    if (await repository.databaseExists()) {
      onStatus?.call('בודק עדכון קטלוגים', CompanionAssetPhase.checking);
      final updated = await repository.updateDatabaseIfNeeded(
        isCancelled: cancelled,
        onDownloadProgress: onDownloadProgress,
        onExtractionProgress: extractionProgress,
        onWaitingForWifi: waitingForWifi,
        onUpdateAvailable: () => onStatus?.call(
          'מוריד את הקטלוגים',
          CompanionAssetPhase.downloading,
        ),
      );
      if (updated) _invalidateExternalBooksCache();
      return updated;
    }
    onStatus?.call('מוריד את הקטלוגים', CompanionAssetPhase.downloading);
    await repository.downloadLatestDatabase(
      isCancelled: cancelled,
      onDownloadProgress: onDownloadProgress,
      onExtractionProgress: extractionProgress,
      onWaitingForWifi: waitingForWifi,
    );
    _invalidateExternalBooksCache();
    return true;
  }
}

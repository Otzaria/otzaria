import 'package:otzaria/tzurat_hadaf/repository/daf_data_updater.dart';
import 'package:otzaria/core/download_http_client.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/messages/common_messages.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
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

/// מעדכן את הקטלוג, מילון החיפוש והביוגרפיות בלי להחליף ספרים מקומיים.
class CompanionAssetsService {
  static const String talmudVersionFileName =
      DatabaseConstants.talmudBavliVersionFileName;

  /// נכתב לקובץ הגרסה לפני החילוץ; חילוץ שנקטע משאיר אותו, וכך שכבת הספרייה
  /// מתעלמת מההתקנה החלקית וההרצה הבאה מורידה מחדש.
  static const String talmudInstallingMarker =
      DatabaseConstants.talmudBavliInstallingMarker;
  static const Duration _downloadConnectTimeout = Duration(seconds: 20);
  static const Duration _downloadStallTimeout = Duration(seconds: 60);

  final http.Client Function() _clientFactory;
  final ExternalCatalogRepository Function() _catalogRepository;
  final MagicDictionaryDownloader Function() _dictionaryFactory;
  final BiographiesDownloader Function() _biographiesFactory;
  final VoidCallback _invalidateExternalBooksCache;
  final void Function(String? libraryTag)? _scheduleSemanticVectorsUpdate;

  CompanionAssetsService({
    http.Client Function()? clientFactory,
    ExternalCatalogRepository Function()? catalogRepository,
    MagicDictionaryDownloader Function()? dictionaryFactory,
    BiographiesDownloader Function()? biographiesFactory,
    VoidCallback? invalidateExternalBooksCache,
    this._scheduleSemanticVectorsUpdate,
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
           (() => DataRepository.instance.invalidateExternalBooksCache());

  /// מעדכן קבצים נלווים ומחזיר האם נדרש ריענון של הקטלוג.
  Future<bool> verifyAndUpdate({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function()? isCancelled,
    String? libraryReleaseTag,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;
    var libraryChanged = false;

    if (cancelled()) return false;

    try {
      if (await _ensureCatalog(onStatus, onDownloadProgress, cancelled)) {
        libraryChanged = true;
      }
    } catch (e) {
      debugPrint('[CompanionAssets] catalog update failed: $e');
    }
    if (cancelled()) return libraryChanged;

    try {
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
    } catch (e) {
      debugPrint('[CompanionAssets] dictionary update failed: $e');
    }
    if (cancelled()) return libraryChanged;

    try {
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

        await Future.wait<void>([
          biographies
              .ensureLatest(
                checkCancelled: checkCancelled,
                onWaitingForWifi: onWaitingForWifi,
              )
              .then<void>((_) {}),
          biographies.refreshAuthorLinks(
            checkCancelled: checkCancelled,
            onWaitingForWifi: onWaitingForWifi,
          ),
        ]);
      } finally {
        biographies.dispose();
      }
    } catch (e) {
      debugPrint('[CompanionAssets] biographies update failed: $e');
    }

    if (cancelled()) return libraryChanged;
    try {
      final result =
          await DafDataUpdater(
            download: downloadVerifiedFile,
            clientFactory: _clientFactory,
          ).ensureLatest(
            isCancelled: cancelled,
            onProgress: onDownloadProgress,
            onWaitingForWifi: () => onStatus?.call(
              CommonMessages.waitingForWifi,
              CompanionAssetPhase.downloading,
            ),
            onPhase: (phase) => onStatus?.call(
              switch (phase) {
                DafDataUpdatePhase.checking => 'בודק נתוני צורת הדף',
                DafDataUpdatePhase.downloading => 'מוריד נתוני צורת הדף',
                DafDataUpdatePhase.validating => 'מאמת נתוני צורת הדף',
                DafDataUpdatePhase.applying => 'מתקין נתוני צורת הדף',
              },
              switch (phase) {
                DafDataUpdatePhase.checking => CompanionAssetPhase.checking,
                DafDataUpdatePhase.downloading =>
                  CompanionAssetPhase.downloading,
                _ => CompanionAssetPhase.applying,
              },
            ),
          );
      final message = switch (result) {
        DafDataUpdateResult.noRelease => 'טרם פורסמו נתוני צורת הדף להורדה',
        DafDataUpdateResult.noAsset => 'ברליס האחרון אין נתוני צורת הדף',
        DafDataUpdateResult.unverifiedAsset =>
          'נתוני צורת הדף פורסמו ללא פרטי אימות מלאים',
        DafDataUpdateResult.inUse =>
          'יש לסגור את צורת הדף ולבדוק עדכונים שוב להתקנת הנתונים',
        DafDataUpdateResult.updated => 'נתוני צורת הדף עודכנו',
        _ => null,
      };
      if (message != null && !cancelled()) {
        onStatus?.call(message, CompanionAssetPhase.checking);
      }
    } catch (e) {
      debugPrint('[CompanionAssets] fixed page data update failed: $e');
      if (!cancelled()) {
        onStatus?.call(
          'עדכון נתוני צורת הדף נכשל; הנתונים המותקנים נשמרו',
          CompanionAssetPhase.checking,
        );
      }
    }

    // וקטורי החיפוש הסמנטי (~1.6GB) יורדים ברקע, מחוץ למד ההתקדמות של העדכון.
    try {
      _scheduleSemanticVectorsUpdate?.call(libraryReleaseTag);
    } catch (e) {
      debugPrint('[CompanionAssets] semantic vectors schedule failed: $e');
    }
    return libraryChanged;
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

  /// מוריד את [url] דרך מנגנון ה-resume המאומת של חבילת העדכון. [identity]
  /// קושר את השריד ל-release, ו-ETag חזק שנשמר ב-sidecar קושר את הבייטים לייצוג
  /// השרת דרך If-Range. 206/416, אורך, digest, timeout וביטול מאומתים בחבילה.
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
      connectTimeout: _downloadConnectTimeout,
      stallTimeout: _downloadStallTimeout,
    );
    await DownloadNetworkPolicy.instance.runResumable(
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

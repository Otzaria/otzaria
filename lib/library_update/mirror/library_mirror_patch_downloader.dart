import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/services/streaming_patch_downloader.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    hide StreamingPatchDownloader;

import 'library_mirror.dart';

typedef SourceVerifyingExtractor = Future<SourceVerifiedExtraction> Function(
  String sourcePath,
  String outputPath, {
  required int maxOutputBytes,
  bool Function()? isCancelled,
  void Function(int bytesWritten)? onProgress,
});

/// מחלץ patch ישירות מקובץ הכונן, בלי עותק בקאש; הקלט והפלט נבדקים בקריאה
/// אחת. כתובת שאינה במראה עוברת למנגנון הרגיל (404).
class LibraryMirrorPatchDownloader extends StreamingPatchDownloader {
  LibraryMirrorPatchDownloader({
    required this.mirror,
    required http.Client httpClient,
    SourceVerifyingExtractor? extractor,
  }) : _extract = extractor ?? ZstdStreamExtractor.extractSourceVerifiedToFile,
       super.withClient(httpClient);

  final LibraryMirror mirror;

  @override
  bool get stagesCompressedCopy => false;

  @override
  bool get usesNetwork => false;
  final SourceVerifyingExtractor _extract;

  @override
  Future<String> downloadAndExtract({
    required PatchFileEntry patchFile,
    required String downloadUrl,
    required Directory destDir,
    void Function(int downloaded, int? total)? onProgress,
    void Function(int bytesDone, int bytesTotal)? onVerifyProgress,
    void Function(int bytesWritten, int bytesTotal)? onExtractionProgress,
    bool Function()? isCancelled,
  }) async {
    final source = _mirrorFile(downloadUrl);
    if (source == null) {
      return super.downloadAndExtract(
        patchFile: patchFile,
        downloadUrl: downloadUrl,
        destDir: destDir,
        onProgress: onProgress,
        onVerifyProgress: onVerifyProgress,
        onExtractionProgress: onExtractionProgress,
        isCancelled: isCancelled,
      );
    }
    _throwIfCancelled(isCancelled);
    final root = p.absolute(destDir.path);
    final extractedPath = p.join(root, extractedPatchFileName(patchFile.file));
    // שם קובץ שהוא נתיב, או גודל לא תקין, אינם מתאימים לשום patch אמיתי.
    if (patchFile.file.isEmpty ||
        patchFile.file.contains(RegExp(r'[/\\:]')) ||
        !p.isWithin(root, extractedPath) ||
        patchFile.size <= 0 ||
        patchFile.uncompressedSize <= 0) {
      throw PatchDownloadException(
        LibraryUpdaterMessages.current.manifestMissingField('file'),
      );
    }
    await mirror.readableFile(source.path);
    for (final target in [
      extractedPath,
      '$extractedPath.extracting',
      '$extractedPath.lock',
    ]) {
      await _ensureDistinct(source.path, target);
    }
    await destDir.create(recursive: true);
    return withFileOperationLock(
      extractedPath,
      () => _extractLocked(
        source: source,
        patchFile: patchFile,
        extractedPath: extractedPath,
        onVerifyProgress: onVerifyProgress,
        onExtractionProgress: onExtractionProgress,
        isCancelled: isCancelled,
      ),
    );
  }

  LibraryMirrorFile? _mirrorFile(String downloadUrl) {
    final url = Uri.tryParse(downloadUrl);
    return url == null ? null : mirror.file(url);
  }

  Future<String> _extractLocked({
    required LibraryMirrorFile source,
    required PatchFileEntry patchFile,
    required String extractedPath,
    void Function(int bytesDone, int bytesTotal)? onVerifyProgress,
    void Function(int bytesWritten, int bytesTotal)? onExtractionProgress,
    bool Function()? isCancelled,
  }) async {
    final messages = LibraryUpdaterMessages.current;
    final partialPath = '$extractedPath.extracting';
    final total = patchFile.uncompressedSize;
    final reportExtraction = onExtractionProgress ?? onVerifyProgress;
    // קובץ שהשאירה קריסה: אינו פלט שאומת ולעולם אינו נעשה שימוש חוזר בו.
    await _deleteQuietly(partialPath);
    try {
      final stat = await (await mirror.readableFile(source.path)).stat();
      // כמו לקוח המראה: קובץ חסר או קטוע נחשב לא זמין.
      if (stat.type != FileSystemEntityType.file || stat.size != source.size) {
        throw LibraryMirrorException(
          LibraryMessages.mirrorFileUnavailable(p.basename(source.path)),
        );
      }
      if (stat.size != patchFile.size) {
        throw PatchDownloadException(
          messages.localFileSizeMismatch(
            patchFile.size,
            stat.size,
            source.path,
          ),
        );
      }
      _throwIfCancelled(isCancelled);
      reportExtraction?.call(0, total);
      final result = await _extract(
        source.path,
        partialPath,
        maxOutputBytes: total,
        isCancelled: isCancelled,
        onProgress: reportExtraction == null
            ? null
            : (written) => reportExtraction(written, total),
      );
      _throwIfCancelled(isCancelled);
      // ה-sha256 של הקלט ידוע רק בסוף: מקור פגום נדחה אחרי חילוץ עד maxOutputBytes.
      if (result.sourceBytes != patchFile.size) {
        throw PatchDownloadException(
          messages.localFileSizeMismatch(
            patchFile.size,
            result.sourceBytes,
            source.path,
          ),
        );
      }
      if (result.sourceSha256.toLowerCase() != patchFile.sha256.toLowerCase()) {
        throw PatchDownloadException(
          messages.localFileHashMismatch(source.path),
        );
      }
      _verifyOutputSize(messages, total, result.bytesWritten);
      final output = File(partialPath);
      if (!await output.exists()) {
        throw PatchDownloadException(messages.patchExtractionFailed);
      }
      _verifyOutputSize(messages, total, await output.length());
      if (result.sha256.toLowerCase() !=
          patchFile.uncompressedSha256.toLowerCase()) {
        throw PatchDownloadException(
          messages.checksumMismatch(messages.extractedFileHashLabel),
        );
      }
      onVerifyProgress?.call(total, total);
      _throwIfCancelled(isCancelled);
      // נקודת הפרסום היחידה של פלט שאומת, באותו filesystem.
      await output.rename(extractedPath);
      return extractedPath;
    } on ZstdOutputLimitExceeded {
      await _deleteQuietly(partialPath);
      throw PatchDownloadException(
        messages.checksumMismatch(messages.extractedFileSizeLabel),
      );
    } on FormatException {
      // ארכיון שנפגם בכונן נכשל בפענוח עוד לפני השוואת ה-sha256.
      await _deleteQuietly(partialPath);
      throw PatchDownloadException(messages.localFileHashMismatch(source.path));
    } catch (_) {
      await _deleteQuietly(partialPath);
      rethrow;
    }
  }

  static void _verifyOutputSize(
    LibraryUpdaterMessages messages,
    int expected,
    int actual,
  ) {
    if (actual == expected) return;
    throw PatchDownloadException(
      messages.checksumMismatchDetailed(
        messages.extractedFileSizeLabel,
        '$expected',
        '$actual',
      ),
    );
  }

  /// הקובץ בכונן אינו יכול להיות אחד מקובצי הקאש: המחיקה שלהם הייתה מוחקת אותו.
  static Future<void> _ensureDistinct(String source, String target) async {
    var identical = p.equals(
      p.normalize(p.absolute(source)),
      p.normalize(p.absolute(target)),
    );
    if (!identical && await File(target).exists()) {
      identical = await FileSystemEntity.identical(source, target);
    }
    if (identical) {
      throw ArgumentError('Source and destination must be different files');
    }
  }

  static void _throwIfCancelled(bool Function()? isCancelled) {
    if (isCancelled != null && isCancelled()) {
      throw const PatchDownloadCancelled();
    }
  }

  static Future<void> _deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // ניקוי אינו מחליף את השגיאה המקורית; קובץ שנשאר נמחק בניסיון הבא.
    }
  }
}

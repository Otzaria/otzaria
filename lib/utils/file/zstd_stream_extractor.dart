import 'zstd_stream_extractor_stub.dart'
    if (dart.library.io) 'zstd_stream_extractor_io.dart'
    as impl;

import 'package:seforim_library_updater/seforim_library_updater.dart';

/// חילוץ zstd בחוצצים קבועים; חלון הפענוח הנייטיבי מוגבל בנפרד לפי הפלטפורמה.
class ZstdStreamExtractor {
  const ZstdStreamExtractor();

  /// מחלץ את [archivePath] אל [outputPath] ב-isolate נפרד; [onProgress] מקבל 0.0–1.0.
  /// חריגה מ-[maxOutputBytes] עוצרת מיד ב-[ZstdOutputLimitExceeded] ומוחקת את הפלט.
  static Future<void> extractToFile(
    String archivePath,
    String outputPath, {
    void Function(double progress)? onProgress,
    int? maxOutputBytes = kDefaultMaxExtractedBytes,
    bool Function()? isCancelled,
  }) => impl.extractToFile(
    archivePath,
    outputPath,
    onProgress: onProgress,
    maxOutputBytes: maxOutputBytes,
    isCancelled: isCancelled,
  );

  /// כמו [extractToFile], כשהארכיון הדחוס הוא השרשור של [archivePaths] לפי
  /// הסדר (חלקי נכס מפוצל), בלי לחבר אותם לקובץ אחד. גודל ו-sha256 של
  /// הארכיון כולו נבדקים על הבתים שנקראו, באותה קריאה; אי-התאמה מוחקת את
  /// הפלט וזורקת [PatchDownloadException], כמו כשל חיבור החלקים.
  static Future<void> extractPartsToFile(
    List<String> archivePaths,
    String outputPath, {
    required int expectedSize,
    required String expectedSha256,
    void Function(double progress)? onProgress,
    int? maxOutputBytes = kDefaultMaxExtractedBytes,
    bool Function()? isCancelled,
  }) => impl.extractPartsToFile(
    archivePaths,
    outputPath,
    expectedSize: expectedSize,
    expectedSha256: expectedSha256,
    onProgress: onProgress,
    maxOutputBytes: maxOutputBytes,
    isCancelled: isCancelled,
  );

  /// חילוץ חסום בגודל עם SHA-256 המחושב בזמן הכתיבה, ללא קריאה חוזרת של הפלט.
  static Future<FileExtractionResult> extractVerifiedToFile(
    String archivePath,
    String outputPath, {
    required int maxOutputBytes,
    int? maxWindowLog,
    bool Function()? isCancelled,
    void Function(int bytesWritten)? onProgress,
  }) => impl.extractVerifiedToFile(
    archivePath,
    outputPath,
    maxOutputBytes: maxOutputBytes,
    maxWindowLog: maxWindowLog,
    isCancelled: isCancelled,
    onProgress: onProgress,
  );

  /// כמו [extractVerifiedToFile], וגם sha256 וגודל של [archivePath] עצמו,
  /// שמחושבים על הבתים שנקראו בפועל באותה קריאה. מיועד לארכיון שנקרא
  /// ישירות ממקור שאין להעתיקו (כונן המראה).
  static Future<SourceVerifiedExtraction> extractSourceVerifiedToFile(
    String archivePath,
    String outputPath, {
    required int maxOutputBytes,
    bool Function()? isCancelled,
    void Function(int bytesWritten)? onProgress,
  }) => impl.extractSourceVerifiedToFile(
    archivePath,
    outputPath,
    maxOutputBytes: maxOutputBytes,
    isCancelled: isCancelled,
    onProgress: onProgress,
  );

  /// פורס את ה-tar.zst [archivePath] אל [outputDir] ב-isolate נפרד, בלי קובץ
  /// tar ביניים. נתיב שבורח מהיעד נדחה; [onProgress] מקבל 0.0–1.0.
  static Future<void> extractTarToDir(
    String archivePath,
    String outputDir, {
    void Function(double progress)? onProgress,
    int? maxOutputBytes = kDefaultMaxExtractedBytes,
    bool Function()? isCancelled,
  }) => impl.extractTarToDir(
    archivePath,
    outputDir,
    onProgress: onProgress,
    maxOutputBytes: maxOutputBytes,
    isCancelled: isCancelled,
  );
}

/// תוצאת חילוץ שאימתה גם את הארכיון הדחוס עצמו, באותה קריאה.
class SourceVerifiedExtraction extends FileExtractionResult {
  const SourceVerifiedExtraction({
    required super.bytesWritten,
    required super.sha256,
    required this.sourceBytes,
    required this.sourceSha256,
  });

  /// מספר הבתים של הארכיון שנקראו עד סופו.
  final int sourceBytes;
  final String sourceSha256;
}

/// הפלט הפרוס חרג מהתקרה שנקבעה — הארכיון אינו מה שהוצהר עליו.
class ZstdOutputLimitExceeded implements Exception {
  final int maxOutputBytes;
  const ZstdOutputLimitExceeded(this.maxOutputBytes);

  @override
  String toString() =>
      'ZstdOutputLimitExceeded: more than $maxOutputBytes bytes';
}

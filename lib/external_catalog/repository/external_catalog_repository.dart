import 'package:otzaria/core/download_http_client.dart';
import 'package:otzaria/core/local_source_client.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/update/latest_release_redirect.dart';
import 'package:path/path.dart' as path;
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

part 'external_catalog_install.dart';
part 'external_catalog_queries.dart';
part 'external_catalog_release.dart';

typedef ExternalCatalogExtractor = Future<void> Function(
  String archivePath,
  String outputPath, {
  required int maxOutputBytes,
  bool Function()? isCancelled,
  void Function(double)? onProgress,
});

/// מנהל את מסד הקטלוגים החיצוניים (אוצר החכמה והיברובוקס).
class ExternalCatalogRepository {
  static const String releaseApiUrl =
      'https://api.github.com/repos/Otzaria/otzar-HB_catalog/releases/latest';
  static const String _versionMetaKey = 'version';

  /// תקרת זמן לקריאות מטא-דאטה (פרטי רליס, קובץ גרסה).
  ///
  /// בלי תקרה, `http.Client` ממתין ללא הגבלה — ברשתות מסוננות שמחזיקות
  /// חיבורים פתוחים (סינון בצד שרת) בדיקת העדכון בעליית האפליקציה נתקעת לדקות.
  static const Duration defaultApiTimeout = Duration(seconds: 15);

  /// תקרת זמן להורדת קובץ ה-DB של הקטלוגים.
  static const Duration defaultDownloadTimeout = Duration(minutes: 5);

  static final ExternalCatalogRepository instance = ExternalCatalogRepository();
  static final _mappingQueries = <String, Set<Future<void>>>{};
  static final _catalogSwaps = <String, Future<void>>{};

  static String _catalogKey(String dbPath) =>
      path.normalize(path.absolute(dbPath));

  final http.Client _httpClient;
  final ExternalCatalogExtractor _extractZst;
  final Duration apiTimeout;
  final Duration downloadTimeout;
  final int maxOutputBytes;
  final int maxDownloadBytes;
  final void Function(String source, String destination)? _beforeFileRename;

  ExternalCatalogRepository({
    http.Client? httpClient,
    @visibleForTesting ExternalCatalogExtractor? extractZst,
    @visibleForTesting this._beforeFileRename,
    this.apiTimeout = defaultApiTimeout,
    this.downloadTimeout = defaultDownloadTimeout,
    this.maxOutputBytes = kDefaultMaxExtractedBytes,
    this.maxDownloadBytes = kDefaultMaxExtractedBytes,
  }) : _httpClient = httpClient ?? http.Client(),
       _extractZst = extractZst ?? ZstdStreamExtractor.extractToFile {
    if (maxOutputBytes <= 0 || maxDownloadBytes <= 0) {
      throw ArgumentError('Catalog size limits must be positive');
    }
    if (httpClient == null) HttpClientRegistry.register(_httpClient.close);
  }

  /// מחזיר את נתיב קובץ ה-DB של הקטלוגים.
  String get databasePath => DatabaseConstants.getExternalCatalogDatabasePath();

  /// בודק האם מסד הקטלוגים קיים ליד `seforim.db`.
  Future<bool> databaseExists() async {
    return File(databasePath).exists();
  }

  /// מחזיר את ספרי אוצר החכמה מתוך מסד הקטלוגים החיצוני.
  Future<List<ExternalLibraryBook>> getOtzarBooks() async {
    return _loadBooks(tableName: 'otzar_hahochma', mapper: _mapOtzarBook);
  }

  /// מחזיר את ספרי היברובוקס מתוך מסד הקטלוגים החיצוני.
  Future<List<Book>> getHebrewBooks() async {
    return _loadBooks(tableName: 'hebrew_books', mapper: _mapHebrewBook);
  }

  /// מחזיר ספרי היברובוקס לפי קבוצת מזהים בלבד (`id_book`).
  ///
  /// בניגוד ל-[getHebrewBooks] שטוען את כל הטבלה (~60K שורות), כאן נטענים
  /// רק הספרים המבוקשים דרך `WHERE id_book IN (...)`. משמש לטעינת המטא-דאטה
  /// של ספרים שיש להם PDF מקומי, בלי לשלם טעינת קטלוג מלאה בכל חיפוש.
  Future<List<Book>> getHebrewBooksByIds(Iterable<int> ids) async {
    return _loadBooks(
      tableName: 'hebrew_books',
      mapper: _mapHebrewBook,
      idColumn: 'id_book',
      ids: ids,
    );
  }

  /// מזהי היברובוקס הממופים לספר אוצריא, מסודרים לפי איכות ההתאמה
  /// (`is_best` ואז `confidence`). מחזיר רשימה ריקה כשאין מיפוי או DB.
  Future<List<int>> getHebrewBookIdsForOtzariaId(int otzariaId) =>
      getHebrewBookIdsForOtzariaIds([otzariaId]);

  /// מזהי היברובוקס בקבוצות לפי סדר מזהי אוצריא, עד 20 התאמות לכל מזהה.
  /// מזהה ששאילתת המיפוי שלו נכשלת נדלג.
  Future<List<int>> getHebrewBookIdsForOtzariaIds(List<int> otzariaIds) =>
      _selectMappingColumn(
        select: 'hb_id',
        where: 'otzaria_id = ?',
        arguments: otzariaIds,
      );

  /// מזהי ספרי אוצריא הממופים לספר היברובוקס — הכיוון ההפוך של
  /// [getHebrewBookIdsForOtzariaId].
  Future<List<int>> getOtzariaIdsForHebrewBookId(int hbId) =>
      _selectMappingColumn(
        select: 'otzaria_id',
        where: 'hb_id = ?',
        arguments: [hbId],
      );

  /// מזהי אוצריא לכל ספר היברובוקס ממופה, לפי סדר איכות ההתאמה.
  Future<Map<int, List<int>>> getOtzariaMappingsForHebrewBookIds(
    Iterable<int> hbIds,
  ) {
    final ids = hbIds.toSet().toList();
    if (ids.isEmpty) return Future.value(const <int, List<int>>{});
    return _runMappingQuery(
      (dbPath) => _queryOtzariaMappings(dbPath, ids),
      const <int, List<int>>{},
    );
  }

  static Map<int, List<int>> _queryOtzariaMappings(
    String dbPath,
    List<int> hbIds,
  ) {
    sqlite3.Database? db;
    try {
      db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
      const batchSize = 900;
      final result = <int, List<int>>{};
      for (var offset = 0; offset < hbIds.length; offset += batchSize) {
        final batch = hbIds.skip(offset).take(batchSize).toList();
        final placeholders = List.filled(batch.length, '?').join(', ');
        final rows = db.select(
          'SELECT hb_id, otzaria_id FROM otzaria_hebrew_books '
          'WHERE hb_id IN ($placeholders) '
          'ORDER BY hb_id, is_best DESC, confidence DESC, otzaria_id',
          batch,
        );
        for (final row in rows) {
          final candidates = result.putIfAbsent(row['hb_id'] as int, () => []);
          candidates.add(row['otzaria_id'] as int);
        }
      }
      return result;
    } catch (e) {
      debugPrint('ExternalCatalogRepository: mapping query failed: $e');
      return const {};
    } finally {
      db?.close();
    }
  }

  /// ספרי אוצר החכמה הממופים לספר אוצריא, מסודרים לפי איכות ההתאמה
  /// (`is_best` ואז `confidence`), כל אחד עם שם הכרך כפי שבקטלוג.
  /// מחזיר רשימה ריקה כשאין מיפוי, טבלת מיפוי (קטלוג ישן) או DB.
  Future<List<ExternalLibraryBook>> getOtzarBooksForOtzariaId(int otzariaId) {
    return _runMappingQuery(
      (dbPath) => _queryOtzarBooksForOtzariaId(dbPath, otzariaId),
      const <ExternalLibraryBook>[],
    );
  }

  /// מחזיר את גרסת מסד הקטלוגים המקומי, אם קיימת.
  Future<int?> getCurrentDatabaseVersion() async {
    // פתיחה בדיסק עמוס בעלייה חוסמת את ה-UI לשניות (#5509).
    return _runMappingQuery(_readDatabaseVersion, null);
  }

  static int? _readDatabaseVersion(String dbPath) {
    sqlite3.Database? db;
    try {
      db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);

      final result = db.select(
        'SELECT value FROM db_meta WHERE key = ? LIMIT 1',
        [_versionMetaKey],
      );
      if (result.isEmpty) {
        return null;
      }

      final rawValue = result.first['value']?.toString();
      return parseVersionText(rawValue);
    } catch (e) {
      debugPrint('Error reading external catalog DB version: $e');
      return null;
    } finally {
      db?.close();
    }
  }

  /// מעדכן את מסד הקטלוגים רק אם קיימת גרסה חדשה יותר.
  ///
  /// מחזיר `true` אם בוצע עדכון בפועל.
  Future<bool> updateDatabaseIfNeeded({
    VoidCallback? onUpdateAvailable,
    bool Function()? isCancelled,
    void Function(int received, int? total)? onDownloadProgress,
    void Function(double)? onExtractionProgress,
    VoidCallback? onWaitingForWifi,
  }) async {
    _checkCancelled(isCancelled);
    await _recoverInterruptedInstall();
    if (!await databaseExists()) {
      return false;
    }

    final currentVersion = await getCurrentDatabaseVersion();
    final ExternalCatalogReleaseInfo release;
    final int latestVersion;
    final watch = CancelWatch(isCancelled);
    try {
      if (currentVersion != null) {
        final published = await _latestVersionViaRedirect(watch.triggered);
        if (published != null && published <= currentVersion) return false;
      }
      release = await _fetchLatestReleaseInfo(watch.triggered);
      latestVersion = await _fetchReleaseVersion(release, watch.triggered);
    } finally {
      watch.dispose();
    }

    if (currentVersion != null && latestVersion <= currentVersion) {
      return false;
    }

    onUpdateAvailable?.call();
    await _downloadReleaseDatabase(
      release.databaseAsset,
      isCancelled: isCancelled,
      onDownloadProgress: onDownloadProgress,
      onExtractionProgress: onExtractionProgress,
      onWaitingForWifi: onWaitingForWifi,
      version: latestVersion,
    );
    return true;
  }

  /// מוודא שלמסד הקטלוגים שהורד יש גרסה קריאה ב-`db_meta`.
  ///
  /// בלי זה, מסד שהורד ללא מפתח `version` משאיר את הגרסה המקומית null,
  /// ו-[updateDatabaseIfNeeded] מוריד את הקטלוג מחדש בכל עליית אפליקציה.
  void _ensureVersionStamped(int version, String filePath) {
    sqlite3.Database? db;
    try {
      db = sqlite3.sqlite3.open(filePath);
      db.execute(
        'CREATE TABLE IF NOT EXISTS db_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      );
      final result = db.select(
        'SELECT value FROM db_meta WHERE key = ? LIMIT 1',
        [_versionMetaKey],
      );
      if (result.isNotEmpty &&
          parseVersionText(result.first['value']?.toString()) != null) {
        return;
      }
      db.execute('INSERT OR REPLACE INTO db_meta (key, value) VALUES (?, ?)', [
        _versionMetaKey,
        version.toString(),
      ]);
    } catch (e) {
      debugPrint('Error stamping external catalog DB version: $e');
    } finally {
      db?.close();
    }
  }

  /// מוריד את מסד הקטלוגים מהרליס האחרון ומחלץ אותו ליד `seforim.db`.
  Future<void> downloadLatestDatabase({
    bool Function()? isCancelled,
    void Function(int received, int? total)? onDownloadProgress,
    void Function(double)? onExtractionProgress,
    VoidCallback? onWaitingForWifi,
  }) async {
    _checkCancelled(isCancelled);
    await _recoverInterruptedInstall();
    final watch = CancelWatch(isCancelled);
    final ExternalCatalogReleaseInfo release;
    int? version;
    try {
      release = await _fetchLatestReleaseInfo(watch.triggered);
      try {
        version = await _fetchReleaseVersion(release, watch.triggered);
      } on http.RequestAbortedException {
        rethrow;
      } catch (e) {
        debugPrint('Could not read external catalog version: $e');
      }
    } finally {
      watch.dispose();
    }
    await _downloadReleaseDatabase(
      release.databaseAsset,
      isCancelled: isCancelled,
      onDownloadProgress: onDownloadProgress,
      onExtractionProgress: onExtractionProgress,
      onWaitingForWifi: onWaitingForWifi,
      version: version,
    );
  }

  /// האם אפשר לקרוא את גרסת הקטלוג המותקן, אחרי שחזור התקנה שנקטעה. קטלוג
  /// שאינו קיים או ריק קריא; קיים ופגום אינו קריא, ואין להחליף אותו.
  Future<bool> isInstalledCatalogReadable() async {
    await _recoverInterruptedInstall();
    if (!await databaseExists()) return true;
    final file = File(databasePath);
    if (!await file.exists() || await file.length() == 0) return true;
    return await getCurrentDatabaseVersion() != null;
  }

  static const _catalogSuffixes = ['', '-wal', '-shm', '-journal'];

  /// מספר המזהים המקסימלי לכל שאילתת `IN` — מתחת למגבלת המשתנים של SQLite.
  static const int _idChunkSize = 900;

  @visibleForTesting
  static ExternalCatalogReleaseAsset? parseLatestDatabaseAsset(
    Map<String, dynamic> releaseJson,
  ) {
    final assets = releaseJson['assets'];
    if (assets is! List) {
      return null;
    }

    ExternalCatalogReleaseAsset? fallbackDb;

    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) {
        continue;
      }

      final name = asset['name']?.toString() ?? '';
      final downloadUrl = asset['browser_download_url']?.toString() ?? '';
      if (downloadUrl.isEmpty) {
        continue;
      }

      if (name == DatabaseConstants.externalCatalogArchiveFileName) {
        return ExternalCatalogReleaseAsset(
          fileName: name,
          downloadUrl: downloadUrl,
          isCompressed: true,
          size: (asset['size'] as num?)?.toInt(),
          sha256: _assetDigest(asset['digest']),
          revision: '${asset['id']}|${asset['updated_at']}',
        );
      }

      if (name == DatabaseConstants.externalCatalogDatabaseFileName) {
        fallbackDb = ExternalCatalogReleaseAsset(
          fileName: name,
          downloadUrl: downloadUrl,
          isCompressed: false,
          size: (asset['size'] as num?)?.toInt(),
          sha256: _assetDigest(asset['digest']),
          revision: '${asset['id']}|${asset['updated_at']}',
        );
      }
    }

    return fallbackDb;
  }

  static String? _assetDigest(Object? digest) {
    if (digest is! String || !digest.startsWith('sha256:')) return null;
    final value = digest.substring(7).toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
      throw const FormatException('Invalid catalog SHA-256 metadata');
    }
    return value;
  }

  @visibleForTesting
  static ExternalCatalogReleaseAsset? parseLatestVersionAsset(
    Map<String, dynamic> releaseJson,
  ) {
    final assets = releaseJson['assets'];
    if (assets is! List) {
      return null;
    }

    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) {
        continue;
      }

      final name = asset['name']?.toString() ?? '';
      final downloadUrl = asset['browser_download_url']?.toString() ?? '';
      if (name == DatabaseConstants.externalCatalogVersionFileName &&
          downloadUrl.isNotEmpty) {
        return ExternalCatalogReleaseAsset(
          fileName: name,
          downloadUrl: downloadUrl,
          isCompressed: false,
        );
      }
    }

    return null;
  }

  @visibleForTesting
  static int? parseVersionText(String? rawValue) {
    if (rawValue == null) {
      return null;
    }

    final match = RegExp(r'(\d+)').firstMatch(rawValue.trim());
    if (match == null) {
      return null;
    }
    return int.tryParse(match.group(1)!);
  }

  static bool _isFileInUseError(FileSystemException error) {
    final message = error.message.toLowerCase();
    final osMessage = error.osError?.message.toLowerCase() ?? '';
    return message.contains('being used by another process') ||
        message.contains('used by another process') ||
        message.contains('process cannot access the file') ||
        message.contains('access is denied') ||
        osMessage.contains('being used by another process') ||
        osMessage.contains('used by another process') ||
        osMessage.contains('process cannot access the file') ||
        osMessage.contains('access is denied');
  }
}

class ExternalCatalogReleaseAsset {
  const ExternalCatalogReleaseAsset({
    required this.fileName,
    required this.downloadUrl,
    required this.isCompressed,
    this.size,
    this.sha256,
    this.revision = '',
  });

  final String fileName;
  final String downloadUrl;
  final bool isCompressed;
  final int? size;
  final String? sha256;
  final String revision;
}

/// Rejects a chunk before the shared downloader can write beyond the ceiling,
/// including legacy metadata with no size and chunked HTTP responses. Range,
/// ETag, retry, resume and input hashing remain owned by PatchDownloader.
class _BoundedCatalogClient extends http.BaseClient {
  _BoundedCatalogClient(this.delegate, this.maxBytes);
  final http.Client delegate;
  final int maxBytes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await delegate.send(request);
    final range = response.headers['content-range'];
    var received = response.statusCode == 206 && range != null
        ? int.tryParse(
                RegExp(r'^bytes (\d+)-').firstMatch(range)?.group(1) ?? '',
              ) ??
              0
        : 0;
    return http.StreamedResponse(
      response.stream.map((chunk) {
        if (chunk.length > maxBytes - received) {
          throw PatchDownloadException(
            'Catalog download exceeds $maxBytes bytes',
          );
        }
        received += chunk.length;
        return chunk;
      }),
      response.statusCode,
      contentLength: response.contentLength,
      headers: response.headers,
      request: response.request,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }
}

class ExternalCatalogReleaseInfo {
  const ExternalCatalogReleaseInfo({
    required this.tagName,
    required this.databaseAsset,
    required this.versionAsset,
  });

  final String tagName;
  final ExternalCatalogReleaseAsset databaseAsset;
  final ExternalCatalogReleaseAsset? versionAsset;
}

class ExternalCatalogDatabaseBusyException implements Exception {
  ExternalCatalogDatabaseBusyException(this.databasePath, [this.innerError]);

  final String databasePath;
  final Object? innerError;

  @override
  String toString() {
    return 'קובץ הקטלוג נמצא בשימוש ולא ניתן לעדכן אותו כעת: $databasePath';
  }
}

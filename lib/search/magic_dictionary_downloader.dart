import 'package:otzaria/core/download_http_client.dart';
import 'package:otzaria/core/local_source_client.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/utils/file/atomic_text_write.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:otzaria/utils/github_release_api.dart';
import 'package:otzaria/update/latest_release_redirect.dart';
import 'package:otzaria/utils/http_redirect_download.dart';
import 'package:path/path.dart' as p;

/// מידע על ה-release האחרון של מילון המורפולוגיה (`lexical.db`).
class MagicDictionaryRelease {
  /// תג ה-release (למשל `v0.3.0`) — משמש לזיהוי גרסה מותקנת.
  final String tag;

  /// כתובת ההורדה הישירה של נכס ה-`lexical.db`.
  final Uri downloadUrl;

  /// גודל הנכס בבייטים, אם דווח ב-API (לחישוב התקדמות). `null` אם לא ידוע.
  final int? sizeBytes;

  /// ה-sha256 של הנכס כפי שדווח ב-API (`digest`), או `null` כשאינו זמין.
  final String? sha256;

  /// ה-sha256 של כל נכסי המילון ב-release, כדי לשייך אליו גם מילון חלופי.
  final Set<String> assetSha256s;

  /// `published_at` של ה-release, או `null` כשחסר או פגום.
  final DateTime? publishedAt;

  const MagicDictionaryRelease({
    required this.tag,
    required this.downloadUrl,
    this.sizeBytes,
    this.sha256,
    this.assetSha256s = const {},
    this.publishedAt,
  });
}

/// מוריד את מילון המורפולוגיה (`lexical.db`) שמשמש את **החיפוש המקורב**
/// מ-GitHub Releases של `SeforimMagicIndexer`, אל הנתיב שבו המנוע מצפה למצוא
/// אותו ([AppPaths.getMagicDictionaryPath]).
///
/// ההורדה נעשית בצד Dart (ולא ב-Rust) בכוונה: Flutter כבר מנהל הרשאות/אחסון,
/// וכך מנוע החיפוש נשאר נטול תלות HTTP/TLS — מה שמפשט מאוד את הבנייה ל-Android
/// ול-iOS. המנוע רק *פותח* קובץ מקומי; מי שמוריד אותו זה השירות הזה.
///
/// כל הפעולות best-effort: אם ההורדה נכשלה או שאין רשת, החיפוש המקורב פשוט
/// פועל ללא הרחבה מורפולוגית (המנוע נופל חזרה ל-fuzzy הרגיל).
class MagicDictionaryDownloader {
  /// נקודת ה-API של ה-release האחרון.
  static const String latestReleaseApi =
      'https://api.github.com/repos/Otzaria/SeforimMagicIndexer/releases/latest';

  /// רשימת ה-releases, להשוואת גרסאות מול מקור שמחזיק גם ישנים.
  static const String releasesApi =
      'https://api.github.com/repos/Otzaria/SeforimMagicIndexer/releases'
      '?per_page=$_releasesPerPage';
  static const int _releasesPerPage = 100;
  static const int _maxReleasePages = 10;

  static const int _maxRedirects = 5;

  final http.Client _client;
  final bool _ownsClient;
  bool _disposed = false;
  final Future<String> Function() _destinationProvider;

  /// עוטף את החלפת הקובץ: המנוע משחרר את המילון לפניה וטוען אותו אחריה.
  final Future<void> Function(Future<void> Function() replace)? _aroundReplace;

  /// נבדק אחרי ההורדה ולפני ההחלפה; `false` זונח את העותק שהורד.
  final Future<bool> Function()? _mayInstall;

  /// משך מרבי ללא התקדמות לפני קטיעה ([TimeoutException]). מתאפס עם כל בייט,
  /// כך שהורדה איטית של קובץ גדול (~57MB) נמשכת כל עוד יש זרימה.
  final Duration _stallTimeout;

  /// אחרי זמן זה נשאלת ה-API שוב גם כשהתג לא השתנה — למקרה שנכס המילון
  /// הוחלף בתוך אותו release.
  static const Duration maxConfirmationAge = Duration(hours: 24);

  MagicDictionaryDownloader({
    http.Client? client,
    Future<String> Function()? destinationProvider,
    this._stallTimeout = const Duration(seconds: 60),
    this._aroundReplace,
    this._mayInstall,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _destinationProvider =
           destinationProvider ?? AppPaths.getMagicDictionaryPath;

  /// התג והסימון של המילון שנמצא עדכני בבדיקה האחרונה מול ה-API.
  static Future<String> _confirmationPath() async => p.join(
    await AppPaths.getDataRootPath(),
    'library_release_cache',
    'lexical_release.json',
  );

  Duration get _stall => callerTimeout(_client, _stallTimeout);

  // קוטע בקשות פתוחות כש-ensureLatest מבוטל; מוגדר רק בזמן הריצה שלו.
  Future<void>? _abortTrigger;

  void dispose() {
    _disposed = true;
    if (_ownsClient) _client.close();
  }

  /// מוודא שגרסת המילון האחרונה מותקנת. מוריד רק אם חסר קובץ, אם הגרסה
  /// השמורה ישנה מ-[release] האחרון, או אם [force].
  ///
  /// מחזיר `true` אם בסוף הפעולה קיים `lexical.db` תקין במקום (כולל המקרה
  /// שכבר היה מעודכן). מחזיר `false` אם לא ניתן היה להבטיח קובץ (אין רשת,
  /// שגיאת API/הורדה) — ללא זריקת חריגה כלפי מעלה.
  Future<bool> ensureLatest({
    void Function(double progress)? onProgress,
    bool force = false,
    void Function()? checkCancelled,
    void Function()? onWaitingForWifi,
  }) async {
    final dest = await _destinationProvider();
    final watch = CancelWatch.fromCheck(checkCancelled);
    _abortTrigger = watch.triggered;
    try {
      if (!force && await _confirmedUpToDate(dest)) {
        await _discardStaged(dest);
        onProgress?.call(1.0);
        return true;
      }
      final release = await fetchLatestRelease();
      final installed = await installedVersion();
      // הסימון עשוי להיות תג (התקנות ישנות) או digest (מתקיני FULL) — שניהם
      // עדכניים; ההשוואה לפי digest שורדת גם החלפת תג עם אותו קובץ.
      var upToDate =
          !force &&
          await _fileIsUsable(dest) &&
          installed != null &&
          (installed == release.tag || installed == release.sha256);
      if (upToDate && release.sha256 != null && installed != release.sha256) {
        // המרה חד-פעמית של סימון-תג ל-digest, רק אחרי אימות שהקובץ המקומי
        // אכן תואם — אחרת קובץ סוטה היה מוחתם כעדכני לצמיתות.
        if (await _fileSha256(dest) == release.sha256) {
          await writeVersionMarker(dest, release.sha256!);
        } else {
          upToDate = false;
        }
      }
      if (upToDate) {
        await _discardStaged(dest);
        await _confirm(release);
        onProgress?.call(1.0);
        return true;
      }
      // עותק מאומת שהחלפתו נכשלה קודם (קובץ נעול) מותקן בלי הורדה חוזרת.
      final version = release.sha256 ?? release.tag;
      if (force || !await _hasStagedVersion(dest, version, release)) {
        await runDownload(
          _client,
          () => _download(release, dest, onProgress),
          checkCancelled: () {
            if (_disposed) throw http.RequestAbortedException();
            checkCancelled?.call();
          },
          onWaiting: onWaitingForWifi,
        );
      }
      if (await _mayInstall?.call() == false) {
        await _discardStaged(dest);
        return await _fileIsUsable(dest);
      }
      final aroundReplace = _aroundReplace;
      Future<void> install() => _installStaged(dest);
      await (aroundReplace == null ? install() : aroundReplace(install));
      await _confirm(release);
      onProgress?.call(1.0);
      return true;
    } catch (_) {
      // אם נכשלנו אבל כבר יש קובץ שמיש מהורדה קודמת — עדיין שמיש.
      return _fileIsUsable(dest);
    } finally {
      watch.dispose();
      _abortTrigger = null;
    }
  }

  /// המילון המותקן הוא זה שנמצא עדכני בבדיקה האחרונה (לפני פחות מ-
  /// [maxConfirmationAge]), וההפניה של github.com — שאינה נספרת במכסת ה-API —
  /// עדיין מצביעה על אותו release.
  Future<bool> _confirmedUpToDate(String dest) async {
    try {
      final confirmed = jsonDecode(
        await File(await _confirmationPath()).readAsString(),
      ) as Map<String, dynamic>;
      final age = DateTime.now().difference(
        DateTime.parse(confirmed['checkedAt'] as String),
      );
      if (age.isNegative || age > maxConfirmationAge) return false;
      if (confirmed['version'] != await installedVersion() ||
          !await _fileIsUsable(dest)) {
        return false;
      }
      final tag = await tryLatestStableTagViaRedirect(
        owner: 'Otzaria',
        repository: 'SeforimMagicIndexer',
        client: _client,
        timeout: callerTimeout(_client, const Duration(seconds: 15)),
        abortTrigger: _abortTrigger,
      );
      return tag != null && tag == confirmed['tag'];
    } on http.RequestAbortedException {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  /// רושם ש-[release] הוא המותקן, לבדיקה הבאה ([_confirmedUpToDate]). ממקור
  /// מקומי (כונן) אין הפניה, ואין מה לרשום.
  Future<void> _confirm(MagicDictionaryRelease release) async {
    if (isLocalSourceClient(_client)) return;
    try {
      final file = File(await _confirmationPath());
      await file.parent.create(recursive: true);
      await writeTextAtomically(
        file,
        jsonEncode({
          'tag': release.tag,
          'version': await installedVersion(),
          'checkedAt': DateTime.now().toUtc().toIso8601String(),
        }),
      );
    } catch (_) {
      // בלי רישום הבדיקה הבאה פשוט שואלת את ה-API.
    }
  }

  /// שולף את פרטי ה-release האחרון מ-GitHub. זורק [Exception] בכשל.
  Future<MagicDictionaryRelease> fetchLatestRelease() async {
    final response = await _send(
      Uri.parse(latestReleaseApi),
      headers: {'Accept': 'application/vnd.github+json'},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.drain<void>();
      throw Exception('GitHub API החזיר ${response.statusCode}');
    }
    final body = await response.stream.bytesToString();
    return _parseRelease(jsonDecode(body) as Map<String, dynamic>);
  }

  /// ה-releases שבמקור, לשיוך digest מותקן לתג שלו. מדלג על release בלי נכס
  /// מילון. זורק [Exception] בכשל.
  Future<List<MagicDictionaryRelease>> fetchReleases() async {
    return fetchGithubReleases(
      fetchPage: (page) async {
        final response = await _send(
          Uri.parse('$releasesApi&page=$page'),
          headers: {'Accept': 'application/vnd.github+json'},
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          await response.stream.drain<void>();
          throw Exception('GitHub API החזיר ${response.statusCode}');
        }
        return jsonDecode(await response.stream.bytesToString()) as List;
      },
      parse: _parseRelease,
      perPage: _releasesPerPage,
      maxPages: _maxReleasePages,
    );
  }

  static MagicDictionaryRelease _parseRelease(Map<String, dynamic> json) {
    final tag = (json['tag_name'] as String?)?.trim();
    final assets = ((json['assets'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    // נכסי המילון לפי סדר העדפה, מזוהים לפי סיומת ה-URL.
    final lexical = [
      for (final name in DatabaseConstants.lexicalReleaseAssetFileNames)
        ?assets.firstWhereOrNull(
          (a) =>
              (a['browser_download_url'] as String?)?.endsWith('/$name') ??
              false,
        ),
    ];
    final asset = lexical.firstOrNull;
    if (tag == null || tag.isEmpty || asset == null) {
      throw Exception('לא נמצא נכס lexical.db ב-release האחרון');
    }
    return MagicDictionaryRelease(
      tag: tag,
      downloadUrl: Uri.parse(asset['browser_download_url'] as String),
      sizeBytes: (asset['size'] as num?)?.toInt(),
      sha256: _digestOf(asset),
      assetSha256s: {for (final a in lexical) ?_digestOf(a)},
      publishedAt: switch (json['published_at']) {
        final String date => DateTime.tryParse(date),
        _ => null,
      },
    );
  }

  static String? _digestOf(Map<String, dynamic> asset) =>
      githubAssetSha256(asset['digest']);

  /// הסימון המותקן כעת — digest של הנכס, או תג release בהתקנות ישנות.
  /// `null` אם אין מילון/סימון גרסה.
  Future<String?> installedVersion() async {
    final dest = await _destinationProvider();
    final marker = File(_versionPath(dest));
    if (!await marker.exists()) return null;
    final tag = (await marker.readAsString()).trim();
    return tag.isEmpty ? null : tag;
  }

  /// הסימון של העותק הממתין (`.next`), או `null` כשאין עותק כזה.
  Future<String?> stagedVersion() async {
    final staged = File(_stagedPath(await _destinationProvider()));
    final marker = File(_versionPath(staged.path));
    if (!await staged.exists() || !await marker.exists()) return null;
    final version = (await marker.readAsString()).trim();
    return version.isEmpty ? null : version;
  }

  /// האם קובץ המילון עצמו קיים ושמיש.
  Future<bool> hasUsableFile() async =>
      _fileIsUsable(await _destinationProvider());

  /// ה-sha256 של תוכן המילון המותקן, כשאין לו סימון גרסה; `null` בכשל קריאה.
  Future<String?> installedContentSha256() async =>
      _fileSha256(await _destinationProvider());

  // ── פנימי ──────────────────────────────────────────────────────────────

  /// מוריד את הנכס אל קובץ `.part` זמני, ואחרי אימות מעביר אותו לעותק
  /// הממתין (`.next`) עם סימון הגרסה שלו — כדי שלא יישאר קובץ חלקי שנראה תקין.
  Future<void> _download(
    MagicDictionaryRelease release,
    String dest,
    void Function(double progress)? onProgress,
  ) async {
    final response = await sendGetFollowingRedirects(
      createDownloadClient(_client),
      release.downloadUrl,
      maxRedirects: _maxRedirects,
      stallTimeout: _stall,
      abortTrigger: _abortTrigger,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.drain<void>();
      throw Exception('הורדת המילון נכשלה (${response.statusCode})');
    }
    // גודל ה-asset מה-API הוא החוזה היציב; כשאינו זמין נופלים ל-Content-Length.
    // בלי אימות זה גוף קטוע אך לא-ריק היה מותקן ומסומן כגרסה העדכנית.
    final expectedSize = release.sizeBytes ?? response.contentLength;

    final outFile = File('$dest.part');
    await outFile.parent.create(recursive: true);
    final sink = outFile.openWrite();
    final digestOutput = AccumulatorSink<Digest>();
    final digestInput = sha256.startChunkedConversion(digestOutput);
    var digestClosed = false;
    void closeDigest() {
      if (digestClosed) return;
      digestInput.close();
      digestClosed = true;
    }

    var received = 0;
    try {
      await for (final chunk in response.stream.timeout(_stall)) {
        if (expectedSize != null && received + chunk.length > expectedSize) {
          throw Exception(
            'הורדת המילון חרגה מהגודל הצפוי ($expectedSize בייטים)',
          );
        }
        sink.add(chunk);
        digestInput.add(chunk);
        received += chunk.length;
        if (onProgress != null && expectedSize != null && expectedSize > 0) {
          onProgress(received / expectedSize);
        }
      }
      await sink.flush();
      await sink.close();
      closeDigest();
      if (expectedSize != null && received != expectedSize) {
        throw Exception(
          'הורדת המילון נקטעה: צפויים $expectedSize בייטים, התקבלו $received',
        );
      }
      final expectedSha256 = release.sha256;
      final downloadedSha256 = digestOutput.events.single.toString();
      if (expectedSha256 != null && downloadedSha256 != expectedSha256) {
        throw Exception('ה-sha256 של המילון שהורד אינו תואם ל-release');
      }

      final stagedMarker = File(_versionPath(_stagedPath(dest)));
      if (await stagedMarker.exists()) await stagedMarker.delete();
      await outFile.rename(_stagedPath(dest));
      await writeTextAtomically(stagedMarker, release.sha256 ?? release.tag);
    } catch (_) {
      closeDigest();
      try {
        await sink.close();
      } catch (_) {}
      if (await outFile.exists()) await outFile.delete();
      rethrow;
    }
  }

  static String _stagedPath(String dest) => '$dest.next';

  Future<bool> _hasStagedVersion(
    String dest,
    String version,
    MagicDictionaryRelease release,
  ) async {
    try {
      final sizeBytes = release.sizeBytes;
      final expectedSha256 = release.sha256;
      final staged = File(_stagedPath(dest));
      final marker = File(_versionPath(staged.path));
      return await staged.exists() &&
          await marker.exists() &&
          (await marker.readAsString()).trim() == version &&
          (sizeBytes == null || await staged.length() == sizeBytes) &&
          (expectedSha256 == null ||
              await _fileSha256(staged.path) == expectedSha256);
    } catch (_) {
      return false;
    }
  }

  /// מחליף את המילון בעותק הממתין וכותב את סימון הגרסה שלו. זורק כשההחלפה
  /// או הסימון נכשלו; כשההחלפה נכשלה העותק נשאר במקומו לניסיון הבא.
  static Future<void> _installStaged(String dest) async {
    final staged = File(_stagedPath(dest));
    final stagedMarker = File(_versionPath(staged.path));
    if (!await staged.exists() || !await stagedMarker.exists()) return;
    final version = (await stagedMarker.readAsString()).trim();
    if (version.isEmpty) return;
    // בלי סימון, תוכן חדש אינו נראה כגרסה הישנה אם הכתיבה שאחרי ההחלפה נכשלת.
    final marker = File(_versionPath(dest));
    final previous = await marker.exists() ? await marker.readAsString() : null;
    if (previous != null) await marker.delete();
    try {
      await replaceDownloadedFile(staged, dest);
    } catch (_) {
      if (previous != null) await writeTextAtomically(marker, previous);
      rethrow;
    }
    await writeTextAtomically(marker, version);
    await _discardStaged(dest);
  }

  /// מתקין עותק ממתין לפני שהמנוע פותח את המילון, כשהקובץ עוד אינו נעול.
  /// זול (rename בלבד, בלי רשת); כשל נבלע והעותק נשאר לניסיון הבא.
  static Future<void> installStagedBeforeAttach(String dest) async {
    try {
      await _installStaged(dest);
    } catch (e) {
      debugPrint('⚠️ התקנת המילון הממתין נכשלה: $e');
    }
  }

  /// ה-sha256 של [path] בזרימה — בלי לטעון 57MB לזיכרון. `null` בכשל קריאה.
  static Future<String?> _fileSha256(String path) async {
    try {
      return await sha256OfFileInIsolate(path);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _fileIsUsable(String path) async {
    try {
      final f = File(path);
      return await f.exists() && (await f.length()) > 0;
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  static Future<void> replaceDownloadedFile(File source, String dest) async {
    final destFile = File(dest);
    if (!Platform.isWindows) {
      await source.rename(dest);
      return;
    }

    final backupFile = File('$dest.bak');
    if (await backupFile.exists()) {
      await backupFile.delete();
    }
    final hadExistingDest = await destFile.exists();
    if (hadExistingDest) {
      try {
        await destFile.rename(backupFile.path);
      } on FileSystemException {
        // מנוע החיפוש מחזיק את הקובץ פתוח (Windows חוסם rename). אם התוכן
        // שהורד זהה לקיים — היעד כבר עדכני ודי במחיקת הזמני וכתיבת הסימון.
        if (await _filesIdentical(source, destFile)) {
          await source.delete();
          return;
        }
        rethrow;
      }
    }

    try {
      await source.rename(dest);
      if (await backupFile.exists()) {
        await backupFile.delete();
      }
    } catch (_) {
      if (hadExistingDest &&
          !(await destFile.exists()) &&
          await backupFile.exists()) {
        await backupFile.rename(dest);
      }
      rethrow;
    }
  }

  static String _versionPath(String dest) => '$dest.version';

  /// מסמן מילון שהותקן בהצלחה ב-[dest] ומבטל עותק ממתין מהתקנה קודמת.
  /// best-effort: כשל בסימון אינו מכשיל את ההתקנה.
  static Future<void> writeVersionMarker(String dest, String tag) async {
    try {
      await writeTextAtomically(File(_versionPath(dest)), tag);
    } catch (_) {}
    await _discardStaged(dest);
  }

  static Future<void> _discardStaged(String dest) async {
    try {
      // מבטלים את הסימון תחילה, כדי שכשל במחיקת הקובץ לא יאפשר התקנה שלו.
      for (final path in [_versionPath(_stagedPath(dest)), _stagedPath(dest)]) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
    } catch (_) {}
  }

  /// כותב סימון מה-sha256 של מילון שהותקן ממקור מקומי, כמו מתקין FULL —
  /// כך מילון עדכני שיובא אינו מורד שוב.
  static Future<void> writeFileDigestMarker(String dest) async {
    final digest = await _fileSha256(dest);
    if (digest != null) await writeVersionMarker(dest, digest);
  }

  /// השוואת תוכן מלאה בקריאת chunks — בלי לטעון 57MB לזיכרון.
  static Future<bool> _filesIdentical(File a, File b) async {
    final length = await a.length();
    if (length != await b.length()) return false;
    final ra = await a.open();
    final rb = await b.open();
    try {
      const chunkSize = 1 << 20;
      var remaining = length;
      while (remaining > 0) {
        final want = remaining < chunkSize ? remaining : chunkSize;
        final ca = await ra.read(want);
        final cb = await rb.read(want);
        if (ca.isEmpty || ca.length != cb.length) return false;
        for (var i = 0; i < ca.length; i++) {
          if (ca[i] != cb[i]) return false;
        }
        remaining -= ca.length;
      }
      return true;
    } finally {
      await ra.close();
      await rb.close();
    }
  }

  /// GET עם מעקב ידני אחרי redirects (נכסי GitHub Releases מפנים ל-CDN).
  Future<http.StreamedResponse> _send(Uri uri, {Map<String, String>? headers}) {
    return sendGetFollowingRedirects(
      _client,
      uri,
      headers: {'User-Agent': 'otzaria-search', ...?headers},
      maxRedirects: _maxRedirects,
      stallTimeout: _stall,
      abortTrigger: _abortTrigger,
    );
  }
}

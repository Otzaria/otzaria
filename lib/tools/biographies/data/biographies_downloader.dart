import 'package:otzaria/core/download_http_client.dart';
import 'package:otzaria/core/local_source_client.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:otzaria/utils/file/atomic_text_write.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/tools/biographies/data/author_biography_links.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';
import 'package:otzaria/update/latest_release_redirect.dart';
import 'package:otzaria/utils/github_release_api.dart';
import 'package:otzaria/utils/http_redirect_download.dart';
import 'package:path/path.dart' as p;

/// The latest release of the biographies bundle.
class BiographiesRelease {
  /// Release tag (for example `v0.3.0`), stored to tell the installed version.
  final String tag;

  /// Direct download URL of the `biographies-app.json.gz` asset.
  final Uri downloadUrl;

  /// ה-sha256 של הנכס כפי שדווח ב-API (`digest`), או `null` כשאינו זמין.
  final String? sha256;

  /// `published_at` של ה-release, או `null` כשחסר או פגום.
  final DateTime? publishedAt;

  const BiographiesRelease({
    required this.tag,
    required this.downloadUrl,
    this.sha256,
    this.publishedAt,
  });
}

/// Downloads the "Toldot Gedolei Yisrael" bundle (`biographies-app.json.gz`)
/// from the GitHub releases of `Otzaria/toldot-gedolei-yisrael` to the data
/// root, only when there is a new release; the same pattern as the morphology
/// dictionary (`lexical.db`).
///
/// כל הפעולות best-effort: בכשל רשת האזור ממשיך לעבוד עם הקובץ הקיים,
/// ובהיעדרו מוצגת הודעת "אין נתונים".
class BiographiesDownloader {
  /// נקודת ה-API של ה-release האחרון.
  static const String latestReleaseApi =
      'https://api.github.com/repos/Otzaria/toldot-gedolei-yisrael/releases/latest';

  /// רשימת ה-releases, להשוואת גרסאות מול מקור שמחזיק גם ישנים.
  static const String releasesApi =
      'https://api.github.com/repos/Otzaria/toldot-gedolei-yisrael/releases'
      '?per_page=$_releasesPerPage';
  static const int _releasesPerPage = 100;
  static const int _maxReleasePages = 10;

  static const String _assetSuffix = '/biographies-app.json.gz';

  /// The Ta Shma file of earlier versions, removed once the new one is in.
  static const String _legacyFileName = 'biographies.tsb';

  final http.Client _client;
  final bool _ownsClient;
  bool _disposed = false;
  final Future<String> Function() _destinationProvider;
  final Future<ByteData> Function(String key) _loadAsset;

  /// נבדק אחרי ההורדה ולפני ההחלפה; `false` זונח את העותק שהורד.
  final Future<bool> Function()? _mayInstall;

  /// תג הביוגרפיות שאיתו באים קישורי המחברים (כונן); `null` — מהרשת, בלי סימון.
  final Future<String?> Function()? _authorLinksTag;

  final Duration _apiTimeout;

  /// משך מרבי ללא התקדמות בהורדת הנכס לפני קטיעה ([TimeoutException]).
  final Duration _stallTimeout;

  BiographiesDownloader({
    http.Client? client,
    Future<String> Function()? destinationProvider,
    Future<ByteData> Function(String key)? loadAsset,
    this._mayInstall,
    this._authorLinksTag,
    this._apiTimeout = const Duration(seconds: 15),
    this._stallTimeout = const Duration(seconds: 60),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _destinationProvider =
           destinationProvider ?? AppPaths.getBiographiesPath,
       _loadAsset = loadAsset ?? rootBundle.load;

  void dispose() {
    _disposed = true;
    if (_ownsClient) _client.close();
  }

  // קוטע בקשות פתוחות בביטול; מוגדר רק בזמן ensureLatest/refreshAuthorLinks.
  Future<void>? _abortTrigger;

  Future<T> _bounded<T>(Future<T> request) =>
      request.timeout(callerTimeout(_client, _apiTimeout));

  Future<http.Response> _get(Uri url, {Map<String, String>? headers}) =>
      _bounded(
        getAbortable(
          _client,
          url,
          headers: headers,
          abortTrigger: _abortTrigger,
        ),
      );

  /// מוודא שהגרסה האחרונה מותקנת: מוריד רק אם חסר קובץ מקומי או שהתג
  /// השמור שונה מהתג של ה-release האחרון.
  ///
  /// מחזיר `true` אם בסוף הפעולה קיים קובץ מקומי (כולל קובץ ישן כשאין
  /// רשת). לעולם אינו זורק.
  Future<bool> ensureLatest({
    bool force = false,
    void Function()? checkCancelled,
    void Function()? onWaitingForWifi,
  }) async {
    final dest = await _destinationProvider();
    final watch = CancelWatch.fromCheck(checkCancelled);
    _abortTrigger = watch.triggered;
    try {
      final installed = await installedTag();
      final hasFile = await File(dest).exists();
      // התג המותקן הוא עדיין האחרון — לפי ההפניה, שאינה נספרת במכסת ה-API.
      if (!force &&
          hasFile &&
          installed != null &&
          installed == await _latestTagViaRedirect()) {
        return true;
      }
      final release = await fetchLatestRelease();
      if (!force && hasFile && installed == release.tag) {
        if (!isLocalSourceClient(_client)) return true;
        final expected = release.sha256;
        if (expected != null && await installedContentSha256() == expected) {
          return true;
        }
      }
      await runDownload(
        _client,
        () => _download(release, dest),
        checkCancelled: () {
          if (_disposed) throw http.RequestAbortedException();
          checkCancelled?.call();
        },
        onWaiting: onWaitingForWifi,
      );
      BiographiesRepository.instance.invalidateBundle();
      await writeTextAtomically(File(_versionPath(dest)), release.tag);
      await _deleteLegacyFile(dest);
      return true;
    } catch (_) {
      return File(dest).exists();
    } finally {
      watch.dispose();
      _abortTrigger = null;
    }
  }

  /// Refreshes the optional author mapping even if the biography release did
  /// not change. An invalid response leaves the installed copy in place.
  Future<void> refreshAuthorLinks({
    void Function()? checkCancelled,
    void Function()? onWaitingForWifi,
  }) async {
    final watch = CancelWatch.fromCheck(checkCancelled);
    _abortTrigger = watch.triggered;
    try {
      await _refreshAuthorLinks(checkCancelled, onWaitingForWifi);
    } finally {
      watch.dispose();
      _abortTrigger = null;
    }
  }

  Future<void> _refreshAuthorLinks(
    void Function()? checkCancelled,
    void Function()? onWaitingForWifi,
  ) async {
    await runDownload(
      _client,
      () async {
        checkCancelled?.call();
        final bytes = await _fetchAuthorLinks();
        if (bytes == null) return;
        final dir = Directory(p.dirname(await _destinationProvider()));
        await dir.create(recursive: true);
        final staging = await dir.createTemp('.author-biographies-');
        try {
          final file = File(
            p.join(staging.path, AuthorBiographyLinks.fileName),
          );
          await file.writeAsBytes(bytes, flush: true);
          checkCancelled?.call();
          final tag = await _authorLinksTag?.call();
          final marker = File(
            p.join(dir.path, AuthorBiographyLinks.markerFileName),
          );
          // נכתב לפני ההחלפה, ושומר את רשומת העותק המותקן: קריסה ביניהן משאירה
          // את גרסתו ידועה, ולא עותק כונן בלי סימון.
          if (tag != null) {
            final installed = await installedAuthorLinksSha256();
            final current = installed == null || !await marker.exists()
                ? null
                : AuthorBiographyLinks.decodeMarker(
                    await marker.readAsString(),
                    contentSha256: installed,
                  );
            await writeTextAtomically(
              marker,
              AuthorBiographyLinks.encodeMarkerReplacing(
                tag,
                await bundledAuthorLinksSha256(),
                await sha256OfBytesInIsolate(bytes),
                current,
              ),
            );
          } else if (await marker.exists()) {
            // הסימון של עותק כונן נמחק לפני ההחלפה, כך שקריסה ביניהן לא משאירה
            // סימון של תוכן שכבר הוחלף.
            await marker.delete();
          }
          await file.rename(p.join(dir.path, AuthorBiographyLinks.fileName));
          BiographiesRepository.instance.invalidateAuthorLinks();
        } finally {
          await staging.delete(recursive: true);
        }
      },
      checkCancelled: () {
        if (_disposed) throw http.RequestAbortedException();
        checkCancelled?.call();
      },
      onWaiting: onWaitingForWifi,
    );
  }

  /// ה-SHA-256 של קובץ קישורי המחברים שבמקור, או `null` כשאין אותו שם.
  /// זורק כשהתוכן אינו מיפוי תקין.
  Future<String?> fetchAuthorLinksSha256() async {
    final bytes = await _fetchAuthorLinks();
    return bytes == null ? null : sha256OfBytesInIsolate(bytes);
  }

  /// ה-SHA-256 של קובץ קישורי המחברים המותקן, או `null` כשאינו קיים.
  Future<String?> installedAuthorLinksSha256() async {
    final file = File(
      p.join(
        p.dirname(await _destinationProvider()),
        AuthorBiographyLinks.fileName,
      ),
    );
    if (!await file.exists()) return null;
    return sha256OfFileInIsolate(file.path);
  }

  /// תג הביוגרפיות שאיתו הותקנו קישורי המחברים מכונן, או `null`.
  Future<String?> installedAuthorLinksTag() async {
    final marker = File(
      p.join(
        p.dirname(await _destinationProvider()),
        AuthorBiographyLinks.markerFileName,
      ),
    );
    if (!await marker.exists()) return null;
    final installed = await installedAuthorLinksSha256();
    if (installed == null) return null;
    return AuthorBiographyLinks.decodeMarker(
      await marker.readAsString(),
      contentSha256: installed,
    )?.tag;
  }

  Future<List<int>?> _fetchAuthorLinks() => _bounded(() async {
    final response = await createDownloadClient(_client).send(
      http.AbortableRequest(
        'GET',
        Uri.parse(AuthorBiographyLinks.downloadUrl),
        abortTrigger: _abortTrigger,
      ),
    );
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      return null;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > AuthorBiographyLinks.maxBytes) {
        throw const FormatException('Author biography mapping is too large');
      }
      bytes.add(chunk);
    }
    final body = bytes.takeBytes();
    AuthorBiographyLinks.decode(utf8.decode(body));
    return body;
  }());

  Future<String?> _latestTagViaRedirect() => tryLatestStableTagViaRedirect(
    owner: 'Otzaria',
    repository: 'toldot-gedolei-yisrael',
    client: _client,
    timeout: callerTimeout(_client, _apiTimeout),
    abortTrigger: _abortTrigger,
  );

  /// שולף את פרטי ה-release האחרון. זורק [Exception] בכשל.
  Future<BiographiesRelease> fetchLatestRelease() async {
    final response = await _get(
      Uri.parse(latestReleaseApi),
      headers: {'Accept': 'application/vnd.github+json'},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('GitHub API החזיר ${response.statusCode}');
    }
    return _parseRelease(jsonDecode(response.body) as Map<String, dynamic>);
  }

  /// ה-releases שבמקור, לשיוך digest מותקן לתג שלו. מדלג על release בלי נכס
  /// הביוגרפיות. זורק [Exception] בכשל.
  Future<List<BiographiesRelease>> fetchReleases() async {
    return fetchGithubReleases(
      fetchPage: (page) async {
        final response = await _get(
          Uri.parse('$releasesApi&page=$page'),
          headers: {'Accept': 'application/vnd.github+json'},
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw Exception('GitHub API החזיר ${response.statusCode}');
        }
        return jsonDecode(response.body) as List;
      },
      parse: _parseRelease,
      perPage: _releasesPerPage,
      maxPages: _maxReleasePages,
    );
  }

  static BiographiesRelease _parseRelease(Map<String, dynamic> json) {
    final tag = (json['tag_name'] as String?)?.trim();
    final assets = (json['assets'] as List?) ?? const [];
    Map<String, dynamic>? asset;
    for (final a in assets) {
      final candidate = (a as Map<String, dynamic>)['browser_download_url'];
      if (candidate is String && candidate.endsWith(_assetSuffix)) {
        asset = a;
        break;
      }
    }
    if (tag == null || tag.isEmpty || asset == null) {
      throw Exception('לא נמצא נכס biographies-app.json.gz ב-release האחרון');
    }
    return BiographiesRelease(
      tag: tag,
      downloadUrl: Uri.parse(asset['browser_download_url'] as String),
      sha256: githubAssetSha256(asset['digest']),
      publishedAt: switch (json['published_at']) {
        final String date => DateTime.tryParse(date),
        _ => null,
      },
    );
  }

  /// התג המותקן כעת, או `null` אם אין.
  Future<String?> installedTag() async {
    final marker = File(_versionPath(await _destinationProvider()));
    if (!await marker.exists()) return null;
    final tag = (await marker.readAsString()).trim();
    return tag.isEmpty ? null : tag;
  }

  /// ה-sha256 של העותק שארוז באפליקציה, או `null` כשאין או שאינו נקרא.
  Future<String?> bundledContentSha256() =>
      sha256OfAssetOrNull(_loadAsset, BiographiesRepository.bundledAssetKey);

  /// ה-sha256 של קישורי המחברים שארוזים באפליקציה, או `null`.
  Future<String?> bundledAuthorLinksSha256() =>
      sha256OfAssetOrNull(_loadAsset, AuthorBiographyLinks.assetKey);

  /// האם קובץ הביוגרפיות עצמו קיים ואינו ריק.
  Future<bool> hasUsableFile() async {
    final file = File(await _destinationProvider());
    return await file.exists() && await file.length() > 0;
  }

  /// ה-sha256 של תוכן הביוגרפיות המותקן, כשאין לו תג; `null` בכשל קריאה.
  Future<String?> installedContentSha256() async {
    try {
      return await sha256OfFileInIsolate(await _destinationProvider());
    } catch (_) {
      return null;
    }
  }

  /// מוריד אל קובץ `.part` ומשנה שם אטומית, כדי שקובץ חלקי לא ייראה תקין.
  Future<void> _download(BiographiesRelease release, String dest) async {
    final response = await sendGetFollowingRedirects(
      createDownloadClient(_client),
      release.downloadUrl,
      stallTimeout: callerTimeout(_client, _stallTimeout),
      abortTrigger: _abortTrigger,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.listen((_) {}).cancel();
      throw Exception('הורדת הביוגרפיות נכשלה (${response.statusCode})');
    }
    final outFile = File('$dest.part');
    await outFile.parent.create(recursive: true);
    final sink = outFile.openWrite();
    try {
      await sink.addStream(response.stream);
      await sink.flush();
      await sink.close();
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      if (await outFile.exists()) await outFile.delete();
      rethrow;
    }
    final expected = release.sha256;
    if (expected != null &&
        (await sha256.bind(outFile.openRead()).first).toString() != expected) {
      await outFile.delete();
      throw Exception('ה-sha256 של הביוגרפיות שהורדו אינו תואם ל-release');
    }
    if (await _mayInstall?.call() == false) {
      await outFile.delete();
      throw StateError('superseded by a newer copy');
    }
    // בלי סימון, תוכן חדש אינו נראה כגרסה הישנה אם הכתיבה שאחרי ההחלפה נכשלת.
    final marker = File(_versionPath(dest));
    if (await marker.exists()) await marker.delete();
    await outFile.rename(dest);
  }

  static String _versionPath(String dest) => '$dest.version';

  static Future<void> _deleteLegacyFile(String dest) async {
    final legacy = p.join(p.dirname(dest), _legacyFileName);
    for (final path in [legacy, _versionPath(legacy)]) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }
}

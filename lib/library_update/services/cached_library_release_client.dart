import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/update/latest_release_redirect.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import 'github_rate_limit.dart';

/// לקוח ה-releases של הספרייה שחוסך בקשות ל-GitHub בין בדיקה לבדיקה.
///
/// - רשימת ה-releases (api.github.com, 60 בקשות לשעה לכל IP, ומאחורי NetFree
///   משתמשים רבים חולקים IP) נקראת מהעותק השמור כשההפניה של
///   `github.com/<repo>/releases/latest` מצביעה על אותו תג שנצפה בשליפה. ההפניה
///   אינה נספרת במכסה; בקשה מותנית (ETag) כן נספרת, ולכן לא נבחרה (#3913).
/// - מניפסט דלתא נקרא מהמטמון כשהמזהה, מועד העדכון, הגודל וה-digest של הנכס
///   ברשימה זהים לשמורים; נכס שהוחלף יורד מחדש.
///
/// כל הבקשות נשארות ישירות מול GitHub; כשל בהפניה או במטמון מחזיר לבקשה
/// הרגילה.
class CachedLibraryReleaseClient extends GithubLibraryReleaseClient {
  factory CachedLibraryReleaseClient({
    http.Client? httpClient,
    Future<String> Function()? cacheDirectory,
    DateTime Function()? now,
  }) => CachedLibraryReleaseClient._(
    httpClient ?? GithubRateLimitAwareClient(),
    ownsClient: httpClient == null,
    cacheDirectory: cacheDirectory ?? _defaultCacheDirectory,
    now: now ?? DateTime.now,
  );

  CachedLibraryReleaseClient._(
    http.Client client, {
    required bool ownsClient,
    required this._cacheDirectory,
    required this._now,
  }) : _http = client,
       _ownsHttp = ownsClient,
       super(httpClient: client);

  final http.Client _http;
  final bool _ownsHttp;
  final Future<String> Function() _cacheDirectory;
  final DateTime Function() _now;

  /// אחרי זמן זה הרשימה נשלפת מחדש גם בלי release חדש — למקרה שנכס נוסף
  /// ל-release קיים או ש-release חדש פורסם בלי לסמנו כאחרון.
  static const Duration maxListingAge = Duration(hours: 24);

  /// נכסים מועלים אחרי פרסום ה-release; רשימה שנשלפה מוקדם מזה עלולה להיות
  /// חסרה, ואינה משמשת לדילוג.
  static const Duration releaseSettleTime = Duration(hours: 1);

  /// מפתח הנכס לפי כתובת ההורדה, מהרשימה האחרונה.
  final Map<String, String> _assetKeys = {};

  static Future<String> _defaultCacheDirectory() async =>
      p.join(await AppPaths.getDataRootPath(), 'library_release_cache');

  /// רשימת ה-releases השמורה (שדות ה-API שנשמרו), למי שקורא את אותו מאגר —
  /// למשל איתור הווקטורים הסמנטיים — עד [maxListingAge] אחרי השליפה.
  static Future<List<dynamic>?> readCachedReleases({
    Future<String> Function()? cacheDirectory,
  }) async {
    final directory = await (cacheDirectory ?? _defaultCacheDirectory)();
    final cached = await _readJsonMap(File(p.join(directory, 'releases.json')));
    if (_freshListingTimestamp(cached, DateTime.now()) == null) return null;
    final releases = cached?['releases'];
    return releases is List ? releases : null;
  }

  @override
  Future<List<LibraryRelease>> fetchReleases() async {
    final file = File(p.join(await _cacheDirectory(), 'releases.json'));
    final cached = await _readJsonMap(file);
    String? observedLatestTag;
    final latestTag = fetchLatestStableTagViaRedirect(
      owner: owner,
      repository: repository,
      client: _http,
      timeout: timeout,
    ).onError<Object>((_, _) => null).then((tag) => observedLatestTag = tag);
    var releases = await _reusableListing(cached, latestTag);
    if (releases == null) {
      final fetchedAt = _now().toUtc();
      final json = await _fetchListingJson();
      releases = json.map(LibraryRelease.fromJson).toList();
      await _writeJson(file, {
        'fetchedAt': fetchedAt.toIso8601String(),
        // הרשימה מה-API מוכנה גם אם ההפניה עדיין לא הגיעה.
        'latestTag': observedLatestTag,
        'releases': json,
      });
    }
    _assetKeys
      ..clear()
      ..addAll({
        for (final release in releases)
          for (final asset in release.assets) asset.downloadUrl: ?_keyOf(asset),
      });
    return releases;
  }

  /// הרשימה השמורה, כשההפניה מראה שאין release חדש ממנה; אחרת null.
  Future<List<LibraryRelease>?> _reusableListing(
    Map<String, dynamic>? cached,
    Future<String?> latestTag,
  ) async {
    try {
      final fetchedAt = _freshListingTimestamp(cached, _now());
      if (fetchedAt == null) return null;
      final cachedTag = cached!['latestTag'];
      if (cachedTag is! String || cachedTag != await latestTag) return null;
      final releases = (cached['releases'] as List)
          .cast<Map<String, dynamic>>()
          .map(LibraryRelease.fromJson)
          .toList();
      final latest = releases
          .where((r) => r.tag == cachedTag && !r.isDraft && !r.isPrerelease)
          .firstOrNull;
      final publishedAt = latest?.publishedAt;
      if (publishedAt == null ||
          fetchedAt.isBefore(publishedAt.add(releaseSettleTime))) {
        return null;
      }
      return releases;
    } catch (_) {
      return null;
    }
  }

  static DateTime? _freshListingTimestamp(
    Map<String, dynamic>? cached,
    DateTime now,
  ) {
    final timestamp = cached?['fetchedAt'];
    final fetchedAt = timestamp is String ? DateTime.tryParse(timestamp) : null;
    if (fetchedAt == null) return null;
    final age = now.difference(fetchedAt);
    return age.isNegative || age >= maxListingAge ? null : fetchedAt;
  }

  /// כל עמודי `/releases`, מצומצמים לשדות ש-[LibraryRelease.fromJson] קורא
  /// ולהערות ה-release.
  Future<List<Map<String, dynamic>>> _fetchListingJson() async {
    final messages = LibraryUpdaterMessages.current;
    final all = <Map<String, dynamic>>[];
    for (var page = 1; page <= _maxPages; page++) {
      final url = Uri.parse(
        'https://api.github.com/repos/$owner/$repository/releases'
        '?per_page=$_perPage&page=$page',
      );
      final response = await _http
          .get(
            url,
            headers: {
              'Accept': 'application/vnd.github+json',
              'X-GitHub-Api-Version': '2022-11-28',
              'User-Agent': userAgent,
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        throw LibraryHttpException.fromResponse(
          response,
          uri: url,
          message: messages.releasesRequestFailed(response.statusCode),
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! List) {
        throw FormatException(messages.releasesResponseNotList);
      }
      all.addAll(decoded.whereType<Map<String, dynamic>>().map(_trimRelease));
      if (decoded.length < _perPage) break;
    }
    return all;
  }

  static const int _perPage = 100;
  static const int _maxPages = 20;

  /// `body` (הערות ה-release) נשמר כי איתור הווקטורים קורא ממנו את ה-SHA-256
  /// שפורסם למניפסט (`SemanticVectorsReleaseLocator`).
  static Map<String, dynamic> _trimRelease(Map<String, dynamic> release) => {
    for (final key in const [
      'tag_name',
      'prerelease',
      'draft',
      'published_at',
      'body',
    ])
      key: release[key],
    'assets': [
      for (final asset in (release['assets'] as List?) ?? const [])
        if (asset is Map<String, dynamic> &&
            (asset['state'] == null ||
                asset['state'] == LibraryRelease.uploadedAssetState))
          {
            for (final key in const [
              'id',
              'name',
              'browser_download_url',
              'size',
              'updated_at',
              'digest',
              'state',
            ])
              key: asset[key],
          },
    ],
  };

  @override
  Future<DeltaManifest> fetchManifest(String url) async {
    final key = _assetKeys[url];
    final file = File(
      p.join(
        await _cacheDirectory(),
        'manifests',
        '${sha1.convert(utf8.encode(url))}.json',
      ),
    );
    if (key != null) {
      final cached = await _readJsonMap(file);
      if (cached != null && cached['key'] == key) {
        try {
          return DeltaManifest.fromJson(
            cached['manifest'] as Map<String, dynamic>,
          );
        } catch (_) {}
      }
    }
    final messages = LibraryUpdaterMessages.current;
    final response = await _http
        .get(
          Uri.parse(url),
          headers: {'Accept': 'application/json', 'User-Agent': userAgent},
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw LibraryHttpException.fromResponse(
        response,
        uri: Uri.parse(url),
        message: messages.manifestDownloadFailed(url, response.statusCode),
      );
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw FormatException(messages.manifestNotJsonObject(url));
    }
    final manifest = DeltaManifest.fromJson(decoded);
    if (key != null) await _writeJson(file, {'key': key, 'manifest': decoded});
    return manifest;
  }

  @override
  void dispose() {
    if (_ownsHttp) _http.close();
  }

  /// נכס בלי מזהה ובלי מועד עדכון אינו נשמר: אין דרך לדעת שלא הוחלף.
  static String? _keyOf(ReleaseAsset asset) {
    if (asset.id == null && asset.updatedAt == null) return null;
    return '${asset.id}|${asset.updatedAt}|${asset.size}|${asset.digest}';
  }

  static Future<Map<String, dynamic>?> _readJsonMap(File file) async {
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// כותב לקובץ זמני ומחליף, כדי שכיבוי באמצע לא ישאיר קובץ קטוע.
  static Future<void> _writeJson(File file, Map<String, dynamic> json) async {
    try {
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(json), flush: true);
      await temp.rename(file.path);
    } catch (_) {}
  }
}

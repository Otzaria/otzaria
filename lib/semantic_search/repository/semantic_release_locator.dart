import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:otzaria/core/local_source_client.dart';
import 'package:otzaria/library_update/services/cached_library_release_client.dart';
import 'package:otzaria/library_update/services/github_rate_limit.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';

/// מתי שרשרת deltas עדיפה על base: עד [maxSteps] צעדים, ובסך הורדה של עד
/// [maxBaseSizeRatio] מה-base. מעבר לזה — ה-base.
const kSemanticDeltaChainLimits = (maxSteps: 8, maxBaseSizeRatio: 0.5);

/// מאתר ב-SeforimLibrary את release הוקטורים של גרסת ספרייה.
///
/// ה-release נקרא בתחילית המשפחה ואחריה תג הספרייה, ואינו מסומן latest, ולכן
/// הוא נמצא לפי התג בלבד. GitHub שחסם מכסה זורק [GithubRateLimitException].
///
/// api.github.com מוגבל ל-60 בקשות לשעה לכל IP, ומאחורי NetFree משתמשים רבים
/// חולקים IP. לכן התג וה-releases נקראים קודם מרשימת ה-releases ששמר עדכון
/// הספרייה ([CachedLibraryReleaseClient.readCachedReleases]) — אותו מאגר. release
/// שאינו ברשימה נבדק בדף שלו ב-github.com (אינו נספר במכסה), וה-API נשאל רק
/// כשהדף קיים או כשהבדיקה לא הכריעה.
class SemanticVectorsReleaseLocator {
  static const String defaultApiBase =
      'https://api.github.com/repos/Otzaria/SeforimLibrary';
  static const String defaultWebBase =
      'https://github.com/Otzaria/SeforimLibrary';
  static const Duration _timeout = Duration(seconds: 15);

  static const int _pageSize = 100;

  /// כמה עמודי releases לסרוק בחיפוש תג הספרייה (100 בעמוד).
  static const int _maxPages = 3;

  static final RegExp _libraryTag = RegExp(r'^v(\d+)-');
  static final RegExp _deltaManifest = RegExp(
    r'-v(\d+)-v(\d+)\.manifest\.json$',
  );
  static final RegExp _sha256 = RegExp(r'\b[0-9a-f]{64}\b');

  final http.Client Function() _clientFactory;
  final String _apiBase;
  final String? _webBase;
  final Future<List<dynamic>?> Function()? _cachedReleases;

  /// בלי [webBase] ו-[cachedReleases] מפורשים, דף ה-release והרשימה השמורה
  /// משמשים רק מול המאגר האמיתי ([defaultApiBase]).
  SemanticVectorsReleaseLocator({
    http.Client Function()? clientFactory,
    String apiBase = defaultApiBase,
    String? webBase,
    Future<List<dynamic>?> Function()? cachedReleases,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _apiBase = apiBase,
       _webBase =
           webBase ?? (apiBase == defaultApiBase ? defaultWebBase : null),
       _cachedReleases =
           cachedReleases ??
           (apiBase == defaultApiBase
               ? CachedLibraryReleaseClient.readCachedReleases
               : null);

  /// ה-release של גרסת הספרייה [libraryVersion] מהמועמד הראשון ב-[candidates]
  /// שנמצא תקין, או `null` כשאף אחד לא פורסם. [libraryTag] חוסך את סריקת
  /// ה-releases כשהתג ידוע.
  ///
  /// כשל במועמד (רשת, release פגום, digest או chunking שאינם תואמים) עובר
  /// למועמד הבא. כשאף מועמד לא נמצא תקין נזרק הכשל האחרון: של המועמד הרחב
  /// ביותר, או של קודמו כשהרחב לא פורסם — אז release קיים ולא הושג.
  Future<SemanticVectorsRelease?> findForLibraryVersion(
    int libraryVersion, {
    String? libraryTag,
    required List<SemanticVectorsCandidate> candidates,
  }) async {
    final client = GithubRateLimitAwareClient(_clientFactory());
    try {
      final cached = isLocalSourceClient(client)
          ? null
          : await _readCachedReleases();
      final hint =
          libraryTag != null && versionOfTag(libraryTag) == libraryVersion
          ? libraryTag
          : null;
      final tag =
          hint ??
          libraryTagFor(cached ?? const [], libraryVersion) ??
          await _findLibraryTag(client, libraryVersion);
      if (tag == null) return null;
      (Object, StackTrace)? failure;
      for (final candidate in candidates) {
        try {
          final release = await _findCandidate(
            client,
            cached,
            candidate,
            tag,
            libraryVersion,
          );
          if (release != null) return release;
        } catch (error, stackTrace) {
          if (error is Error) rethrow;
          failure = (error, stackTrace);
        }
      }
      if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
      return null;
    } finally {
      client.close();
    }
  }

  /// ה-deltas מ-[installedVersion] אל [target] לפי סדר ההתקנה; `null` — ה-base
  /// עדיף. כשל רשת נזרק: base של כמה GB אינו תחליף לניסיון חוזר.
  Future<List<SemanticVectorsRelease>?> findDeltaChain({
    required SemanticVectorsRelease target,
    required int installedVersion,
  }) async {
    final prefix = target.family.deltaReleaseTagPrefix;
    if (prefix == null ||
        target.identityDigest.isEmpty ||
        installedVersion >= target.toLibraryVersion) {
      return null;
    }
    final maxBytes =
        target.downloadSize * kSemanticDeltaChainLimits.maxBaseSizeRatio;
    final client = GithubRateLimitAwareClient(_clientFactory());
    try {
      final cached = isLocalSourceClient(client)
          ? null
          : await _readCachedReleases();
      final chain = <SemanticVectorsRelease>[];
      final scanned = <dynamic>[...?cached];
      var scannedPages = 0;
      Future<String?> tagOf(int version) async {
        var tag = libraryTagFor(scanned, version);
        while (tag == null && scannedPages < _maxPages) {
          final list = await _releasesPage(client, ++scannedPages);
          if (list.isEmpty) return null;
          scanned.addAll(list);
          tag = libraryTagFor(list, version);
        }
        return tag;
      }

      String? tag = target.libraryTag;
      var to = target.toLibraryVersion;
      var bytes = 0;
      while (to > installedVersion) {
        if (tag == null || chain.length >= kSemanticDeltaChainLimits.maxSteps) {
          return null;
        }
        final delta = await _findDelta(
          client,
          cached,
          '$prefix$tag',
          tag,
          to,
          target,
        );
        if (delta == null || delta.fromLibraryVersion < installedVersion) {
          return null;
        }
        bytes += delta.downloadSize;
        if (bytes > maxBytes) return null;
        chain.insert(0, delta);
        to = delta.fromLibraryVersion;
        if (to > installedVersion) tag = await tagOf(to);
      }
      return chain;
    } on SemanticFailure catch (failure) {
      if (!const {
        SemanticFailureKind.releaseMalformed,
        SemanticFailureKind.unsupportedRelease,
        SemanticFailureKind.artifactNotPublished,
        SemanticFailureKind.releaseUnverified,
      }.contains(failure.kind)) {
        rethrow;
      }
      debugPrint('[SemanticSearch] delta chain unusable: $failure');
      return null;
    } on FormatException catch (error) {
      debugPrint('[SemanticSearch] delta chain unusable: $error');
      return null;
    } finally {
      client.close();
    }
  }

  /// ה-delta שב-[releaseTag] אל [to]; `null` כשלא פורסם או כשאינו של זהות [target].
  Future<SemanticVectorsRelease?> _findDelta(
    http.Client client,
    List<dynamic>? cached,
    String releaseTag,
    String tag,
    int to,
    SemanticVectorsRelease target,
  ) => _locateRelease(client, cached, releaseTag, (release) async {
    final delta = await _parseRelease(
      client,
      release,
      tag,
      releaseTag,
      to,
      target.family,
      kind: 'delta',
    );
    return delta.identityDigest == target.identityDigest &&
            delta.chunkingIdentity == target.chunkingIdentity
        ? delta
        : null;
  });

  /// ה-release של [candidate]; `null` כשלא פורסם.
  Future<SemanticVectorsRelease?> _findCandidate(
    http.Client client,
    List<dynamic>? cached,
    SemanticVectorsCandidate candidate,
    String tag,
    int libraryVersion,
  ) {
    final releaseTag = '${candidate.family.releaseTagPrefix}$tag';
    return _locateRelease(client, cached, releaseTag, (release) async {
      final parsed = await _parseRelease(
        client,
        release,
        tag,
        releaseTag,
        libraryVersion,
        candidate.family,
      );
      // מתכונת חלוקה זהה אינה מבטיחה שהווקטורים הופקו באותו מודל.
      if (parsed.modelFamilyId != candidate.modelFamilyId) {
        throw SemanticFailure(
          SemanticFailureKind.artifactIncompatible,
          '$releaseTag is model ${parsed.modelFamilyId}, '
              'expected ${candidate.modelFamilyId}',
          'model.family_id',
        );
      }
      if (parsed.chunkingIdentity != candidate.chunkingIdentity) {
        throw SemanticFailure(
          SemanticFailureKind.artifactIncompatible,
          '$releaseTag is chunking ${parsed.chunkingIdentity}, '
              'expected ${candidate.chunkingIdentity}',
          'model.chunking_identity',
        );
      }
      return parsed;
    });
  }

  /// ה-release [releaseTag] מפוענח ב-[parse]; `null` כשלא פורסם.
  ///
  /// קודם מהרשימה השמורה ([cached]). רשומה שם שאינה שלמה (למשל נשלפה באמצע
  /// העלאת הנכסים) או שנדחתה נשאלת שוב מה-API. release שאינו ברשימה נשאל מה-API
  /// רק כשדף ה-release ב-github.com לא ענה 404.
  Future<SemanticVectorsRelease?> _locateRelease(
    http.Client client,
    List<dynamic>? cached,
    String releaseTag,
    Future<SemanticVectorsRelease?> Function(Map<String, dynamic> release)
    parse,
  ) async {
    final hit = cached
        ?.whereType<Map<String, dynamic>>()
        .where((release) => release['tag_name'] == releaseTag)
        .firstOrNull;
    if (hit != null) {
      try {
        final parsed = await parse(hit);
        if (parsed != null) return parsed;
      } catch (error) {
        if (error is Error) rethrow;
        debugPrint('[SemanticSearch] cached $releaseTag unusable: $error');
      }
    } else if (!await _mayBePublished(client, releaseTag)) {
      return null;
    }
    final release = await _getJson(
      client,
      '$_apiBase/releases/tags/${Uri.encodeComponent(releaseTag)}',
    );
    if (release == null) return null;
    if (release is! Map<String, dynamic>) {
      throw const SemanticFailure(
        SemanticFailureKind.releaseMalformed,
        'release JSON is not an object',
      );
    }
    return parse(release);
  }

  /// `false` רק כשדף ה-release ב-github.com ענה 404 עם חתימת GitHub: דף חסימה
  /// של סינון, כשל רשת או כל תשובה אחרת אינם מכריעים, וה-API נשאל כמו קודם.
  Future<bool> _mayBePublished(http.Client client, String releaseTag) async {
    final webBase = _webBase;
    if (webBase == null || isLocalSourceClient(client)) return true;
    try {
      final request = http.Request(
        'HEAD',
        Uri.parse('$webBase/releases/tag/${Uri.encodeComponent(releaseTag)}'),
      )..followRedirects = false;
      request.headers['User-Agent'] = 'otzaria';
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
      return response.statusCode != 404 ||
          !response.headers.containsKey('x-github-request-id');
    } catch (_) {
      return true;
    }
  }

  Future<List<dynamic>?> _readCachedReleases() async {
    try {
      return await _cachedReleases?.call();
    } catch (_) {
      return null;
    }
  }

  /// תג release וקטורים של [libraryVersion] בתחילית שאינה ב-[knownPrefixes],
  /// או `null`: מקור שהוכן לקטלוג מודלים אחר.
  Future<String?> findUnrecognizedVectorsTag(
    int libraryVersion,
    Iterable<String> knownPrefixes,
  ) async {
    final client = GithubRateLimitAwareClient(_clientFactory());
    try {
      final releases = <dynamic>[];
      for (var page = 1; page <= _maxPages; page++) {
        final list = await _releasesPage(client, page);
        releases.addAll(list);
        if (list.length < _pageSize) break;
      }
      final libraryTag = libraryTagFor(releases, libraryVersion);
      if (libraryTag == null) return null;
      for (final release in releases) {
        final tag = release is Map<String, dynamic>
            ? release['tag_name']
            : null;
        if (tag is String &&
            tag.startsWith('vectors-') &&
            tag.endsWith('-$libraryTag') &&
            !knownPrefixes.any(tag.startsWith)) {
          return tag;
        }
      }
      return null;
    } finally {
      client.close();
    }
  }

  /// גרסת הספרייה של תג כמו `v30-20260930165019`, או `null`.
  static int? versionOfTag(String tag) =>
      int.tryParse(_libraryTag.firstMatch(tag)?.group(1) ?? '');

  /// תג הספרייה של [version] מתוך רשימת releases (החדש ראשון), או `null`.
  static String? libraryTagFor(List<dynamic> releases, int version) {
    for (final release in releases) {
      if (release is! Map<String, dynamic>) continue;
      final tag = release['tag_name'];
      if (tag is! String) continue;
      final match = _libraryTag.firstMatch(tag);
      if (match != null && int.parse(match.group(1)!) == version) return tag;
    }
    return null;
  }

  /// ה-SHA-256 של המניפסט מהערות ה-release: הערך שאחרי שם המניפסט, או הערך
  /// היחיד בהערות; `null` כשאין, או כשיש כמה בלי שם שמכריע ביניהם.
  static String? parsePublishedManifestSha256(String? body, String manifest) {
    if (body == null) return null;
    final text = body.toLowerCase();
    final at = text.indexOf(manifest.toLowerCase());
    if (at >= 0) {
      final after = _sha256.firstMatch(text.substring(at + manifest.length));
      if (after != null) return after.group(0);
    }
    final all = _sha256.allMatches(text).map((m) => m.group(0)).toSet();
    return all.length == 1 ? all.single : null;
  }

  /// עמוד [page] של releases, החדש ראשון; ריק כשאין עוד.
  Future<List<dynamic>> _releasesPage(http.Client client, int page) async {
    final list = await _getJson(
      client,
      '$_apiBase/releases?per_page=$_pageSize&page=$page',
    );
    return list is List ? list : const [];
  }

  Future<String?> _findLibraryTag(http.Client client, int version) async {
    for (var page = 1; page <= _maxPages; page++) {
      final list = await _releasesPage(client, page);
      if (list.isEmpty) return null;
      final tag = libraryTagFor(list, version);
      if (tag != null) return tag;
    }
    return null;
  }

  Future<SemanticVectorsRelease> _parseRelease(
    http.Client client,
    Map<String, dynamic> release,
    String libraryTag,
    String releaseTag,
    int libraryVersion,
    SemanticVectorsFamily family, {
    String kind = 'base',
  }) async {
    final releaseAssets = release['assets'];
    if (releaseAssets is! List) throw _malformed('release assets');
    final assets = <String, Map<String, dynamic>>{
      for (final asset in releaseAssets)
        if (asset is Map<String, dynamic> && asset['name'] is String)
          asset['name'] as String: asset,
    };
    final manifestAsset = _pickManifestAsset(assets, kind);
    if (manifestAsset == null) throw _malformed('manifest asset missing');
    final manifestName = manifestAsset['name'] as String;

    final manifestBytes = await _getBytes(
      client,
      _string(manifestAsset['browser_download_url'], 'manifest download URL'),
    );
    final published = _publishedManifestSha256(
      release,
      manifestAsset,
      manifestName,
      manifestBytes,
    );

    final manifestJson = utf8.decode(manifestBytes);
    final Object? manifest;
    try {
      manifest = jsonDecode(manifestJson);
    } on FormatException catch (error) {
      throw _malformed('manifest is not JSON: ${error.message}');
    }
    if (manifest is! Map<String, dynamic>) throw _malformed('manifest shape');
    final files = manifest['files'];
    if (files is! List || files.isEmpty) throw _malformed('manifest files');
    final manifestKind = manifest['kind'];
    if (manifestKind != kind) {
      throw SemanticFailure(
        SemanticFailureKind.unsupportedRelease,
        '$releaseTag holds a $manifestKind manifest, expected $kind',
      );
    }
    final toVersion = _int(manifest['toLibraryVersion'], 'toLibraryVersion');
    final fromVersion = switch (manifest['fromLibraryVersion']) {
      final int version => version,
      _ when kind == 'base' => 0,
      _ => throw _malformed('fromLibraryVersion missing'),
    };
    if (kind == 'delta') {
      final named = _deltaManifest.firstMatch(manifestName)!;
      if (fromVersion >= toVersion ||
          int.parse(named.group(1)!) != fromVersion ||
          int.parse(named.group(2)!) != toVersion) {
        throw _malformed('$manifestName holds v$fromVersion-v$toVersion');
      }
    }
    if (toVersion != libraryVersion ||
        manifest['libraryReleaseTag'] != libraryTag) {
      throw _malformed(
        'manifest is for ${manifest['libraryReleaseTag']} (v$toVersion), '
        'requested $libraryTag (v$libraryVersion)',
      );
    }

    final segment = manifest['segment'];
    if (segment is! Map<String, dynamic>) throw _malformed('manifest segment');
    final identity = SemanticVectorsRelease.identityOf(
      manifest,
      rawJson: manifestJson,
    );
    return SemanticVectorsRelease(
      libraryTag: libraryTag,
      releaseTag: releaseTag,
      toLibraryVersion: toVersion,
      kind: kind,
      fromLibraryVersion: fromVersion,
      manifestJson: manifestJson,
      publishedManifestSha256: published,
      files: [
        for (final entry in files) _file(entry, assets),
      ],
      segmentUncompressedSize: _int(segment['size'], 'segment.size'),
      identityDigest: identity.identityDigest,
      modelFamilyId: identity.modelFamilyId,
      chunkingIdentity: identity.chunkingIdentity,
      family: family,
    );
  }

  /// מניפסט הווקטורים שבנכסי הגרסה: מניפסט delta, או מניפסט הבסיס (ואם אין,
  /// המניפסט הראשון).
  static Map<String, dynamic>? _pickManifestAsset(
    Map<String, Map<String, dynamic>> assets,
    String kind,
  ) {
    final manifests = assets.values.where((asset) {
      final name = asset['name'] as String;
      return name.startsWith('otzaria-vectors-') &&
          name.endsWith('.manifest.json');
    });
    return kind == 'delta'
        ? manifests
              .where((a) => _deltaManifest.hasMatch(a['name'] as String))
              .firstOrNull
        : manifests
                  .where(
                    (a) =>
                        (a['name'] as String).endsWith('-base.manifest.json'),
                  )
                  .firstOrNull ??
              manifests.firstOrNull;
  }

  /// ה-SHA-256 שפורסם למניפסט, אחרי שווידא שכל digest שפורסם תואם לבייטים.
  static String _publishedManifestSha256(
    Map<String, dynamic> release,
    Map<String, dynamic> manifestAsset,
    String manifestName,
    List<int> manifestBytes,
  ) {
    final manifestSha = sha256.convert(manifestBytes).toString();
    final assetDigest = _assetSha256(manifestAsset);
    final body = release['body'];
    if (body != null && body is! String) throw _malformed('release body');
    final notesDigest = parsePublishedManifestSha256(
      body as String?,
      manifestName,
    );
    // בלי digest שפורסם מחוץ למניפסט אין הבדל בין הרשמי לבין מה שנבנה מחדש.
    final published = notesDigest ?? assetDigest;
    if (published == null) {
      throw SemanticFailure(
        SemanticFailureKind.releaseUnverified,
        'no published SHA-256 for $manifestName',
      );
    }
    for (final expected in [assetDigest, notesDigest]) {
      if (expected != null && expected != manifestSha) {
        throw SemanticFailure(
          SemanticFailureKind.artifactNotPublished,
          'manifest $manifestName is $manifestSha, published $expected',
        );
      }
    }
    return published;
  }

  static SemanticVectorsFile _file(
    Object? entry,
    Map<String, Map<String, dynamic>> assets,
  ) {
    if (entry is! Map<String, dynamic>) throw _malformed('file entry');
    final name = entry['file'];
    final sha = entry['sha256'];
    if (name is! String || sha is! String) throw _malformed('file entry');
    // השם נכנס לנתיב בתיקיית ההורדות, ומראה יכולה לשלוט בו.
    if (!_isPlainFileName(name)) throw _malformed('file name $name');
    final asset = assets[name];
    if (asset == null) throw _malformed('asset $name missing from release');
    return SemanticVectorsFile(
      name: name,
      downloadUrl: _string(asset['browser_download_url'], '$name download URL'),
      size: _int(entry['size'], '$name.size'),
      sha256: sha.toLowerCase(),
      assetId: asset['id']?.toString() ?? '',
    );
  }

  static bool _isPlainFileName(String name) =>
      name.isNotEmpty &&
      name == name.trim() &&
      !name.endsWith('.') &&
      !name.contains(RegExp(r'[/\\:\x00]'));

  static String? _assetSha256(Map<String, dynamic> asset) =>
      switch (asset['digest']) {
        final String digest when digest.toLowerCase().startsWith('sha256:') =>
          digest.substring('sha256:'.length).toLowerCase(),
        _ => null,
      };

  static String _string(Object? value, String field) {
    if (value is String) return value;
    throw _malformed('$field missing');
  }

  static int _int(Object? value, String field) {
    if (value is int) return value;
    throw _malformed('$field missing');
  }

  static SemanticFailure _malformed(String detail) =>
      SemanticFailure(SemanticFailureKind.releaseMalformed, detail);

  /// JSON מ-GitHub API; `null` על 404.
  static Future<Object?> _getJson(http.Client client, String url) async {
    final response = await client
        .get(
          Uri.parse(url),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'otzaria',
          },
        )
        .timeout(callerTimeout(client, _timeout));
    if (response.statusCode == 404) return null;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'GitHub API returned ${response.statusCode}',
        Uri.parse(url),
      );
    }
    return jsonDecode(response.body);
  }

  static Future<List<int>> _getBytes(http.Client client, String url) async {
    final response = await client
        .get(Uri.parse(url), headers: const {'User-Agent': 'otzaria'})
        .timeout(callerTimeout(client, _timeout));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'manifest download returned ${response.statusCode}',
        Uri.parse(url),
      );
    }
    return response.bodyBytes;
  }
}

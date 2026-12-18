import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/library_update/services/cached_library_release_client.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';
import 'package:otzaria/semantic_search/repository/semantic_release_locator.dart';

/// איתור הווקטורים חולק את רשימת ה-releases של עדכון הספרייה (אותו מאגר,
/// SeforimLibrary), ולכן בדיקה חוזרת אינה פונה ל-api.github.com. release שאינו
/// ברשימה נבדק בדף שלו ב-github.com, שאינו נספר במכסת ה-API.

const _api = 'https://api.github.test/repos/Otzaria/SeforimLibrary';
const _web = 'https://github.test/Otzaria/SeforimLibrary';
const _libraryTag = 'v30-20260930165019';
const _vectorsTag = 'vectors-qa491-$_libraryTag';
const _manifestName = 'otzaria-vectors-0c3f95be-v30-base.manifest.json';
const _segmentName = 'otzaria-vectors-0c3f95be-v30-base.oxv.zst';
const _manifestUrl = 'https://github.test/download/$_manifestName';
const _segmentUrl = 'https://github.test/download/$_segmentName';
const _chunking = 2685558872390372738;
const _modelFamilyId = 'otzaria/Meivin-Embed-QA491-native256';
const _candidates = [
  (
    family: SemanticVectorsFamily.anchor,
    modelFamilyId: _modelFamilyId,
    chunkingIdentity: _chunking,
  ),
];

final _manifest = jsonEncode({
  'kind': 'base',
  'identity': {
    'model': {'family_id': _modelFamilyId, 'chunking_identity': _chunking},
  },
  'identityDigest': '$_chunking'.padLeft(64, '0'),
  'fromLibraryVersion': 0,
  'toLibraryVersion': 30,
  'libraryReleaseTag': _libraryTag,
  'segment': {'sha256': 'cd' * 32, 'size': 1779752972},
  'files': [
    {'file': _segmentName, 'sha256': 'ab' * 32, 'size': 1642517351},
  ],
});

final _manifestDigest = 'sha256:${sha256.convert(utf8.encode(_manifest))}';

/// ה-release של הווקטורים כפי שרשימת ה-releases של עדכון הספרייה שומרת אותו
/// (בלי הערות ה-release: ה-digest של הנכס הוא המפורסם).
Map<String, dynamic> _vectorsRelease({bool withSegment = true}) => {
  'tag_name': _vectorsTag,
  'prerelease': false,
  'draft': false,
  'published_at': '2026-09-30T18:00:00Z',
  'assets': [
    {
      'id': 7,
      'name': _manifestName,
      'browser_download_url': _manifestUrl,
      'size': _manifest.length,
      'updated_at': '2026-09-30T18:00:00Z',
      'digest': _manifestDigest,
      'state': 'uploaded',
    },
    if (withSegment)
      {
        'id': 8,
        'name': _segmentName,
        'browser_download_url': _segmentUrl,
        'size': 1642517351,
        'updated_at': '2026-09-30T18:00:00Z',
        'digest': 'sha256:${'ab' * 32}',
        'state': 'uploaded',
      },
  ],
};

Map<String, dynamic> _libraryRelease(String tag) => {
  'tag_name': tag,
  'prerelease': false,
  'draft': false,
  'published_at': '2026-09-30T16:50:19Z',
  'assets': <Object>[],
};

class _GitHub {
  final List<String> requested = [];
  String? cachedManifest;

  /// האם release הווקטורים קיים ב-GitHub (ב-API ובדף שלו).
  bool vectorsPublished = true;

  /// סטטוס דף ה-release ב-github.com; `null` = לפי [vectorsPublished].
  int? pageStatus;

  /// האם תשובת דף ה-release נושאת את חתימת GitHub.
  bool pageSigned = true;

  /// קבצים להורדה מעבר למניפסט ה-base: כתובת — תוכן.
  final Map<String, String> downloads = {};

  int get apiRequests =>
      requested.where((r) => r.contains('api.github.test')).length;

  MockClient client() => MockClient((request) async {
    final url = request.url.toString();
    requested.add('${request.method} $url');
    if (url == '$_api/releases?per_page=100&page=1') {
      return http.Response(
        jsonEncode([
          if (vectorsPublished) _vectorsRelease(),
          _libraryRelease(_libraryTag),
        ]),
        200,
      );
    }
    if (url.startsWith('$_api/releases?')) return http.Response('[]', 200);
    if (url == '$_api/releases/tags/$_vectorsTag') {
      if (!vectorsPublished) return http.Response('{}', 404);
      return http.Response(jsonEncode(_vectorsRelease()), 200);
    }
    if (url == '$_web/releases/tag/$_vectorsTag') {
      expect(request.method, 'HEAD');
      return http.Response(
        '',
        pageStatus ?? (vectorsPublished ? 200 : 404),
        headers: pageSigned ? {'x-github-request-id': 'A1:B2'} : {},
      );
    }
    if (url.startsWith('$_web/releases/tag/')) {
      return http.Response(
        '',
        404,
        headers: {'x-github-request-id': 'A1:B3'},
      );
    }
    if (url == _manifestUrl) return http.Response(_manifest, 200);
    if (downloads[url] case final body?) return http.Response(body, 200);
    if (url == '$_manifestUrl?cached' && cachedManifest != null) {
      return http.Response(cachedManifest!, 200);
    }
    return http.Response('not found', 404);
  });

  SemanticVectorsReleaseLocator locator(List<dynamic>? cached) =>
      SemanticVectorsReleaseLocator(
        clientFactory: client,
        apiBase: _api,
        webBase: _web,
        cachedReleases: () async => cached,
      );
}

void main() {
  test(
    'בדיקה חוזרת: התג וה-release מהרשימה השמורה, 0 בקשות api.github.com',
    () async {
      final github = _GitHub();

      final release = await github
          .locator([_vectorsRelease(), _libraryRelease(_libraryTag)])
          .findForLibraryVersion(30, candidates: _candidates);

      expect(release, isNotNull);
      expect(release!.releaseTag, _vectorsTag);
      expect(release.libraryTag, _libraryTag);
      expect(release.files.single.downloadUrl, _segmentUrl);
      expect(release.publishedManifestSha256, _manifestDigest.substring(7));
      expect(github.apiRequests, 0);
      expect(github.requested, ['GET $_manifestUrl']);
    },
  );

  test('בלי הרשימה השמורה — ה-API כמו קודם (סריקה ו-release לפי תג)', () async {
    final github = _GitHub();

    final release = await github
        .locator(null)
        .findForLibraryVersion(30, candidates: _candidates);

    expect(release!.releaseTag, _vectorsTag);
    expect(github.requested, [
      'GET $_api/releases?per_page=100&page=1',
      'HEAD $_web/releases/tag/$_vectorsTag',
      'GET $_api/releases/tags/$_vectorsTag',
      'GET $_manifestUrl',
    ]);
  });

  test(
    'וקטורים שעוד לא פורסמו: דף ה-release ענה 404 — null, 0 בקשות API',
    () async {
      final github = _GitHub()..vectorsPublished = false;

      final release = await github
          .locator([_libraryRelease(_libraryTag)])
          .findForLibraryVersion(30, candidates: _candidates);

      expect(release, isNull);
      expect(github.apiRequests, 0);
      expect(github.requested, ['HEAD $_web/releases/tag/$_vectorsTag']);
    },
  );

  test(
    'וקטורים שפורסמו אחרי שהרשימה נשמרה: דף קיים — release אחד מה-API',
    () async {
      final github = _GitHub();

      final release = await github
          .locator([_libraryRelease(_libraryTag)])
          .findForLibraryVersion(30, candidates: _candidates);

      expect(release!.releaseTag, _vectorsTag);
      expect(github.requested, [
        'HEAD $_web/releases/tag/$_vectorsTag',
        'GET $_api/releases/tags/$_vectorsTag',
        'GET $_manifestUrl',
      ]);
    },
  );

  for (final (name, status, signed) in [
    ('404 בלי חתימת GitHub (דף חסימה)', 404, false),
    ('403 (סינון)', 403, true),
    ('500', 500, true),
  ]) {
    test('דף release שאינו מכריע ($name) — ה-API נשאל כמו קודם', () async {
      final github = _GitHub()
        ..pageStatus = status
        ..pageSigned = signed;

      final release = await github
          .locator([_libraryRelease(_libraryTag)])
          .findForLibraryVersion(30, candidates: _candidates);

      expect(release!.releaseTag, _vectorsTag);
      expect(
        github.requested,
        contains('GET $_api/releases/tags/$_vectorsTag'),
      );
    });
  }

  test(
    'רשומה חלקית ברשימה (נשלפה באמצע העלאת הנכסים) — נשאלת שוב מה-API',
    () async {
      final github = _GitHub();

      final release = await github
          .locator([
            _vectorsRelease(withSegment: false),
            _libraryRelease(_libraryTag),
          ])
          .findForLibraryVersion(30, candidates: _candidates);

      expect(release!.files.single.downloadUrl, _segmentUrl);
      expect(
        github.requested,
        contains('GET $_api/releases/tags/$_vectorsTag'),
      );
    },
  );

  test(
    'שרשרת deltas: תגי הספרייה מהרשימה השמורה, בלי סריקת releases',
    () async {
      const v31Tag = 'v31-20261001000000';
      const deltaManifestName =
          'otzaria-vectors-5d1e7a20-v30-v31.manifest.json';
      const deltaManifestUrl =
          'https://github.test/download/$deltaManifestName';
      final deltaManifest = jsonEncode({
        'kind': 'delta',
        'identity': {
          'model': {'chunking_identity': 1},
        },
        'identityDigest': 'ee' * 32,
        'fromLibraryVersion': 30,
        'toLibraryVersion': 31,
        'libraryReleaseTag': v31Tag,
        'segment': {'sha256': 'cd' * 32, 'size': 200},
        'files': [
          {'file': 'v30-v31.oxv.zst', 'sha256': 'ef' * 32, 'size': 100},
        ],
      });
      final github = _GitHub()..downloads[deltaManifestUrl] = deltaManifest;
      final target = SemanticVectorsRelease(
        libraryTag: v31Tag,
        releaseTag: 'vectors-qa491-windows-$v31Tag',
        toLibraryVersion: 31,
        kind: 'base',
        manifestJson: '{}',
        publishedManifestSha256: 'aa' * 32,
        files: const [
          SemanticVectorsFile(
            name: 'base',
            downloadUrl: 'https://github.test/download/base',
            size: 1000,
            sha256: 'ab',
            assetId: '1',
          ),
        ],
        segmentUncompressedSize: 1200,
        identityDigest: 'ee' * 32,
        chunkingIdentity: 1,
        family: SemanticVectorsFamily.windows,
      );

      final chain = await github
          .locator([
            {
              'tag_name': 'vectors-qa491-windows-delta-$v31Tag',
              'assets': [
                {
                  'id': 9,
                  'name': deltaManifestName,
                  'browser_download_url': deltaManifestUrl,
                  'digest':
                      'sha256:${sha256.convert(utf8.encode(deltaManifest))}',
                },
                {
                  'id': 10,
                  'name': 'v30-v31.oxv.zst',
                  'browser_download_url': 'https://github.test/download/d',
                },
              ],
            },
            _libraryRelease(v31Tag),
            _libraryRelease(_libraryTag),
          ])
          .findDeltaChain(target: target, installedVersion: 29);

      // ה-delta אל v31 נמצא ברשימה; תג v30 נלקח ממנה, וה-delta אל v30 לא
      // פורסם (404 בדף שלו) — ה-base, בלי שום בקשת API.
      expect(chain, isNull);
      expect(github.apiRequests, 0);
      expect(github.requested, [
        'GET $deltaManifestUrl',
        'HEAD $_web/releases/tag/vectors-qa491-windows-delta-$_libraryTag',
      ]);
    },
  );

  test('משפחת מודל שאינה מתאימה במטמון נבדקת שוב מול ה-API', () async {
    final github = _GitHub()
      ..cachedManifest = _manifest.replaceFirst(_modelFamilyId, 'old-model');
    final cached = _vectorsRelease();
    final asset = (cached['assets'] as List).first as Map<String, dynamic>;
    asset['browser_download_url'] = '$_manifestUrl?cached';
    asset['digest'] =
        'sha256:${sha256.convert(utf8.encode(github.cachedManifest!))}';

    final release = await github
        .locator([cached, _libraryRelease(_libraryTag)])
        .findForLibraryVersion(30, candidates: _candidates);

    expect(release?.modelFamilyId, _modelFamilyId);
    expect(github.requested, contains('GET $_api/releases/tags/$_vectorsTag'));
  });

  test('נכס שהעלאתו טרם הסתיימה נבדק מחדש מול ה-API', () async {
    final dir = await Directory.systemTemp.createTemp('release_cache');
    addTearDown(() => dir.delete(recursive: true));
    final uploading = _vectorsRelease();
    ((uploading['assets'] as List).last as Map)['state'] = 'starting';
    final listing = MockClient(
      (request) async => request.method == 'HEAD'
          ? http.Response('', 404)
          : http.Response(
              jsonEncode([uploading, _libraryRelease(_libraryTag)]),
              200,
            ),
    );
    await CachedLibraryReleaseClient(
      httpClient: listing,
      cacheDirectory: () async => dir.path,
    ).fetchReleases();
    final cached = await CachedLibraryReleaseClient.readCachedReleases(
      cacheDirectory: () async => dir.path,
    );
    final github = _GitHub();
    final release = await github
        .locator(cached)
        .findForLibraryVersion(
          30,
          candidates: _candidates,
        );
    expect(release?.modelFamilyId, _modelFamilyId);
    expect(github.requested, contains('GET $_api/releases/tags/$_vectorsTag'));
  });

  test('גוף תשובה תקוע בדף ה-release מפנה ל-API', () {
    fakeAsync((time) {
      final body = StreamController<List<int>>();
      final requested = <String>[];
      final client = MockClient.streaming((request, _) async {
        requested.add(request.method);
        return request.method == 'HEAD'
            ? http.StreamedResponse(body.stream, 502)
            : http.StreamedResponse(const Stream.empty(), 404);
      });
      final locator = SemanticVectorsReleaseLocator(
        clientFactory: () => client,
        apiBase: _api,
        webBase: _web,
      );
      unawaited(
        locator.findForLibraryVersion(
          30,
          libraryTag: _libraryTag,
          candidates: _candidates,
        ),
      );

      time.elapse(const Duration(seconds: 15));
      expect(requested, ['HEAD', 'GET']);
      unawaited(body.close());
      time.flushMicrotasks();
    });
  });

  test(
    'הערות release עם digest אחר: גם מהרשימה השמורה — artifactNotPublished כמו ב-API',
    () async {
      final dir = await Directory.systemTemp.createTemp('release_cache');
      addTearDown(() => dir.delete(recursive: true));
      final other = 'ef' * 32;
      final withNotes = {..._vectorsRelease(), 'body': '$_manifestName $other'};
      final github = MockClient((request) async {
        final url = request.url.toString();
        if (url.startsWith('https://api.github.com/') &&
            url.contains('/releases?')) {
          return http.Response(
            jsonEncode([withNotes, _libraryRelease(_libraryTag)]),
            200,
          );
        }
        if (url == '$_api/releases/tags/$_vectorsTag') {
          return http.Response(jsonEncode(withNotes), 200);
        }
        if (url == _manifestUrl) return http.Response(_manifest, 200);
        return http.Response('', 404);
      });
      await CachedLibraryReleaseClient(
        httpClient: github,
        cacheDirectory: () async => dir.path,
      ).fetchReleases();

      final locator = SemanticVectorsReleaseLocator(
        clientFactory: () => github,
        apiBase: _api,
        webBase: _web,
        cachedReleases: () => CachedLibraryReleaseClient.readCachedReleases(
          cacheDirectory: () async => dir.path,
        ),
      );

      await expectLater(
        locator.findForLibraryVersion(30, candidates: _candidates),
        throwsA(
          isA<SemanticFailure>().having(
            (f) => f.kind,
            'kind',
            SemanticFailureKind.artifactNotPublished,
          ),
        ),
      );
    },
  );

  test('תיקון SHA בהערות הפרסום מכריע אחרי תפוגת המטמון', () async {
    final dir = await Directory.systemTemp.createTemp('release_cache');
    addTearDown(() => dir.delete(recursive: true));
    final github = _GitHub();
    final client = MockClient((request) async {
      if (request.url.toString() == '$_api/releases/tags/$_vectorsTag') {
        return http.Response(
          jsonEncode({
            ..._vectorsRelease(),
            'body': '$_manifestName ${'ef' * 32}',
          }),
          200,
        );
      }
      return github.client().get(request.url);
    });
    await File('${dir.path}/releases.json').writeAsString(
      jsonEncode({
        'fetchedAt': DateTime.now()
            .subtract(const Duration(hours: 25))
            .toIso8601String(),
        'releases': [_vectorsRelease(), _libraryRelease(_libraryTag)],
      }),
    );
    final locator = SemanticVectorsReleaseLocator(
      clientFactory: () => client,
      apiBase: _api,
      cachedReleases: () => CachedLibraryReleaseClient.readCachedReleases(
        cacheDirectory: () async => dir.path,
      ),
    );

    await expectLater(
      locator.findForLibraryVersion(30, candidates: _candidates),
      throwsA(
        isA<SemanticFailure>().having(
          (failure) => failure.kind,
          'kind',
          SemanticFailureKind.artifactNotPublished,
        ),
      ),
    );
  });

  test('readCachedReleases קורא את הרשימה שעדכון הספרייה שמר', () async {
    final dir = await Directory.systemTemp.createTemp('release_cache');
    addTearDown(() => dir.delete(recursive: true));
    expect(
      await CachedLibraryReleaseClient.readCachedReleases(
        cacheDirectory: () async => dir.path,
      ),
      isNull,
    );
    await File('${dir.path}/releases.json').writeAsString(
      jsonEncode({
        'fetchedAt': DateTime.now().toIso8601String(),
        'releases': [_vectorsRelease(), _libraryRelease(_libraryTag)],
      }),
    );

    final cached = await CachedLibraryReleaseClient.readCachedReleases(
      cacheDirectory: () async => dir.path,
    );

    expect(
      SemanticVectorsReleaseLocator.libraryTagFor(cached!, 30),
      _libraryTag,
    );
    expect((cached.first as Map)['tag_name'], _vectorsTag);
  });

  test('readCachedReleases מתעלם ממטמון שתאריך השליפה שלו בעתיד', () async {
    final dir = await Directory.systemTemp.createTemp('release_cache');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/releases.json').writeAsString(
      jsonEncode({
        'fetchedAt': DateTime.now()
            .add(const Duration(hours: 1))
            .toIso8601String(),
        'releases': [_vectorsRelease(), _libraryRelease(_libraryTag)],
      }),
    );

    expect(
      await CachedLibraryReleaseClient.readCachedReleases(
        cacheDirectory: () async => dir.path,
      ),
      isNull,
    );
  });
}

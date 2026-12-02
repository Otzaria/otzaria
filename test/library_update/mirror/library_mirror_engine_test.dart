import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/library_update/repository/library_update_plans.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

const _manifestUrl =
    'https://github.com/Otzaria/SeforimLibrary/releases/download/v2/'
    'patch-v1-v2.db.zst.manifest.json';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('mirror_engine'));
  tearDown(() => root.deleteSync(recursive: true));

  test('מנוע העדכון האמיתי קורא releases ו-manifest מהמראה', () async {
    final manifest = {
      'fromVersion': 1,
      'toVersion': 2,
      'fromSchemaVersion': 5,
      'toSchemaVersion': 5,
      'patchFormatVersion': 1,
      'fromContentHash': 'aaa',
      'toContentHash': 'bbb',
      'patchFiles': [
        {
          'file': 'patch-v1-v2.db.zst',
          'compression': 'zstd',
          'sha256': 'c' * 64,
          'size': 10,
          'uncompressedSha256': 'd' * 64,
          'uncompressedSize': 20,
        },
      ],
    };
    final manifestText = jsonEncode(manifest);
    final releases = [
      {
        'tag_name': 'v2',
        'draft': false,
        'prerelease': false,
        'published_at': '2026-01-02T00:00:00Z',
        'assets': [
          {
            'name': 'patch-v1-v2.db.zst.manifest.json',
            'browser_download_url': _manifestUrl,
            'size': utf8.encode(manifestText).length,
            'state': 'uploaded',
          },
        ],
      },
      {
        'tag_name': 'v1',
        'draft': false,
        'prerelease': true,
        'published_at': '2026-01-01T00:00:00Z',
        'assets': <Object?>[],
      },
    ];
    File(p.join(root.path, 'releases.json')).writeAsStringSync(
      jsonEncode(releases),
    );
    File(p.join(root.path, 'm.json')).writeAsStringSync(manifestText);

    final mirror = LibraryMirror.parse(root.path, {
      'formatVersion': 1,
      'repositories': {
        'Otzaria/SeforimLibrary': {'releases': 'releases.json'},
      },
      'files': {
        _manifestUrl: {
          'path': 'm.json',
          'size': utf8.encode(manifestText).length,
        },
      },
    });
    final client = GithubLibraryReleaseClient(
      httpClient: LibraryMirrorHttpClient(mirror),
    );

    final fetched = await client.fetchReleases();
    expect(fetched.map((r) => r.tag), ['v2', 'v1']);
    expect(fetched[1].isPrerelease, isTrue);
    final asset = fetched.first.assets.single;
    expect(asset.isDeltaManifest, isTrue);
    expect(asset.downloadUrl, _manifestUrl);

    final fetchedManifest = await client.fetchManifest(asset.downloadUrl);
    expect(fetchedManifest.fromVersion, 1);
    expect(fetchedManifest.toVersion, 2);
    expect(fetchedManifest.patchFiles.single.file, 'patch-v1-v2.db.zst');
  });

  group('תכנון מהמראה', () {
    const base = 'https://github.com/Otzaria/SeforimLibrary/releases/download';
    const fullUrl = '$base/v2/seforim.db.zst';
    const manifestUrl = '$base/v3/patch-v2-v3.db.zst.manifest.json';
    const patchUrl = '$base/v3/patch-v2-v3.db.zst';
    const local = LocalDbVersion(
      dbVersion: 1,
      schemaVersion: 5,
      hasVersionMeta: true,
    );

    // מראה כמו שהמייצא משאיר: מסד מלא ישן (v2) ו-patch ממנו לגרסה האחרונה.
    GithubLibraryReleaseClient olderFullDbMirror() {
      final manifestText = jsonEncode({
        'fromVersion': 2,
        'toVersion': 3,
        'fromSchemaVersion': 5,
        'toSchemaVersion': 5,
        'patchFormatVersion': 1,
        'fromContentHash': 'bbb',
        'toContentHash': 'ccc',
        'patchFiles': [
          {
            'file': 'patch-v2-v3.db.zst',
            'compression': 'zstd',
            'sha256': 'c' * 64,
            'size': 10,
            'uncompressedSha256': 'd' * 64,
            'uncompressedSize': 20,
          },
        ],
      });
      final manifestSize = utf8.encode(manifestText).length;
      Map<String, Object?> asset(String url, int size) => {
        'name': url.split('/').last,
        'browser_download_url': url,
        'size': size,
        'state': 'uploaded',
      };
      File(p.join(root.path, 'releases.json')).writeAsStringSync(
        jsonEncode([
          {
            'tag_name': 'v3',
            'draft': false,
            'prerelease': false,
            'assets': [asset(manifestUrl, manifestSize), asset(patchUrl, 10)],
          },
          {
            'tag_name': 'v2',
            'draft': false,
            'prerelease': false,
            'assets': [asset(fullUrl, 1000)],
          },
        ]),
      );
      File(p.join(root.path, 'm.json')).writeAsStringSync(manifestText);
      final mirror = LibraryMirror.parse(root.path, {
        'formatVersion': 1,
        'repositories': {
          'Otzaria/SeforimLibrary': {'releases': 'releases.json'},
        },
        'files': {
          manifestUrl: {'path': 'm.json', 'size': manifestSize},
        },
      });
      return GithubLibraryReleaseClient(
        httpClient: LibraryMirrorHttpClient(mirror),
      );
    }

    test('מסד מלא ישן מושלם ב-patches שאחריו', () async {
      final plan = await MirrorLibraryUpdatePlans(
        OfflineLibraryUpdateDiscovery(
          client: olderFullDbMirror(),
          supportedDbSchemaVersion: 5,
        ),
      ).plan(local: local, localDbSizeBytes: null, allowPrerelease: false);

      expect(plan.kind, LibraryUpdatePlanKind.fullDownload);
      expect(plan.fullDbAsset?.downloadUrl, fullUrl);
      expect(plan.followUpDelta?.deltaSteps.single.toVersion, 3);
      expect(plan.finalTargetVersion, 3);
    });

    // המדיניות המקוונת מציעה מסד מלא רק בגרסה האחרונה — לכן אינה למראה.
    test('המדיניות המקוונת חוסמת את אותה מראה', () async {
      final plan = await NetworkLibraryUpdatePlans(
        LibraryUpdateDiscovery(
          client: olderFullDbMirror(),
          supportedDbSchemaVersion: 5,
        ),
        planner: const LibraryUpdatePlanner(supportedDbSchemaVersion: 5),
      ).plan(local: local, localDbSizeBytes: null, allowPrerelease: false);

      expect(plan.kind, LibraryUpdatePlanKind.blocked);
    });
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/library_update/services/cached_library_release_client.dart';
import 'package:otzaria/library_update/services/github_rate_limit.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

/// GitHub מדומה: releases של ספרייה עם מניפסט דלתא בכל אחד, וסופר בקשות.
class _FakeGithub {
  _FakeGithub({required this.releaseCount});

  /// v2..v(releaseCount+1); כל release מכיל patch מהגרסה הקודמת.
  int releaseCount;
  final requests = <http.BaseRequest>[];

  /// מועד העדכון של נכס המניפסט לפי גרסת היעד — שינוי מדמה נכס שהוחלף.
  final updatedAt = <int, String>{};

  /// `false` — ההפניה של releases/latest אינה מגיעה (למשל דף חסימה).
  bool redirectWorks = true;

  static final published = DateTime.utc(2026, 1, 1);

  int get apiCalls =>
      requests.where((r) => r.url.host == 'api.github.com').length;
  int get redirectCalls =>
      requests.where((r) => r.url.path.endsWith('/releases/latest')).length;
  int get manifestCalls =>
      requests.where((r) => r.url.path.endsWith('.manifest.json')).length;

  int get latest => releaseCount + 1;

  String _manifestUrl(int to) =>
      'https://github.com/Otzaria/SeforimLibrary/releases/download/'
      'v$to/patch-v${to - 1}-v$to.db.zst.manifest.json';

  List<Map<String, Object>> get _releases => [
    for (var to = latest; to >= 2; to--)
      {
        'tag_name': 'v$to',
        'prerelease': false,
        'draft': false,
        'published_at': published.add(Duration(days: to)).toIso8601String(),
        'body': 'x' * 200,
        'assets': [
          {
            'id': to * 10,
            'name': 'patch-v${to - 1}-v$to.db.zst.manifest.json',
            'browser_download_url': _manifestUrl(to),
            'size': 300,
            'state': 'uploaded',
            'updated_at': updatedAt[to] ?? '2026-01-01T00:00:00Z',
          },
          {
            'id': to * 10 + 1,
            'name': 'patch-v${to - 1}-v$to.db.zst',
            'browser_download_url':
                'https://github.com/Otzaria/SeforimLibrary/releases/download/'
                'v$to/patch-v${to - 1}-v$to.db.zst',
            'size': 1000,
            'state': 'uploaded',
            'updated_at': '2026-01-01T00:00:00Z',
          },
        ],
      },
  ];

  Map<String, dynamic> _manifest(int to) => {
    'fromVersion': to - 1,
    'toVersion': to,
    'fromSchemaVersion': 3,
    'toSchemaVersion': 3,
    'fromContentHash': 'h${to - 1}',
    'toContentHash': 'h$to',
    'patchFiles': [
      {
        'file': 'patch-v${to - 1}-v$to.db.zst',
        'compression': 'zstd',
        'sha256': 'a',
        'size': 1000,
        'uncompressedSha256': 'b',
        'uncompressedSize': 2000,
      },
    ],
  };

  http.Client client({Future<void>? redirectGate}) => MockClient((
    request,
  ) async {
    requests.add(request);
    final url = request.url;
    if (url.host == 'api.github.com') {
      final page = int.parse(url.queryParameters['page']!);
      return http.Response(
        jsonEncode(_releases.skip((page - 1) * 100).take(100).toList()),
        200,
        headers: {'x-ratelimit-remaining': '59'},
      );
    }
    if (url.path == '/Otzaria/SeforimLibrary/releases/latest') {
      expect(request.method, 'HEAD');
      expect(request.followRedirects, isFalse);
      if (redirectGate != null) await redirectGate;
      if (!redirectWorks) return http.Response('blocked', 200);
      return http.Response(
        '',
        302,
        headers: {
          'location':
              'https://github.com/Otzaria/SeforimLibrary/releases/tag/v$latest',
        },
      );
    }
    final match = RegExp(
      r'patch-v\d+-v(\d+)\.db\.zst\.manifest\.json$',
    ).firstMatch(url.path);
    if (match != null) {
      return http.Response(
        jsonEncode(_manifest(int.parse(match.group(1)!))),
        200,
      );
    }
    return http.Response('not found', 404);
  });
}

void main() {
  late Directory temp;
  late DateTime now;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('libupd_cache_test');
    now = DateTime.utc(2026, 12, 16, 12);
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  /// ריצת בדיקה אחת כמו בכפתור "עדכן ספרייה": לקוח חדש, אותה תיקיית מטמון.
  Future<LibraryDiscoveryResult> check(_FakeGithub github) {
    github.requests.clear();
    final client = CachedLibraryReleaseClient(
      httpClient: GithubRateLimitAwareClient(github.client()),
      cacheDirectory: () async => temp.path,
      now: () => now,
    );
    return LibraryUpdateDiscovery(
      client: client,
    ).discover(allowPrerelease: false);
  }

  test('בדיקה חוזרת בלי release חדש: אפס בקשות API ואפס מניפסטים', () async {
    final github = _FakeGithub(releaseCount: 40);

    final first = await check(github);
    expect(first.edges, hasLength(40));
    expect(github.apiCalls, 1);
    expect(github.manifestCalls, 40);

    now = now.add(const Duration(hours: 2));
    final second = await check(github);
    expect(second.latestVersion, first.latestVersion);
    expect(
      second.edges.map((e) => e.manifest).toList(),
      first.edges.map((e) => e.manifest).toList(),
    );
    expect(github.apiCalls, 0);
    expect(github.manifestCalls, 0);
    expect(github.requests, hasLength(1));
    expect(github.redirectCalls, 1);
  });

  test('מטמון ריק אינו ממתין להפניה תקועה', () async {
    final github = _FakeGithub(releaseCount: 3);
    final redirect = Completer<void>();
    final client = CachedLibraryReleaseClient(
      httpClient: github.client(redirectGate: redirect.future),
      cacheDirectory: () async => temp.path,
      now: () => now,
    );

    final fetching = client.fetchReleases();
    addTearDown(() async {
      redirect.complete();
      await fetching;
    });

    final releases = await fetching.timeout(const Duration(seconds: 3));
    expect(releases, hasLength(3));
    expect(github.apiCalls, 1);
    expect(github.redirectCalls, 1);
  });

  test('יותר מעמוד אחד: כל העמודים נשמרים יחד', () async {
    final github = _FakeGithub(releaseCount: 150);
    await check(github);
    expect(github.apiCalls, 2);
    expect(github.manifestCalls, 150);

    final result = await check(github);
    expect(result.edges, hasLength(150));
    expect(github.apiCalls, 0);
    expect(github.manifestCalls, 0);
  });

  test('release חדש: הרשימה נשלפת, ורק המניפסט החדש יורד', () async {
    final github = _FakeGithub(releaseCount: 40);
    await check(github);

    github.releaseCount = 41;
    final result = await check(github);
    expect(result.latestVersion, 42);
    expect(github.apiCalls, 1);
    expect(github.manifestCalls, 1);
    expect(
      github.requests.last.url.path,
      endsWith('patch-v41-v42.db.zst.manifest.json'),
    );
  });

  test('ביטול release אחרון מרענן את הרשימה למרות שהתג הקודם שמור', () async {
    final github = _FakeGithub(releaseCount: 4);
    expect((await check(github)).latestVersion, 5);

    github.releaseCount = 3;
    final result = await check(github);
    expect(result.latestVersion, 4);
    expect(result.edges, hasLength(3));
    expect(github.apiCalls, 1);
    expect(github.manifestCalls, 0);
  });

  test('נכס מניפסט שהוחלף (updated_at אחר) יורד מחדש', () async {
    final github = _FakeGithub(releaseCount: 5);
    await check(github);

    github.updatedAt[3] = '2026-02-02T00:00:00Z';
    now = now.add(const Duration(days: 2));
    await check(github);
    expect(github.apiCalls, 1);
    expect(github.manifestCalls, 1);
    expect(
      github.requests.last.url.path,
      endsWith('patch-v2-v3.db.zst.manifest.json'),
    );
  });

  test('רשימה ישנה מ-24 שעות נשלפת מחדש גם בלי release חדש', () async {
    final github = _FakeGithub(releaseCount: 3);
    await check(github);

    now = now.add(
      CachedLibraryReleaseClient.maxListingAge + const Duration(minutes: 1),
    );
    await check(github);
    expect(github.apiCalls, 1);
    expect(github.manifestCalls, 0);
  });

  test('רשימה שנשלפה סמוך לפרסום ה-release האחרון אינה משמשת לדילוג', () async {
    final github = _FakeGithub(releaseCount: 3);
    now = _FakeGithub.published.add(
      Duration(days: github.latest, minutes: 10),
    );
    await check(github);

    now = now.add(const Duration(hours: 3));
    await check(github);
    expect(github.apiCalls, 1);
  });

  test('הפניה שנכשלה (דף חסימה): חוזרים לרשימה מה-API', () async {
    final github = _FakeGithub(releaseCount: 3);
    await check(github);

    github.redirectWorks = false;
    final result = await check(github);
    expect(result.edges, hasLength(3));
    expect(github.apiCalls, 1);
    expect(github.manifestCalls, 0);
  });

  test('מטמון פגום אינו מכשיל: חוזרים לבקשות הרגילות', () async {
    final github = _FakeGithub(releaseCount: 3);
    await check(github);
    for (final file in temp.listSync(recursive: true).whereType<File>()) {
      file.writeAsStringSync('{not json');
    }

    final result = await check(github);
    expect(result.edges, hasLength(3));
    expect(github.apiCalls, 1);
    expect(github.manifestCalls, 3);
  });

  test(
    'הגבלת קצב (403, remaining=0) מגיעה כ-GithubRateLimitException',
    () async {
      final limited = MockClient(
        (_) async => http.Response(
          '{"message":"API rate limit exceeded"}',
          403,
          headers: {
            'x-ratelimit-remaining': '0',
            'x-ratelimit-reset': '2000000000',
          },
        ),
      );
      final client = CachedLibraryReleaseClient(
        httpClient: GithubRateLimitAwareClient(limited),
        cacheDirectory: () async => temp.path,
      );
      await expectLater(
        client.fetchReleases(),
        throwsA(isA<GithubRateLimitException>()),
      );
    },
  );
}

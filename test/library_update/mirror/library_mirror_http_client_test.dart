import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:path/path.dart' as p;

const _content = '0123456789';
const _fileUrl = 'https://github.com/Otzaria/Repo/releases/download/v1/a.bin';
const _noShaUrl = 'https://github.com/Otzaria/Repo/releases/download/v1/b.bin';
const _truncatedUrl =
    'https://github.com/Otzaria/Repo/releases/download/v1/c.bin';
const _missingUrl =
    'https://github.com/Otzaria/Repo/releases/download/v1/d.bin';
final _sha = 'b' * 64;

Map<String, Object?> _release(
  String tag, {
  bool draft = false,
  bool prerelease = false,
}) => {
  'tag_name': tag,
  'draft': draft,
  'prerelease': prerelease,
  'assets': <Object?>[],
};

void main() {
  late Directory root;
  late List<Map<String, Object?>> releases;

  setUp(() {
    root = Directory.systemTemp.createTempSync('mirror_http');
    releases = [];
  });
  tearDown(() => root.deleteSync(recursive: true));

  void write(String relative, String text) {
    final file = File(p.join(root.path, relative))..createSync(recursive: true);
    file.writeAsStringSync(text);
  }

  LibraryMirrorHttpClient build({String? latest}) {
    write('api/releases.json', jsonEncode(releases));
    write('files/a.bin', _content);
    write('files/b.bin', _content);
    write('files/c.bin', '0123');
    final mirror = LibraryMirror.parse(root.path, {
      'formatVersion': 1,
      'repositories': {
        'Otzaria/Repo': {
          'releases': 'api/releases.json',
          'latest': ?latest,
        },
      },
      'files': {
        _fileUrl: {'path': 'files/a.bin', 'size': 10, 'sha256': _sha},
        _noShaUrl: {'path': 'files/b.bin', 'size': 10},
        _truncatedUrl: {'path': 'files/c.bin', 'size': 10},
        _missingUrl: {'path': 'files/d.bin', 'size': 10},
      },
    });
    return LibraryMirrorHttpClient(mirror);
  }

  Future<http.Response> request(
    LibraryMirrorHttpClient client,
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
  }) async {
    final req = http.Request(method, Uri.parse(url));
    if (headers != null) req.headers.addAll(headers);
    return http.Response.fromStream(await client.send(req));
  }

  List<dynamic> list(http.Response r) => jsonDecode(r.body) as List<dynamic>;

  group('API של releases', () {
    test('ללא פרמטרים: עמוד של 30 כברירת מחדל', () async {
      releases = [for (var i = 0; i < 40; i++) _release('v$i')];
      final r = await request(
        build(),
        'https://api.github.com/repos/Otzaria/Repo/releases',
      );
      expect(r.statusCode, 200);
      expect(r.headers['content-type'], contains('application/json'));
      expect(list(r), hasLength(30));
      expect(list(r).first['tag_name'], 'v0');
    });

    test('per_page=100 על 150 releases: עמוד 1 ו-2 ואז ריק', () async {
      releases = [for (var i = 0; i < 150; i++) _release('v$i')];
      final client = build();
      Future<List<dynamic>> page(int n) async => list(
        await request(
          client,
          'https://api.github.com/repos/Otzaria/Repo/releases'
          '?per_page=100&page=$n',
        ),
      );

      final first = await page(1);
      final second = await page(2);
      expect(first, hasLength(100));
      expect(second, hasLength(50));
      expect(second.first['tag_name'], 'v100');
      expect(await page(3), isEmpty);
    });

    test(
      'per_page מעל 100 נחתך ל-100; ערכים לא תקינים חוזרים לברירות מחדל',
      () async {
        releases = [for (var i = 0; i < 150; i++) _release('v$i')];
        final client = build();
        const base = 'https://api.github.com/repos/Otzaria/Repo/releases';
        expect(
          list(await request(client, '$base?per_page=500')),
          hasLength(100),
        );
        expect(list(await request(client, '$base?per_page=0')), hasLength(1));
        expect(
          list(await request(client, '$base?per_page=abc&page=-3')),
          hasLength(30),
        );
      },
    );

    test('מארח ה-API אינו רגיש לאותיות גדולות', () async {
      releases = [_release('v1')];
      final r = await request(
        build(),
        'https://API.GitHub.com/repos/otzaria/repo/releases',
      );
      expect(r.statusCode, 200);
      expect(list(r), hasLength(1));
    });

    test('latest מפורש מהאינדקס גובר על הסדר ברשימה', () async {
      releases = [_release('v3'), _release('v2'), _release('v1')];
      final r = await request(
        build(latest: 'v2'),
        'https://api.github.com/repos/Otzaria/Repo/releases/latest',
      );
      expect(r.statusCode, 200);
      expect((jsonDecode(r.body) as Map)['tag_name'], 'v2');
    });

    test(
      'latest מרומז: ה-release היציב הראשון, בלי טיוטה ו-prerelease',
      () async {
        releases = [
          _release('v4', draft: true),
          _release('v3', prerelease: true),
          _release('v2'),
          _release('v1'),
        ];
        final r = await request(
          build(),
          'https://api.github.com/repos/Otzaria/Repo/releases/latest',
        );
        expect((jsonDecode(r.body) as Map)['tag_name'], 'v2');
      },
    );

    test('latest: אין יציב, או תג מפורש שאינו ברשימה — 404', () async {
      releases = [
        _release('v2', prerelease: true),
        _release('v1', draft: true),
      ];
      expect(
        (await request(
          build(),
          'https://api.github.com/repos/Otzaria/Repo/releases/latest',
        )).statusCode,
        404,
      );
      expect(
        (await request(
          build(latest: 'gone'),
          'https://api.github.com/repos/Otzaria/Repo/releases/latest',
        )).statusCode,
        404,
      );
    });

    test('tags/{tag}: נמצא, חסר, ותג עם תווים מקודדים', () async {
      releases = [_release('v1'), _release('v1.0+build 2/x')];
      final client = build();
      const base = 'https://api.github.com/repos/Otzaria/Repo/releases/tags';
      final found = await request(client, '$base/v1');
      expect((jsonDecode(found.body) as Map)['tag_name'], 'v1');
      expect((await request(client, '$base/nope')).statusCode, 404);

      final encoded = await request(
        client,
        '$base/${Uri.encodeComponent('v1.0+build 2/x')}',
      );
      expect(encoded.statusCode, 200);
      expect((jsonDecode(encoded.body) as Map)['tag_name'], 'v1.0+build 2/x');
    });

    test('מאגר לא ממופה, נתיב לא מוכר ונתיב נכס — 404', () async {
      releases = [_release('v1')];
      final client = build();
      for (final url in [
        'https://api.github.com/repos/Other/Repo/releases',
        'https://api.github.com/repos/Otzaria/Repo',
        'https://api.github.com/repos/Otzaria/Repo/issues',
        'https://api.github.com/repos/Otzaria/Repo/releases/assets/1',
        'https://api.github.com/user',
      ]) {
        expect((await request(client, url)).statusCode, 404, reason: url);
      }
    });

    test('HEAD: גוף ריק עם content-length', () async {
      releases = [_release('v1')];
      final client = build();
      final get = await request(
        client,
        'https://api.github.com/repos/Otzaria/Repo/releases',
      );
      final streamed = await client.send(
        http.Request(
          'HEAD',
          Uri.parse('https://api.github.com/repos/Otzaria/Repo/releases'),
        ),
      );
      expect(streamed.statusCode, 200);
      expect(streamed.contentLength, utf8.encode(get.body).length);
      expect(await streamed.stream.toBytes(), isEmpty);
    });

    test('קובץ releases חסר: LibraryMirrorException', () async {
      releases = [_release('v1')];
      final client = build();
      File(p.join(root.path, 'api', 'releases.json')).deleteSync();
      // הקריאה הראשונה אחרי המחיקה, לפני שהמטמון התמלא.
      await expectLater(
        request(
          client,
          'https://api.github.com/repos/Otzaria/Repo/releases',
        ),
        throwsA(
          isA<LibraryMirrorException>().having(
            (e) => e.message,
            'message',
            LibraryMessages.mirrorFileUnavailable('releases.json'),
          ),
        ),
      );
    });

    test('קובץ releases שאינו מערך: אינדקס פגום', () async {
      final client = build();
      write('api/releases.json', '{"a":1}');
      await expectLater(
        request(
          client,
          'https://api.github.com/repos/Otzaria/Repo/releases',
        ),
        throwsA(
          isA<LibraryMirrorException>().having(
            (e) => e.message,
            'message',
            LibraryMessages.mirrorIndexInvalid,
          ),
        ),
      );
    });

    test('רשימת ה-releases נקראת פעם אחת ונשמרת במטמון', () async {
      releases = [_release('v1')];
      final client = build();
      const url = 'https://api.github.com/repos/Otzaria/Repo/releases';
      expect(list(await request(client, url)), hasLength(1));
      write('api/releases.json', jsonEncode([_release('v1'), _release('v2')]));
      expect(list(await request(client, url)), hasLength(1));
    });
  });

  group('הורדת קבצים', () {
    test('בלי Range: 200 עם הקובץ כולו וכותרות', () async {
      final r = await request(build(), _fileUrl);
      expect(r.statusCode, 200);
      expect(r.body, _content);
      expect(r.headers['accept-ranges'], 'bytes');
      expect(r.headers['etag'], '"$_sha"');
      expect(r.contentLength, 10);
    });

    test('כתובת עם query ומארח באותיות גדולות נפתרת לאותו קובץ', () async {
      final r = await request(
        build(),
        'https://GitHub.com/Otzaria/Repo/releases/download/v1/a.bin?x=1',
      );
      expect(r.statusCode, 200);
      expect(r.body, _content);
    });

    test('Range bytes=a-b: 206 עם Content-Range', () async {
      final r = await request(
        build(),
        _fileUrl,
        headers: {'range': 'bytes=2-5'},
      );
      expect(r.statusCode, 206);
      expect(r.body, '2345');
      expect(r.headers['content-range'], 'bytes 2-5/10');
      expect(r.contentLength, 4);
    });

    test('Range bytes=a-: עד סוף הקובץ', () async {
      final r = await request(
        build(),
        _fileUrl,
        headers: {'range': 'bytes=7-'},
      );
      expect(r.statusCode, 206);
      expect(r.body, '789');
      expect(r.headers['content-range'], 'bytes 7-9/10');
    });

    test('Range bytes=-n: n הבתים האחרונים, וחתוך לגודל הקובץ', () async {
      final client = build();
      final tail = await request(
        client,
        _fileUrl,
        headers: {'range': 'bytes=-3'},
      );
      expect(tail.statusCode, 206);
      expect(tail.body, '789');
      expect(tail.headers['content-range'], 'bytes 7-9/10');

      final all = await request(
        client,
        _fileUrl,
        headers: {'range': 'bytes=-50'},
      );
      expect(all.body, _content);
      expect(all.headers['content-range'], 'bytes 0-9/10');
    });

    test('סוף טווח מעבר לקובץ נחתך', () async {
      final r = await request(
        build(),
        _fileUrl,
        headers: {'range': 'bytes=8-999'},
      );
      expect(r.statusCode, 206);
      expect(r.body, '89');
      expect(r.headers['content-range'], 'bytes 8-9/10');
    });

    test('Range לא תקין או הפוך: הקובץ כולו', () async {
      final client = build();
      for (final range in ['bytes=5-2', 'items=1-2', 'bytes=a-b', 'bytes=-']) {
        final r = await request(client, _fileUrl, headers: {'range': range});
        expect(r.statusCode, 200, reason: range);
        expect(r.body, _content, reason: range);
      }
    });

    test('If-Range שתואם ל-ETag: Range מכובד', () async {
      final r = await request(
        build(),
        _fileUrl,
        headers: {'range': 'bytes=0-1', 'if-range': '"$_sha"'},
      );
      expect(r.statusCode, 206);
      expect(r.body, '01');
    });

    test('If-Range שאינו תואם: 200 עם הקובץ כולו', () async {
      final r = await request(
        build(),
        _fileUrl,
        headers: {'range': 'bytes=0-1', 'if-range': '"stale"'},
      );
      expect(r.statusCode, 200);
      expect(r.body, _content);
      expect(r.headers.containsKey('content-range'), isFalse);
    });

    test(
      'בלי sha256: ETag נגזר מגודל וזמן שינוי, ו-If-Range עובד איתו',
      () async {
        final client = build();
        final first = await request(client, _noShaUrl);
        final etag = first.headers['etag']!;
        expect(etag, matches(RegExp(r'^"10-\d+"$')));

        final resumed = await request(
          client,
          _noShaUrl,
          headers: {'range': 'bytes=5-', 'if-range': etag},
        );
        expect(resumed.statusCode, 206);
        expect(resumed.body, '56789');
      },
    );

    test('416 עם bytes */N כשההתחלה אחרי הסוף', () async {
      final client = build();
      for (final range in ['bytes=10-', 'bytes=99-120', 'bytes=-0']) {
        final r = await request(client, _fileUrl, headers: {'range': range});
        expect(r.statusCode, 416, reason: range);
        expect(r.headers['content-range'], 'bytes */10', reason: range);
        expect(r.bodyBytes, isEmpty, reason: range);
      }
    });

    test('HEAD: גוף ריק עם content-length של הקובץ', () async {
      final streamed = await build().send(
        http.Request('HEAD', Uri.parse(_fileUrl)),
      );
      expect(streamed.statusCode, 200);
      expect(streamed.contentLength, 10);
      expect(streamed.headers['accept-ranges'], 'bytes');
      expect(await streamed.stream.toBytes(), isEmpty);
    });

    test('HEAD עם Range: content-length של הטווח, בלי גוף', () async {
      final req = http.Request('HEAD', Uri.parse(_fileUrl))
        ..headers['range'] = 'bytes=2-5';
      final streamed = await build().send(req);
      expect(streamed.statusCode, 206);
      expect(streamed.contentLength, 4);
      expect(await streamed.stream.toBytes(), isEmpty);
    });

    test('קובץ ממופה שחסר בדיסק: LibraryMirrorException', () async {
      await expectLater(
        request(build(), _missingUrl),
        throwsA(
          isA<LibraryMirrorException>().having(
            (e) => e.message,
            'message',
            LibraryMessages.mirrorFileUnavailable('d.bin'),
          ),
        ),
      );
    });

    test('קובץ קטוע (גודל שונה מהאינדקס): LibraryMirrorException', () async {
      await expectLater(
        request(build(), _truncatedUrl),
        throwsA(isA<LibraryMirrorException>()),
      );
    });
  });

  group('בקשות שאינן במראה', () {
    test('כתובת לא ממופה: 404 מהיר, בלי פנייה לרשת', () async {
      final client = build();
      final watch = Stopwatch()..start();
      final r = await request(
        client,
        'https://no-such-host.invalid/some/file.bin',
      );
      expect(r.statusCode, 404);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('כתובת github לא ממופה: 404', () async {
      final r = await request(
        build(),
        'https://github.com/Otzaria/Repo/releases/download/v1/other.bin',
      );
      expect(r.statusCode, 404);
    });

    test('שיטות שאינן GET/HEAD: 405', () async {
      final client = build();
      for (final method in ['POST', 'PUT', 'DELETE', 'PATCH']) {
        for (final url in [
          _fileUrl,
          'https://api.github.com/repos/Otzaria/Repo/releases',
          'https://no-such-host.invalid/x',
        ]) {
          final r = await request(client, url, method: method);
          expect(r.statusCode, 405, reason: '$method $url');
        }
      }
    });
  });
}

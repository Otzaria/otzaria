import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/plugins/services/plugin_file_download_service.dart';
import 'package:path/path.dart' as p;

class _ObservedBodyClient extends http.BaseClient {
  final _client = http.Client();
  int subscriptions = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _client.send(request);
    return http.StreamedResponse(
      _ObservedStream(response.stream, () => subscriptions++),
      response.statusCode,
      headers: response.headers,
      contentLength: response.contentLength,
    );
  }

  @override
  void close() => _client.close();
}

class _ObservedStream extends StreamView<List<int>> {
  _ObservedStream(super.stream, this.onListen);

  final void Function() onListen;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    onListen();
    return super.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

class _GatedDirectory extends Fake implements Directory {
  _GatedDirectory(this.directory, {required this.failCreate});

  final Directory directory;
  final bool failCreate;
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  String get path => directory.path;

  @override
  Future<Directory> create({bool recursive = false}) async {
    started.complete();
    await release.future;
    if (failCreate) throw const FileSystemException('injected create failure');
    return directory.create(recursive: recursive);
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plugin_dl_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<bool> allowAll(Uri _) async => true;

  Future<void> seedResumeState(
    String destPath,
    Uri uri, {
    String etag = '"v1"',
  }) async {
    await File('$destPath.resume').writeAsString('$uri\n$etag');
  }

  PluginFileDownloadService serviceReturning(
    List<int> body, {
    int status = 200,
  }) {
    final client = MockClient((request) async {
      return http.Response.bytes(body, status);
    });
    return PluginFileDownloadService(client: client);
  }

  test('מוריד קובץ לתיקיית היעד ומחזיר נתיב ושם', () async {
    final service = serviceReturning([1, 2, 3, 4]);
    final result = await service.downloadToDownloads(
      Uri.parse('https://github.com/Owner/Repo/releases/latest/download/a.zip'),
      isAllowed: allowAll,
      targetDir: tempDir,
    );

    expect(result.filename, 'a.zip');
    expect(p.basename(result.path), 'a.zip');
    final file = File(result.path);
    expect(await file.exists(), isTrue);
    expect(await file.readAsBytes(), [1, 2, 3, 4]);
  });

  test('שם הקובץ נגזר מה-URL כשלא סופק filename', () async {
    final service = serviceReturning([9]);
    final result = await service.downloadToDownloads(
      Uri.parse('https://github.com/Owner/Repo/releases/latest/download/x.zip'),
      isAllowed: allowAll,
      targetDir: tempDir,
    );
    expect(result.filename, 'x.zip');
  });

  test('filename מפורש גובר על שם ה-URL', () async {
    final service = serviceReturning([9]);
    final result = await service.downloadToDownloads(
      Uri.parse('https://github.com/Owner/Repo/releases/latest/download/x.zip'),
      isAllowed: allowAll,
      filename: 'custom.zip',
      targetDir: tempDir,
    );
    expect(result.filename, 'custom.zip');
  });

  test('אינו דורס קובץ קיים — מוסיף סיומת מספרית', () async {
    await File(p.join(tempDir.path, 'a.zip')).writeAsBytes([0]);
    final service = serviceReturning([1, 2]);
    final result = await service.downloadToDownloads(
      Uri.parse('https://github.com/Owner/Repo/releases/latest/download/a.zip'),
      isAllowed: allowAll,
      targetDir: tempDir,
    );
    expect(result.filename, 'a (1).zip');
    expect(await File(p.join(tempDir.path, 'a.zip')).readAsBytes(), [0]);
  });

  test('קובץ הרצה אינו מורד, לא לפי URL ולא לפי filename', () async {
    var requests = 0;
    final service = PluginFileDownloadService(
      client: MockClient((request) async {
        requests++;
        return http.Response.bytes([1], 200);
      }),
    );
    final forbidden = throwsA(
      isA<Exception>().having(
        (e) => e.toString(),
        'message',
        contains('error.forbidden'),
      ),
    );

    await expectLater(
      service.downloadToDownloads(
        Uri.parse('https://github.com/Owner/Repo/releases/download/v1/x.exe'),
        isAllowed: allowAll,
        targetDir: tempDir,
      ),
      forbidden,
    );
    await expectLater(
      service.downloadToDownloads(
        Uri.parse('https://github.com/Owner/Repo/releases/download/v1/x.zip'),
        isAllowed: allowAll,
        filename: 'setup.msi',
        targetDir: tempDir,
      ),
      forbidden,
    );
    await expectLater(
      service.downloadToPath(
        Uri.parse('https://github.com/Owner/Repo/releases/download/v1/x.zip'),
        p.join(tempDir.path, 'run.bat'),
        isAllowed: allowAll,
      ),
      forbidden,
    );
    expect(requests, 0);
    expect(tempDir.listSync(), isEmpty);
  });

  test('שם קובץ עם תווי נתיב מנוקה למניעת path traversal', () async {
    final service = serviceReturning([7]);
    final result = await service.downloadToDownloads(
      Uri.parse('https://github.com/Owner/Repo/releases/latest/download/a.zip'),
      isAllowed: allowAll,
      filename: '../../evil.zip',
      targetDir: tempDir,
    );
    // basename בלבד — בלי רכיבי ../
    expect(result.filename, 'evil.zip');
    expect(p.dirname(result.path), tempDir.path);
  });

  test('זורק שגיאה בקוד סטטוס שאינו 2xx', () async {
    final service = serviceReturning([], status: 404);
    await expectLater(
      service.downloadToDownloads(
        Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/a.zip',
        ),
        isAllowed: allowAll,
        targetDir: tempDir,
      ),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('404'),
        ),
      ),
    );
  });

  // isAllowed המדמה את הרשימה הגלובלית: רק github.com מורשה ישירות (ה-CDN
  // אינו ברשימה הגלובלית בכוונה).
  Future<bool> globalAllowsGithubOnly(Uri uri) async =>
      uri.host == 'github.com';

  // isRedirectAllowed המדמה את isGithubReleaseRedirectAllowed: מתיר redirect
  // ל-CDN רק כש-hop הקודם הוא github.com.
  bool redirectAllowsCdnFromGithub(Uri previous, Uri target) =>
      target.host == 'release-assets.githubusercontent.com' &&
      (previous.host == 'github.com' ||
          previous.host == 'release-assets.githubusercontent.com');

  test('עוקב אחרי redirect ל-CDN מותר (רק כיעד redirect) ומוריד', () async {
    const cdn =
        'https://release-assets.githubusercontent.com/abc/a.zip?token=x';
    final client = MockClient((request) async {
      if (request.url.host == 'github.com') {
        return http.Response('', 302, headers: {'location': cdn});
      }
      return http.Response.bytes([5, 6, 7], 200);
    });
    final service = PluginFileDownloadService(client: client);

    final result = await service.downloadToDownloads(
      Uri.parse('https://github.com/Owner/Repo/releases/latest/download/a.zip'),
      isAllowed: globalAllowsGithubOnly,
      isRedirectAllowed: redirectAllowsCdnFromGithub,
      targetDir: tempDir,
    );

    expect(await File(result.path).readAsBytes(), [5, 6, 7]);
    // שם הקובץ נגזר מה-URL ההתחלתי, לא מיעד ה-CDN.
    expect(result.filename, 'a.zip');
  });

  test(
    'חוסם redirect ליעד שאינו ב-allowlist (לא עוקף את ה-allowlist)',
    () async {
      var hitEvil = false;
      final client = MockClient((request) async {
        if (request.url.host == 'github.com') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://evil.example.com/a.zip'},
          );
        }
        hitEvil = true;
        return http.Response.bytes([0], 200);
      });
      final service = PluginFileDownloadService(client: client);

      await expectLater(
        service.downloadToDownloads(
          Uri.parse(
            'https://github.com/Owner/Repo/releases/latest/download/a.zip',
          ),
          isAllowed: globalAllowsGithubOnly,
          isRedirectAllowed: redirectAllowsCdnFromGithub,
          targetDir: tempDir,
        ),
        throwsA(isA<Exception>()),
      );
      // ודא שהבקשה ליעד האסור מעולם לא יצאה.
      expect(hitEvil, isFalse);
    },
  );

  test('חוסם גישה ישירה ל-CDN ככתובת התחלתית (ללא redirect)', () async {
    var hit = false;
    final client = MockClient((request) async {
      hit = true;
      return http.Response.bytes([0], 200);
    });
    final service = PluginFileDownloadService(client: client);

    await expectLater(
      service.downloadToDownloads(
        Uri.parse('https://release-assets.githubusercontent.com/abc/a.zip'),
        isAllowed: globalAllowsGithubOnly,
        isRedirectAllowed: redirectAllowsCdnFromGithub,
        targetDir: tempDir,
      ),
      throwsA(isA<Exception>()),
    );
    // ה-CDN אינו נגיש ישירות — isRedirectAllowed חל רק על יעדי redirect.
    expect(hit, isFalse);
  });

  group('downloadToPath', () {
    test('שומר את הקובץ בנתיב המלא ויוצר את תיקיית האב', () async {
      final service = serviceReturning([1, 2, 3]);
      final destPath = p.join(tempDir.path, 'nested', 'deep', 'books.zip');

      final result = await service.downloadToPath(
        Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/books.zip',
        ),
        destPath,
        isAllowed: allowAll,
      );

      expect(result.path, destPath);
      expect(result.filename, 'books.zip');
      expect(await File(destPath).readAsBytes(), [1, 2, 3]);
    });

    test('דורס קובץ קיים באותו נתיב', () async {
      final destPath = p.join(tempDir.path, 'books.zip');
      await File(destPath).writeAsBytes([9, 9, 9]);
      final service = serviceReturning([4, 5]);

      await service.downloadToPath(
        Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/books.zip',
        ),
        destPath,
        isAllowed: allowAll,
      );

      expect(await File(destPath).readAsBytes(), [4, 5]);
    });

    test('זורק בקוד סטטוס שאינו 2xx', () async {
      final service = serviceReturning([], status: 404);
      await expectLater(
        service.downloadToPath(
          Uri.parse(
            'https://github.com/Owner/Repo/releases/latest/download/a.zip',
          ),
          p.join(tempDir.path, 'a.zip'),
          isAllowed: allowAll,
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('404'),
          ),
        ),
      );
    });

    group('resume', () {
      test(
        'מצרף ל-206 כשה-offset תואם (Content-Range) ושולח Range נכון',
        () async {
          final destPath = p.join(tempDir.path, 'big.zip');
          final uri = Uri.parse(
            'https://github.com/Owner/Repo/releases/latest/download/big.zip',
          );
          await File(destPath).writeAsBytes([1, 2, 3]);
          await seedResumeState(destPath, uri);
          String? sentRange;
          String? sentIfRange;
          final client = MockClient((request) async {
            sentRange = request.headers['range'];
            sentIfRange = request.headers['if-range'];
            return http.Response.bytes(
              [4, 5],
              206,
              headers: {'content-range': 'bytes 3-4/5', 'etag': '"v1"'},
            );
          });
          final service = PluginFileDownloadService(client: client);

          final result = await service.downloadToPath(
            uri,
            destPath,
            isAllowed: allowAll,
            resume: true,
          );

          expect(sentRange, 'bytes=3-');
          expect(sentIfRange, '"v1"');
          expect(result.path, destPath);
          expect(await File(destPath).readAsBytes(), [1, 2, 3, 4, 5]);
          expect(await File('$destPath.resume').exists(), isFalse);
        },
      );

      test('416 על קובץ שכבר הושלם → הצלחה, הקובץ נשמר כמות שהוא', () async {
        final destPath = p.join(tempDir.path, 'done.zip');
        final uri = Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/done.zip',
        );
        await File(destPath).writeAsBytes([1, 2, 3, 4, 5]);
        await seedResumeState(destPath, uri);
        final client = MockClient((request) async {
          expect(request.headers['if-range'], '"v1"');
          return http.Response.bytes(
            [],
            416,
            headers: {'content-range': 'bytes */5'},
          );
        });
        final service = PluginFileDownloadService(client: client);

        final result = await service.downloadToPath(
          uri,
          destPath,
          isAllowed: allowAll,
          resume: true,
        );

        expect(result.path, destPath);
        expect(await File(destPath).readAsBytes(), [1, 2, 3, 4, 5]);
        expect(await File('$destPath.resume').exists(), isFalse);
      });

      test('200 (השרת מתעלם מ-Range) → כתיבה מחדש מ-0', () async {
        final destPath = p.join(tempDir.path, 'restart.zip');
        final uri = Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/restart.zip',
        );
        await File(destPath).writeAsBytes([9, 9]);
        await seedResumeState(destPath, uri);
        final client = MockClient((request) async {
          expect(request.headers['range'], 'bytes=2-');
          expect(request.headers['if-range'], '"v1"');
          return http.Response.bytes([1, 2, 3], 200, headers: {'etag': '"v2"'});
        });
        final service = PluginFileDownloadService(client: client);

        await service.downloadToPath(
          uri,
          destPath,
          isAllowed: allowAll,
          resume: true,
        );

        expect(await File(destPath).readAsBytes(), [1, 2, 3]);
      });

      test('206 עם offset לא תואם → זריקה ומחיקת הקובץ החלקי', () async {
        final destPath = p.join(tempDir.path, 'bad.zip');
        final uri = Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/bad.zip',
        );
        await File(destPath).writeAsBytes([1, 2, 3]);
        await seedResumeState(destPath, uri);
        final client = MockClient((request) async {
          // ביקשנו bytes=3- אך השרת מתחיל מ-1 (לא 3 ולא 0) — צירוף היה מקלקל.
          return http.Response.bytes(
            [2, 3, 4, 5],
            206,
            headers: {'content-range': 'bytes 1-4/5'},
          );
        });
        final service = PluginFileDownloadService(client: client);

        await expectLater(
          service.downloadToPath(
            uri,
            destPath,
            isAllowed: allowAll,
            resume: true,
          ),
          throwsA(isA<Exception>()),
        );
        expect(await File(destPath).exists(), isFalse);
      });

      test('206 שנקטע לפני הסוף → זריקה, הקובץ החלקי נשמר להמשך', () async {
        final destPath = p.join(tempDir.path, 'partial.zip');
        final uri = Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/partial.zip',
        );
        await File(destPath).writeAsBytes([1, 2, 3]);
        await seedResumeState(destPath, uri);
        final client = MockClient((request) async {
          // total=10 אך הגוף מכיל רק 2 בייטים → 5 מתוך 10 בסיום.
          return http.Response.bytes(
            [4, 5],
            206,
            headers: {'content-range': 'bytes 3-9/10', 'etag': '"v1"'},
          );
        });
        final service = PluginFileDownloadService(client: client);

        await expectLater(
          service.downloadToPath(
            uri,
            destPath,
            isAllowed: allowAll,
            resume: true,
          ),
          throwsA(isA<Exception>()),
        );
        // הקובץ נשמר עם מה שהתקבל, לניסיון resume נוסף.
        expect(await File(destPath).readAsBytes(), [1, 2, 3, 4, 5]);
        expect(await File('$destPath.resume').exists(), isTrue);
      });

      test('resume ללא קובץ קיים → הורדה רגילה מ-0 ללא כותרת Range', () async {
        final destPath = p.join(tempDir.path, 'fresh.zip');
        String? sentRange = 'unset';
        final client = MockClient((request) async {
          sentRange = request.headers['range'];
          return http.Response.bytes([1, 2, 3], 200);
        });
        final service = PluginFileDownloadService(client: client);

        await service.downloadToPath(
          Uri.parse(
            'https://github.com/Owner/Repo/releases/latest/download/fresh.zip',
          ),
          destPath,
          isAllowed: allowAll,
          resume: true,
        );

        expect(sentRange, isNull);
        expect(await File(destPath).readAsBytes(), [1, 2, 3]);
      });

      test('כשל עם ETag נשמר וממשיך בבקשה הבאה עם Range ו-If-Range', () async {
        final destPath = p.join(tempDir.path, 'retry.zip');
        final uri = Uri.parse('https://github.com/Owner/Repo/retry.zip');
        var requestCount = 0;
        final client = MockClient.streaming((request, bodyStream) async {
          requestCount++;
          if (requestCount == 1) {
            Stream<List<int>> interrupted() async* {
              yield [1, 2];
              await Future<void>.delayed(const Duration(seconds: 1));
              yield [3];
            }

            return http.StreamedResponse(
              interrupted(),
              200,
              contentLength: 5,
              headers: {'etag': '"v1"'},
            );
          }
          expect(request.headers['range'], 'bytes=2-');
          expect(request.headers['if-range'], '"v1"');
          return http.StreamedResponse(
            Stream.value([3, 4, 5]),
            206,
            contentLength: 3,
            headers: {
              'content-range': 'bytes 2-4/5',
              'etag': '"v1"',
            },
          );
        });
        final service = PluginFileDownloadService(
          client: client,
          stallTimeout: const Duration(milliseconds: 50),
        );

        await expectLater(
          service.downloadToPath(
            uri,
            destPath,
            isAllowed: allowAll,
            resume: true,
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(await File(destPath).readAsBytes(), [1, 2]);

        await service.downloadToPath(
          uri,
          destPath,
          isAllowed: allowAll,
          resume: true,
        );
        expect(await File(destPath).readAsBytes(), [1, 2, 3, 4, 5]);
      });

      test('כשל ללא ETag חזק אינו משאיר חלקי שאי אפשר לאמת', () async {
        final destPath = p.join(tempDir.path, 'weak-etag.zip');
        final client = MockClient.streaming((request, bodyStream) async {
          Stream<List<int>> interrupted() async* {
            yield [1, 2];
            await Future<void>.delayed(const Duration(seconds: 1));
            yield [3];
          }

          return http.StreamedResponse(
            interrupted(),
            200,
            contentLength: 5,
            headers: {'etag': 'W/"v1"'},
          );
        });
        final service = PluginFileDownloadService(
          client: client,
          stallTimeout: const Duration(milliseconds: 50),
        );

        await expectLater(
          service.downloadToPath(
            Uri.parse('https://github.com/Owner/Repo/weak-etag.zip'),
            destPath,
            isAllowed: allowAll,
            resume: true,
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(await File(destPath).exists(), isFalse);
        expect(await File('$destPath.resume').exists(), isFalse);
      });

      test('קובץ ללא מצב resume אינו מצורף למשאב', () async {
        final destPath = p.join(tempDir.path, 'untrusted.zip');
        await File(destPath).writeAsBytes([1, 1, 1]);
        final client = MockClient((request) async {
          expect(request.headers['range'], isNull);
          expect(request.headers['if-range'], isNull);
          return http.Response.bytes([2, 2, 2, 2, 2], 200);
        });
        final service = PluginFileDownloadService(client: client);

        await service.downloadToPath(
          Uri.parse('https://github.com/Owner/Repo/untrusted.zip'),
          destPath,
          isAllowed: allowAll,
          resume: true,
        );

        expect(await File(destPath).readAsBytes(), [2, 2, 2, 2, 2]);
      });

      test('If-Range שהייצוג שלו השתנה גורם לכתיבה מלאה מ-0', () async {
        final destPath = p.join(tempDir.path, 'changed.zip');
        final uri = Uri.parse('https://github.com/Owner/Repo/changed.zip');
        await File(destPath).writeAsBytes([1, 1, 1]);
        await seedResumeState(destPath, uri, etag: '"old"');
        final client = MockClient((request) async {
          expect(request.headers['if-range'], '"old"');
          return http.Response.bytes(
            [2, 2, 2, 2, 2],
            200,
            headers: {'etag': '"new"'},
          );
        });
        final service = PluginFileDownloadService(client: client);

        await service.downloadToPath(
          uri,
          destPath,
          isAllowed: allowAll,
          resume: true,
        );

        expect(await File(destPath).readAsBytes(), [2, 2, 2, 2, 2]);
      });

      test('416 עם גוף שאינו נסגר מוחק שריד לא תואם בלי להיתקע', () async {
        final destPath = p.join(tempDir.path, 'stale.zip');
        final uri = Uri.parse('https://github.com/Owner/Repo/stale.zip');
        await File(destPath).writeAsBytes([1, 2, 3]);
        await seedResumeState(destPath, uri);
        final client = MockClient.streaming((request, bodyStream) async {
          Stream<List<int>> stalled() async* {
            await Future<void>.delayed(const Duration(seconds: 1));
            yield [0];
          }

          return http.StreamedResponse(
            stalled(),
            416,
            headers: {'content-range': 'bytes */5'},
          );
        });
        final service = PluginFileDownloadService(
          client: client,
          stallTimeout: const Duration(milliseconds: 50),
        );
        final stopwatch = Stopwatch()..start();

        await expectLater(
          service.downloadToPath(
            uri,
            destPath,
            isAllowed: allowAll,
            resume: true,
          ),
          throwsA(isA<Exception>()),
        );
        stopwatch.stop();
        expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 500)));
        expect(await File(destPath).exists(), isFalse);
      });

      test('Content-Range מפוענח ללא תלות ברישיות range-unit', () async {
        final destPath = p.join(tempDir.path, 'case.zip');
        final uri = Uri.parse('https://github.com/Owner/Repo/case.zip');
        await File(destPath).writeAsBytes([1, 2, 3]);
        await seedResumeState(destPath, uri);
        final client = MockClient(
          (request) async => http.Response.bytes(
            [4, 5],
            206,
            headers: {'content-range': 'Bytes 3-4/5', 'etag': '"v1"'},
          ),
        );
        final service = PluginFileDownloadService(client: client);

        await service.downloadToPath(
          uri,
          destPath,
          isAllowed: allowAll,
          resume: true,
        );

        expect(await File(destPath).readAsBytes(), [1, 2, 3, 4, 5]);
      });

      test('גוף 206 ארוך מהטווח המוצהר נדחה ונמחק', () async {
        final destPath = p.join(tempDir.path, 'range-end.zip');
        final uri = Uri.parse('https://github.com/Owner/Repo/range-end.zip');
        await File(destPath).writeAsBytes([1, 2, 3]);
        await seedResumeState(destPath, uri);
        final client = MockClient(
          (request) async => http.Response.bytes(
            [4, 5, 6, 7, 8, 9, 10],
            206,
            headers: {'content-range': 'bytes 3-4/10', 'etag': '"v1"'},
          ),
        );
        final service = PluginFileDownloadService(client: client);

        await expectLater(
          service.downloadToPath(
            uri,
            destPath,
            isAllowed: allowAll,
            resume: true,
          ),
          throwsA(isA<Exception>()),
        );
        expect(await File(destPath).exists(), isFalse);
        expect(await File('$destPath.resume').exists(), isFalse);
      });

      test('שגיאת stream אחרי חריגה מהטווח אינה משמרת חלקי פגום', () async {
        final destPath = p.join(tempDir.path, 'range-error.zip');
        final uri = Uri.parse('https://github.com/Owner/Repo/range-error.zip');
        await File(destPath).writeAsBytes([1, 2, 3]);
        await seedResumeState(destPath, uri);
        final client = MockClient.streaming((request, bodyStream) async {
          Stream<List<int>> invalidBody() async* {
            yield [4, 5, 6, 7, 8, 9, 10];
            throw Exception('connection reset');
          }

          return http.StreamedResponse(
            invalidBody(),
            206,
            headers: {'content-range': 'bytes 3-4/10', 'etag': '"v1"'},
          );
        });
        final service = PluginFileDownloadService(client: client);

        await expectLater(
          service.downloadToPath(
            uri,
            destPath,
            isAllowed: allowAll,
            resume: true,
          ),
          throwsA(isA<Exception>()),
        );
        expect(await File(destPath).exists(), isFalse);
        expect(await File('$destPath.resume').exists(), isFalse);
      });
    });
  });

  test('זורק TimeoutException כשהזרם נתקע (אין בייטים בחלון התקיעה)', () async {
    // זרם שמתעכב מעבר לחלון התקיעה לפני הבייט הראשון — מדמה חיבור מת.
    final client = MockClient.streaming((request, bodyStream) async {
      Stream<List<int>> stalled() async* {
        await Future.delayed(const Duration(seconds: 1));
        yield [1];
      }

      return http.StreamedResponse(stalled(), 200);
    });
    final service = PluginFileDownloadService(
      client: client,
      stallTimeout: const Duration(milliseconds: 50),
    );

    await expectLater(
      service.downloadToDownloads(
        Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/a.zip',
        ),
        isAllowed: allowAll,
        targetDir: tempDir,
      ),
      throwsA(isA<TimeoutException>()),
    );
    // הקובץ החלקי נמחק בכישלון — אין שאריות בתיקיית היעד.
    expect(tempDir.listSync(), isEmpty);
  });

  test('זורק TimeoutException כשגוף תשובת ה-redirect נתקע ב-drain', () async {
    // 302 שגופו לא נסגר — לפני התיקון ה-drain היה נתקע לנצח (download מוחרג
    // מה-timeout הכללי של ה-RPC).
    final client = MockClient.streaming((request, bodyStream) async {
      Stream<List<int>> neverEnds() async* {
        await Future.delayed(const Duration(seconds: 1));
        yield [0];
      }

      return http.StreamedResponse(
        neverEnds(),
        302,
        headers: {'location': 'https://github.com/Owner/Repo/final/a.zip'},
      );
    });
    final service = PluginFileDownloadService(
      client: client,
      stallTimeout: const Duration(milliseconds: 50),
    );

    await expectLater(
      service.downloadToDownloads(
        Uri.parse(
          'https://github.com/Owner/Repo/releases/latest/download/a.zip',
        ),
        isAllowed: allowAll,
        targetDir: tempDir,
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  group('downloadToDirectory', () {
    final url = Uri.parse('https://example.org/files/sample.pdf');

    Future<PluginFileDownloadResult> download(
      PluginFileDownloadService service, {
      Uri? uri,
      int maxBytes = 1024,
      Future<bool> Function(Uri)? isAllowed,
      bool Function()? expired,
    }) => service.downloadToDirectory(
      uri ?? url,
      Directory(p.join(tempDir.path, 'entry')),
      isAllowed: isAllowed ?? allowAll,
      maxBytes: maxBytes,
      expired: expired,
    );

    for (final failCreate in [false, true]) {
      test(
        '${failCreate ? 'כשל תיקייה' : 'ביטול'} אחרי headers מנתק את החיבור לפני כתיבת הגוף',
        () async {
          final server = await ServerSocket.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          final disconnected = Completer<void>();
          Socket? socket;
          server.listen((connected) {
            socket = connected;
            var sent = false;
            void disconnect() {
              connected.destroy();
              if (!disconnected.isCompleted) disconnected.complete();
            }

            unawaited(
              connected.done.then<void>((_) {}, onError: (Object _) {}),
            );
            connected.listen(
              (_) {
                if (sent) return;
                sent = true;
                connected.write(
                  'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n'
                  '\r\n1\r\nx\r\n',
                );
              },
              onDone: disconnect,
              onError: (Object _) => disconnect(),
            );
          });
          final client = _ObservedBodyClient();
          final service = PluginFileDownloadService(client: client);
          final dir = _GatedDirectory(
            Directory(p.join(tempDir.path, 'gated')),
            failCreate: failCreate,
          );
          final abort = Completer<void>();
          final rejected = expectLater(
            service.downloadToDirectory(
              Uri.parse('http://127.0.0.1:${server.port}/file.bin'),
              dir,
              isAllowed: allowAll,
              maxBytes: 1024,
              abortTrigger: abort.future,
            ),
            throwsA(
              failCreate
                  ? isA<FileSystemException>()
                  : isA<http.RequestAbortedException>(),
            ),
          );
          try {
            await dir.started.future;
            // ההאזנה חייבת להתחיל לפני IO נוסף; http אינו מנתק גוף שלא נקרא.
            expect(client.subscriptions, 1);
            if (failCreate) {
              dir.release.complete();
            } else {
              abort.complete();
            }
            await disconnected.future;
            if (!dir.release.isCompleted) dir.release.complete();
            await rejected;
            expect(
              dir.directory.existsSync() ? dir.directory.listSync() : [],
              isEmpty,
            );
          } finally {
            if (!abort.isCompleted) abort.complete();
            if (!dir.release.isCompleted) dir.release.complete();
            try {
              await rejected;
            } finally {
              service.dispose();
              socket?.destroy();
              await server.close();
            }
          }
        },
      );
    }

    test('שומר בתיקייה שנוצרה, בשם מה-URL ובלי קובץ חלקי', () async {
      final result = await download(serviceReturning([1, 2, 3]));

      expect(result.filename, 'sample.pdf');
      expect(p.dirname(result.path), p.join(tempDir.path, 'entry'));
      expect(await File(result.path).readAsBytes(), [1, 2, 3]);
      expect(Directory(p.dirname(result.path)).listSync(), hasLength(1));
    });

    test('תשובת PDF בלי סיומת מקבלת .pdf', () async {
      final service = PluginFileDownloadService(
        client: MockClient(
          (_) async => http.Response.bytes(
            [1],
            200,
            headers: {'content-type': 'application/pdf; charset=binary'},
          ),
        ),
      );

      final result = await download(
        service,
        uri: Uri.parse('https://example.org/get?id=7'),
      );

      expect(result.filename, 'get.pdf');
    });

    test('שמות שאינם בטוחים ליצירה מנוקים, והקובץ נשאר בתיקייה', () async {
      final longName = '${'א' * 300}.pdf';
      final emoji = String.fromCharCodes([0x1F600, 0x1F600, 0x1F600]);
      final emojiName = '${'a' * 55}$emoji.pdf';
      final cases = {
        'https://example.org/a/..': 'download',
        'https://example.org/a/%2E%2E': 'download',
        'https://example.org/name.': 'name',
        'https://example.org/CON.pdf': '_CON.pdf',
        'https://example.org/nul': '_nul',
        'https://example.org/a%2F..%2Fescape.pdf': 'escape.pdf',
        // שם הקובץ החלקי שמור: אחרת ההורדה הייתה נראית לעולם כרצה.
        'https://example.org/.otzaria-partial': '_.otzaria-partial',
        // חיתוך בתוך זוג surrogate היה יוצר שם לא תקין.
        'https://example.org/${Uri.encodeComponent(emojiName)}':
            '${'a' * 55}${String.fromCharCode(0x1F600)}.pdf',
        'https://example.org/${Uri.encodeComponent(longName)}':
            '${'א' * 56}.pdf',
      };
      for (final MapEntry(key: url, value: expected) in cases.entries) {
        final dir = Directory(p.join(tempDir.path, 'names', '${url.hashCode}'));
        final result = await serviceReturning([1]).downloadToDirectory(
          Uri.parse(url),
          dir,
          isAllowed: allowAll,
          maxBytes: 1024,
        );

        expect(result.filename, expected, reason: url);
        expect(p.dirname(result.path), dir.path, reason: url);
        expect(dir.listSync(), hasLength(1), reason: url);
      }
    });

    test('Content-Length מעל התקרה נדחה לפני שנכתב קובץ', () async {
      await expectLater(
        download(serviceReturning(List.filled(2048, 0)), maxBytes: 1024),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.too_large'),
          ),
        ),
      );
      expect(Directory(p.join(tempDir.path, 'entry')).existsSync(), isFalse);
    });

    test('גוף שחורג בלי Content-Length נקטע ונמחק', () async {
      final client = MockClient.streaming((request, _) async {
        Stream<List<int>> body() async* {
          for (var i = 0; i < 4; i++) {
            yield List.filled(400, 0);
          }
        }

        return http.StreamedResponse(body(), 200);
      });

      await expectLater(
        download(PluginFileDownloadService(client: client), maxBytes: 1024),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.too_large'),
          ),
        ),
      );
      expect(
        Directory(p.join(tempDir.path, 'entry')).listSync(),
        isEmpty,
        reason: 'הקובץ החלקי נמחק',
      );
    });

    test('redirect ליעד שאינו מותר נחסם', () async {
      final client = MockClient((request) async {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://evil.test/a'},
        );
      });

      await expectLater(
        download(
          PluginFileDownloadService(client: client),
          isAllowed: (uri) async => uri.host == 'example.org',
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.forbidden'),
          ),
        ),
      );
    });

    test('expired נבדק בכל מקטע וקוטע בהורדה', () async {
      await expectLater(
        download(serviceReturning([1, 2, 3]), expired: () => true),
        throwsA(isA<TimeoutException>()),
      );
      expect(Directory(p.join(tempDir.path, 'entry')).listSync(), isEmpty);
    });
  });

  test('dispose מסיר את ה-closer מ-HttpClientRegistry', () async {
    final service = serviceReturning([1]);
    final before = HttpClientRegistry.registeredCount;
    service.dispose();
    expect(HttpClientRegistry.registeredCount, before - 1);
  });
}

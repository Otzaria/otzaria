import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const releasePath = '/Otzaria/test/releases/download/v1.0.0/art.zip';
  final png = File('installer/download_assistant_icon_256.png')
      .readAsBytesSync();
  final archive = ZipEncoder().encodeBytes(
    Archive()
      ..addFile(
        ArchiveFile.string(
          'assistant_art.isi',
          '#define AA_ART_VERSION "1.0.0"\r\n',
        ),
      )
      ..addFile(ArchiveFile.bytes('ico_test_200.png', png))
      ..addFile(ArchiveFile.bytes('badge_test_200.png', png))
      ..addFile(ArchiveFile.bytes('book_test_250.png', png)),
  );
  final checksum = sha256.convert(archive).toString();
  final hostPlatform = Platform.isMacOS ? 'macos' : 'linux';

  group('הורדת העיצוב הנעוץ למסייע', () {
    late Directory temp;
    late HttpServer server;
    late List<String> requests;
    late bool canRefresh;
    late int initialStatus;
    late int temporaryFailures;
    late String? retryAfter;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('assistant-art-');
      addTearDown(() => temp.delete(recursive: true));
      requests = [];
      canRefresh = true;
      initialStatus = HttpStatus.found;
      temporaryFailures = 0;
      retryAfter = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final uri = request.uri;
        requests.add(uri.path);
        final response = request.response;
        if (temporaryFailures > 0) {
          temporaryFailures--;
          response.statusCode = HttpStatus.serviceUnavailable;
          if (retryAfter case final value?) {
            response.headers.set(HttpHeaders.retryAfterHeader, value);
          }
          await response.close();
          return;
        }
        switch (uri.path) {
          case releasePath:
            final refreshed = uri.queryParameters.length > 1;
            final asset = refreshed && canRefresh ? '/fresh' : '/expired';
            response.statusCode = initialStatus;
            if (uri.queryParameters['download'] != '1') {
              response.statusCode = HttpStatus.badRequest;
            }
            if (response.statusCode == HttpStatus.found) {
              response.headers.set(HttpHeaders.locationHeader, asset);
            }
          case '/expired':
            response.statusCode = 618;
            response.write('jwt:expired');
          case '/fresh':
            response.add(archive);
          case '/truncated':
            response.contentLength = archive.length;
            final socket = await response.detachSocket();
            socket.add(archive.sublist(0, 10));
            await socket.close();
            return;
          default:
            response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      });

      final curl = File('${temp.path}/curl')
        ..writeAsStringSync(r'''#!/bin/sh
for arg do
  shift
  case "$arg" in
    https://github.com/Otzaria/*)
      arg="$ART_TEST_ORIGIN/${arg#https://github.com/}"
      ;;
  esac
  set -- "$@" "$arg"
done
exec /usr/bin/curl -q --noproxy '*' "$@"
''');
      final chmod = await Process.run('chmod', ['+x', curl.path]);
      expect(chmod.exitCode, 0, reason: '${chmod.stderr}');
    });

    Future<ProcessResult> fetch({required String pinnedHash}) {
      final pin = File('${temp.path}/pin.json')
        ..writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
            'version': '1.0.0',
            'url': 'https://github.com$releasePath?download=1',
            'sha256': pinnedHash,
          }),
        );
      return Process.run(
        Platform.isMacOS ? 'bash' : 'sh',
        [
          'tool/download_assistant/$hostPlatform/fetch_art.sh',
          '${temp.path}/art',
        ],
        environment: {
          'PATH': '${temp.path}:${Platform.environment['PATH']}',
          'OTZARIA_ASSISTANT_ART_PIN': pin.path,
          'ART_TEST_ORIGIN': 'http://127.0.0.1:${server.port}',
        },
      ).timeout(const Duration(seconds: 15));
    }

    test('הפניה שפג תוקפה מתחלפת בהפניה טרייה', () async {
      final result = await fetch(pinnedHash: checksum);

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(requests, [releasePath, '/expired', releasePath, '/fresh']);
      expect(
        File('${temp.path}/art/.pinned-sha256').readAsStringSync(),
        checksum,
      );
      expect(File('${temp.path}/art/book_test_250.png').existsSync(), isTrue);
    });

    test('ארכיון מההפניה הטרייה עדיין חייב להתאים לנעיצה', () async {
      final destination = Directory('${temp.path}/art')..createSync();
      final stamp = File('${destination.path}/.pinned-sha256')
        ..writeAsStringSync('previous');
      final result = await fetch(pinnedHash: '0' * 64);

      expect(requests, [releasePath, '/expired', releasePath, '/fresh']);
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('SHA-256 mismatch'));
      expect(stamp.readAsStringSync(), 'previous');
    });

    test('הפניה שפג תוקפה בקביעות נכשלת לאחר ניסיון רענון יחיד', () async {
      canRefresh = false;
      final result = await fetch(pinnedHash: checksum);

      expect(result.exitCode, 22);
      expect(requests, [releasePath, '/expired', releasePath, '/expired']);
      expect(Directory('${temp.path}/art').existsSync(), isFalse);
    });

    test('שגיאת 404 חוזרת בלי ניסיון רענון', () async {
      initialStatus = HttpStatus.notFound;
      final result = await fetch(pinnedHash: checksum);

      expect(result.exitCode, 22);
      expect(requests, [releasePath]);
    });

    test('שגיאת שרת זמנית נענית בניסיון חוזר', () async {
      temporaryFailures = 1;
      final result = await fetch(pinnedHash: checksum);

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(requests, [
        releasePath,
        releasePath,
        '/expired',
        releasePath,
        '/fresh',
      ]);
    });

    test('לא מנסים שוב כשהשרת מבקש להמתין מעבר למגבלת הניסיונות', () async {
      temporaryFailures = 1;
      retryAfter = '300';

      final result = await fetch(pinnedHash: checksum);

      expect(result.exitCode, 22, reason: '${result.stderr}');
      expect(requests, [releasePath]);
    });

    test('הורדה שנקטעה באמצע נכשלת בקוד היציאה של curl', () async {
      final result = await Process.run(
        'sh',
        [
          'tool/release/download_release_asset.sh',
          'http://127.0.0.1:${server.port}/truncated',
          '${temp.path}/truncated.zip',
        ],
        environment: {'PATH': '${temp.path}:${Platform.environment['PATH']}'},
      );

      expect(result.exitCode, 18, reason: '${result.stderr}');
      expect(requests, ['/truncated']);
    });
  }, skip: !Platform.isLinux && !Platform.isMacOS);
}

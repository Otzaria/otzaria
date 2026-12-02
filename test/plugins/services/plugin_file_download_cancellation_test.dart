import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/plugins/services/plugin_download_cancellation.dart';
import 'package:otzaria/plugins/services/plugin_file_download_service.dart';
import 'package:path/path.dart' as p;

class _Connection {
  _Connection(this.socket);

  final Socket socket;
  final disconnected = Completer<void>();

  void respond(String headers, List<int> body, {bool finish = false}) {
    socket.add([...ascii.encode('$headers\r\n\r\n'), ...body]);
    if (finish) {
      unawaited(
        socket
            .flush()
            .then((_) => socket.close())
            .then<void>(
              (_) {},
              onError: (Object _) {},
            ),
      );
    }
  }
}

class _Server {
  _Server(this.socket, this.respond) {
    socket.listen((socket) {
      final connection = _Connection(socket);
      connections.add(connection);
      unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
      var request = '';
      var sent = false;
      void disconnect() {
        socket.destroy();
        if (!connection.disconnected.isCompleted) {
          connection.disconnected.complete();
        }
      }

      socket.listen(
        (data) {
          if (sent) return;
          request += ascii.decode(data);
          if (!request.contains('\r\n\r\n')) return;
          sent = true;
          requests.add(request);
          respond(connection, request, requests.length);
        },
        onDone: disconnect,
        onError: (Object _) => disconnect(),
      );
    });
  }

  final ServerSocket socket;
  final void Function(_Connection connection, String request, int number)
  respond;
  final connections = <_Connection>[];
  final requests = <String>[];

  Uri get uri => Uri.parse('http://127.0.0.1:${socket.port}/book.db');

  Future<void> close() async {
    for (final connection in connections) {
      connection.socket.destroy();
    }
    await socket.close();
  }
}

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('plugin_download_cancel_');
  });
  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<bool> allow(Uri _) async => true;

  Future<_Server> serve(
    void Function(_Connection connection, String request, int number) respond,
  ) async {
    final server = _Server(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      respond,
    );
    addTearDown(server.close);
    return server;
  }

  test('ביטול אחרי headers מנתק רק את הבקשה ומנקה Downloads', () async {
    final server = await serve((connection, _, number) {
      connection.respond(
        'HTTP/1.1 200 OK\r\nContent-Length: ${number == 1 ? 10 : 1}'
        '\r\nConnection: close',
        [7],
        finish: number > 1,
      );
    });
    final service = PluginFileDownloadService();
    addTearDown(service.dispose);
    final cancellation = PluginDownloadCancellation();
    final started = Completer<void>();
    final gate = Completer<void>();
    final failed = expectLater(
      service.downloadToDownloads(
        server.uri,
        isAllowed: allow,
        targetDir: temp,
        cancellation: cancellation,
        onProgress: (received, total) async {
          expect(received, 0);
          expect(total, 10);
          started.complete();
          await gate.future;
        },
      ),
      throwsA(isA<http.RequestAbortedException>()),
    );
    await started.future;
    expect(cancellation.cancel(), isTrue);
    await failed;
    await server.connections.single.disconnected.future;
    expect(await temp.list().isEmpty, isTrue);
    gate.complete();
    // אותו client עדיין תקין; ביטול בקשה אינו סוגר הורדות אחרות.
    final result = await service.downloadToDownloads(
      server.uri,
      isAllowed: allow,
      targetDir: temp,
    );
    expect(await File(result.path).readAsBytes(), [7]);
  });

  for (final resumable in [false, true]) {
    test(
      'ביטול בזמן גוף ההורדה ${resumable ? 'שומר רק prefix מאומת ל-resume' : 'מוחק פלט חלקי'}',
      () async {
        late int remainingStart;
        final server = await serve((connection, request, number) {
          if (number == 1) {
            connection.respond(
              'HTTP/1.1 ${resumable ? '206 Partial Content' : '200 OK'}\r\n'
              'Content-Length: ${resumable ? 3 : 5}\r\n'
              '${resumable ? 'Content-Range: bytes 2-4/5\r\nETag: "v1"\r\n' : ''}'
              'Connection: close',
              [3],
            );
          } else {
            expect(
              request.toLowerCase(),
              contains('range: bytes=$remainingStart-'),
            );
            expect(request.toLowerCase(), contains('if-range: "v1"'));
            connection.respond(
              'HTTP/1.1 206 Partial Content\r\n'
              'Content-Length: ${5 - remainingStart}\r\n'
              'Content-Range: bytes $remainingStart-4/5\r\nETag: "v1"\r\n'
              'Connection: close',
              [1, 2, 3, 4, 5].skip(remainingStart).toList(),
              finish: true,
            );
          }
        });
        final dest = p.join(temp.path, 'book.db');
        if (resumable) {
          await File(dest).writeAsBytes([1, 2]);
          await File('$dest.resume').writeAsString('${server.uri}\n"v1"');
        }
        final service = PluginFileDownloadService();
        addTearDown(service.dispose);
        final cancellation = PluginDownloadCancellation();
        final firstChunk = Completer<void>();
        final progress = <int>[];
        final stopped = expectLater(
          service.downloadToPath(
            server.uri,
            dest,
            isAllowed: allow,
            resume: resumable,
            cancellation: cancellation,
            onProgress: (received, total) {
              expect(total, 5);
              progress.add(received);
              if (received == (resumable ? 3 : 1)) firstChunk.complete();
              if (received == (resumable ? 4 : 2)) cancellation.cancel();
            },
          ),
          throwsA(isA<http.RequestAbortedException>()),
        );
        await firstChunk.future;
        // מנת HTTP נוספת מגיעה רק אחרי שהלקוח קרא את הראשונה.
        server.connections.first.socket.add([4]);
        await stopped;
        await server.connections.first.disconnected.future;
        expect(progress.first, resumable ? 2 : 0);
        expect(progress.last, resumable ? 4 : 2);
        if (resumable) {
          final partial = await File(dest).readAsBytes();
          expect(partial, [1, 2, 3]);
          expect(
            await File('$dest.resume').readAsString(),
            '${server.uri}\n"v1"',
          );
          remainingStart = partial.length;
          final resumedProgress = <int>[];
          await service.downloadToPath(
            server.uri,
            dest,
            isAllowed: allow,
            resume: true,
            onProgress: (received, _) => resumedProgress.add(received),
          );
          expect(resumedProgress.first, 3);
          expect(resumedProgress.last, 5);
          expect(await File(dest).readAsBytes(), [1, 2, 3, 4, 5]);
          expect(await File('$dest.resume').exists(), isFalse);
        } else {
          expect(await temp.list().isEmpty, isTrue);
        }
      },
    );
  }

  test('גודל לא ידוע נשאר null ואינו מדווח כאפס', () async {
    final service = PluginFileDownloadService(
      client: MockClient.streaming(
        (_, _) async => http.StreamedResponse(
          Stream.value([1, 2, 3]),
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final values = <(int, int?)>[];
    final cancellation = PluginDownloadCancellation();
    await service.downloadToPath(
      Uri.parse('https://example.org/book.db'),
      p.join(temp.path, 'book.db'),
      isAllowed: allow,
      cancellation: cancellation,
      onProgress: (received, total) => values.add((received, total)),
    );
    expect(values, [(0, null), (3, null)]);
    expect(cancellation.cancel(), isFalse);
  });

  test('שרת שמתחיל משאב חדש מאפס את מונה ההתקדמות', () async {
    final uri = Uri.parse('https://example.org/book.db');
    final dest = p.join(temp.path, 'book.db');
    await File(dest).writeAsBytes([1, 2]);
    await File('$dest.resume').writeAsString('$uri\n"old"');
    final service = PluginFileDownloadService(
      client: MockClient((request) async {
        expect(request.headers['Range'], 'bytes=2-');
        expect(request.headers['If-Range'], '"old"');
        return http.Response.bytes([4, 5, 6], 200, headers: {'etag': '"new"'});
      }),
    );
    addTearDown(service.dispose);
    final values = <(int, int?)>[];
    await service.downloadToPath(
      uri,
      dest,
      isAllowed: allow,
      resume: true,
      onProgress: (received, total) => values.add((received, total)),
    );
    expect(values, [(0, 3), (3, 3)]);
    expect(await File(dest).readAsBytes(), [4, 5, 6]);
  });

  test('416 על prefix מלא מדווח סיום ואינו מאפשר ביטול מאוחר', () async {
    final uri = Uri.parse('https://example.org/book.db');
    final dest = p.join(temp.path, 'book.db');
    await File(dest).writeAsBytes([1, 2, 3]);
    await File('$dest.resume').writeAsString('$uri\n"v1"');
    final service = PluginFileDownloadService(
      client: MockClient(
        (_) async =>
            http.Response('', 416, headers: {'content-range': 'bytes */3'}),
      ),
    );
    addTearDown(service.dispose);
    final values = <(int, int?)>[];
    final cancellation = PluginDownloadCancellation();
    await service.downloadToPath(
      uri,
      dest,
      isAllowed: allow,
      resume: true,
      cancellation: cancellation,
      onProgress: (received, total) => values.add((received, total)),
    );
    expect(values, [(3, 3)]);
    expect(cancellation.cancel(), isFalse);
    expect(await File(dest).readAsBytes(), [1, 2, 3]);
    expect(await File('$dest.resume').exists(), isFalse);
  });

  test('wait שבוטל צופה גם בכשל מאוחר של העבודה', () async {
    for (final cancelBeforeWait in [false, true]) {
      final cancellation = PluginDownloadCancellation();
      final work = Completer<void>();
      if (cancelBeforeWait) cancellation.cancel();
      final stopped = expectLater(
        cancellation.wait(work.future),
        throwsA(isA<http.RequestAbortedException>()),
      );
      if (!cancelBeforeWait) cancellation.cancel();
      await stopped;
      work.completeError(StateError('late permission result'));
      await Future<void>.delayed(Duration.zero);
      cancellation.dispose();
    }
  });
}

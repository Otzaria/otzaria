import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/semantic_search/engine/keyed_vectors_updater.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria_search/semantic_search.dart';
import 'package:path/path.dart' as p;

SemanticUpdateProgress _progress(int done) => SemanticUpdateProgress.fromJson({
  'state': 'running',
  'phase': 'download',
  'packages_total': 1,
  'packages_done': 0,
  'bytes_total': 100,
  'bytes_done': done,
});

SemanticUpdateOutcome _outcome(int downloaded) =>
    SemanticUpdateOutcome.fromJson({
      'updated': true,
      'packages': const <Object?>[],
      'downloaded_bytes': downloaded,
    });

// The updates below run in the worker isolate, so they are top-level functions
// and report through files.

/// Copies the local file to `out` in many event-loop turns.
Future<SemanticUpdateOutcome> _copy(KeyedVectorsRequest request) async {
  request.onProgress?.call(_progress(0));
  final out = File(p.join(request.vectorsDir, 'out')).openWrite();
  await for (final chunk in request.localFiles.values.single.openRead()) {
    out.add(chunk);
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  await out.close();
  File(p.join(request.vectorsDir, 'done')).createSync();
  request.onProgress?.call(_progress(100));
  return _outcome(100);
}

Future<SemanticUpdateOutcome> _untilCancelled(
  KeyedVectorsRequest request,
) async {
  request.onProgress?.call(_progress(1));
  final cancelled = Completer<void>();
  request.cancel.onCancel(cancelled.complete);
  await cancelled.future;
  throw const SemanticFailure(SemanticFailureKind.cancelled, 'stopped');
}

Future<SemanticUpdateOutcome> _describe(KeyedVectorsRequest request) async {
  File(p.join(request.vectorsDir, 'request')).writeAsStringSync(
    [
      request.libraryVersion,
      request.libraryTag,
      request.catalogue,
      request.localFiles.map((url, file) => MapEntry(url, file.path)),
      request.fromDrive,
      request.checkOnly,
      request.client is http.Client,
    ].join('\n'),
  );
  return _outcome(0);
}

/// Reads the URL in the catalogue field through the request's client.
Future<SemanticUpdateOutcome> _fetch(KeyedVectorsRequest request) async =>
    _outcome(
      (await request.client!.get(Uri.parse(request.catalogue)))
          .bodyBytes
          .length,
    );

final bool _hasOpenssl = () {
  try {
    return Process.runSync('openssl', ['version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('keyed_isolate'));
  tearDown(() => dir.deleteSync(recursive: true));

  KeyedVectorsRequest request({
    SemanticCancelHandle? cancel,
    void Function(SemanticUpdateProgress progress)? onProgress,
    Map<String, File> localFiles = const {},
    String catalogue = '{}',
  }) => KeyedVectorsRequest(
    vectorsDir: dir.path,
    libraryVersion: 44,
    libraryTag: 'v44-20261218123905',
    catalogue: catalogue,
    localFiles: localFiles,
    checkOnly: true,
    cancel: cancel ?? SemanticCancelHandle(),
    onProgress: onProgress,
  );

  test('the download goes on while the UI isolate is busy', () async {
    final source = File(p.join(dir.path, 'source'))
      ..writeAsBytesSync(List.filled(2 << 20, 7));
    final done = File(p.join(dir.path, 'done'));
    final seen = <int>[];
    bool? finishedMeanwhile;
    final outcome = await runInDownloadIsolate(
      request(
        localFiles: {'https://example.org/model': source},
        onProgress: (progress) {
          seen.add(progress.bytesDone);
          if (finishedMeanwhile != null) return;
          // A frame that takes long: nothing else runs on this isolate.
          final frame = Stopwatch()..start();
          while (!done.existsSync() && frame.elapsed.inSeconds < 20) {
            sleep(const Duration(milliseconds: 5));
          }
          finishedMeanwhile = done.existsSync();
        },
      ),
      update: _copy,
    );
    expect(finishedMeanwhile, isTrue);
    expect(seen, [0, 100]);
    expect(outcome.downloadedBytes, 100);
    expect(File(p.join(dir.path, 'out')).lengthSync(), 2 << 20);
  });

  test('a cancel reaches the download, and its failure comes back', () async {
    final cancel = SemanticCancelHandle();
    await expectLater(
      runInDownloadIsolate(
        request(cancel: cancel, onProgress: (_) => cancel.cancel()),
        update: _untilCancelled,
      ),
      throwsA(
        isA<SemanticFailure>()
            .having((f) => f.kind, 'kind', SemanticFailureKind.cancelled)
            .having((f) => f.message, 'message', 'stopped'),
      ),
    );
  });

  test('cancelling before the isolate is ready skips the update', () async {
    final cancel = SemanticCancelHandle();
    final update = runInDownloadIsolate(
      request(cancel: cancel),
      update: _describe,
    );
    cancel.cancel();
    await expectLater(
      update,
      throwsA(
        isA<SemanticFailure>().having(
          (failure) => failure.kind,
          'kind',
          SemanticFailureKind.cancelled,
        ),
      ),
    );
    expect(File(p.join(dir.path, 'request')).existsSync(), isFalse);
  });

  test('the whole request crosses, with a network client', () async {
    await runInDownloadIsolate(
      request(localFiles: {'https://example.org/model': File('model.onnx')}),
      update: _describe,
    );
    expect(File(p.join(dir.path, 'request')).readAsStringSync().split('\n'), [
      '44',
      'v44-20261218123905',
      '{}',
      '{https://example.org/model: model.onnx}',
      'false',
      'true',
      'true',
    ]);
  });

  test('the isolate trusts the CAs the app ships', () async {
    final key = p.join(dir.path, 'key.pem');
    final cert = p.join(dir.path, 'cert.pem');
    final made = Process.runSync('openssl', [
      ...['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2'],
      ...['-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost'],
      ...['-addext', 'extendedKeyUsage=serverAuth'],
      ...['-keyout', key, '-out', cert],
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    final server = await HttpServer.bindSecure(
      'localhost',
      0,
      SecurityContext()
        ..useCertificateChain(cert)
        ..usePrivateKey(key),
    );
    addTearDown(() => server.close(force: true));
    server.listen(
      (r) => r.response
        ..write('hello')
        ..close(),
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'flutter/assets',
      (_) async => ByteData.sublistView(File(cert).readAsBytesSync()),
    );
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));

    final outcome = await runInDownloadIsolate(
      request(catalogue: 'https://localhost:${server.port}/'),
      update: _fetch,
    );
    expect(outcome.downloadedBytes, 5);
  }, skip: _hasOpenssl ? null : 'needs openssl');
}

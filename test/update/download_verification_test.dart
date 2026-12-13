import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/my_update_widget.dart';
import 'package:otzaria/update/signature/release_verification.dart';
import 'package:path/path.dart' as p;

/// The in-app update must verify the downloaded bytes BEFORE they become the installer file
/// or are extracted, and a refused download must leave nothing behind.
void main() {
  late HttpServer server;
  late Directory tmp;
  final payload = Uint8List.fromList(List.generate(4096, (i) => i % 251));

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response.add(payload);
      request.response.close();
    });
    tmp = Directory.systemTemp.createTempSync('download_verify_');
  });

  tearDown(() async {
    await server.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  String url(String name) => 'http://127.0.0.1:${server.port}/$name';

  test('without a verifier the behaviour is unchanged', () async {
    final target = File(p.join(tmp.path, 'a.bin'));
    await downloadReleaseFile(target, url('a.bin'), 'otzaria');
    expect(target.readAsBytesSync(), payload);
  });

  test(
    'a passing verifier sees the downloaded bytes and the file is kept',
    () async {
      final target = File(p.join(tmp.path, 'b.bin'));
      Uint8List? seen;
      await downloadReleaseFile(
        target,
        url('b.bin'),
        'otzaria',
        verify: (file) async => seen = file.readAsBytesSync(),
      );
      expect(seen, payload);
      expect(target.readAsBytesSync(), payload);
      expect(File('${target.path}.part').existsSync(), isFalse);
    },
  );

  test(
    'a refusing verifier leaves no installer file and no partial file',
    () async {
      final target = File(p.join(tmp.path, 'c.bin'));
      await expectLater(
        downloadReleaseFile(
          target,
          url('c.bin'),
          'otzaria',
          verify: (file) async => throw ReleaseVerificationException(
            ReleaseVerificationFailure.mismatch,
            'test',
          ),
        ),
        throwsA(isA<ReleaseVerificationException>()),
      );
      expect(target.existsSync(), isFalse);
      expect(File('${target.path}.part').existsSync(), isFalse);
    },
  );

  test(
    'a refused download does not replace an older good file with the same name',
    () async {
      final target = File(p.join(tmp.path, 'd.bin'))
        ..writeAsStringSync('previous good installer');
      await expectLater(
        downloadReleaseFile(
          target,
          url('d.bin'),
          'otzaria',
          verify: (file) async => throw ReleaseVerificationException(
            ReleaseVerificationFailure.badSignature,
            'test',
          ),
        ),
        throwsA(isA<ReleaseVerificationException>()),
      );
      expect(target.readAsStringSync(), 'previous good installer');
    },
  );

  test('a zip is not extracted when the verifier refuses it', () async {
    final target = File(p.join(tmp.path, 'e.zip'));
    await expectLater(
      downloadReleaseFile(
        target,
        url('e.zip'),
        'otzaria-extract-target',
        verify: (file) async => throw ReleaseVerificationException(
          ReleaseVerificationFailure.mismatch,
          'test',
        ),
      ),
      throwsA(isA<ReleaseVerificationException>()),
    );
    expect(
      Directory(p.join(tmp.path, 'otzaria-extract-target')).existsSync(),
      isFalse,
    );
  });

  test('downloadVerifierFor takes the asset name from the URL (including a plus sign)', () async {
    final seen = <String>[];
    final verifier = _RecordingVerifier(seen);
    final callback = verifier.downloadVerifierFor(
      'https://github.com/x/releases/download/1.0%2B5/otzaria-1.0-windows.exe',
    );
    await callback(File(p.join(tmp.path, 'x')));
    expect(seen, ['otzaria-1.0-windows.exe']);
  });
}

class _RecordingVerifier extends ReleaseVerifier {
  _RecordingVerifier(this.seen)
    : super(
        releaseTag: 't',
        releaseAssets: const [],
        fetch: _never,
        pinnedFingerprints: const [],
      );

  final List<String> seen;

  static Future<Uint8List> _never(Uri url, {required int maxBytes}) =>
      throw UnimplementedError();

  @override
  Future<VerifiedFile?> verifyFile(
    File file,
    String assetName, {
    Iterable<String>? platforms,
    Iterable<String>? architectures,
  }) async {
    seen.add(assetName);
    return null;
  }
}

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor_io.dart';
import 'package:path/path.dart' as p;

import '../../empty_library/library_package_test_support.dart';
import '../../support/zstd_test_lib.dart';

void main() {
  late Directory tmp;
  final lib = openZstdForTests();
  final skip = lib == null ? 'libzstd אינו זמין' : null;
  setUp(() => tmp = Directory.systemTemp.createTempSync('zstd_source_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Uint8List payload(int size) => Uint8List.fromList(
    List.generate(size, (i) => (i * 31 + i ~/ 977) & 0xFF),
  );

  String writeArchive(Uint8List bytes) {
    final path = p.join(tmp.path, 'patch.zst');
    File(path).writeAsBytesSync(bytes);
    return path;
  }

  String hex(List<int> bytes) => sha256.convert(bytes).toString();

  test('מחזיר sha256 וגודל של הארכיון יחד עם הפלט, בקריאה אחת', () async {
    final data = payload(3 * 1024 * 1024 + 17);
    final archive = zstdCompress(lib!, data);
    final src = writeArchive(archive);
    final out = p.join(tmp.path, 'out.db');

    final result = await decompressSourceVerifiedForTest(src, out, lib);

    expect(result.sourceBytes, archive.length);
    expect(result.sourceSha256, hex(archive));
    expect(result.bytesWritten, data.length);
    expect(result.sha256, hex(data));
    expect(File(out).readAsBytesSync(), data);
  }, skip: skip);

  test('ארכיון של כמה frames: כל בייטי הקלט נספרים ונחתמים', () async {
    final a = payload(200000);
    final b = payload(50000);
    final archive = Uint8List.fromList([
      ...zstdCompress(lib!, a),
      ...zstdCompress(lib, b),
    ]);
    final src = writeArchive(archive);

    final result = await decompressSourceVerifiedForTest(
      src,
      p.join(tmp.path, 'out.db'),
      lib,
    );

    expect(result.sourceBytes, archive.length);
    expect(result.sourceSha256, hex(archive));
    expect(result.sha256, hex([...a, ...b]));
  }, skip: skip);

  test('ארכיון קטוע: FormatException והפלט נמחק', () async {
    final archive = zstdCompress(lib!, payload(1 << 20));
    final src = writeArchive(archive.sublist(0, archive.length ~/ 2));
    final out = p.join(tmp.path, 'out.db');

    await expectLater(
      decompressSourceVerifiedForTest(src, out, lib),
      throwsFormatException,
    );

    expect(File(out).existsSync(), isFalse);
  }, skip: skip);

  test('חריגה מ-maxOutputBytes: נזרקת והפלט נמחק', () async {
    final src = writeArchive(zstdCompress(lib!, payload(1 << 20)));
    final out = p.join(tmp.path, 'out.db');

    await expectLater(
      decompressSourceVerifiedForTest(src, out, lib, maxOutputBytes: 1000),
      throwsA(isA<ZstdOutputLimitExceeded>()),
    );

    expect(File(out).existsSync(), isFalse);
  }, skip: skip);
}

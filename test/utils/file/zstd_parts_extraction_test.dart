import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor_io.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../../empty_library/library_package_test_support.dart';
import '../../support/zstd_test_lib.dart';

/// חילוץ ישיר מחלקי ארכיון מפוצל, בלי לחבר אותם לקובץ אחד (size-unpack).
void main() {
  late Directory tmp;
  final lib = openZstdForTests();
  final skip = lib == null && !codecTestsRequired ? 'libzstd אינו זמין' : null;
  setUp(() => tmp = Directory.systemTemp.createTempSync('zstd_parts_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Uint8List payload(int size) => Uint8List.fromList(
    List.generate(size, (i) => (i * 31 + i ~/ 977) & 0xFF),
  );

  String hex(List<int> bytes) => sha256.convert(bytes).toString();

  /// כותב את [archive] בחלקים בגודל [partSize] (האחרון קצר יותר).
  List<String> writeParts(Uint8List archive, int partSize) => [
    for (var start = 0, i = 0; start < archive.length; start += partSize, i++)
      (File(p.join(tmp.path, 'a.zst.part-00$i'))..writeAsBytesSync(
            Uint8List.sublistView(
              archive,
              start,
              (start + partSize).clamp(0, archive.length),
            ),
          ))
          .path,
  ];

  test('החלקים מחולצים כארכיון אחד, זהה בייט-לבייט', () async {
    final data = payload(3 * 1024 * 1024 + 17);
    final archive = zstdCompress(lib!, data);
    // חלוקה שחוצה גושי קריאה ואת גבולות הבלוקים של zstd.
    final parts = writeParts(archive, archive.length ~/ 3 + 1);
    expect(parts, hasLength(3));
    final out = p.join(tmp.path, 'out.db');

    final result = await decompressPartsForTest(
      parts,
      out,
      lib,
      expectedSize: archive.length,
      expectedSha256: hex(archive),
    );

    expect(result.bytesWritten, data.length);
    expect(File(out).readAsBytesSync(), data);
    // החלקים נשמרים: מחיקתם באחריות הקורא, אחרי פרסום ה-DB.
    for (final part in parts) {
      expect(File(part).existsSync(), isTrue);
    }
  }, skip: skip);

  test('בית פגום בחלק השני → PatchDownloadException והפלט נמחק', () async {
    final data = payload(400000);
    final archive = zstdCompress(lib!, data);
    final parts = writeParts(archive, archive.length ~/ 2 + 1);
    final expected = hex(archive);
    // בית בתוך תוכן ה-frame: zstd עשוי לפענח אותו בלי שגיאה, וה-sha256 של
    // השלם הוא שתופס אותו.
    final second = File(parts[1]).readAsBytesSync();
    second[second.length ~/ 2] ^= 0x01;
    File(parts[1]).writeAsBytesSync(second);
    final out = p.join(tmp.path, 'out.db');

    await expectLater(
      decompressPartsForTest(
        parts,
        out,
        lib,
        expectedSize: archive.length,
        expectedSha256: expected,
      ),
      throwsA(anyOf(isA<PatchDownloadException>(), isA<FormatException>())),
    );
    expect(File(out).existsSync(), isFalse);
  }, skip: skip);

  test('sha256 שגוי של השלם → PatchDownloadException והפלט נמחק', () async {
    final data = payload(300000);
    final archive = zstdCompress(lib!, data);
    final parts = writeParts(archive, archive.length ~/ 2 + 1);
    final out = p.join(tmp.path, 'out.db');

    await expectLater(
      decompressPartsForTest(
        parts,
        out,
        lib,
        expectedSize: archive.length,
        expectedSha256: 'a' * 64,
      ),
      throwsA(
        isA<PatchDownloadException>().having(
          (e) => e.message,
          'message',
          LibraryUpdaterMessages.current.joinedArchiveHashMismatch,
        ),
      ),
    );
    expect(File(out).existsSync(), isFalse);
  }, skip: skip);

  test('גודל שגוי של השלם → PatchDownloadException', () async {
    final data = payload(300000);
    final archive = zstdCompress(lib!, data);
    final parts = writeParts(archive, archive.length ~/ 2 + 1);
    final out = p.join(tmp.path, 'out.db');

    await expectLater(
      decompressPartsForTest(
        parts,
        out,
        lib,
        expectedSize: archive.length + 1,
        expectedSha256: hex(archive),
      ),
      throwsA(isA<PatchDownloadException>()),
    );
    expect(File(out).existsSync(), isFalse);
  }, skip: skip);

  test('ביטול בין חלקים → PatchDownloadCancelled, החלקים נשמרים', () async {
    final data = payload(2 * 1024 * 1024);
    final archive = zstdCompress(lib!, data);
    final parts = writeParts(archive, archive.length ~/ 2 + 1);
    final out = p.join(tmp.path, 'out.db');
    var checks = 0;

    await expectLater(
      decompressPartsForTest(
        parts,
        out,
        lib,
        expectedSize: archive.length,
        expectedSha256: hex(archive),
        isCancelled: () => ++checks > 6,
      ),
      throwsA(isA<PatchDownloadCancelled>()),
    );
    expect(File(out).existsSync(), isFalse);
    for (final part in parts) {
      expect(File(part).existsSync(), isTrue);
    }
  }, skip: skip);
}

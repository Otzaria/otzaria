import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/library_update/mirror/library_mirror_patch_downloader.dart';
import 'package:otzaria/library_update/services/streaming_patch_downloader.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor_io.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    hide StreamingPatchDownloader;

import '../../empty_library/library_package_test_support.dart';
import '../../support/zstd_test_lib.dart';

const _url =
    'https://github.com/Otzaria/SeforimLibrary/releases/download/v2/'
    'patch-v1-v2.db.zst';
const _otherUrl =
    'https://github.com/Otzaria/SeforimLibrary/releases/download/v2/'
    'other.db.zst';

void main() {
  late Directory root;
  late Directory cache;
  late String mirrorFile;
  late Uint8List payload;
  late Uint8List archive;
  late List<String> sources;
  final lib = openZstdForTests();
  final skip = lib == null ? 'libzstd אינו זמין' : null;

  setUp(() {
    root = Directory.systemTemp.createTempSync('mirror_patch_downloader');
    cache = Directory(p.join(root.path, 'cache'));
    mirrorFile = p.join(root.path, 'mirror', 'files', 'patch-v1-v2.db.zst');
    sources = [];
    if (lib == null) return;
    payload = Uint8List.fromList(
      List.generate(400000, (i) => (i * 31 + i ~/ 977) & 0xFF),
    );
    archive = zstdCompress(lib, payload);
    File(mirrorFile)
      ..createSync(recursive: true)
      ..writeAsBytesSync(archive);
  });
  tearDown(() => root.deleteSync(recursive: true));

  String hex(List<int> bytes) => sha256.convert(bytes).toString();

  PatchFileEntry entry({
    String? sha,
    int? size,
    String? outputSha,
    int? outputSize,
  }) => PatchFileEntry(
    file: 'patch-v1-v2.db.zst',
    compression: 'zstd',
    sha256: sha ?? hex(archive),
    size: size ?? archive.length,
    uncompressedSha256: outputSha ?? hex(payload),
    uncompressedSize: outputSize ?? payload.length,
  );

  LibraryMirror mirror({int? indexSize}) => LibraryMirror.parse(
    p.join(root.path, 'mirror'),
    {
      'formatVersion': 1,
      'repositories': <String, Object?>{},
      'files': {
        _url: {
          'path': 'files/patch-v1-v2.db.zst',
          'size': indexSize ?? archive.length,
        },
      },
    },
  );

  /// [afterRead] מדמה כונן שהשתנה באמצע הקריאה: משנה את מה שהמחלץ דיווח.
  LibraryMirrorPatchDownloader build(
    LibraryMirror source, {
    SourceVerifiedExtraction Function(SourceVerifiedExtraction)? afterRead,
  }) => LibraryMirrorPatchDownloader(
    mirror: source,
    httpClient: LibraryMirrorHttpClient(source),
    extractor:
        (
          sourcePath,
          outputPath, {
          required maxOutputBytes,
          isCancelled,
          onProgress,
        }) async {
          sources.add(sourcePath);
          final result = await decompressSourceVerifiedForTest(
            sourcePath,
            outputPath,
            lib!,
            maxOutputBytes: maxOutputBytes,
            isCancelled: isCancelled,
            onBytesWritten: onProgress,
          );
          return afterRead?.call(result) ?? result;
        },
  );

  Future<String> extract(
    LibraryMirrorPatchDownloader downloader, {
    PatchFileEntry? patch,
    String url = _url,
    bool Function()? isCancelled,
    void Function(int, int)? onExtractionProgress,
    void Function(int, int)? onVerifyProgress,
  }) => downloader.downloadAndExtract(
    patchFile: patch ?? entry(),
    downloadUrl: url,
    destDir: cache,
    isCancelled: isCancelled,
    onExtractionProgress: onExtractionProgress,
    onVerifyProgress: onVerifyProgress,
  );

  /// כל מה שהניסיון עלול להשאיר בקאש חוץ מהפלט שאומת ומקובץ ה-lock הקבוע.
  List<String> leftovers() => cache.existsSync()
      ? [
          for (final entity in cache.listSync())
            if (p.basename(entity.path) != 'patch-v1-v2.db' &&
                !entity.path.endsWith('.lock'))
              p.basename(entity.path),
        ]
      : const [];

  test('מחלץ ישירות מקובץ הכונן: אותו פלט כמו העתקה ואז חילוץ', () async {
    final source = mirror();
    final direct = await extract(build(source));

    final copyCache = Directory(p.join(root.path, 'copy-cache'));
    final copied =
        await StreamingPatchDownloader(
          httpClient: LibraryMirrorHttpClient(source),
          extractor:
              (
                archivePath,
                outputPath, {
                required maxOutputBytes,
                isCancelled,
                onProgress,
              }) => decompressForTest(
                archivePath,
                outputPath,
                lib!,
                maxOutputBytes: maxOutputBytes,
                isCancelled: isCancelled,
                onBytesWritten: onProgress,
                hashOutput: true,
              ),
        ).downloadAndExtract(
          patchFile: entry(),
          downloadUrl: _url,
          destDir: copyCache,
        );

    expect(File(direct).readAsBytesSync(), payload);
    expect(File(direct).readAsBytesSync(), File(copied).readAsBytesSync());
    // הארכיון נקרא מהכונן עצמו ולא הועתק לקאש.
    expect(sources, [mirrorFile]);
    expect(leftovers(), isEmpty);
    expect(File(mirrorFile).readAsBytesSync(), archive);
  }, skip: skip);

  test('מדווח התקדמות חילוץ ואימות סופי', () async {
    final extraction = <(int, int)>[];
    final verification = <(int, int)>[];

    await extract(
      build(mirror()),
      onExtractionProgress: (written, total) =>
          extraction.add((written, total)),
      onVerifyProgress: (done, total) => verification.add((done, total)),
    );

    final total = payload.length;
    expect(extraction.first, (0, total));
    expect(extraction.last, (total, total));
    expect(verification, [(total, total)]);
  }, skip: skip);

  test('sha256 של הארכיון שאינו תואם ל-manifest נדחה בלי קבצים', () async {
    await expectLater(
      extract(build(mirror()), patch: entry(sha: 'a' * 64)),
      throwsA(isA<PatchDownloadException>()),
    );

    expect(leftovers(), isEmpty);
    expect(File(p.join(cache.path, 'patch-v1-v2.db')).existsSync(), isFalse);
    expect(File(mirrorFile).readAsBytesSync(), archive);
  }, skip: skip);

  test('גודל ארכיון שאינו תואם ל-manifest נדחה לפני החילוץ', () async {
    await expectLater(
      extract(build(mirror()), patch: entry(size: archive.length + 1)),
      throwsA(isA<PatchDownloadException>()),
    );

    expect(sources, isEmpty);
    expect(leftovers(), isEmpty);
  }, skip: skip);

  test('קובץ בכונן שגודלו שונה מהאינדקס נחשב לא זמין', () async {
    await expectLater(
      extract(build(mirror(indexSize: archive.length + 5))),
      throwsA(isA<LibraryMirrorException>()),
    );

    expect(sources, isEmpty);
    expect(leftovers(), isEmpty);
  }, skip: skip);

  test('ארכיון שנפגם בכונן נדחה בלי פלט חלקי', () async {
    final damaged = Uint8List.fromList(archive)..[archive.length ~/ 2] ^= 0xFF;
    File(mirrorFile).writeAsBytesSync(damaged);

    await expectLater(
      extract(build(mirror())),
      throwsA(isA<PatchDownloadException>()),
    );

    expect(leftovers(), isEmpty);
    expect(File(p.join(cache.path, 'patch-v1-v2.db')).existsSync(), isFalse);
  }, skip: skip);

  test('sha256 של הפלט שאינו תואם נדחה בלי פלט חלקי', () async {
    await expectLater(
      extract(build(mirror()), patch: entry(outputSha: 'b' * 64)),
      throwsA(isA<PatchDownloadException>()),
    );

    expect(leftovers(), isEmpty);
    expect(File(p.join(cache.path, 'patch-v1-v2.db')).existsSync(), isFalse);
  }, skip: skip);

  test('פלט גדול ממה שה-manifest הצהיר נעצר ונדחה', () async {
    await expectLater(
      extract(build(mirror()), patch: entry(outputSize: payload.length - 1)),
      throwsA(isA<PatchDownloadException>()),
    );

    expect(leftovers(), isEmpty);
    expect(File(p.join(cache.path, 'patch-v1-v2.db')).existsSync(), isFalse);
  }, skip: skip);

  test('ביטול באמצע החילוץ: PatchDownloadCancelled ובלי קבצים', () async {
    var cancelled = false;

    await expectLater(
      extract(
        build(mirror()),
        isCancelled: () => cancelled,
        onExtractionProgress: (written, total) => cancelled = true,
      ),
      throwsA(isA<PatchDownloadCancelled>()),
    );

    expect(leftovers(), isEmpty);
    expect(File(p.join(cache.path, 'patch-v1-v2.db')).existsSync(), isFalse);
  }, skip: skip);

  test('כונן שגדל באמצע הקריאה: גודל הקלט שנקרא נדחה בלי פלט', () async {
    final grown = build(
      mirror(),
      afterRead: (r) => SourceVerifiedExtraction(
        bytesWritten: r.bytesWritten,
        sha256: r.sha256,
        sourceBytes: r.sourceBytes + 1,
        sourceSha256: r.sourceSha256,
      ),
    );

    await expectLater(extract(grown), throwsA(isA<PatchDownloadException>()));

    expect(leftovers(), isEmpty);
    expect(File(p.join(cache.path, 'patch-v1-v2.db')).existsSync(), isFalse);
  }, skip: skip);

  test('כונן ששונה באמצע הקריאה: sha256 שנקרא נדחה בלי פלט', () async {
    final changed = build(
      mirror(),
      afterRead: (r) => SourceVerifiedExtraction(
        bytesWritten: r.bytesWritten,
        sha256: r.sha256,
        sourceBytes: r.sourceBytes,
        sourceSha256: 'c' * 64,
      ),
    );

    await expectLater(extract(changed), throwsA(isA<PatchDownloadException>()));

    expect(leftovers(), isEmpty);
    expect(File(p.join(cache.path, 'patch-v1-v2.db')).existsSync(), isFalse);
  }, skip: skip);

  test('כתובת שאינה במראה עוברת למנגנון הרגיל ואינה מחלצת', () async {
    await expectLater(
      extract(build(mirror()), url: _otherUrl),
      throwsA(isA<Exception>()),
    );

    expect(sources, isEmpty);
  }, skip: skip);
}

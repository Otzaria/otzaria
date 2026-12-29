import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/utils/file/download_space.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

void main() {
  late Directory dir;
  late String dest;
  late PatchDownloader downloader;
  const identity = 'v31';
  const split = SplitAsset(
    archive: 'seforim.db.zst',
    size: 70,
    sha256: 'whole',
    manifestName: 'seforim.db.zst.manifest.json',
    parts: [
      SplitAssetPart(
        name: 'part-0',
        size: 50,
        sha256: 'first',
        downloadUrl: 'x',
      ),
      SplitAssetPart(
        name: 'part-1',
        size: 20,
        sha256: 'second',
        downloadUrl: 'y',
      ),
    ],
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('download_space_test');
    dest = '${dir.path}/seforim.db.zst';
    downloader = PatchDownloader(decompress: (_) async => null);
  });
  tearDown(() {
    downloader.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<DownloadSpace> needed() => additionalDownloadSpace(
    downloader: downloader,
    destPath: dest,
    identity: identity,
    url: 'x',
    size: split.size,
    split: split,
  );

  void cache(String file, int length, String token, [String? etag]) {
    File(file).writeAsBytesSync(List.filled(length, 0));
    File(PatchDownloader.resumeSidecarPath(file)).writeAsStringSync(
      etag == null ? token : '$token\n$etag',
    );
  }

  test(
    'הורדה חדשה שומרת מקום לחלקים בלבד: הם נקראים בחילוץ בלי ארכיון מחובר',
    () async {
      expect(await needed(), (peak: 70, retained: 70));
    },
  );

  test('חלק שלם וחלקי עם validator מזוכים לפי הטוקן שלהם', () async {
    cache(PatchDownloader.splitPartPath(dest, 0), 50, 'v31|part-0|first');
    cache(
      PatchDownloader.splitPartPath(dest, 1),
      10,
      'v31|part-1|second',
      '"e"',
    );
    expect(await needed(), (peak: 10, retained: 10));
  });

  test('חלקים מלאים אינם דורשים מקום נוסף: אין עותק מחובר', () async {
    cache(PatchDownloader.splitPartPath(dest, 0), 50, 'v31|part-0|first');
    cache(PatchDownloader.splitPartPath(dest, 1), 20, 'v31|part-1|second');
    expect(await needed(), (peak: 0, retained: 0));
  });

  test('קובץ חיבור שנקטע אינו מזוכה כעותק שניתן להמשך', () async {
    File('$dest.joining').writeAsBytesSync(List.filled(60, 0));
    expect(await needed(), (peak: 70, retained: 70));
  });

  test(
    'חלקי עם validator חלש, חלקי מטוקן אחר וחלק ארוך מדי אינם מזוכים',
    () async {
      cache(
        PatchDownloader.splitPartPath(dest, 0),
        40,
        'v30|part-0|first',
        '"e"',
      );
      cache(
        PatchDownloader.splitPartPath(dest, 1),
        10,
        'v31|part-1|second',
        'W/"e"',
      );
      expect(await needed(), (peak: 70, retained: 70));
      cache(PatchDownloader.splitPartPath(dest, 0), 51, 'v31|part-0|first');
      expect(await needed(), (peak: 70, retained: 70));
    },
  );

  test(
    'חלק בגודל מלא מזוכה גם בלי סימון תואם: המוריד מאמת ומאמץ אותו',
    () async {
      cache(PatchDownloader.splitPartPath(dest, 0), 50, 'v30|part-0|first');
      File(PatchDownloader.splitPartPath(dest, 1)).writeAsBytesSync(
        List.filled(20, 0),
      );
      expect(await needed(), (peak: 0, retained: 0));
    },
  );

  test(
    'אחרי invalidateSplitParts החלקים השלמים אינם נספרים שוב, והמוריד משתמש בהם בלי רשת',
    () async {
      final first = List<int>.generate(50, (i) => i);
      final second = List<int>.generate(20, (i) => 100 + i);
      final real = SplitAsset(
        archive: 'seforim.db.zst',
        size: 70,
        sha256: sha256.convert([...first, ...second]).toString(),
        manifestName: 'seforim.db.zst.manifest.json',
        parts: [
          SplitAssetPart(
            name: 'part-0',
            size: 50,
            sha256: sha256.convert(first).toString(),
            downloadUrl: 'https://example.invalid/part-0',
          ),
          SplitAssetPart(
            name: 'part-1',
            size: 20,
            sha256: sha256.convert(second).toString(),
            downloadUrl: 'https://example.invalid/part-1',
          ),
        ],
      );
      for (final (i, bytes) in [(0, first), (1, second)]) {
        final part = real.parts[i];
        cache(
          PatchDownloader.splitPartPath(dest, i),
          0,
          '$identity|${part.name}|${part.sha256}',
        );
        File(PatchDownloader.splitPartPath(dest, i)).writeAsBytesSync(bytes);
      }
      // החילוץ נכשל: החלקים נשמרים, סימוני האימות שלהם נמחקים.
      await PatchDownloader.invalidateSplitParts(dest);

      Future<DownloadSpace> space() => additionalDownloadSpace(
        downloader: downloader,
        destPath: dest,
        identity: identity,
        url: 'x',
        size: real.size,
        split: real,
      );
      expect(await space(), (peak: 0, retained: 0));
      expect(
        await hasReusableDownload(
          destPath: dest,
          identity: identity,
          size: real.size,
          split: real,
        ),
        isTrue,
      );

      var requests = 0;
      final offline = PatchDownloader(
        decompress: (_) async => null,
        httpClient: MockClient((_) async {
          requests++;
          return http.Response('', 500);
        }),
        networkRetryDelays: const [],
      );
      addTearDown(offline.dispose);
      final paths = await offline.downloadSplitParts(
        split: real,
        destPath: dest,
        resumeToken: identity,
      );
      expect(requests, 0);
      expect(paths, hasLength(2));
    },
  );

  group('הרכבת טווחים בהורדה מפוצלת', () {
    const mib = 1 << 20;
    const gib = 1 << 30;
    const bigSplit = SplitAsset(
      archive: 'seforim.db.zst',
      size: gib + 20 * mib,
      sha256: 'whole',
      manifestName: 'seforim.db.zst.manifest.json',
      parts: [
        SplitAssetPart(
          name: 'part-0',
          size: gib,
          sha256: 'first',
          downloadUrl: 'https://example.invalid/part-0',
        ),
        SplitAssetPart(
          name: 'part-1',
          size: 20 * mib,
          sha256: 'second',
          downloadUrl: 'https://example.invalid/part-1',
        ),
      ],
    );

    Future<DownloadSpace> bigNeeded() => additionalDownloadSpace(
      downloader: downloader,
      destPath: dest,
      identity: identity,
      url: 'x',
      size: bigSplit.size,
      split: bigSplit,
    );

    test('השיא כולל את העותק של הטווח הגדול בזמן ההרכבה', () async {
      // 4 חיבורים על חלק של 1GiB: הטווח האחרון (256MiB) מועתק ליעד לפני
      // שקובץ הטווח נמחק.
      expect(
        downloader.segmentAssemblyOverhead(
          destPath: PatchDownloader.splitPartPath(dest, 0),
          url: bigSplit.parts[0].downloadUrl,
          expectedSize: gib,
        ),
        256 * mib,
      );
      expect(await bigNeeded(), (
        peak: bigSplit.size + 256 * mib,
        retained: bigSplit.size,
      ));
    });

    test('חלק גדול שכבר שלם אינו דורש מקום להרכבה', () async {
      final part = File(PatchDownloader.splitPartPath(dest, 0));
      part.createSync();
      part.openSync(mode: FileMode.write)
        ..truncateSync(gib)
        ..closeSync();
      expect(await bigNeeded(), (peak: 20 * mib, retained: 20 * mib));
    });

    test('קובץ יחיד שיורד בטווחים שומר מקום להרכבה', () async {
      expect(
        await additionalDownloadSpace(
          downloader: downloader,
          destPath: dest,
          identity: identity,
          size: gib,
          url: 'https://example.invalid/seforim.db.zst',
        ),
        (peak: gib + 256 * mib, retained: gib),
      );
    });
  });

  test('ארכיון מחובר מהורדה קודמת אינו דורש הורדה או חיבור שוב', () async {
    cache(dest, 70, 'v31|joined:whole');
    expect(await needed(), (peak: 0, retained: 0));
  });

  test('ארכיון מחובר חלקי אינו ניתן להמשך', () async {
    cache(dest, 69, 'v31|joined:whole', '"e"');
    expect(await needed(), (peak: 70, retained: 70));
  });

  test('קובץ יחיד מזוכה רק עם זהות תואמת ו-validator או גודל מלא', () async {
    cache(dest, 35, 'v31', '"e"');
    expect(
      await additionalDownloadSpace(
        downloader: downloader,
        destPath: dest,
        identity: identity,
        url: 'x',
        size: 70,
      ),
      (peak: 35, retained: 35),
    );
    cache(dest, 35, 'v30', '"e"');
    expect(
      await additionalDownloadSpace(
        downloader: downloader,
        destPath: dest,
        identity: identity,
        url: 'x',
        size: 70,
      ),
      (peak: 70, retained: 70),
    );
    cache(dest, 70, 'v31');
    expect(
      await additionalDownloadSpace(
        downloader: downloader,
        destPath: dest,
        identity: identity,
        url: 'x',
        size: 70,
      ),
      (peak: 0, retained: 0),
    );
  });
}

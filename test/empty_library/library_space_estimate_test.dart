import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/empty_library/services/library_package/library_package.dart';
import 'package:otzaria/empty_library/services/library_package/library_package_importer.dart';
import 'package:otzaria/empty_library/services/library_package/package_folder.dart';
import 'package:otzaria/empty_library/services/library_space_estimate.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria/utils/file/download_space.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../support/zstd_test_lib.dart';
import 'library_package_test_support.dart';

const _gib = 1 << 30;
const _currentDbBytes = 4418928640;

/// כותרת frame עם Frame_Content_Size של 8 בייטים, בלי Single_Segment.
List<int> _header(int contentSize) => [
  0x28, 0xB5, 0x2F, 0xFD, 0xC0, 0x00, //
  for (var i = 0; i < 8; i++) (contentSize >> (8 * i)) & 0xFF,
];

void main() {
  group('zstdFrameContentSize', () {
    test('קורא גודל של 8 בייטים', () {
      expect(zstdFrameContentSize(_header(_currentDbBytes)), _currentDbBytes);
    });

    test('שדה של שני בייטים מוסט ב-256', () {
      // descriptor 0x40: FCS של 2 בייטים, window descriptor אחריו.
      expect(
        zstdFrameContentSize([0x28, 0xB5, 0x2F, 0xFD, 0x40, 0, 1, 0]),
        257,
      );
    });

    test('Single_Segment בלי דגל FCS: בייט אחד, בלי window descriptor', () {
      expect(zstdFrameContentSize([0x28, 0xB5, 0x2F, 0xFD, 0x20, 200]), 200);
    });

    test('מדלג על Dictionary_ID', () {
      // FCS של 4 בייטים + Dictionary_ID של בייט אחד.
      expect(
        zstdFrameContentSize([0x28, 0xB5, 0x2F, 0xFD, 0x81, 0, 7, 1, 0, 0, 0]),
        1,
      );
    });

    test('דחיסה מצינור (בלי FCS) או בייטים שאינם zstd — לא ידוע', () {
      expect(
        zstdFrameContentSize([0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00]),
        isNull,
      );
      expect(zstdFrameContentSize([0x50, 0x4B, 0x03, 0x04, 0, 0]), isNull);
      expect(zstdFrameContentSize(_header(5).sublist(0, 8)), isNull);
    });

    final lib = openZstdForTests();
    test('תואם את מה ש-libzstd כותב', () async {
      final data = Uint8List(300000);
      final archive = zstdCompress(lib!, data);
      expect(
        await readZstdArchiveContentSize(
          Stream.value(archive),
          compressedSize: archive.length,
        ),
        data.length,
      );
    }, skip: lib == null ? 'libzstd אינו זמין' : false);
  });

  group('estimatedDatabaseExtractedSize', () {
    test('release v38: גודל ה-zstd משמש במקום אומדן עתיק', () {
      expect(
        estimatedDatabaseExtractedSize(
          2246741848,
          firstFrameSize: _currentDbBytes,
        ),
        _currentDbBytes,
      );
    });

    test('frame ראשון קטן מדי: שומר רצפת ביטחון', () {
      expect(
        estimatedDatabaseExtractedSize(1000, firstFrameSize: 100),
        1900,
      );
    });

    test('אין FCS: fallback נגזר מגודל הארכיון, בלי קבוע קשיח', () {
      expect(estimatedDatabaseExtractedSize(1000), 2500);
    });

    test('אין FCS או גודל ארכיון: משתמשים בגודל המסד שנמדד', () {
      expect(estimatedDatabaseExtractedSize(0), measuredDatabaseBytes);
    });
  });

  group('extractedSizeOf', () {
    test('גודל ארכיון מלא גובר על האומדן', () {
      expect(
        extractedSizeOf(
          1807000000,
          archiveContentSize: _currentDbBytes,
          fallbackRatio: ExpansionFallback.database,
        ),
        _currentDbBytes,
      );
    });

    test('בלי גודל מלא — האומדן', () {
      expect(extractedSizeOf(1000000, fallbackRatio: 2.5), 2500000);
    });

    test('גודל מלא קטן מהארכיון עדיין ידוע, כולל תוכן ריק', () {
      for (final known in [0, 1000]) {
        expect(
          extractedSizeOf(
            1000000,
            archiveContentSize: known,
            fallbackRatio: 2.5,
          ),
          known,
        );
      }
    });

    test('יחסי האומדן אינם קטנים מהיחסים שנמדדו', () {
      expect(ExpansionFallback.database, greaterThanOrEqualTo(3739 / 1807));
      expect(ExpansionFallback.searchIndex, greaterThanOrEqualTo(2413 / 1725));
      expect(ExpansionFallback.catalog, greaterThanOrEqualTo(37.6 / 6));
      expect(ExpansionFallback.pdfArchive, greaterThanOrEqualTo(473.5 / 472));
    });
  });

  group('הורדה', () {
    test('על אותו כונן: הצריכה לפי release הנוכחי ומרווח ביטחון', () {
      final download = measuredLibraryDownload.fold<int>(
        0,
        (sum, s) => sum + s.compressed,
      );
      final peak = peakExtractionGrowth(measuredLibraryDownload);
      // ה-DB מחולץ ראשון; כשהוא נמחק החילוצים הבאים קטנים ממנו.
      expect(peak, _currentDbBytes);
      final need = withSafetyMargin(download + peak);
      expect(need, greaterThan(7 * 1000 * 1000 * 1000));
      expect(need, lessThan(8 * _gib));
    });

    test('שיא החילוץ כשהנכס הגדול אחרון', () {
      expect(
        peakExtractionGrowth([
          (compressed: 10, extracted: 20),
          (compressed: 100, extracted: 300),
        ]),
        310,
      );
    });

    test('מרווח הביטחון: לפחות 256MiB, ו-5% בנפחים גדולים', () {
      expect(withSafetyMargin(0), 0);
      expect(withSafetyMargin(1000), 1000 + (256 << 20));
      expect(withSafetyMargin(100 * _gib), 105 * _gib);
    });
  });

  group('FAT32', () {
    test('ה-DB הנוכחי (>4GiB) אינו נתמך ב-FAT32', () {
      expect(exceedsFat32FileLimit(_currentDbBytes), isTrue);
      expect(exceedsFat32FileLimit(fat32MaxFileBytes), isFalse);
    });

    test('כרטיס FAT32 בבורר המיקום נחסם רק כשה-DB חורג', () {
      expect(
        volumeCanHoldLibrary(
          supportsLargeFiles: false,
          largestFileBytes: _currentDbBytes,
        ),
        isFalse,
      );
      expect(
        volumeCanHoldLibrary(
          supportsLargeFiles: false,
          largestFileBytes: 4500000000,
        ),
        isFalse,
      );
      expect(
        volumeCanHoldLibrary(
          supportsLargeFiles: true,
          largestFileBytes: 4500000000,
        ),
        isTrue,
      );
    });

    test('גודל ה-DB המותקן, או הגודל שנמדד כשאין ספרייה', () async {
      final books = Directory.systemTemp.createTempSync('installed_db');
      addTearDown(() => books.deleteSync(recursive: true));
      expect(await installedDatabaseBytes(''), measuredDatabaseBytes);
      expect(await installedDatabaseBytes(books.path), measuredDatabaseBytes);
      File(p.join(books.path, 'seforim.db')).writeAsBytesSync([1, 2, 3]);
      expect(await installedDatabaseBytes(books.path), 3);
    });

    test('גודל לא ידוע אינו חוסם', () {
      expect(exceedsFat32FileLimit(null), isFalse);
    });
  });

  group('comparableVolumeId', () {
    test('באנדרואיד /data ו-/storage/emulated הם אותו כונן', () {
      String? id(String path, String df) =>
          comparableVolumeId(path, df, isAndroid: true);
      expect(
        id('/data/user/0/com.otzaria/cache', '/dev/block/dm-5'),
        id('/storage/emulated/0/Android/data/com.otzaria/files', '/dev/fuse'),
      );
      expect(
        id('/storage/1234-ABCD/Android/data/com.otzaria', '/dev/fuse'),
        '/dev/fuse',
      );
    });

    test('מחוץ לאנדרואיד, או כש-df נכשל — ללא שינוי', () {
      expect(comparableVolumeId('/data/x', 'C:', isAndroid: false), 'C:');
      expect(comparableVolumeId('/data/x', null, isAndroid: true), isNull);
    });
  });

  group('libraryDownloadDir', () {
    const temp = '/data/user/0/com.otzaria/cache';

    Future<String?> noVolumeCheck(String _) =>
        throw StateError('באנדרואיד הכרך נקבע לפי הנתיב');

    Future<String?> Function(String) volumes(Map<String, String?> byPath) =>
        (dirPath) async => byPath[dirPath];

    test('ספרייה על כרטיס SD מורדת לכרטיס, לא לאחסון הפנימי (#4645)', () async {
      const sdBooks = '/storage/1234-ABCD/Android/data/com.otzaria/files/books';
      final dir = await libraryDownloadDir(
        sdBooks,
        systemTemp: temp,
        isAndroid: true,
        volumeOf: noVolumeCheck,
      );
      // אותו כרך כמו היעד: המקום הפנוי נמדד, והארכיון נכתב, על הכרטיס.
      expect(p.isWithin('/storage/1234-ABCD', dir), isTrue);
      expect(p.isWithin(temp, dir), isFalse);
      expect(p.isWithin(sdBooks, dir), isFalse);
    });

    test('אחסון פנימי באנדרואיד — תיקיית ה-temp של המערכת', () async {
      expect(
        await libraryDownloadDir(
          '/storage/emulated/0/Android/data/com.otzaria/files/books',
          systemTemp: temp,
          isAndroid: true,
          volumeOf: noVolumeCheck,
        ),
        temp,
      );
      expect(
        await libraryDownloadDir(
          '/data/user/0/com.otzaria/app_flutter/books',
          systemTemp: temp,
          isAndroid: true,
          volumeOf: noVolumeCheck,
        ),
        temp,
      );
    });

    test('מחשב: ספרייה בכונן אחר מ-temp מורדת לכונן שלה (#6443)', () async {
      expect(
        await libraryDownloadDir(
          r'D:\otzaria\books',
          systemTemp: r'C:\Temp',
          isAndroid: false,
          volumeOf: volumes({
            r'D:\otzaria\books': r'D:\',
            r'D:\otzaria\books.download': r'D:\',
            r'C:\Temp': r'C:\',
          }),
        ),
        r'D:\otzaria\books.download',
      );
    });

    test('מחשב: אותו כונן, או כונן לא ידוע — תיקיית ה-temp', () async {
      expect(
        await libraryDownloadDir(
          r'C:\otzaria\books',
          systemTemp: r'C:\Temp',
          isAndroid: false,
          volumeOf: volumes({r'C:\otzaria\books': r'C:\', r'C:\Temp': r'C:\'}),
        ),
        r'C:\Temp',
      );
      expect(
        await libraryDownloadDir(
          '/mnt/data/books',
          systemTemp: '/tmp',
          isAndroid: false,
          volumeOf: volumes({'/mnt/data/books': '/dev/sdb1', '/tmp': null}),
        ),
        '/tmp',
      );
    });
  });

  group('המשך הורדה לאחר מעבר לאחסון בכרטיס SD', () {
    for (final scenario in const [
      (hasSdPartial: false, legacyFits: true, useLegacy: true),
      (hasSdPartial: false, legacyFits: false, useLegacy: false),
      (hasSdPartial: true, legacyFits: true, useLegacy: false),
    ]) {
      test('בחירת מיקום לפי שריד ומקום פנוי: $scenario', () async {
        final root = await Directory.systemTemp.createTemp('library-resume-');
        addTearDown(() => root.delete(recursive: true));
        final legacy = await Directory(p.join(root.path, 'internal')).create();
        final sd = await Directory(p.join(root.path, 'sd')).create();
        const identity = 'asset-v1|100';
        String destPath(String directory) => p.join(directory, 'database.zst');

        Future<void> writePartial(String directory) async {
          final dest = destPath(directory);
          await File(dest).writeAsBytes(List.filled(50, 1));
          await File('$dest.resume').writeAsString('$identity\nasset-v1');
        }

        await writePartial(legacy.path);
        if (scenario.hasSdPartial) await writePartial(sd.path);
        final checked = <String, int>{};

        final location = await selectLibraryDownloadDir(
          preferredDir: sd.path,
          legacyDir: legacy.path,
          hasReusable: (directory) => hasReusableDownload(
            destPath: destPath(directory),
            identity: identity,
            size: 100,
          ),
          checkSpace: (directory) async {
            final downloader = PatchDownloader(decompress: (_) async => null);
            addTearDown(downloader.dispose);
            final space = await additionalDownloadSpace(
              downloader: downloader,
              destPath: destPath(directory),
              identity: identity,
              size: 100,
              url: 'https://example.invalid/asset',
            );
            checked[directory] = space.peak;
            return directory == legacy.path && !scenario.legacyFits
                ? 'אין מקום פנוי'
                : null;
          },
        );

        expect(location.spaceError, isNull);
        expect(location.directory, scenario.useLegacy ? legacy.path : sd.path);
        expect(checked[legacy.path], scenario.hasSdPartial ? isNull : 50);
        expect(
          checked[sd.path],
          scenario.useLegacy ? isNull : (scenario.hasSdPartial ? 50 : 100),
        );
        expect(await File(destPath(legacy.path)).length(), 50);
      });
    }
  });

  group('insufficientSpaceMessage', () {
    test('מאחד מיקומים על אותו כונן ומציג נדרש מול פנוי', () {
      final message = insufficientSpaceMessage([
        const VolumeSpaceNeed(
          label: 'הספרייה',
          volumeId: 'a',
          requiredBytes: 600 << 20,
          freeBytes: 1000 << 20,
        ),
        const VolumeSpaceNeed(
          label: 'אינדקס החיפוש',
          volumeId: 'a',
          requiredBytes: 600 << 20,
          freeBytes: 1000 << 20,
        ),
      ]);
      expect(message, contains('הספרייה + אינדקס החיפוש'));
      expect(message, contains('1200 MB'));
      expect(message, contains('1000 MB'));
    });

    test('מקום לא ידוע אינו חוסם', () {
      expect(
        insufficientSpaceMessage([
          const VolumeSpaceNeed(
            label: 'הספרייה',
            volumeId: null,
            requiredBytes: 1 << 40,
            freeBytes: -1,
          ),
        ]),
        isNull,
      );
    });
  });

  group('LibraryPackageImporter.checkSpace', () {
    late Directory source;

    setUp(() => source = Directory.systemTemp.createTempSync('space_check'));
    tearDown(() => source.deleteSync(recursive: true));

    LibraryPackage package(
      LibraryPackageKind kind,
      int compressedSize, {
      int? contentSize,
    }) {
      final name = 'otzaria-1.0.0-${kind.assetSuffix}.tar.zst';
      File(
        p.join(source.path, name),
      ).writeAsBytesSync(
        contentSize == null ? [0, 0, 0, 0] : _header(contentSize),
      );
      return LibraryPackage(
        kind: kind,
        version: '1.0.0',
        archiveName: name,
        parts: [
          LibraryPackagePart(
            entry: PackageFileEntry(name: name, size: compressedSize),
          ),
        ],
      );
    }

    LibraryPackageSet packages({bool withIndex = true}) => LibraryPackageSet(
      folder: DirectoryPackageFolder(source.path),
      library: package(
        LibraryPackageKind.library,
        1807000000,
        contentSize: _currentDbBytes,
      ),
      index: withIndex
          ? package(LibraryPackageKind.searchIndex, 1725000000)
          : null,
    );

    LibraryPackageImporter importer(Map<String, DiskSpaceInfo> volumes) =>
        LibraryPackageImporter(diskSpace: (path) async => volumes[path]!);

    test('בלי אינדקס: אומדן הספרייה בלבד נדרש', () async {
      await expectLater(
        importer({
          'books': const DiskSpaceInfo(volumeId: 'sd', freeBytes: 4 * _gib),
        }).checkSpace(packages(withIndex: false), 'books', null),
        throwsA(isA<InsufficientSpaceException>()),
      );
      await importer({
        'books': const DiskSpaceInfo(volumeId: 'sd', freeBytes: 5 * _gib),
      }).checkSpace(packages(withIndex: false), 'books', null);
    });

    test('אינדקס בכונן נפרד שחסר בו מקום — נחסם רק הוא', () async {
      final error =
          await importer({
                'books': const DiskSpaceInfo(
                  volumeId: 'sd',
                  freeBytes: 5 * _gib,
                ),
                'index': const DiskSpaceInfo(
                  volumeId: 'int',
                  freeBytes: 2 * _gib,
                ),
              })
              .checkSpace(packages(), 'books', 'index')
              .then<Object?>(
                (_) => null,
                onError: (Object e) => e,
              );
      expect(error, isA<InsufficientSpaceException>());
      final shortfalls = (error! as InsufficientSpaceException).shortfalls;
      expect(shortfalls.single.label, startsWith('אינדקס החיפוש'));
      // בלי כותרת: 1.725GB × 1.6 ועוד מרווח.
      expect(shortfalls.single.requiredBytes, greaterThan(2760000000));
      expect('$error', contains('אין מספיק מקום'));
    });

    test('על אותו כונן נדרש סכום שניהם', () async {
      final volumes = {
        'books': const DiskSpaceInfo(volumeId: 'int', freeBytes: 6 * _gib),
        'index': const DiskSpaceInfo(volumeId: 'int', freeBytes: 6 * _gib),
      };
      await expectLater(
        importer(volumes).checkSpace(packages(), 'books', 'index'),
        throwsA(isA<InsufficientSpaceException>()),
      );
      await importer(
        volumes,
      ).checkSpace(packages(withIndex: false), 'books', null);
    });
  });
}

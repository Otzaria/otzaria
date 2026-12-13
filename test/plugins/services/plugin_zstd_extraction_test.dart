import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_fs_service.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor_io.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../../empty_library/library_package_test_support.dart';
import '../../support/zstd_test_lib.dart';

class _CannotDeleteFile implements File {
  _CannotDeleteFile(this.file);
  final File file;
  @override
  String get path => file.path;
  @override
  File get absolute => _CannotDeleteFile(file.absolute);
  @override
  Directory get parent => file.parent;
  @override
  Future<String> resolveSymbolicLinks() => file.resolveSymbolicLinks();
  @override
  Future<FileStat> stat() => file.stat();
  @override
  Future<File> delete({bool recursive = false}) =>
      Future.error(FileSystemException('cannot remove source', path));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final lib = openZstdForTests();
  late Directory directory;
  late File source;
  late File destination;
  final bytes = Uint8List.fromList(
    List.generate(200000, (i) => (i * 17) & 255),
  );
  final digest = sha256.convert(bytes).toString();

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('plugin-zstd-service-');
    directory = Directory(await directory.resolveSymbolicLinks());
    source = File(p.join(directory.path, 'source.zst'));
    destination = File(p.join(directory.path, 'database.db'));
    await source.writeAsString('fixture');
  });
  tearDown(() => directory.delete(recursive: true));

  Future<FileExtractionResult> writeOutput(
    String archive,
    String output, {
    required int maxOutputBytes,
    bool Function()? isCancelled,
  }) async {
    isCancelled?.call();
    await File(output).writeAsBytes(bytes);
    return FileExtractionResult(bytesWritten: bytes.length, sha256: digest);
  }

  Future<void> noStaging() async {
    expect(
      await directory
          .list()
          .where((entry) => p.basename(entry.path).startsWith('.otzaria-save-'))
          .toList(),
      isEmpty,
    );
  }

  Matcher code(String value) =>
      throwsA(predicate((Object? e) => e.toString().contains(value)));

  PluginFsService fakeService([PluginZstdExtractor? extractor]) =>
      PluginFsService(zstdExtractor: extractor ?? writeOutput);

  test('פלט חסום מתפרסם עם hash ובלי למחוק את המקור כברירת מחדל', () async {
    final result = await fakeService().extractZstd(
      source.path,
      destination.path,
      expectedSha256: digest.toUpperCase(),
    );
    expect(result, {
      'path': destination.path,
      'size': bytes.length,
      'sha256': digest,
      'sourceDeleted': false,
    });
    expect(await destination.readAsBytes(), bytes);
    expect(await source.readAsString(), 'fixture');
    await noStaging();
  });

  test('יעד קיים אינו נפתח לפענוח ללא אישור דריסה', () async {
    await destination.writeAsString('existing');
    var decoded = false;
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      decoded = true;
      return writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
    });
    await expectLater(
      service.extractZstd(source.path, destination.path),
      code('error.invalid_params'),
    );
    expect(decoded, isFalse);
    expect(await destination.readAsString(), 'existing');
    await noStaging();
  });

  test('דריסה מאושרת שומרת את היעד הקודם עד סיום הפענוח', () async {
    await destination.writeAsString('old');
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      expect(await destination.readAsString(), 'old');
      expect(b, isNot(destination.path));
      expect(p.dirname(b), directory.path);
      return writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
    });
    await service.extractZstd(
      source.path,
      destination.path,
      overwrite: true,
      expectedSha256: digest,
    );
    expect(await destination.readAsBytes(), bytes);
    await noStaging();
  });

  test('אי התאמת hash משאירה יעד ומקור גם כשדריסה ומחיקה התבקשו', () async {
    await destination.writeAsString('keep');
    await expectLater(
      fakeService().extractZstd(
        source.path,
        destination.path,
        overwrite: true,
        deleteSource: true,
        expectedSha256: '0' * 64,
      ),
      code('error.hash_mismatch'),
    );
    expect(await destination.readAsString(), 'keep');
    expect(await source.readAsString(), 'fixture');
    await noStaging();
  });

  test('מקור נמחק רק אחרי פרסום ואימות מוצלחים', () async {
    final result = await fakeService().extractZstd(
      source.path,
      destination.path,
      deleteSource: true,
      expectedSha256: digest,
    );
    expect(result['sourceDeleted'], isTrue);
    expect(await source.exists(), isFalse);
    expect(await destination.readAsBytes(), bytes);
    await noStaging();
  });

  test('מחיקת מקור שנבחר כקישור מסירה את הקישור ושומרת את הארכיון', () async {
    final selected = Link(p.join(directory.path, 'selected.zst'));
    await selected.create(source.path);
    final result = await fakeService().extractZstd(
      selected.path,
      destination.path,
      deleteSource: true,
    );
    expect(result['sourceDeleted'], isTrue);
    expect(
      await FileSystemEntity.type(selected.path, followLinks: false),
      FileSystemEntityType.notFound,
    );
    expect(await source.readAsString(), 'fixture');
    expect(await destination.readAsBytes(), bytes);
    await noStaging();
  }, skip: Platform.isWindows);

  test('קישור מקור ששינה יעד במהלך החילוץ אינו נמחק', () async {
    final selected = Link(p.join(directory.path, 'selected.zst'));
    final replacement = File(p.join(directory.path, 'replacement.zst'));
    await selected.create(source.path);
    await replacement.writeAsString('other archive');
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      final result = await writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
      await selected.delete();
      await selected.create(replacement.path);
      return result;
    });
    final result = await service.extractZstd(
      selected.path,
      destination.path,
      deleteSource: true,
    );
    expect(result['sourceDeleted'], isFalse);
    expect(await selected.target(), replacement.path);
    expect(await source.readAsString(), 'fixture');
    expect(await replacement.readAsString(), 'other archive');
    expect(await destination.readAsBytes(), bytes);
    await noStaging();
  }, skip: Platform.isWindows);

  test('כשל מחיקת מקור אינו הופך פלט שהושלם לכשל חילוץ', () async {
    final parentZone = Zone.current;
    final result = await IOOverrides.runZoned(
      () => fakeService().extractZstd(
        source.path,
        destination.path,
        deleteSource: true,
      ),
      createFile: (path) => parentZone.run(
        () => path == source.path ? _CannotDeleteFile(source) : File(path),
      ),
    );
    expect(result['sourceDeleted'], isFalse);
    expect(await source.exists(), isTrue);
    expect(await destination.readAsBytes(), bytes);
    await noStaging();
  });

  test('מקור שהשתנה במהלך החילוץ אינו נמחק', () async {
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      final result = await writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
      await source.writeAsString('a different archive');
      return result;
    });
    final result = await service.extractZstd(
      source.path,
      destination.path,
      deleteSource: true,
    );
    expect(result['sourceDeleted'], isFalse);
    expect(await source.readAsString(), 'a different archive');
    expect(await destination.readAsBytes(), bytes);
  });

  test('יעד שנוצר בזמן הפענוח אינו נדרס במרוץ פרסום', () async {
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      await destination.writeAsString('another writer');
      return writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
    });
    await expectLater(
      service.extractZstd(source.path, destination.path, deleteSource: true),
      throwsA(isA<FileSystemException>()),
    );
    expect(await destination.readAsString(), 'another writer');
    expect(await source.exists(), isTrue);
    await noStaging();
  });

  test('ביטול גישה אחרי הפענוח מנקה פלט זמני ושומר את היעד', () async {
    await destination.writeAsString('keep');
    var revoked = false;
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      final result = await writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
      revoked = true;
      return result;
    });
    await expectLater(
      service.extractZstd(
        source.path,
        destination.path,
        overwrite: true,
        deleteSource: true,
        checkAccess: () {
          if (revoked) throw Exception('error.unavailable');
        },
      ),
      code('error.unavailable'),
    );
    expect(await destination.readAsString(), 'keep');
    expect(await source.exists(), isTrue);
    await noStaging();
  });

  test('הרשאת שני הנתיבים נבדקת מחדש לפני פרסום', () async {
    var decoded = false;
    final seen = <String>{};
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      final result = await writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
      decoded = true;
      return result;
    });
    await expectLater(
      service.extractZstd(
        source.path,
        destination.path,
        checkPath: (path) async {
          seen.add(path);
          if (decoded && path == destination.path) {
            throw Exception('error.forbidden');
          }
        },
      ),
      code('error.forbidden'),
    );
    expect(seen, {source.path, destination.path});
    expect(await destination.exists(), isFalse);
    await noStaging();
  });

  test('גישה ליעד נבדקת גם בגבול ה-rename', () async {
    var decoded = false;
    var targetChecksAfterDecoding = 0;
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      final result = await writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
      decoded = true;
      return result;
    });
    await destination.writeAsString('keep');
    await expectLater(
      service.extractZstd(
        source.path,
        destination.path,
        overwrite: true,
        deleteSource: true,
        checkPath: (path) async {
          if (decoded &&
              path == destination.path &&
              ++targetChecksAfterDecoding == 2) {
            throw Exception('error.forbidden');
          }
        },
      ),
      code('error.forbidden'),
    );
    expect(await destination.readAsString(), 'keep');
    expect(await source.exists(), isTrue);
    await noStaging();
  });

  test('פעולה שבוטלה בתור אינה מתחילה I/O או פענוח', () async {
    final entered = Completer<void>();
    final finish = Completer<void>();
    var calls = 0;
    var revoked = false;
    final service = fakeService((
      a,
      b, {
      required maxOutputBytes,
      isCancelled,
    }) async {
      calls++;
      entered.complete();
      await finish.future;
      return writeOutput(
        a,
        b,
        maxOutputBytes: maxOutputBytes,
        isCancelled: isCancelled,
      );
    });
    final first = service.extractZstd(source.path, destination.path);
    await entered.future;
    final second = service.extractZstd(
      source.path,
      p.join(directory.path, 'second.db'),
      checkAccess: () {
        if (revoked) throw Exception('error.unavailable');
      },
    );
    final rejected = expectLater(second, code('error.unavailable'));
    revoked = true;
    finish.complete();
    await first;
    await rejected;
    expect(calls, 1);
    expect(await File(p.join(directory.path, 'second.db')).exists(), isFalse);
    await noStaging();
  });

  test('מקור ויעד זהים נדחים גם בדריסה מפורשת', () async {
    await expectLater(
      fakeService().extractZstd(source.path, source.path, overwrite: true),
      code('error.invalid_params'),
    );
    expect(await source.readAsString(), 'fixture');
    await noStaging();
  });

  test('ב-POSIX נקודתיים בשם קובץ מותרות', () async {
    final input = await source.rename(
      p.join(directory.path, 'source:copy.zst'),
    );
    final output = File(p.join(directory.path, 'database:copy.db'));
    final result = await fakeService().extractZstd(input.path, output.path);
    expect(result['path'], output.path);
    expect(await output.readAsBytes(), bytes);
    await noStaging();
  }, skip: Platform.isWindows);

  test('נתיבי קובצי הרצה וחבילות יישום נדחים', () async {
    for (final name in [
      'tool.EXE .',
      'app.sh',
      'Tool.app/Contents/database.db',
    ]) {
      await expectLater(
        fakeService().extractZstd(source.path, p.join(directory.path, name)),
        code('error.forbidden'),
      );
    }
    await noStaging();
  });

  test('תקציב פלט לא תקין או hash פגום נדחים לפני פענוח', () async {
    for (final limit in [0, -1, PluginFsService.maxZstdOutputBytes + 1]) {
      await expectLater(
        fakeService().extractZstd(
          source.path,
          destination.path,
          maxOutputBytes: limit,
        ),
        code('error.invalid_params'),
      );
    }
    await expectLater(
      fakeService().extractZstd(
        source.path,
        destination.path,
        expectedSha256: 'bad',
      ),
      code('error.invalid_params'),
    );
    expect(await destination.exists(), isFalse);
    await noStaging();
  });

  group('מחלץ zstd אמיתי', () {
    PluginFsService nativeService({void Function(int)? onBytesWritten}) =>
        PluginFsService(
          zstdExtractor: (a, b, {required maxOutputBytes, isCancelled}) =>
              decompressForTest(
                a,
                b,
                lib!,
                maxOutputBytes: maxOutputBytes,
                isCancelled: isCancelled,
                onBytesWritten: onBytesWritten,
                hashOutput: true,
                maxWindowLog: PluginFsService.maxZstdWindowLog,
              ),
        );

    test('מסגרות רגילות מרובות מקבלות גודל ו־SHA-256 נכונים', () async {
      await source.writeAsBytes([
        ...zstdCompress(lib!, Uint8List.sublistView(bytes, 0, 100000)),
        ...zstdCompress(lib, Uint8List.sublistView(bytes, 100000)),
      ]);
      final result = await nativeService().extractZstd(
        source.path,
        destination.path,
        expectedSha256: digest,
        maxOutputBytes: bytes.length,
      );
      expect(result['size'], bytes.length);
      expect(result['sha256'], digest);
      expect(await destination.readAsBytes(), bytes);
      await noStaging();
    });

    test('זרם שחורג בבית אחד מהתקציב מנוקה בלי פגיעה ביעד', () async {
      await source.writeAsBytes(zstdCompress(lib!, bytes));
      await destination.writeAsString('old');
      await expectLater(
        nativeService().extractZstd(
          source.path,
          destination.path,
          maxOutputBytes: bytes.length - 1,
          overwrite: true,
          deleteSource: true,
        ),
        code('error.too_large'),
      );
      expect(await destination.readAsString(), 'old');
      expect(await source.exists(), isTrue);
      await noStaging();
    });

    test('חלון פענוח גדול נדחה גם כשהפלט קטן מהתקציב', () async {
      // מסגרת של שורת טקסט קצרה שנדחסה מ-stdin עם zstd --long=28.
      await source.writeAsBytes(
        base64Decode(
          'KLUv/QSQ4QAAT3R6YXJpYSB6c3RkIHdpbmRvdyBmaXh0dXJlCiyLOwg=',
        ),
      );
      await destination.writeAsString('old');
      await expectLater(
        nativeService().extractZstd(
          source.path,
          destination.path,
          maxOutputBytes: 1024,
          overwrite: true,
          deleteSource: true,
        ),
        code('error.invalid_archive'),
      );
      expect(await destination.readAsString(), 'old');
      expect(await source.exists(), isTrue);
      await noStaging();
    });

    test('זרם קטוע אינו מחליף יעד או מוחק מקור', () async {
      final compressed = zstdCompress(lib!, bytes);
      await source.writeAsBytes(compressed.sublist(0, compressed.length - 1));
      await destination.writeAsString('old');
      await expectLater(
        nativeService().extractZstd(
          source.path,
          destination.path,
          overwrite: true,
          deleteSource: true,
        ),
        code('error.invalid_archive'),
      );
      expect(await destination.readAsString(), 'old');
      expect(await source.exists(), isTrue);
      await noStaging();
    });

    test('ביטול במהלך כתיבת זרם אמיתי מנקה פלט חלקי', () async {
      final large = Uint8List(9 << 20)..fillRange(0, 9 << 20, 71);
      await source.writeAsBytes(zstdCompress(lib!, large));
      var revoked = false;
      final writes = <int>[];
      final service = nativeService(
        onBytesWritten: (count) {
          writes.add(count);
          revoked = true;
        },
      );
      await expectLater(
        service.extractZstd(
          source.path,
          destination.path,
          checkAccess: () {
            if (revoked) throw Exception('error.unavailable');
          },
        ),
        code('error.unavailable'),
      );
      expect(writes, isNotEmpty);
      expect(writes.first, lessThan(large.length));
      expect(await destination.exists(), isFalse);
      expect(await source.exists(), isTrue);
      await noStaging();
    });
  }, skip: lib == null ? 'libzstd אינו זמין' : false);
}

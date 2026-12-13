import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:path/path.dart' as p;

import 'talmud_daf_test_support.dart';

void main() {
  late Directory directory;
  late String path;
  setUp(() {
    directory = tempDir();
    path = p.join(directory.path, 'installed.db');
    writeTestDb(path, {
      'ברכות': ['ב-א'],
    });
  });
  tearDown(() async {
    await TalmudDafRepository.debugCloseAll();
    await directory.delete(recursive: true);
  });

  test(
    'an active acquisition defers replacement and keeps the installed database',
    () async {
      final original = await File(path).readAsBytes();
      final reader = await TalmudDafRepository.acquire(path);
      var called = false;
      expect(
        await TalmudDafRepository.replaceWhenIdle(path, () async {
          called = true;
          writeTestDb('$path.next', {
            'שבת': ['ב-א', 'ב-ב'],
          });
          File('$path.next').renameSync(path);
        }),
        isFalse,
      );
      expect(called, isFalse);
      expect(await File(path).readAsBytes(), original);
      expect(reader.tracts.single.name, 'ברכות');
      expect(reader.isClosed, isFalse);
      await reader.release();
    },
  );

  test(
    'acquire waits for publication and opens the replacement after the gate',
    () async {
      final publish = Completer<void>();
      final replacing = TalmudDafRepository.replaceWhenIdle(path, () async {
        await publish.future;
        writeTestDb('$path.next', {
          'שבת': ['ב-א', 'ב-ב'],
        });
        File('$path.next').renameSync(path);
      });
      var returned = false;
      final waiting = TalmudDafRepository.acquire(path).then((reader) {
        returned = true;
        return reader;
      });
      try {
        // Advance the event queue while publication remains explicitly blocked.
        await Future<void>.delayed(Duration.zero);
        expect(returned, isFalse);
        expect(TalmudDafRepository.isInUse(path), isFalse);
      } finally {
        publish.complete();
      }
      expect(await replacing, isTrue);
      final reader = await waiting.timeout(const Duration(seconds: 5));
      expect(reader.tracts.single.name, 'שבת');
      expect(reader.pageCount, 2);
      await reader.release();
    },
  );

  test('a throwing publication releases the gate and retains the previous database', () async {
    final original = await File(path).readAsBytes();
    await expectLater(
      TalmudDafRepository.replaceWhenIdle(path, () async {
        throw StateError('publication failed before replacement');
      }),
      throwsStateError,
    );
    expect(await File(path).readAsBytes(), original);
    final reader = await TalmudDafRepository.acquire(path)
        .timeout(const Duration(seconds: 5));
    expect(reader.tracts.single.name, 'ברכות');
    await reader.release();
    var called = false;
    expect(
      await TalmudDafRepository.replaceWhenIdle(path, () async {
        called = true;
      }),
      isTrue,
    );
    expect(called, isTrue);
  });
}

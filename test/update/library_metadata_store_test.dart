import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/library_metadata_store.dart';
import 'package:otzaria/update/signature/library_metadata.dart';

LibraryMetadataState _state(int sequence, {String digit = 'a'}) =>
    LibraryMetadataState(
      sequence: sequence,
      documentDigest: digit * 64,
      contentDigest: 'b' * 64,
      notAfter: '2026-12-22T12:00:00Z',
      highWaterIssuedAt: '2026-12-08T12:00:00Z',
    );

void main() {
  late Directory temp;
  late LibraryMetadataStateStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('library_metadata_store');
    store = LibraryMetadataStateStore(File('${temp.path}/s/state.json'));
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test('the same sequence with a different document is refused in the persisted layer', () async {
    await store.write('A', _state(5));
    await store.write('A', _state(5)); // the same document again is fine
    await expectLater(
      store.write('A', _state(5, digit: 'c')),
      throwsStateError,
    );
    expect((await store.read('A'))!.documentDigest, 'a' * 64);
  });

  test(
    'a crash between the temporary file and the rename keeps the old state',
    () async {
      await store.write('A', _state(4));
      store.beforeRename = () async => throw const FileSystemException('crash');
      await expectLater(
        store.write('A', _state(6)),
        throwsA(isA<FileSystemException>()),
      );
      store.beforeRename = null;
      expect((await store.read('A'))!.sequence, 4);
      final leftovers = Directory('${temp.path}/s')
          .listSync()
          .map((e) => e.path)
          .where((p) => p.endsWith('.tmp'));
      expect(leftovers, isEmpty);
      await store.write('A', _state(6));
      expect((await store.read('A'))!.sequence, 6);
    },
  );

  test(
    'a stale temporary file from an earlier crash does not matter',
    () async {
      await Directory('${temp.path}/s').create(recursive: true);
      await File('${temp.path}/s/state.json.1.tmp').writeAsString('{garbage');
      await store.write('A', _state(2));
      expect((await store.read('A'))!.sequence, 2);
      expect(
        jsonDecode(await store.file.readAsString()),
        isA<Map<String, dynamic>>(),
      );
    },
  );

  test('a write waits while another process holds the lock', () async {
    await store.write('A', _state(1));
    final holder = await File('${store.file.path}.lock').open(
      mode: FileMode.append,
    );
    await holder.lock(FileLock.blockingExclusive);
    var finished = false;
    final pending = store.write('A', _state(2)).then((_) => finished = true);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(finished, isFalse, reason: 'the lock is held');
    await holder.unlock();
    await holder.close();
    await pending;
    expect((await store.read('A'))!.sequence, 2);
  });

  test(
    'concurrent writers from two store instances lose nothing and never lower',
    () async {
      final other = LibraryMetadataStateStore(store.file);
      await Future.wait([
        for (var i = 1; i <= 10; i++)
          (i.isEven ? store : other).write('A', _state(i)).catchError((_) {}),
      ]);
      expect((await store.read('A'))!.sequence, 10);
    },
  );
}

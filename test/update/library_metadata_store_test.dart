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

String _dartExecutable() {
  final name = Platform.isWindows ? 'dart.exe' : 'dart';
  var directory = File(Platform.resolvedExecutable).parent;
  while (directory.parent.path != directory.path) {
    final candidate = File('${directory.path}/dart-sdk/bin/$name');
    if (candidate.existsSync()) return candidate.path;
    directory = directory.parent;
  }
  return name;
}

Future<Process> _worker(
  String command,
  File state, [
  List<String> extra = const [],
]) => Process.start(_dartExecutable(), [
  '--packages=${Directory.current.path}/.dart_tool/package_config.json',
  'test/update/support/library_metadata_state_worker.dart',
  command,
  state.path,
  ...extra,
]);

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
          .where((p) => p.endsWith('.tmp') || p.contains('.library-metadata-'));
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
    final holder = await _worker('hold', store.file);
    final errors = holder.stderr.transform(utf8.decoder).join();
    try {
      expect(
        await holder.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 15)),
        'locked',
      );
      var finished = false;
      final pending = store.write('A', _state(2)).then((_) => finished = true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(finished, isFalse, reason: 'a different process holds the lock');
      holder.stdin.writeln('release');
      await holder.stdin.flush();
      await pending.timeout(const Duration(seconds: 15));
      expect(await holder.exitCode, 0, reason: await errors);
    } finally {
      holder.kill();
      await holder.exitCode;
    }
    expect((await store.read('A'))!.sequence, 2);
  });

  test(
    'concurrent writers from two store instances lose nothing and never lower',
    () async {
      final other = LibraryMetadataStateStore(
        File('${temp.path}/s/../s/state.json'),
      );
      await Future.wait([
        for (var i = 1; i <= 10; i++)
          (i.isEven ? store : other).write('A', _state(i)).catchError((
            Object error,
          ) {
            expect(error, isA<StateError>());
          }),
      ]);
      expect((await store.read('A'))!.sequence, 10);
    },
  );

  test(
    'two processes preserve entries written for different releases',
    () async {
      await store.write('A', _state(1));
      final child = await _worker('write', store.file, ['B', '9']);
      final errors = child.stderr.transform(utf8.decoder).join();
      try {
        await store.write('C', _state(7));
        expect(
          await child.exitCode.timeout(const Duration(seconds: 15)),
          0,
          reason: await errors,
        );
        expect((await store.read('A'))!.sequence, 1);
        expect((await store.read('B'))!.sequence, 9);
        expect((await store.read('C'))!.sequence, 7);
      } finally {
        child.kill();
        await child.exitCode;
      }
    },
  );

  test('a higher sequence does not lower the clock high-water mark', () async {
    final initial = _state(5);
    await store.write(
      'A',
      LibraryMetadataState(
        sequence: initial.sequence,
        documentDigest: initial.documentDigest,
        contentDigest: initial.contentDigest,
        notAfter: initial.notAfter,
        highWaterIssuedAt: '2026-12-20T12:00:00Z',
      ),
    );
    await LibraryMetadataStateStore(store.file).write('A', _state(6));
    final stored = (await store.read('A'))!;
    expect(stored.sequence, 6);
    expect(stored.highWaterIssuedAt, '2026-12-20T12:00:00Z');
  });

  test(
    'a state-file symlink is rejected without replacing it or its target',
    () async {
      await store.write('A', _state(5));
      final before = await store.file.readAsString();
      final link = Link('${temp.path}/state-link.json');
      await link.create(store.file.path);
      final linkedStore = LibraryMetadataStateStore(File(link.path));
      await expectLater(
        linkedStore.read('A'),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        linkedStore.write('A', _state(6)),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        await FileSystemEntity.type(link.path, followLinks: false),
        FileSystemEntityType.link,
      );
      expect(await store.file.readAsString(), before);
    },
    skip: Platform.isWindows,
  );
}

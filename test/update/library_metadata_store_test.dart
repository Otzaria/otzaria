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

  test(
    'desktop clients share an absolute per-user path, including portable runs',
    () {
      expect(
        libraryMetadataStateFile(
          platform: 'windows',
          environment: {
            'APPDATA': r'C:\Users\user\AppData\Roaming',
          },
        ).path,
        r'C:\Users\user\AppData\Roaming\otzaria\library_metadata_state.json',
      );
      expect(
        libraryMetadataStateFile(
          platform: 'macos',
          environment: {
            'HOME': '/users/name',
          },
        ).path,
        '/users/name/Library/Application Support/otzaria/library_metadata_state.json',
      );
      expect(
        libraryMetadataStateFile(
          platform: 'linux',
          environment: {
            'HOME': '/home/name',
            'XDG_DATA_HOME': '/data/name/',
          },
        ).path,
        '/data/name/otzaria/library_metadata_state.json',
      );
      for (final xdg in ['', 'relative']) {
        expect(
          libraryMetadataStateFile(
            platform: 'linux',
            environment: {
              'HOME': '/home/name',
              'XDG_DATA_HOME': xdg,
            },
          ).path,
          '/home/name/.local/share/otzaria/library_metadata_state.json',
        );
      }
      for (final os in ['macos', 'linux', 'windows']) {
        expect(
          () => libraryMetadataStateFile(
            platform: os,
            environment: {
              'HOME': 'relative',
              'APPDATA': 'relative',
            },
          ),
          throwsStateError,
        );
      }
    },
  );

  test(
    'library scopes are independent and legacy state remains a migration floor',
    () async {
      await store.file.parent.create(recursive: true);
      final legacy = {
        ..._state(8).toJson(),
        'highWaterIssuedAt': '2026-12-20T12:00:00Z',
      };
      await store.file.writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'releases': {'A': legacy, 'A/L': _state(10).toJson()},
        }),
      );
      final combined = (await store.read('A', libraryTag: 'L'))!;
      expect(combined.sequence, 10);
      expect(combined.highWaterIssuedAt, '2026-12-20T12:00:00Z');
      expect((await store.read('A', libraryTag: 'other'))!.sequence, 8);
      await expectLater(
        store.write('A', _state(7), libraryTag: 'other'),
        throwsStateError,
      );
      await store.write('A', _state(9), libraryTag: 'other');
      final saved = jsonDecode(await store.file.readAsString()) as Map;
      expect(saved['schemaVersion'], 1);
      expect(saved['releases']['A'], legacy);
      expect(saved['releases']['A/L']['sequence'], 10);
      expect(saved['releases']['A/other']['sequence'], 9);
      expect(
        saved['releases']['A/other']['highWaterIssuedAt'],
        '2026-12-20T12:00:00Z',
      );
    },
  );

  test(
    'conflicting or damaged migration records never reset the state',
    () async {
      await store.file.parent.create(recursive: true);
      for (final releases in [
        {'A': _state(5).toJson(), 'A/L': _state(5, digit: 'c').toJson()},
        {
          'A': _state(5).toJson(),
          'A/L': {'sequence': 'bad'},
        },
        {'A': null},
      ]) {
        final original = jsonEncode({'schemaVersion': 1, 'releases': releases});
        await store.file.writeAsString(original);
        await expectLater(
          store.read('A', libraryTag: 'L'),
          throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
        );
        await expectLater(
          store.write('A', _state(6), libraryTag: 'L'),
          throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
        );
        expect(await store.file.readAsString(), original);
      }
    },
  );

  test('the same sequence with a different document is refused in the persisted layer', () async {
    await store.write('A', _state(5), libraryTag: 'L');
    await store.write(
      'A',
      _state(5),
      libraryTag: 'L',
    ); // the same document again is fine
    await expectLater(
      store.write('A', _state(5, digit: 'c'), libraryTag: 'L'),
      throwsStateError,
    );
    expect((await store.read('A', libraryTag: 'L'))!.documentDigest, 'a' * 64);
  });

  test(
    'a crash between the temporary file and the rename keeps the old state',
    () async {
      await store.write('A', _state(4), libraryTag: 'L');
      store.beforeRename = () async => throw const FileSystemException('crash');
      await expectLater(
        store.write('A', _state(6), libraryTag: 'L'),
        throwsA(isA<FileSystemException>()),
      );
      store.beforeRename = null;
      expect((await store.read('A', libraryTag: 'L'))!.sequence, 4);
      final leftovers = Directory('${temp.path}/s')
          .listSync()
          .map((e) => e.path)
          .where((p) => p.endsWith('.tmp') || p.contains('.library-metadata-'));
      expect(leftovers, isEmpty);
      await store.write('A', _state(6), libraryTag: 'L');
      expect((await store.read('A', libraryTag: 'L'))!.sequence, 6);
    },
  );

  test(
    'a stale temporary file from an earlier crash does not matter',
    () async {
      await Directory('${temp.path}/s').create(recursive: true);
      await File('${temp.path}/s/state.json.1.tmp').writeAsString('{garbage');
      await store.write('A', _state(2), libraryTag: 'L');
      expect((await store.read('A', libraryTag: 'L'))!.sequence, 2);
      expect(
        jsonDecode(await store.file.readAsString()),
        isA<Map<String, dynamic>>(),
      );
    },
  );

  test('a write waits while another process holds the lock', () async {
    await store.write('A', _state(1), libraryTag: 'L');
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
      final pending = store
          .write('A', _state(2), libraryTag: 'L')
          .then((_) => finished = true);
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
    expect((await store.read('A', libraryTag: 'L'))!.sequence, 2);
  });

  test(
    'concurrent writers from two store instances lose nothing and never lower',
    () async {
      final other = LibraryMetadataStateStore(
        File('${temp.path}/s/../s/state.json'),
      );
      await Future.wait([
        for (var i = 1; i <= 10; i++)
          (i.isEven ? store : other)
              .write('A', _state(i), libraryTag: 'L')
              .catchError((
                Object error,
              ) {
                expect(error, isA<StateError>());
              }),
      ]);
      expect((await store.read('A', libraryTag: 'L'))!.sequence, 10);
    },
  );

  test(
    'two processes preserve entries written for different releases',
    () async {
      await store.write('A', _state(1), libraryTag: 'L');
      final child = await _worker('write', store.file, ['B', '9']);
      final errors = child.stderr.transform(utf8.decoder).join();
      try {
        await store.write('C', _state(7), libraryTag: 'L');
        expect(
          await child.exitCode.timeout(const Duration(seconds: 15)),
          0,
          reason: await errors,
        );
        expect((await store.read('A', libraryTag: 'L'))!.sequence, 1);
        expect((await store.read('B', libraryTag: 'L'))!.sequence, 9);
        expect((await store.read('C', libraryTag: 'L'))!.sequence, 7);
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
      libraryTag: 'L',
    );
    await LibraryMetadataStateStore(store.file)
        .write('A', _state(6), libraryTag: 'L');
    final stored = (await store.read('A', libraryTag: 'L'))!;
    expect(stored.sequence, 6);
    expect(stored.highWaterIssuedAt, '2026-12-20T12:00:00Z');
  });

  test(
    'a state-file symlink is rejected without replacing it or its target',
    () async {
      await store.write('A', _state(5), libraryTag: 'L');
      final before = await store.file.readAsString();
      final link = Link('${temp.path}/state-link.json');
      await link.create(store.file.path);
      final linkedStore = LibraryMetadataStateStore(File(link.path));
      await expectLater(
        linkedStore.read('A', libraryTag: 'L'),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        linkedStore.write('A', _state(6), libraryTag: 'L'),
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

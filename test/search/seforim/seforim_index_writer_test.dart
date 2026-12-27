// Writing the user's own books: what is prepared where, when it is committed
// and when the index is merged.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_index_writer.dart';
import 'package:otzaria_search/otzaria_search.dart'
    show EngineErrorKind, SeforimEngineException;
import 'package:otzaria_search/seforim_db.dart' as sdb;

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';

/// Each write to the index: the books it put and whether it merged.
class _Store implements UserIndexStore {
  final writes = <(List<String>, bool)>[];
  final deletes = <String>[];
  int merges = 0;
  final documentsByKey = <String, sdb.UserDocument>{};

  /// What the next writes wait for, or fail with.
  final before = <Future<void> Function()>[];

  @override
  Future<List<sdb.UserDocumentInfo>> documents() async => const [];

  @override
  Future<int> updateUserDocuments({
    List<sdb.UserDocument> put = const [],
    List<String> delete = const [],
    bool merge = true,
    bool economy = false,
  }) async {
    if (before.isNotEmpty) await before.removeAt(0)();
    writes.add(([for (final d in put) d.key], merge));
    deletes.addAll(delete);
    for (final d in put) {
      documentsByKey[d.key] = d;
    }
    return 0;
  }

  @override
  Future<void> startMerge() async => merges++;
}

Map<String, Uint8List> _filesOf(Directory dir) => {
  for (final file in dir.listSync().whereType<File>())
    file.path: file.readAsBytesSync(),
};

/// Set on the test's isolate only.
bool _onTestIsolate = false;
Future<BigInt> _whereItRuns({required List<int> text}) async =>
    _onTestIsolate ? BigInt.one : BigInt.two;

void main() {
  late _Store store;
  setUp(() {
    store = _Store();
    _onTestIsolate = true;
  });

  SeforimIndexWriteEngine writerOf({int? maxPendingBytes}) =>
      SeforimIndexWriteEngine(
        store,
        libraryKeys: () => const [],
        onLibraryBookChanged: () {},
        maxPendingBytes: maxPendingBytes,
        metadataFingerprint: ({required title, required topics, extraFacets}) =>
            BigInt.one,
        textFingerprint: _whereItRuns,
      );

  Future<int> add(SeforimIndexWriteEngine writer, String key, String text) =>
      writer.addTextBookBytes(
        title: key,
        topics: '',
        filePath: key,
        text: Uint8List.fromList(utf8.encode(text)),
        textStorage: TextStorage.inIndex,
      );

  BigInt textHashOf(String key) =>
      SeforimStamp.decode(store.documentsByKey[key]!.stamp)!.textHash;

  test('a long book is prepared off this isolate, the same way', () async {
    final writer = writerOf();
    const section = '<h1>שער</h1>\nשורה ראשונה\nשורה שנייה\n';
    final long = section * 2000;
    expect(await add(writer, 'short', section), 4);
    expect(await add(writer, 'long', long), 6001);
    await writer.commit();

    expect(textHashOf('short'), BigInt.one);
    expect(textHashOf('long'), BigInt.two);
    final lines = store.documentsByKey['long']!.lines;
    expect(lines[4].text, 'שורה ראשונה');
    expect(lines[5].locator, 3, reason: 'the heading above the line');
  });

  test('a long PDF is prepared off this isolate, the same way', () async {
    if (!await tryInitSearchEngine()) {
      return markTestSkipped(searchEngineSkipReason);
    }
    final writer = writerOf();
    Future<int> addPages(String key, int pages) {
      final bytes = BytesBuilder();
      final ends = <int>[];
      for (var page = 0; page < pages; page++) {
        for (final part in ['ספר, עמוד ${page + 1}', 'שורה בעמוד\nועוד אחת']) {
          bytes.add(utf8.encode(part));
          ends.add(bytes.length);
        }
      }
      return writer.addPdfBookBytes(
        title: 'ספר',
        topics: '',
        filePath: key,
        bytes: bytes.takeBytes(),
        ends: ends,
        pageIndexes: [for (var page = 0; page < pages; page++) page],
      );
    }

    expect(await addPages('short.pdf', 3), 3);
    expect(await addPages('long.pdf', 2000), 2000);
    await writer.commit();
    expect(textHashOf('short.pdf'), BigInt.one);
    expect(textHashOf('long.pdf'), BigInt.two);
    final last = store.documentsByKey['long.pdf']!.lines.last;
    expect((last.text, last.locator), ('שורה בעמוד\nועוד אחת', 1999));
  });

  test('text waiting for a commit is bounded by its size', () async {
    final writer = writerOf(maxPendingBytes: 1000);
    await add(writer, 'a', 'א' * 300);
    expect(store.writes, isEmpty);
    await add(writer, 'b', 'ב' * 300);
    expect(store.writes.map((w) => w.$1), [
      ['a', 'b'],
    ]);
    await add(writer, 'c', 'ג' * 300);
    expect(store.writes, hasLength(1), reason: 'the count starts again');
    await writer.commit();
    expect(store.writes.last.$1, ['c']);
  });

  test('a change made during a write goes in the next one', () async {
    final writer = writerOf();
    final written = Completer<void>();
    store.before.add(() => written.future);
    await add(writer, 'a', 'טקסט');
    final first = writer.commit();
    await pumpEventQueue();
    await add(writer, 'b', 'טקסט');
    await writer.deleteDocumentsByFilePaths(filePaths: ['a']);
    final second = writer.commit();
    await pumpEventQueue();
    expect(store.writes, isEmpty, reason: 'one write at a time');

    written.complete();
    await first;
    await second;
    expect(store.writes.map((w) => w.$1), [
      ['a'],
      ['b'],
    ]);
    expect(store.deletes, ['a']);
  });

  group('a write that failed', () {
    Future<void> fail() async => throw SeforimEngineException('disk full');
    Future<void> failing(Future<void> write) =>
        expectLater(write, throwsA(isA<SeforimEngineException>()));

    test('leaves its books to the next one', () async {
      final writer = writerOf(maxPendingBytes: 1000);
      await add(writer, 'a', 'א' * 300);
      store.before.add(fail);
      await failing(add(writer, 'b', 'ב' * 300));
      // the run gives up the book it was adding, and goes on
      await writer.deleteDocumentsByFilePaths(filePaths: ['b']);
      await writer.commit();
      expect(store.documentsByKey.keys, ['a']);
    });

    test('does not undo what changed during it', () async {
      final writer = writerOf();
      await writer.deleteDocumentsByFilePaths(filePaths: ['old']);
      for (final key in ['a', 'b', 'c']) {
        await add(writer, key, 'ישן');
      }
      final ended = Completer<void>();
      store.before.add(() async {
        await ended.future;
        await fail();
      });
      final first = failing(writer.commit());
      await pumpEventQueue();
      await add(writer, 'a', 'חדש');
      await writer.deleteDocumentsByFilePaths(filePaths: ['b']);
      ended.complete();
      await first;
      await writer.commit();
      expect(store.deletes, unorderedEquals(['old', 'b']));
      expect(
        store.documentsByKey.map((key, d) => MapEntry(key, d.lines.first.text)),
        {'a': 'חדש', 'c': 'ישן'},
      );
    });

    test('counts its text again, and a rollback drops it', () async {
      final writer = writerOf(maxPendingBytes: 1000);
      await add(writer, 'a', 'א' * 300);
      store.before.add(fail);
      await failing(writer.commit());
      await add(writer, 'b', 'ב' * 300);
      expect(store.writes.map((w) => w.$1), [
        ['a', 'b'],
      ]);

      await add(writer, 'c', 'ג');
      store.before.add(fail);
      await failing(writer.commit());
      await writer.rollback();
      await writer.commit();
      expect(store.writes, hasLength(1));
    });
  });

  test('a write waits for another writer of the index', () async {
    final writer = writerOf();
    Future<void> busy() async => throw SeforimEngineException(
      'Failed to acquire Lockfile: LockBusy. ...',
      errorKind: EngineErrorKind.busy,
    );
    store.before.addAll([busy, busy]);
    await add(writer, 'a', 'טקסט');
    await writer.commit();
    expect(store.writes.single.$1, ['a']);

    store.before.add(() async => throw SeforimEngineException('disk full'));
    await add(writer, 'b', 'טקסט');
    await expectLater(
      writer.commit(),
      throwsA(isA<SeforimEngineException>()),
    );
  });

  test('a run merges once, at its end', () async {
    final writer = writerOf();
    for (final key in ['a', 'b', 'c']) {
      await add(writer, key, 'טקסט');
      await writer.commit();
    }
    expect(store.merges, 0);
    await writer.optimize();
    expect(store.merges, 1);
    expect(store.writes.map((w) => w.$2), everyElement(isFalse));

    await writer.commit();
    await writer.optimize();
    expect(store.merges, 1, reason: 'nothing to merge');
  });

  test('books are found between the commits, and merged later', () async {
    const titles = ['אישי א', 'אישי ב', 'אישי ג'];
    if (!await tryInitSearchEngine()) {
      return markTestSkipped(searchEngineSkipReason);
    }
    final library = await SmallSeforimLibrary.create();
    addTearDown(library.dispose);
    final books = <String, Book>{};
    library.personal.addAll([
      for (final title in titles)
        (shelf) => books[title] = PdfBook(
          title: title,
          path: '/$title.pdf',
          category: shelf,
        ),
    ]);
    await library.loadLibrary();
    await library.buildIndex();
    final keys = [
      for (final title in titles) BookIdentity.indexedFilePath(books[title]!),
    ];
    final backend = SeforimBackend.instance;

    int segments() =>
        Directory('${library.indexRoot}/user')
            .listSync()
            .where((f) => f.path.endsWith('.store'))
            .length;
    Future<void> mergeEnd() async {
      for (var i = 0; i < 100 && segments() > 1; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(segments(), 1);
    }

    Future<List<String>> found(
      String query, {
      SearchMode mode = SearchMode.exact,
      Map<String, Map<String, bool>> options = const {},
    }) async {
      final page = await (await backend.operations()).searchAndCountExact(
        SearchEngineRequest(
          query: query,
          facets: const ['/'],
          limit: 100,
          order: ResultsOrder.catalogue,
          searchMode: mode,
          distance: mode == SearchMode.fuzzy ? 1 : 0,
          searchOptions: options,
        ),
      );
      return [for (final r in page.results) r.title]..sort();
    }

    Future<void> expectAll() async {
      expect(await found('חכמה'), titles);
      expect(await found('והתבוננוט', mode: SearchMode.fuzzy), titles);
      expect(await found('ישן'), isEmpty, reason: 'replaced');
      expect(await found('שורה'), hasLength(20), reason: 'the library');
    }

    final writer = await backend.indexWriter();
    await add(writer, keys.first, 'טקסט ישן');
    await writer.commit();
    for (final key in keys) {
      await writer.deleteDocumentsByFilePaths(filePaths: [key]);
      await add(writer, key, 'חכמה והתבוננות');
      await writer.commit();
    }
    expect(segments(), greaterThan(1));
    await expectAll();
    final user = Directory('${library.indexRoot}/user');
    final apart = _filesOf(user);
    await writer.optimize();
    await expectAll();
    await mergeEnd();
    await expectAll();

    // the app ended in the middle of the merge: half of each new file, and
    // the engine's list of its files names them
    final merged = _filesOf(user);
    final listPath = '${user.path}/.managed.json';
    List<Object?> listed(Map<String, Uint8List> files) =>
        jsonDecode(utf8.decode(files[listPath]!)) as List<Object?>;
    apart[listPath] = utf8.encode(
      jsonEncode({...listed(apart), ...listed(merged)}.toList()),
    );
    await backend.close();
    user.deleteSync(recursive: true);
    user.createSync();
    apart.forEach((path, bytes) => File(path).writeAsBytesSync(bytes));
    for (final MapEntry(key: path, value: bytes) in merged.entries) {
      if (!apart.containsKey(path)) {
        File(path).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      }
    }
    await expectAll();
    await writer.deleteDocumentsByFilePaths(filePaths: [keys.first]);
    await add(writer, keys.first, 'חכמה והתבוננות');
    await writer.commit();
    await writer.optimize();
    await mergeEnd();
    await expectAll();

    // a run that starts during the merge of the one before it
    await writer.deleteDocumentsByFilePaths(filePaths: [keys.first]);
    await add(writer, keys.first, 'חכמה והתבוננות');
    await writer.commit();
    await writer.optimize();
    await writer.deleteDocumentsByFilePaths(filePaths: [keys.last]);
    await add(writer, keys.last, 'חכמה ודעת והתבוננות');
    await writer.commit();
    await expectAll();
    // the folder is moved during a merge
    await writer.optimize();
    await backend.withIndexClosed(() async {
      final files = _filesOf(user).keys.toSet();
      await user.rename('${user.path}.moved');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(user.existsSync(), isFalse);
      await Directory('${user.path}.moved').rename(user.path);
      expect(_filesOf(user).keys.toSet(), files);
    });
    await expectAll();
    await mergeEnd();

    await writer.deleteDocumentsByFilePaths(filePaths: [keys.last]);
    await add(writer, keys.last, 'חכמה ודעת והתבוננות');
    await writer.commit();
    expect(segments(), greaterThan(1));
    // the run stopped here, and the app was closed: the next open merges
    await backend.close();
    await expectAll();
    await mergeEnd();
    await expectAll();
  });
}

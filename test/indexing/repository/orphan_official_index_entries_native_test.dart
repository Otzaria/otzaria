import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';

/// #8052: ספר רשמי שנמחק מהספרייה (עדכון ספרייה) השאיר באינדקס מסמכים
/// שאי אפשר לפתוח ("תוצאת החיפוש שייכת לאינדקס ישן"), וניקוי היתומים לא
/// מחק אותם לעולם — בזמן שההגדרות מציגות "האינדקס מעודכן".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late SearchEngine engine;
  late TantivyDataProvider provider;
  late DataRepository dataRepository;

  Future<void> index(List<(String key, String title)> docs) async {
    await engine.addDocumentsBatch(
      docs: [
        for (final (key, title) in docs)
          DocumentInput(
            ordinal: 0,
            title: title,
            reference: title,
            topics: '/בדיקה',
            text: 'ייחודי $title',
            segment: BigInt.one,
            isPdf: false,
            filePath: key,
          ),
      ],
    );
    await engine.commit();
    provider.indexedFilePaths.addAll([for (final (key, _) in docs) key]);
  }

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    dataRepository = DataRepository.instance;
    expect(await tryInitSearchEngine(), isTrue, reason: searchEngineSkipReason);
    root = await Directory.systemTemp.createTemp('orphan-official-');
    final dir = await Directory('${root.path}/index').create();
    engine = await SearchEngine.newInstance(path: dir.path);
    provider = TantivyDataProvider.forTesting(Future.value(engine))
      ..activeIndexPath = dir.path;
    await Settings.setValue<String>(SettingsRepository.keyIndexPath, dir.path);
    await provider.engine;
  });

  tearDown(() async {
    dataRepository.invalidateLibraryCache();
    engine.dispose();
    await root.delete(recursive: true);
  });

  Future<Set<String>> indexedKeys() async =>
      (await engine.countDocumentsByFilePath()).keys.toSet();

  Future<int> dropOrphans(Library library) =>
      IndexingRepository(provider).dropOrphanedIndexEntries(
        library,
        customFolders: const [],
        attachedLibraries: const [],
      );

  test('ספר רשמי שנמחק מהקטלוג נמחק מהאינדקס, גם בעל מזהה חיצוני', () async {
    final kept = TextBook(id: 1, title: 'נשאר');
    final keptExternal = PdfBook(
      title: 'חיצוני נשאר',
      path: '/lib/a.pdf',
      externalLibraryId: 'kept',
    );
    final user = TextBook(id: 3, title: 'אישי', source: BookSource.user);
    await index([
      (BookIdentity.indexedFilePath(kept), kept.title),
      (BookIdentity.indexedFilePath(keptExternal), keptExternal.title),
      (BookIdentity.indexedFilePath(user), user.title),
      (BookIdentity.officialBookKey(2), 'נמחק בעדכון'),
      (BookIdentity.externalIdentityKey('gone'), 'חיצוני שנמחק'),
    ]);
    final library = Library(categories: [])
      ..books.addAll([kept, keptExternal, user]);
    dataRepository.library = Future.value(library);

    final dropped = await dropOrphans(library);

    expect(dropped, 2);
    expect(await indexedKeys(), {'id:1', 'ext:kept', 'uid:3'});
    expect(provider.indexedFilePaths, {'id:1', 'ext:kept', 'uid:3'});
  });

  test(
    'קטלוג בלי ספרים רשמיים (המסד לא נטען) אינו מוחק מפתחות רשמיים',
    () async {
      final user = TextBook(id: 3, title: 'אישי', source: BookSource.user);
      await index([
        (BookIdentity.officialBookKey(1), 'רשמי'),
        (BookIdentity.externalIdentityKey('x'), 'חיצוני'),
        (BookIdentity.indexedFilePath(user), user.title),
      ]);
      final library = Library(categories: [])..books.add(user);

      dataRepository.library = Future.value(library);

      final dropped = await dropOrphans(library);

      expect(dropped, 0);
      expect(await indexedKeys(), {'id:1', 'ext:x', 'uid:3'});
    },
  );

  test('קטלוג שהוחלף אינו מוחק ספר רשמי שחזר לקטלוג', () async {
    await index([('id:1', 'נשאר'), ('id:2', 'חזר'), ('uid:3', 'אישי יתום')]);
    final kept = TextBook(id: 1, title: 'נשאר');
    final outdated = Library(categories: [])..books.add(kept);
    dataRepository.library = Future.value(outdated);
    await dataRepository.library;

    final pending = dropOrphans(outdated);
    final restored = Library(categories: [])
      ..books.addAll([kept, TextBook(id: 2, title: 'חזר')]);
    dataRepository.library = Future.value(restored);
    await dataRepository.library;

    expect(await pending, 1);
    expect(await indexedKeys(), {'id:1', 'id:2'});
    expect(provider.indexedFilePaths, {'id:1', 'id:2'});
  });

  test('קטלוג חדש אינו מוחק ספר רשמי מהמנוע בנתיב הישן', () async {
    await index([('id:1', 'נשאר'), ('id:2', 'בספרייה הקודמת')]);
    final library = Library(categories: [])
      ..books.add(TextBook(id: 1, title: 'נשאר'));
    dataRepository.library = Future.value(library);
    await Settings.setValue<String>(
      SettingsRepository.keyIndexPath,
      '${root.path}/new-index',
    );

    expect(await dropOrphans(library), 0);
    expect(await indexedKeys(), {'id:1', 'id:2'});
    expect(provider.indexedFilePaths, {'id:1', 'id:2'});
  });

  test('החלפת מילון בזמן commit שומרת מעקב באותו מנוע', () async {
    await index([('id:1', 'נשאר'), ('id:2', 'יתום')]);
    final library = Library(categories: [])
      ..books.add(TextBook(id: 1, title: 'נשאר'));
    dataRepository.library = Future.value(library);
    final replacementStarted = Completer<void>();
    final finishReplacement = Completer<void>();
    late Future<void> replacement;
    provider.engine = Future.value(
      _EngineWithCommitCallback(engine, () {
        replacement = provider.replaceMagicDictionaryDetached(() async {
          replacementStarted.complete();
          await finishReplacement.future;
        });
      }),
    );
    final generation = provider.engine;

    final cleanup = dropOrphans(library);
    try {
      await replacementStarted.future.timeout(const Duration(seconds: 5));
      expect(provider.isCurrentEngine(generation), isFalse);
      await Future<void>.delayed(Duration.zero);
    } finally {
      finishReplacement.complete();
    }
    await replacement;

    expect(await cleanup, 1);
    expect(await indexedKeys(), {'id:1'});
    expect(provider.indexedFilePaths, {'id:1'});
  });
}

class _EngineWithCommitCallback implements SearchEngine {
  _EngineWithCommitCallback(this.engine, this.onCommit);

  final SearchEngine engine;
  final void Function() onCommit;

  @override
  Future<void> deleteDocumentsByFilePaths({required List<String> filePaths}) =>
      engine.deleteDocumentsByFilePaths(filePaths: filePaths);

  @override
  Future<void> commit() async {
    await engine.commit();
    onCommit();
  }

  @override
  Future<bool> setMagicDictionaryPath({required String path}) async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

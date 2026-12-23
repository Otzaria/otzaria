import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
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
    expect(await tryInitSearchEngine(), isTrue, reason: searchEngineSkipReason);
    root = await Directory.systemTemp.createTemp('orphan-official-');
    final dir = await Directory('${root.path}/index').create();
    engine = await SearchEngine.newInstance(path: dir.path);
    provider = TantivyDataProvider.forTesting(Future.value(engine));
    await provider.engine;
  });

  tearDown(() async {
    engine.dispose();
    await root.delete(recursive: true);
  });

  Future<Set<String>> indexedKeys() async =>
      (await engine.countDocumentsByFilePath()).keys.toSet();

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
    final repository = IndexingRepository(provider);

    final dropped = await repository.dropOrphanedIndexEntries(
      library,
      customFolders: const [],
      attachedLibraries: const [],
    );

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

      final dropped = await IndexingRepository(provider)
          .dropOrphanedIndexEntries(
            library,
            customFolders: const [],
            attachedLibraries: const [],
          );

      expect(dropped, 0);
      expect(await indexedKeys(), {'id:1', 'ext:x', 'uid:3'});
    },
  );
}

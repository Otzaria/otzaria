import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/index_write_engine.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

/// #8052: ספר חיצוני שהוסר מהספרייה השאיר באינדקס מסמכים שאי אפשר לפתוח
/// ("תוצאת החיפוש שייכת לאינדקס ישן"), בזמן שההגדרות מציגות "האינדקס מעודכן".
/// ספר מהמסד (`id:`) נמחק מאינדקס הספרייה עם עדכון המסד עצמו.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  group('ניקוי ספרים חיצוניים', () {
    late SeforimTestLibrary fixture;
    late _Index provider;
    late DataRepository repository;
    final kept = TextBook(id: 1, title: 'נשאר');

    setUp(() async {
      fixture = await SeforimTestLibrary.create([
        const TestLibraryBook(1, 'נשאר', ['ייחודי נשאר']),
      ]);
      repository = DataRepository.instance;
    });

    tearDown(() => fixture.dispose());

    Future<Set<String>> indexedKeys() async =>
        (await (await SeforimBackend.instance.indexWriter())
                .getIndexedFilePaths())
            .toSet();

    Future<void> index(List<String> keys) async {
      final writer = await SeforimBackend.instance.indexWriter();
      await writer.addDocumentsBatch(
        docs: [
          for (final key in keys)
            DocumentInput(
              ordinal: 0,
              title: key,
              reference: key,
              topics: '/בדיקה',
              text: 'ייחודי מסמך',
              segment: BigInt.one,
              isPdf: false,
              filePath: key,
            ),
        ],
      );
      await writer.commit();
      provider = _Index();
      expect(await provider.indexedBooksReady(), isTrue);
      expect(provider.indexedFilePaths, {'id:1', ...keys});
    }

    Library catalog(List<Book> books) {
      final library = Library(categories: [])..books.addAll(books);
      repository.library = Future.value(library);
      return library;
    }

    PdfBook external(String id) =>
        PdfBook(title: id, path: '/lib/$id.pdf', externalLibraryId: id);

    Future<int> dropOrphans(Library library) =>
        IndexingRepository(provider).dropOrphanedIndexEntries(
          library,
          customFolders: const [],
          attachedLibraries: const [],
        );

    test('ספר חיצוני שהוסר מהקטלוג נמחק מהאינדקס', () async {
      final user = TextBook(id: 3, title: 'אישי', source: BookSource.user);
      await index([
        BookIdentity.externalIdentityKey('kept'),
        BookIdentity.externalIdentityKey('gone'),
        BookIdentity.indexedFilePath(user),
      ]);

      final dropped = await dropOrphans(
        catalog([kept, external('kept'), user]),
      );

      expect(dropped, 1);
      expect(await indexedKeys(), {'id:1', 'ext:kept', 'uid:3'});
      expect(provider.indexedFilePaths, {'id:1', 'ext:kept', 'uid:3'});
    });

    test('ספר מהמסד שאינו בקטלוג אינו נספר ונשאר במעקב', () async {
      await index(const []);

      final dropped = await dropOrphans(
        catalog([TextBook(id: 7, title: 'אחר')]),
      );

      expect(dropped, 0);
      expect(provider.indexedFilePaths, {'id:1'});
    });

    test('קטלוג בלי ספרים מהמסד (המסד לא נטען) אינו מוחק', () async {
      final user = TextBook(id: 3, title: 'אישי', source: BookSource.user);
      await index(['ext:x', 'uid:3']);

      expect(await dropOrphans(catalog([user])), 0);
      expect(await indexedKeys(), containsAll(['ext:x', 'uid:3']));
      expect(provider.indexedFilePaths, {'id:1', 'ext:x', 'uid:3'});
    });

    test('קטלוג שהוחלף לפני הניקוי אינו מוחק ספר שחזר', () async {
      await index(['ext:back', 'uid:3']);

      final pending = dropOrphans(catalog([kept]));
      catalog([kept, external('back')]);

      expect(await pending, 1);
      expect(await indexedKeys(), {'id:1', 'ext:back'});
      expect(provider.indexedFilePaths, {'id:1', 'ext:back'});
    });

    test('קטלוג שהוחלף רגע לפני המחיקה אינו מוחק ספר שחזר', () async {
      await index(['ext:back']);
      final outdated = catalog([kept]);
      provider.onWriter = () => catalog([kept, external('back')]);

      expect(await dropOrphans(outdated), 0);
      expect(await indexedKeys(), {'id:1', 'ext:back'});
      expect(provider.indexedFilePaths, {'id:1', 'ext:back'});
    });

    test('קטלוג חדש אינו מוחק מהאינדקס שבנתיב הישן', () async {
      await index(['ext:previous']);
      final library = catalog([kept]);
      await Settings.setValue<String>(
        SettingsRepository.keyIndexPath,
        p.join(fixture.root.path, 'new-index'),
      );

      expect(await dropOrphans(library), 0);
      expect(await indexedKeys(), {'id:1', 'ext:previous'});
      expect(provider.indexedFilePaths, {'id:1', 'ext:previous'});
    });

    test('החלפת מילון בזמן המחיקה שומרת על המעקב', () async {
      await index(['ext:gone']);
      final library = catalog([kept]);
      final finish = Completer<void>();
      late Future<void> replacement;
      provider.onWriter = () => replacement = provider
          .replaceMagicDictionaryDetached(() => finish.future);

      final cleanup = dropOrphans(library);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      finish.complete();

      expect(await cleanup, 1);
      await replacement;
      expect(await indexedKeys(), {'id:1'});
      expect(provider.indexedFilePaths, {'id:1'});
    });
  }, skip: ready ? false : searchEngineSkipReason);
}

/// המעקב של האפליקציה מעל המנוע האמיתי, עם פעולה רגע לפני הכתיבה הבאה.
class _Index extends TantivyDataProvider {
  _Index()
    : super.forTesting(
        loadIndexed: () async =>
            (await SeforimBackend.instance.indexWriter()).getIndexedFilePaths(),
      );

  void Function()? onWriter;

  @override
  Future<IndexWriteEngine> indexWriter() async {
    final writer = await super.indexWriter();
    onWriter?.call();
    onWriter = null;
    return writer;
  }
}

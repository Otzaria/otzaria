import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/utils/reader_location_resolver.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _CountingLibrary extends Library {
  _CountingLibrary(List<Book> books) : super(categories: []) {
    this.books = books;
  }

  int scans = 0;

  @override
  List<Book> getIndexableBooks() {
    scans++;
    return super.getIndexableBooks();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DataRepository repository;
  const title = 'רש"י על בראשית';

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    repository = DataRepository.instance;
    repository.invalidateLibraryCache();
  });
  tearDown(() => repository.invalidateLibraryCache());

  Future<_CountingLibrary> catalog(List<Book> books) async {
    final library = _CountingLibrary(books);
    repository.library = Future.value(library);
    await repository.library;
    return library;
  }

  TextBookTab tabFor(TextBook book) {
    final tab = TextBookTab(book: book, index: 604)
      ..currentTitle.value = 'פרק יב, פסוק ג';
    addTearDown(tab.dispose);
    return tab;
  }

  group('זהות ספר בקורא — 6263', () {
    test('הספר שנפתח בכותרת בלבד מקבל id ו-UID של הקטלוג', () async {
      await catalog([TextBook(id: 101, title: title, categoryId: 7)]);
      final tab = tabFor(TextBook(title: title));
      tab.bloc.emit(
        TextBookLoaded.initial(
          book: tab.book,
          index: 604,
          showLeftPane: false,
          splitView: false,
        ),
      );

      final payload = (await resolveReaderLocation(tab))!.toJson();

      expect(payload, {
        'currentBook': title,
        'currentBookId': title,
        'bookUid': 'id:101',
        'currentId': 101,
        'currentType': 'text',
        'currentSource': 'library',
        'currentIndex': 604,
        'currentRef': 'פרק יב, פסוק ג',
      });
      expect(tab.book.id, isNull);
    });

    for (final source in [
      BookSource.official,
      BookSource.user,
      BookSource.attached('first'),
      BookSource.attached('second'),
    ]) {
      test('כותרת ומספר זהים במקורות אחרים אינם מתערבבים: $source', () async {
        final selected = TextBook(id: 42, title: title, source: source);
        await catalog([
          TextBook(id: 42, title: title, source: BookSource.attached('decoy')),
          PdfBook(id: 42, title: title, path: '/tmp/decoy.pdf', source: source),
          selected,
        ]);
        final result = await resolveReaderLocation(
          tabFor(TextBook(title: title, source: source)),
        );

        expect(result!.currentId, 42);
        expect(result.bookUid, PluginBookIdentity.uidOf(selected));
        expect(result.currentSource, PluginBookIdentity.sourceOf(selected));
        expect(result.currentType, 'text');
      });
    }

    test('מקור חסר בקטלוג אינו נופל לספר בעל אותו שם ממקור אחר', () async {
      await catalog([TextBook(id: 101, title: title)]);
      final tab = tabFor(TextBook(title: title, source: BookSource.user));

      final result = await resolveReaderLocation(tab);

      expect(result!.currentId, isNull);
      expect(result.currentSource, 'user');
      expect(result.bookUid, PluginBookIdentity.uidOf(tab.book));
    });

    test('קטגוריה ידועה מכריעה בין ספרי טקסט באותו שם', () async {
      await catalog([
        TextBook(id: 101, title: title, categoryId: 7),
        TextBook(id: 102, title: title, categoryId: 8),
      ]);
      final result = await resolveReaderLocation(
        tabFor(TextBook(title: title, categoryId: 8)),
      );

      expect(result!.currentId, 102);
      expect(result.bookUid, 'id:102');
    });

    test('כותרת עמומה וקטגוריה שאינה תואמת משאירות id ריק', () async {
      await catalog([
        TextBook(id: 101, title: title, categoryId: 7),
        TextBook(id: 102, title: title, categoryId: 8),
      ]);
      for (final categoryId in [null, 9]) {
        final result = await resolveReaderLocation(
          tabFor(TextBook(title: title, categoryId: categoryId)),
        );
        expect(result!.currentId, isNull);
      }
    });

    test('נתיב ידוע מבחין בין שני קבצים אישיים באותו שם', () async {
      TextBook file(String path, [int? id]) => TextBook(
        id: id,
        title: title,
        categoryId: 7,
        filePath: path,
        source: BookSource.user,
      );
      await catalog([
        file('/tmp/first.txt', 101),
        file('/tmp/second.txt', 102),
      ]);

      final selected = await resolveReaderLocation(
        tabFor(file('/tmp/second.txt')),
      );
      final missing = await resolveReaderLocation(
        tabFor(file('/tmp/missing.txt')),
      );

      expect(selected!.currentId, 102);
      expect(selected.bookUid, 'uid:102');
      expect(missing!.currentId, isNull);
    });

    test('השלמת המזהה שומרת את המהדורה ואת כותרת הכרטיסייה', () async {
      await catalog([TextBook(id: 101, title: title)]);
      final book = TextBook(
        title: title,
        versionTitle: 'Selected edition',
        heVersionTitle: 'מהדורה נבחרת',
      );
      final tab = tabFor(book);
      final result = await resolveReaderLocation(tab);

      expect(result!.currentId, 101);
      expect(result.currentBook, tab.title);
      expect(result.currentBook, contains('מהדורה נבחרת'));
      expect(result.bookUid, 'id:101');
      expect(tab.book.versionTitle, 'Selected edition');
      expect(tab.book.heVersionTitle, 'מהדורה נבחרת');
      expect(tab.book.id, isNull);
    });

    test('רשומת קטלוג בלי מזהה משאירה התאמה עמומה גם לצד מזהה ידוע', () async {
      await catalog([TextBook(id: 101, title: title), TextBook(title: title)]);

      expect(
        (await resolveReaderLocation(tabFor(TextBook(title: title))))!
            .currentId,
        isNull,
      );
    });

    test('מזהה חיצוני ידוע חייב להתאים ואינו מושאל לכותרת בלבד', () async {
      await catalog([
        TextBook(id: 101, title: title, externalLibraryId: 'oh:1'),
        TextBook(id: 102, title: title, externalLibraryId: 'oh:2'),
      ]);
      final matched = await resolveReaderLocation(
        tabFor(TextBook(title: title, externalLibraryId: 'oh:2')),
      );
      final unknown = await resolveReaderLocation(
        tabFor(TextBook(title: title)),
      );

      expect(matched!.currentId, 102);
      expect(matched.bookUid, 'ext:oh:2');
      expect(unknown!.currentId, isNull);
    });

    test('מהדורה מפורשת אחרת בקטלוג אינה משאילה את המזהה שלה', () async {
      await catalog([TextBook(id: 101, title: title, versionTitle: 'first')]);
      final matched = await resolveReaderLocation(
        tabFor(TextBook(title: title, versionTitle: 'first')),
      );
      final different = await resolveReaderLocation(
        tabFor(TextBook(title: title, versionTitle: 'second')),
      );

      expect(matched!.currentId, 101);
      expect(different!.currentId, isNull);
    });

    test('מסמך מחוץ לעץ מזוהה לפי הפורמט והנתיב של עטיפת הטקסט', () async {
      final library =
          _CountingLibrary([
              TextBook(id: 101, title: title, source: BookSource.user),
            ])
            ..offTreeBooks = [
              DocxBook(
                id: 102,
                title: title,
                path: '/tmp/book.docx',
                source: BookSource.user,
              ),
            ];
      repository.library = Future.value(library);
      final tab = tabFor(
        DocxBook(
          title: title,
          path: '/tmp/book.docx',
          source: BookSource.user,
        ).toTextBook(),
      );

      final result = await resolveReaderLocation(tab);

      expect(result!.currentId, 102);
      expect(result.currentType, 'docx');
      expect(result.bookUid, 'uid:102');
    });

    test('נתיב קטגוריה ידוע מבדיל בין רשומות ללא categoryId', () async {
      await catalog([
        TextBook(id: 101, title: title, categoryPath: 'תנ״ך/ראשון'),
        TextBook(id: 102, title: title, categoryPath: 'תנ״ך/שני'),
      ]);
      final tab = tabFor(TextBook(title: title, categoryPath: 'תנ״ך/ראשון'));
      expect((await resolveReaderLocation(tab))!.currentId, 101);

      tab.book.categoryPath = 'תנ״ך/שני';

      expect((await resolveReaderLocation(tab))!.currentId, 102);
    });

    for (final duringLoad in [false, true]) {
      test(
        'שינוי נתיב הספר מבטל התאמה קודמת, בזמן טעינה: $duringLoad',
        () async {
          final library = _CountingLibrary([
            TextBook(id: 101, title: title, filePath: '/tmp/first.txt'),
            TextBook(id: 102, title: title, filePath: '/tmp/second.txt'),
          ]);
          final loading = Completer<Library>();
          repository.library = loading.future;
          if (!duringLoad) loading.complete(library);
          final tab = tabFor(
            TextBook(title: title, filePath: '/tmp/first.txt'),
          );
          final originalUid = PluginBookIdentity.uidOf(tab.book);
          final pending = resolveReaderLocation(tab);
          if (duringLoad) {
            await Future<void>.delayed(Duration.zero);
          } else {
            expect((await pending)!.currentId, 101);
          }

          tab.book.filePath = '/tmp/second.txt';
          if (duringLoad) {
            loading.complete(library);
            final snapshot = (await pending)!;
            expect(snapshot.currentId, isNull);
            expect(snapshot.bookUid, originalUid);
          }

          expect((await resolveReaderLocation(tab))!.currentId, 102);
        },
      );
    }

    test('id מפורש ו-PDF ללא id אינם נכתבים מחדש מהקטלוג', () async {
      final library = await catalog([TextBook(id: 101, title: title)]);
      final text = await resolveReaderLocation(
        tabFor(TextBook(id: 999, title: title)),
      );
      final pdf = PdfBookTab(
        book: PdfBook(title: title, path: '/tmp/book.pdf'),
        pageNumber: 3,
      );
      addTearDown(pdf.dispose);
      final pdfResult = await resolveReaderLocation(pdf);

      expect(text!.currentId, 999);
      expect(pdfResult!.currentId, isNull);
      expect(pdfResult.currentType, 'pdf');
      expect(library.scans, 0);
    });

    test('אין טעינת קטלוג חדשה כשהספרייה טרם התחילה להיטען', () async {
      expect(repository.libraryCacheIdentity, isNull);
      final result = await resolveReaderLocation(
        tabFor(TextBook(title: title)),
      );

      expect(result!.currentId, isNull);
      expect(repository.libraryCacheIdentity, isNull);
    });

    test('ממתין לקטלוג שכבר נטען בלי לאבד את המזהה', () async {
      final loading = Completer<Library>();
      repository.library = loading.future;
      final pending = resolveReaderLocation(tabFor(TextBook(title: title)));
      await Future<void>.delayed(Duration.zero);
      loading.complete(_CountingLibrary([TextBook(id: 101, title: title)]));

      expect((await pending)!.currentId, 101);
    });

    test('טעינת קטלוג מושהית שומרת צילום עקבי של המיקום בעת הקריאה', () async {
      final loading = Completer<Library>();
      repository.library = loading.future;
      final tab = tabFor(TextBook(title: title));
      final pending = resolveReaderLocation(tab);
      tab.bloc.emit(
        TextBookLoaded.initial(
          book: tab.book,
          index: 900,
          showLeftPane: false,
          splitView: false,
        ).copyWith(selectedIndex: 900, currentTitle: 'מיקום חדש'),
      );
      await Future<void>.delayed(Duration.zero);
      loading.complete(_CountingLibrary([TextBook(id: 101, title: title)]));

      final snapshot = (await pending)!;
      expect(snapshot.currentId, 101);
      expect(snapshot.currentBook, title);
      expect(snapshot.currentIndex, 604);
      expect(snapshot.currentRef, 'פרק יב, פסוק ג');
      final next = (await resolveReaderLocation(tab))!;
      expect(next.currentIndex, 900);
      expect(next.currentRef, 'מיקום חדש');
    });

    test('תוצאה מאוחרת מדור קטלוג ישן אינה מספקת מזהה ישן', () async {
      final loading = Completer<Library>();
      repository.library = loading.future;
      final tab = tabFor(TextBook(title: title));
      final pending = resolveReaderLocation(tab);
      await Future<void>.delayed(Duration.zero);
      await catalog([TextBook(id: 202, title: title)]);
      loading.complete(_CountingLibrary([TextBook(id: 101, title: title)]));

      expect((await pending)!.currentId, isNull);
      expect((await resolveReaderLocation(tab))!.currentId, 202);
    });

    test('cache miss מתרענן בדור חדש גם כשהקטלוג הוא אותו אובייקט', () async {
      final library = await catalog([]);
      final tab = tabFor(TextBook(title: title));
      expect((await resolveReaderLocation(tab))!.currentId, isNull);

      library.books = [TextBook(id: 101, title: title)];
      repository.library = Future.value(library);
      await repository.library;

      expect((await resolveReaderLocation(tab))!.currentId, 101);
    });

    test('ניקוי הקטלוג מבטל גם התאמה שנשמרה אחרי כשל טעינה', () async {
      await catalog([TextBook(id: 101, title: title)]);
      final tab = tabFor(TextBook(title: title));
      expect((await resolveReaderLocation(tab))!.currentId, 101);
      final loading = Completer<Library>();
      repository.library = loading.future;
      final pending = resolveReaderLocation(tab);
      loading.completeError(StateError('catalog reload failed'));
      expect((await pending)!.currentId, isNull);
      expect((await resolveReaderLocation(tab))!.currentId, 101);

      repository.invalidateLibraryCache();

      expect((await resolveReaderLocation(tab))!.currentId, isNull);
      expect(repository.libraryCacheIdentity, isNull);
    });

    test('שינוי מיקום אינו סורק שוב את אותו קטלוג', () async {
      final library = await catalog([TextBook(id: 101, title: title)]);
      final tab = tabFor(TextBook(title: title));
      for (var i = 0; i < 4; i++) {
        tab.currentTitle.value = 'פסוק $i';
        final result = await resolveReaderLocation(tab);
        expect(result!.currentId, 101);
        expect(result.currentRef, 'פסוק $i');
      }
      expect(library.scans, 1);
    });
  });
}

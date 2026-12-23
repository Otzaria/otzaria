import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:path/path.dart' as p;

import '../helpers/memory_settings_cache.dart';

/// פותח את הספרייה והאינדקס של [search_compare_test.dart] בתיקיית עבודה זמנית:
/// האינדקס והנתונים משוכפלים, והספרייה נקראת במקומה.
class SearchCompareEnvironment {
  SearchCompareEnvironment._(this.work, this.libraryPath, this.indexPath);

  final Directory work;
  final String libraryPath;
  final String indexPath;

  final repository = const SearchRepository();
  late Library library;
  late int openMs;
  final _booksByKey = <String, Book>{};

  static const hiddenBook = 'id:103';
  static const hiddenCategory = '/הלכה/משנה תורה';

  static Future<SearchCompareEnvironment> open({
    required String libraryPath,
    required String sourceIndexPath,
    required Directory work,
  }) async {
    final indexPath = p.join(work.path, 'index');
    await _clone(sourceIndexPath, indexPath);
    final data = p.join(work.path, 'data');
    AppPaths.configureDataRootPathForProcess(data);
    await Settings.init(cacheProvider: MemorySettingsCache());
    final values = {
      SettingsRepository.keyLibraryPath: libraryPath,
      SettingsRepository.keyLibraryFolderName: '',
      SettingsRepository.keyIndexPath: indexPath,
      SettingsRepository.keyDatabasesPath: p.join(data, 'databases'),
    };
    for (final MapEntry(:key, :value) in values.entries) {
      await Settings.setValue<String>(key, value);
    }
    expect(await AppPaths.getIndexPath(), indexPath);

    final environment = SearchCompareEnvironment._(
      work,
      libraryPath,
      indexPath,
    );
    await DatabaseLibraryProvider.instance.initialize();
    await environment._loadLibrary();
    final stopwatch = Stopwatch()..start();
    await TantivyDataProvider.instance.engine;
    environment.openMs = stopwatch.elapsedMilliseconds;
    // אינדקס שאינו תואם נפתח ריק, והרצה עליו הייתה נרשמת כ"אין תוצאות".
    expect(TantivyDataProvider.instance.isTempFallback, isFalse);
    expect(await TantivyDataProvider.instance.indexedBooksReady(), isTrue);
    expect(environment.indexedBooks, greaterThan(0));
    return environment;
  }

  int get indexedBooks => TantivyDataProvider.instance.indexedFilePaths.length;

  Future<void> close() async {
    await TantivyDataProvider.instance.dispose();
    await UserBooksDatabaseHolder.instance.close();
  }

  Future<void> _loadLibrary() async {
    library = await DatabaseLibraryProvider.instance.buildLibraryCatalog(
      const {},
      libraryPath,
    );
    IndexingRepository.invalidateBookOrder();
    _booksByKey
      ..clear()
      ..addEntries(
        library.getAllBooks().map(
          (book) => MapEntry(BookIdentity.indexedFilePath(book), book),
        ),
      );
  }

  /// `user` ו-`pdf` הם הספרים האישיים של ההשוואה; שאר השמות הם מפתחות אינדקס.
  String indexKey(String name) => switch (name) {
    'user' => BookIdentity.indexedFilePath(_personal<TextBook>()),
    'pdf' => BookIdentity.indexedFilePath(_personal<PdfBook>()),
    _ => name,
  };

  T _personal<T extends Book>() =>
      _booksByKey.values.whereType<T>().firstWhere((b) => b.source.isUser);

  /// מפתח שאינו תלוי בתיקיית העבודה.
  String stableKey(String key) =>
      p.isWithin(work.path, key) ? 'file:${p.basename(key)}' : key;

  String bookFacet(String name) {
    final book = _booksByKey[indexKey(name)]!;
    return FacetHelper.buildBookFacet(
      FacetHelper.resolveCategoryPath(book),
      book,
    );
  }

  IndexingRepository get _indexing =>
      IndexingRepository(TantivyDataProvider.instance);

  Future<void> enterPhase(String phase) async {
    switch (phase) {
      case 'base':
        return;
      case 'userDocs':
        await _addPersonalBooks();
      case 'hidden':
        await _hideBooks();
      case 'restored':
        await _restoreBooks();
      default:
        throw ArgumentError.value(phase, 'phase');
    }
  }

  static const _personalLines = [
    '<h1>ספר הבדיקה</h1>',
    '<h2>פרק ראשון</h2>',
    'בדיקתמנוע ראשונה של תפילין וקריאת שמע, וכאן סוף',
    'תחילה של שורה שנייה: בְּדִיקָה בדיקתמנוע',
    '<h2>פרק שני</h2>',
    'בדיקתמנוע שלישית אדרת ומגבעת',
    'זרזיר מתנים <b>בדיקתמנוע</b>&nbsp;רביעית',
    'בדיקתמנוע שלישית אדרת ומגבעת',
  ];

  // המסמך עצמו אינו קריא, ולכן הטקסט נלקח מקובץ ה-OCR שלצידו — בלי pdfium.
  static const _pdfPages = [
    'בדיקתמנוע עמוד ראשון תפילין',
    'עמוד שני בלי המילה',
    'עמוד שלישי בדיקתמנוע ועוד בדיקתמנוע אדרת ומגבעת',
  ];

  Future<void> _addPersonalBooks() async {
    final pdf = p.join(work.path, 'data', 'סריקת בדיקה.pdf');
    await File(pdf).writeAsString('not a pdf');
    await File('$pdf.txt').writeAsString(_pdfPages.join('\f'));

    final repository = await UserBooksDatabaseHolder.instance.repository;
    final db = await repository.database.database;
    db.execute(
      "INSERT INTO category (id, title, level) VALUES (1, 'ספרים אישיים', 0)",
    );
    db.execute("INSERT OR IGNORE INTO source (id, name) VALUES (1, 'compare')");
    db.execute(
      'INSERT INTO book (id, categoryId, sourceId, title, totalLines, '
      "isPersonal, fileType) VALUES (1, 1, 1, 'ספר הבדיקה', ?, 1, 'txt')",
      [_personalLines.length],
    );
    for (final (index, line) in _personalLines.indexed) {
      db.execute(
        'INSERT INTO line (bookId, lineIndex, content) VALUES (1, ?, ?)',
        [index, line],
      );
    }
    db.execute(
      'INSERT INTO book (id, categoryId, sourceId, title, isPersonal, '
      "filePath, fileType) VALUES (2, 1, 1, 'סריקת בדיקה', 1, ?, 'pdf')",
      [pdf],
    );
    await _loadLibrary();
    await _index([_personal<TextBook>(), _personal<PdfBook>()]);
  }

  Future<void> _index(List<Book> books) async {
    final result = await _indexing.runIndexing(
      library,
      books: books,
      onProgress: (_, _) {},
    );
    expect(result.completed, isTrue);
    expect(result.indexedBooks, books.length);
  }

  static bool _isHidden(Book book) =>
      BookIdentity.indexedFilePath(book) == hiddenBook ||
      '${FacetHelper.resolveCategoryPath(book)}/'.startsWith(
        '$hiddenCategory/',
      );

  Future<void> _hideBooks() async {
    await const HiddenLibraryStore().save(
      HiddenLibrarySelection(
        bookKeys: {PerBookSettings.bookKey(_booksByKey[hiddenBook]!)},
        categoryPaths: {hiddenCategory},
      ),
    );
    final before = indexedBooks;
    expect(await _indexing.dropHiddenIndexEntries(library), isTrue);
    expect(before - indexedBooks, _booksByKey.values.where(_isHidden).length);
  }

  Future<void> _restoreBooks() async {
    await const HiddenLibraryStore().save(const HiddenLibrarySelection());
    await _index(_booksByKey.values.where(_isHidden).toList());
  }

  Map<String, Object?> indexIdentity(String sourceIndexPath) {
    var bytes = 0;
    for (final file in Directory(
      sourceIndexPath,
    ).listSync(recursive: true).whereType<File>()) {
      bytes += file.lengthSync();
    }
    final meta = File(p.join(sourceIndexPath, 'otzaria_index_meta.json'));
    return {
      'path': sourceIndexPath,
      'bytes': bytes,
      'indexedBooks': indexedBooks,
      if (meta.existsSync()) 'meta': jsonDecode(meta.readAsStringSync()),
    };
  }

  /// שכפול copy-on-write היכן שמערכת הקבצים תומכת; אחרת העתקה רגילה.
  static Future<void> _clone(String from, String to) async {
    final attempts = [
      if (Platform.isMacOS) ['-Rc', from, to],
      if (Platform.isLinux) ['-R', '--reflink=auto', from, to],
    ];
    for (final arguments in attempts) {
      if ((await Process.run('cp', arguments)).exitCode == 0) return;
    }
    await for (final entity in Directory(from).list(recursive: true)) {
      final target = p.join(to, p.relative(entity.path, from: from));
      if (entity is Directory) {
        await Directory(target).create(recursive: true);
      } else if (entity is File) {
        await Directory(p.dirname(target)).create(recursive: true);
        await entity.copy(target);
      }
    }
  }
}

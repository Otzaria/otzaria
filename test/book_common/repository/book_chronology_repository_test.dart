import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/biographies/data/author_biography_links.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';

import '../../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Biography bio(String? year, {String id = 'a'}) => Biography(
    id: id,
    name: id,
    born: const LifeEvent(gregorian: '1000'),
    died: year == null ? null : LifeEvent(gregorian: year),
  );

  for (final value in <String?>[
    null,
    '',
    '0',
    '365 לערך',
    '1500-1505',
    // ערכים עם חלופות מ-biographies-app.json.gz שהשנה הראשית בהם אינה שנה אחת.
    '1305 או 1325 (או: 1325)',
    '1530-1535 (או: 1529)',
    '1510 בערך (או: 1512)',
    'בערך 1165 (או: 1165)',
    'אחרי 1409',
    'טבת תרס״א',
    '+1500',
  ]) {
    test('does not infer a death year from $value', () {
      expect(BookChronologyRepository.knownDeathYear(bio(value)), isNull);
    });
  }
  test('reads only a complete numeric Gregorian death year', () {
    expect(BookChronologyRepository.knownDeathYear(bio(' 1204 ')), 1204);
    expect(BookChronologyRepository.knownDeathYear(bio('-100')), -100);
  });

  // החבילה מוסיפה לכל שנה מתחרה " (או: …)" אחרי הערך הראשי
  // (app_bundle.py בתולדות גדולי ישראל), כמו אצל המאירי (Q1920221).
  test('sorts by the main year of a value with competing years (#8012)', () {
    int? year(String value) =>
        BookChronologyRepository.knownDeathYear(bio(value));
    expect(year('1316 (או: 1306)'), 1316);
    expect(year('70 (או: 69)'), 70);
    expect(year('1140 (או: 1139) (או: 1138)'), 1140);
    expect(year('1345 (או: אחרי 1340)'), 1345);
  });

  test('requires every author to have the same exact known year', () {
    final authors = {'א': bio('1204'), 'alias': bio('1204'), 'ב': bio('1500')};
    int? year(List<String> names) => BookChronologyRepository.deathYearForBook(
      TextBook(title: 'ספר', authorNames: names),
      authors,
    );
    expect(year(['א']), 1204);
    expect(year(['א', 'alias']), 1204);
    expect(year(['א', 'ב']), isNull);
    expect(year(['ב', 'א']), isNull);
    expect(year(['א', 'חסר']), isNull);
    expect(year(['חסר', 'א']), isNull);
    expect(year([]), isNull);
  });

  test('a comma in one author name is not split', () {
    expect(
      BookChronologyRepository.deathYearForBook(
        TextBook(title: 'ספר', author: 'מחבר, בן מחבר'),
        {'מחבר, בן מחבר': bio('1500')},
      ),
      1500,
    );
  });

  late Directory temporary;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('book_chronology_');
  });
  tearDown(() async => temporary.delete(recursive: true));

  BiographiesRepository biographies(
    List<Book> books, {
    void Function()? onBundleRead,
    bool useApplicationCatalog = false,
  }) {
    final payload = {
      'format': 'biographies-app',
      'version': 1,
      'entries': [
        {
          'id': 'a',
          'name': 'מחבר',
          'died': {'gregorian': '1204'},
        },
        {
          'id': 'b',
          'name': 'אחר',
          'died': {'gregorian': '1500'},
        },
      ],
    };
    final links = {
      'version': 1,
      'authors': {'א': 'a', 'alias': 'a', 'ב': 'b'},
    };
    return BiographiesRepository(
      updatedPathProvider: () async => '${temporary.path}/absent.json.gz',
      libraryBooks: useApplicationCatalog ? null : () async => books,
      loadAsset: (key) async {
        if (key == BiographiesRepository.bundledAssetKey) onBundleRead?.call();
        return ByteData.sublistView(
          Uint8List.fromList(
            key == AuthorBiographyLinks.assetKey
                ? utf8.encode(jsonEncode(links))
                : gzip.encode(utf8.encode(jsonEncode(payload))),
          ),
        );
      },
    );
  }

  BookChronologyRepository repository(List<Book> books) =>
      BookChronologyRepository(biographies: biographies(books));

  Future<int?> loadedYear(BookChronologyRepository repo, int bookId) async {
    // הטעינה קוראת קבצים (I/O אמיתי), ולכן ממתינים בזמן אמת ולא בתור האירועים.
    for (var i = 0; i < 250 && repo.cachedDeathYearById(bookId) == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return repo.cachedDeathYearById(bookId);
  }

  test('resolves explicit author mappings without fuzzy matching', () async {
    final mapped = TextBook(title: 'אחד', authorNames: ['א', 'alias']);
    final ambiguous = TextBook(title: 'שניים', authorNames: ['א', 'ב']);
    final unknown = TextBook(title: 'שלושה', author: 'מחבר');
    expect(await repository([]).forBooks([unknown, ambiguous, mapped]), {
      mapped: 1204,
    });
  });

  test(
    'same title in another source never inherits an official year',
    () async {
      final official = TextBook(title: 'משותף', author: 'א');
      final attached = TextBook(
        title: 'משותף',
        author: 'א',
        source: BookSource.attached('other'),
      );
      final user = TextBook(
        title: 'משותף',
        author: 'א',
        source: BookSource.user,
      );
      final repo = repository([official, attached, user]);
      expect(await repo.forBooks([official, attached, user]), {official: 1204});
      expect(await repo.forCommentators(['משותף'], sourceByTitle: {}), isEmpty);
      expect(
        await repo.forCommentators(
          ['משותף'],
          sourceByTitle: {'משותף': attached.source},
        ),
        isEmpty,
      );
      expect(
        await repo.forCommentators(
          ['משותף'],
          sourceByTitle: {'משותף': BookSource.user},
        ),
        isEmpty,
      );
      expect(
        await repo.forCommentators(
          ['משותף'],
          sourceByTitle: {'משותף': BookSource.official},
        ),
        {'משותף': 1204},
      );
    },
  );

  test(
    'duplicate official titles are not assigned another edition year',
    () async {
      final books = [
        TextBook(title: 'כפול', author: 'א', id: 1),
        TextBook(title: 'כפול', author: 'ב', id: 2),
      ];
      expect(
        await repository(books).forCommentators(
          ['כפול'],
          sourceByTitle: {'כפול': BookSource.official},
        ),
        isEmpty,
      );
      expect((await repository(books).forBooks(books)).values, [1204, 1500]);
    },
  );

  test('cached years by book id load once in the background (#6877)', () async {
    final books = [
      TextBook(title: 'ישן', author: 'א', id: 7),
      TextBook(title: 'חדש', author: 'ב', id: 8),
      TextBook(title: 'לא ידוע', author: 'מחבר', id: 9),
    ];
    final repo = repository(books);
    // הקריאה הראשונה מתחילה טעינה ואינה ממתינה לה.
    expect(repo.cachedDeathYearById(7), isNull);
    expect(await loadedYear(repo, 7), 1204);
    expect(repo.cachedDeathYearById(8), 1500);
    expect(repo.cachedDeathYearById(9), isNull);
  });

  test('a warm-up loads the years before the first lookup (#6877)', () async {
    final repo = repository([TextBook(title: 'ישן', author: 'א', id: 7)]);
    await repo.warmUpDeathYearsById();
    expect(repo.cachedDeathYearById(7), 1204);
  });

  test('reused book ids follow the current library while warming', () async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    final data = DataRepository.instance;
    addTearDown(data.invalidateLibraryCache);
    Library catalog(String author) =>
        Library(categories: [])
          ..books.add(TextBook(title: 'ספר', author: author, id: 7));
    final repo = BookChronologyRepository(
      biographies: biographies([], useApplicationCatalog: true),
    );

    data.library = Future.value(catalog('א'));
    await repo.warmUpDeathYearsById();
    expect(repo.cachedDeathYearById(7), 1204);

    final oldCatalog = Completer<Library>();
    data.library = oldCatalog.future;
    expect(repo.cachedDeathYearById(7), isNull);
    final oldWarmUp = repo.warmUpDeathYearsById();
    addTearDown(() {
      if (!oldCatalog.isCompleted) oldCatalog.complete(catalog('א'));
    });

    data.library = Future.value(catalog('ב'));
    await repo.warmUpDeathYearsById();
    expect(repo.cachedDeathYearById(7), 1500);
    oldCatalog.complete(catalog('א'));
    await oldWarmUp;
    expect(repo.cachedDeathYearById(7), 1500);
  });

  test(
    'the years by book id do not keep the biographies bundle (#6877)',
    () async {
      var reads = 0;
      final bios = biographies([
        TextBook(title: 'ישן', author: 'א', id: 7),
      ], onBundleRead: () => reads++);
      expect(
        await loadedYear(BookChronologyRepository(biographies: bios), 7),
        1204,
      );
      expect(reads, 1);
      // החבילה המפוענחת לא נשמרה: מסך הביוגרפיות קורא אותה מחדש.
      expect(await bios.loadAll(), hasLength(2));
      expect(reads, 2);
    },
  );

  test(
    'default commentator years by title do not keep the bundle (#7781)',
    () async {
      var reads = 0;
      final bios = biographies([
        TextBook(title: 'ישן', author: 'א', id: 7),
        TextBook(title: 'כפול', author: 'א', id: 8),
        TextBook(title: 'כפול', author: 'ב', id: 9),
      ], onBundleRead: () => reads++);
      final repo = BookChronologyRepository(biographies: bios);
      expect(await repo.deathYearsByTitle(['ישן', 'כפול', 'חסר']), {
        'ישן': 1204,
      });
      expect(reads, 1);
      expect(await bios.loadAll(), hasLength(2));
      expect(reads, 2);
    },
  );

  test('a bundle that a view already loaded is not decoded again', () async {
    var reads = 0;
    final bios = biographies([
      TextBook(title: 'ישן', author: 'א', id: 7),
    ], onBundleRead: () => reads++);
    await bios.loadAll();
    expect(
      await loadedYear(BookChronologyRepository(biographies: bios), 7),
      1204,
    );
    expect(reads, 1);
  });

  test('missing biographies preserve availability of the catalog', () async {
    final repo = BookChronologyRepository(
      biographies: BiographiesRepository(
        updatedPathProvider: () async => '${temporary.path}/absent.json.gz',
        loadAsset: (_) async => throw StateError('no offline asset'),
      ),
    );
    expect(await repo.forBooks([TextBook(title: 'ספר', author: 'א')]), isEmpty);
  });
}

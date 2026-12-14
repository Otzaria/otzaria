import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/attached_find_ref_worker.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/utils/text/ref_key.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';

class MockDataRepository extends Mock implements DataRepository {}

const _slug = 'lib-a';
final _source = BookSource.attached(_slug);
const _bookId = SeforimFixtureIds.bereshitId;
const _title = SeforimFixtureIds.bereshitTitle;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AttachedLibraryRegistry previousRegistry;
  late AttachedLibraryRegistry registry;

  /// מסד מצורף עם שורה 5 שה-heRef שלה מסתיים ב-"א ב", כותרת תוכן 'ג' על
  /// שורה 6, וכינוי 'זזז' לספר. [withLineRef] = false מסיר את האינדקס.
  String createDb({required bool withLineRef}) {
    final path = SeforimFixtureDb.create(tempDir, SeforimFixtureVariant.full);
    final db = sqlite3.sqlite3.open(path);
    db.execute(
      'INSERT INTO line (id, bookId, lineIndex, content, heRef) VALUES '
      "(901, ?, 5, 'x', ?), (902, ?, 6, 'y', ?), "
      "(903, ?, 7, 'z', ?), (904, ?, 8, 'w', ?)",
      [
        _bookId,
        '$_title א ב',
        _bookId,
        '$_title ג',
        _bookId,
        '$_title ה, א',
        _bookId,
        '$_title ה, ב',
      ],
    );
    db.execute(
      "INSERT INTO tocText (id, text) VALUES "
      "(901, 'ג'), (903, 'דף ה.'), (904, 'דף ה:')",
    );
    db.execute(
      'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineId) '
      'VALUES (901, ?, NULL, 901, 1, 902), '
      '(903, ?, NULL, 903, 1, 903), (904, ?, NULL, 904, 1, 904)',
      [_bookId, _bookId, _bookId],
    );
    db.execute("INSERT INTO book_acronym (bookId, term) VALUES (?, 'זזז')", [
      _bookId,
    ]);
    if (withLineRef) {
      db.execute('INSERT INTO line_ref VALUES (?, ?, 5)', [
        _bookId,
        refKeyHash(buildRefKey('א ב')!),
      ]);
      db.execute('INSERT INTO line_ref VALUES (?, ?, 7), (?, ?, 8)', [
        _bookId,
        refKeyHash(buildRefKey('ה א')!),
        _bookId,
        refKeyHash(buildRefKey('ה ב')!),
      ]);
    } else {
      db.execute('DROP TABLE line_ref');
    }
    db.close();
    return path;
  }

  Future<void> attach(String path) async {
    registry.update([
      AttachedLibrary(
        slug: _slug,
        displayName: 'Lib A',
        path: path,
        addedAt: DateTime(2026),
      ),
    ]);
  }

  FindRefRepository buildRepo({List<ReferenceBookHit> official = const []}) =>
      FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) => official,
        getTocEntriesForReference: (id, title, {queryTokens}) async => const [],
        getAllUserBooks: () async => const [],
      );

  List<DbReferenceResult> attachedOnly(List<DbReferenceResult> results) => [
    for (final r in results)
      if (r.source == _source) r,
  ];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria_findref_attached');
    previousRegistry = AttachedLibraryRegistry.instance;
    registry = AttachedLibraryRegistry(idleTimeout: null);
    AttachedLibraryRegistry.instance = registry;
    AcronymsCache.instance.clear();
  });

  tearDown(() async {
    await registry.closeAll();
    AttachedLibraryRegistry.instance = previousRegistry;
    AcronymsCache.instance.clear();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('ספר ממסד מצורף נמצא לפי כותרת, עם המקור שלו', () async {
    await attach(createDb(withLineRef: true));
    final results = attachedOnly(
      await buildRepo().findRefs(_title, includePersonalBooks: true),
    );
    // הכותרת המדויקת ראשונה; "רש"י על בראשית" מצטרף כהתאמת "מכיל".
    expect(results.map((r) => r.bookId), [
      _bookId,
      SeforimFixtureIds.rashiId,
    ]);
    expect(results.first.bookPath, isNotEmpty);
  });

  test('מסד מצורף אינו נחקר כשספרים אישיים אינם כלולים', () async {
    await attach(createDb(withLineRef: true));
    final results = await buildRepo().findRefs(_title);
    expect(attachedOnly(results), isEmpty);
  });

  test('הפניה נפתרת לשורה מדויקת דרך line_ref של המסד', () async {
    await attach(createDb(withLineRef: true));
    final results = attachedOnly(
      await buildRepo().findRefs('$_title א ב', includePersonalBooks: true),
    );
    final exact = results.where((r) => r.isSourceLine).toList();
    expect(exact, hasLength(1));
    expect(exact.single.segment, 5);
    expect(exact.single.sourceLineId, 901);
  });

  test('מילות מבנה שאינן ב-heRef ("כלל א דין ב") מגיעות לשורה', () async {
    await attach(createDb(withLineRef: true));
    final results = attachedOnly(
      await buildRepo().findRefs(
        '$_title כלל א דין ב',
        includePersonalBooks: true,
      ),
    );
    expect(
      results.where((r) => r.isSourceLine).map((r) => r.segment),
      [5],
    );
  });

  test('סימן עמוד לא פותר פסוק דרך line_ref; TOC עדיין נמצא', () async {
    await attach(createDb(withLineRef: true));
    final repo = buildRepo();
    for (final (query, toc) in [
      ('$_title ה.', '$_title דף ה.'),
      ('$_title ה:', '$_title דף ה:'),
    ]) {
      final results = attachedOnly(
        await repo.findRefs(query, includePersonalBooks: true),
      );
      expect(results.where((r) => r.isSourceLine), isEmpty, reason: query);
      expect(results.map((r) => r.reference), contains(toc), reason: query);
    }
    final verse = attachedOnly(
      await repo.findRefs('$_title ה א', includePersonalBooks: true),
    );
    expect(verse.where((r) => r.isSourceLine).single.segment, 7);
  });

  test('בלי line_ref — אין שורה מדויקת, ותוכן העניינים עדיין נמצא', () async {
    await attach(createDb(withLineRef: false));
    final repo = buildRepo();
    final byRef = attachedOnly(
      await repo.findRefs('$_title א ב', includePersonalBooks: true),
    );
    expect(byRef.where((r) => r.isSourceLine), isEmpty);

    final byToc = attachedOnly(
      await repo.findRefs('$_title ג', includePersonalBooks: true),
    );
    expect(byToc.map((r) => r.sourceLineId), contains(902));
  });

  test('כינוי מ-book_acronym של המסד', () async {
    final path = createDb(withLineRef: true);
    final db = sqlite3.sqlite3.open(path);
    db.execute(
      "INSERT INTO book_acronym (bookId, term) VALUES (?, 'זזז זזז')",
      [
        _bookId,
      ],
    );
    db.close();
    await attach(path);
    final repo = buildRepo();
    for (final query in ['זזז', 'זזז זזז']) {
      final results = attachedOnly(
        await repo.findRefs(query, includePersonalBooks: true),
      );
      expect(results.map((r) => r.bookId), [_bookId]);
      expect(results.single.segment, 0);
    }
    expect(AcronymsCache.instance.acronymsFor(_source, _bookId), isNotEmpty);
    expect(
      AcronymsCache.instance.acronymsFor(BookSource.official, _bookId),
      isNull,
    );
  });

  test('שגיאת כתיב בשם ספר ממסד מצורף — התאמה מקורבת', () async {
    await attach(createDb(withLineRef: true));
    final results = attachedOnly(
      await buildRepo().findRefs('בראשיס', includePersonalBooks: true),
    );
    expect(results.map((r) => r.bookId), contains(_bookId));
  });

  test('זנב כינוי שאינו בכותרת מצמצם את תוכן העניינים לחלק', () async {
    final path = createDb(withLineRef: false);
    final db = sqlite3.sqlite3.open(path);
    // שני חלקים, ובכל אחד כותרת 'ה'; הכינוי 'ספר בראשית יב' מציין את השני.
    db.execute(
      "INSERT INTO tocText (id, text) VALUES (910, 'יא'), (911, 'ה'), "
      "(912, 'יב')",
    );
    db.execute(
      'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineId) '
      'VALUES (910, ?1, NULL, 910, 1, 901), (911, ?1, 910, 911, 2, 901), '
      '(912, ?1, NULL, 912, 1, 902), (913, ?1, 912, 911, 2, 902)',
      [_bookId],
    );
    db.execute(
      "INSERT INTO book_acronym (bookId, term) VALUES (?, 'ספר בראשית יב')",
      [_bookId],
    );
    db.close();
    await attach(path);

    final results = attachedOnly(
      await buildRepo().findRefs('ספר בראשית יב ה', includePersonalBooks: true),
    );
    final lineIds = results.map((r) => r.sourceLineId).toSet();
    expect(lineIds, contains(902));
    expect(lineIds, isNot(contains(901)));
  });

  test('זנב כינוי שאינו חלק בספר משאיר תוצאת ספר בלבד', () async {
    final path = createDb(withLineRef: false);
    final db = sqlite3.sqlite3.open(path);
    db.execute("UPDATE book SET title = 'חזקוני' WHERE id = ?", [_bookId]);
    final aliases = ['חזקוני על התורה', 'חזקוני על חומש'];
    for (final alias in aliases) {
      db.execute('INSERT INTO book_acronym (bookId, term) VALUES (?, ?)', [
        _bookId,
        alias,
      ]);
    }
    db.close();
    await attach(path);
    final repo = buildRepo();
    for (final alias in aliases) {
      final results = attachedOnly(
        await repo.findRefs(alias, includePersonalBooks: true),
      );
      expect(results.map((r) => (r.reference, r.segment)), [('חזקוני', 0)]);
    }
  });

  test('כינוי של חלק בטור פותח את החלק גם בלי סעיף נוסף', () async {
    final path = createDb(withLineRef: false);
    final db = sqlite3.sqlite3.open(path);
    db.execute("UPDATE book SET title = 'טור' WHERE id = ?", [_bookId]);
    final sections = [
      ('יורה דעה', 1409),
      ('חושן משפט', 2593),
      ('אבן העזר', 2223),
    ];
    for (final (index, (title, segment)) in sections.indexed) {
      final id = 910 + index;
      db.execute(
        'INSERT INTO line (id, bookId, lineIndex, content) VALUES (?, ?, ?, ?)',
        [id, _bookId, segment, title],
      );
      db.execute('INSERT INTO tocText (id, text) VALUES (?, ?)', [id, title]);
      db.execute(
        'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineId) '
        'VALUES (?, ?, NULL, ?, 1, ?)',
        [id, _bookId, id, id],
      );
      db.execute('INSERT INTO book_acronym (bookId, term) VALUES (?, ?)', [
        _bookId,
        'טור $title',
      ]);
    }
    db.execute(
      'INSERT INTO line (id, bookId, lineIndex, content) VALUES (915, ?, 1410, ?)',
      [_bookId, 'סימן א'],
    );
    db.execute("INSERT INTO tocText (id, text) VALUES (915, 'א')");
    db.execute(
      'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineId) '
      'VALUES (915, ?, 910, 915, 2, 915)',
      [_bookId],
    );
    db.close();
    await attach(path);
    final repo = buildRepo();
    for (final (title, segment) in sections) {
      final results = attachedOnly(
        await repo.findRefs('טור $title', includePersonalBooks: true),
      );
      expect(results.map((r) => (r.reference, r.segment)), [
        ('טור $title', segment),
      ]);
    }
    final chapter = attachedOnly(
      await repo.findRefs('טור יורה דעה א', includePersonalBooks: true),
    );
    expect(chapter.map((r) => (r.reference, r.segment)), [
      ('טור יורה דעה א', 1410),
    ]);
  });

  test('ספר רשמי וספר מצורף באותו id וכותרת אינם מתאחדים', () async {
    await attach(createDb(withLineRef: true));
    final results = await buildRepo(
      official: [
        ReferenceBookHit(
          bookId: _bookId,
          title: _title,
          normalizedTitle: _title,
          filePath: '',
          fileType: 'txt',
          matchRank: 1,
          orderIndex: 1,
        ),
      ],
    ).findRefs(_title, includePersonalBooks: true);
    final sources = results
        .where((r) => r.bookId == _bookId && r.title == _title)
        .map((r) => r.source)
        .toSet();
    expect(sources, {BookSource.official, _source});
  });

  test('מסד שנותק — אין ממנו תוצאות', () async {
    final path = createDb(withLineRef: true);
    await attach(path);
    final repo = buildRepo();
    expect(
      attachedOnly(await repo.findRefs(_title, includePersonalBooks: true)),
      isNotEmpty,
    );
    registry.update([]);
    expect(
      attachedOnly(await repo.findRefs(_title, includePersonalBooks: true)),
      isEmpty,
    );
  });

  test('החיפוש רץ ב-worker — בלי חיבור למסד ב-main isolate', () async {
    await attach(createDb(withLineRef: true));
    final results = attachedOnly(
      await buildRepo().findRefs('$_title ג', includePersonalBooks: true),
    );
    expect(results.map((r) => r.sourceLineId), contains(902));
    expect(registry.isOpen(_slug), isFalse);
  });

  test('תקרת ספרים לשלב תוכן העניינים', () async {
    final previous = FindRefRepository.maxSecondaryTocLookups;
    addTearDown(() => FindRefRepository.maxSecondaryTocLookups = previous);
    FindRefRepository.maxSecondaryTocLookups = 0;
    await attach(createDb(withLineRef: false));
    final results = attachedOnly(
      await buildRepo().findRefs('$_title ג', includePersonalBooks: true),
    );
    expect(results.map((r) => r.sourceLineId), isNot(contains(902)));
    expect(results.map((r) => r.bookId), contains(_bookId));
  });

  group('AttachedFindRefWorker', () {
    test('עבודה תקועה — timeout, והמסד מושבת זמנית בלי להמתין שוב', () async {
      final path = createDb(withLineRef: false);
      final previous = AttachedFindRefWorker.callTimeout;
      addTearDown(() {
        AttachedFindRefWorker.callTimeout = previous;
        AttachedFindRefWorker.instance.reset();
      });
      AttachedFindRefWorker.callTimeout = const Duration(milliseconds: 300);
      final worker = AttachedFindRefWorker.instance;

      await expectLater(
        worker.run(path, immutable: false, version: '', job: _hangingJob),
        throwsA(isA<TimeoutException>()),
      );
      final stopwatch = Stopwatch()..start();
      await expectLater(
        worker.run(path, immutable: false, version: '', job: _countBooksJob),
        throwsA(isA<StateError>()),
      );
      expect(stopwatch.elapsedMilliseconds, lessThan(200));

      worker.reset();
      expect(
        await worker.run(
          path,
          immutable: false,
          version: '',
          job: _countBooksJob,
        ),
        greaterThan(0),
      );
    });

    test(
      'timeout של עבודת רקע אינו משבית את המסד ואינו נוטש את ה-worker',
      () async {
        final path = createDb(withLineRef: false);
        final previous = AttachedFindRefWorker.callTimeout;
        addTearDown(() {
          AttachedFindRefWorker.callTimeout = previous;
          AttachedFindRefWorker.instance.reset();
        });
        AttachedFindRefWorker.callTimeout = const Duration(milliseconds: 300);
        final worker = AttachedFindRefWorker.instance;

        await expectLater(
          worker.run(
            path,
            immutable: false,
            version: '',
            job: _slowJob,
            background: true,
          ),
          throwsA(isA<TimeoutException>()),
        );
        // העבודה האיטית ממשיכה; הבאה בתור ממתינה לה ולא נדחית.
        AttachedFindRefWorker.callTimeout = const Duration(seconds: 5);
        expect(
          await worker.run(
            path,
            immutable: false,
            version: '',
            job: _countBooksJob,
          ),
          greaterThan(0),
        );
      },
    );

    test('עבודה מאוגדת מקבלת תוספת קטנה לכל שאילתה, לא כפולה', () async {
      final path = createDb(withLineRef: false);
      final previous = (
        AttachedFindRefWorker.callTimeout,
        AttachedFindRefWorker.perCallTimeout,
      );
      addTearDown(() {
        AttachedFindRefWorker.callTimeout = previous.$1;
        AttachedFindRefWorker.perCallTimeout = previous.$2;
        AttachedFindRefWorker.instance.reset();
      });
      AttachedFindRefWorker.callTimeout = const Duration(milliseconds: 300);
      AttachedFindRefWorker.perCallTimeout = const Duration(milliseconds: 100);
      final worker = AttachedFindRefWorker.instance;

      // 450ms: מעבר לתקרה של שאילתה אחת, בתוך 300 + 2×100 של שלוש.
      expect(
        await worker.run(
          path,
          immutable: false,
          version: '',
          job: _slowJob,
          calls: 3,
        ),
        1,
      );

      final stopwatch = Stopwatch()..start();
      await expectLater(
        worker.run(
          path,
          immutable: false,
          version: '',
          job: _hangingJob,
          calls: 12,
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(
        stopwatch.elapsedMilliseconds,
        lessThan(2000),
        reason: 'תקרה של 300 + 11×100, לא 12×300',
      );
    });
  });
}

Future<int> _slowJob(SeforimRepository repository) async {
  await Future<void>.delayed(const Duration(milliseconds: 450));
  return 1;
}

Future<int> _hangingJob(SeforimRepository repository) =>
    Completer<int>().future;

Future<int> _countBooksJob(SeforimRepository repository) async =>
    (await repository.database.bookDao.getAllLocalBooks()).length;

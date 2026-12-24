import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/models/marker_query.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_library_check.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/services/marker_transfer.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';
const _other = 'ואלה שמות בני ישראל הבאים מצרימה';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('markerBookMatch', () {
    test('both the id and the title must match', () {
      MarkerBookMatch match(
        String markTitle,
        String markUid,
        String bookTitle,
        String bookUid,
      ) => markerBookMatch(
        markUid,
        bookUid,
        markTitle: markTitle,
        bookTitle: bookTitle,
      );
      expect(match('בראשית', 'id:1', 'בראשית', 'id:1'), MarkerBookMatch.same);
      expect(match('בראשית', 'id:1', 'שמות', 'id:1'), MarkerBookMatch.renamed);
      expect(
        match('בראשית', 'id:1', 'בראשית', 'id:55'),
        MarkerBookMatch.movedId,
      );
      expect(match('בראשית', 'id:1', 'שמות', 'id:55'), MarkerBookMatch.other);
      // מהדורה אחרת באותה כותרת היא ספר אחר גם כשה-id התחלף.
      expect(
        match('בראשית', 'id:1|version:וילנא', 'בראשית', 'id:55'),
        MarkerBookMatch.other,
      );
      // רק מזהה קטלוג רשמי מתחלף בבנייה של הספרייה; שני ספרים אישיים נפרדים.
      expect(
        match('בראשית', 'uid:1', 'בראשית', 'uid:2'),
        MarkerBookMatch.other,
      );
    });

    test('a personal and an official book of one title never match', () {
      for (final (mark, book) in [
        ('uid:1', 'id:1'),
        ('id:1', 'uid:1'),
        ('uid:1', 'id:9'),
        ('id:9', 'uid:1'),
      ]) {
        expect(
          markerBookMatch(mark, book, markTitle: 'בראשית', bookTitle: 'בראשית'),
          MarkerBookMatch.other,
          reason: '$mark → $book',
        );
        expect(
          markerOtherBook(mark, book, markTitle: 'בראשית', bookTitle: 'בראשית'),
          isTrue,
        );
      }
    });

    test('a renamed book is not shown before its text is found', () {
      expect(
        markerOtherBook('id:1', 'id:1', markTitle: 'ישן', bookTitle: 'חדש'),
        isTrue,
      );
      expect(
        markerOtherBook('id:1', 'id:55', markTitle: 'ספר', bookTitle: 'ספר'),
        isFalse,
      );
    });
  });

  group('MarkerBookIndex', () {
    test('a reassigned id: the title decides', () {
      final wrong = TextBook(title: 'שמות', id: 1);
      final right = TextBook(title: 'בראשית', id: 55);
      final index = MarkerBookIndex([wrong, right]);
      expect(index.find('בראשית', 'id:1'), same(right));
      expect(index.find('שמות', 'id:1'), same(wrong));
    });

    test('a title gone from the catalog falls back to the book of the id', () {
      final renamed = TextBook(title: 'בראשית רבה', id: 1);
      final index = MarkerBookIndex([renamed]);
      expect(index.find('בראשית', 'id:1'), same(renamed));
    });

    test('a moved official id never opens the personal book', () {
      final official = TextBook(title: 'בראשית', id: 55);
      final user = TextBook(title: 'בראשית', id: 1, source: BookSource.user);
      final index = MarkerBookIndex([user, official]);
      expect(index.find('בראשית', 'id:1'), same(official));
      expect(index.find('בראשית', 'uid:1'), same(user));
      expect(index.find('בראשית', 'uid:7'), same(user));
    });

    test('confirms a moved id only for the one book of its title', () {
      final mark = highlightFor('a', [segmentFor(0, _line, 'אלהים')]);
      final one = MarkerBookIndex([TextBook(title: 'בראשית', id: 55)]);
      expect(one.confirms(mark, bookTitle: 'בראשית', bookUid: 'id:55'), isTrue);
      final two = MarkerBookIndex([
        TextBook(title: 'בראשית', id: 55),
        TextBook(title: 'בראשית', id: 56),
      ]);
      expect(
        two.confirms(mark, bookTitle: 'בראשית', bookUid: 'id:55'),
        isFalse,
      );
      final personal = highlightFor('b', [
        segmentFor(0, _line, 'אלהים'),
      ], uid: 'uid:1');
      expect(
        one.confirms(personal, bookTitle: 'בראשית', bookUid: 'id:55'),
        isFalse,
      );
    });

    test('confirms a rename only when the old title is gone', () {
      final mark = highlightFor('a', [segmentFor(0, _line, 'אלהים')]);
      final renamed = MarkerBookIndex([TextBook(title: 'בראשית רבה', id: 1)]);
      expect(
        renamed.confirms(mark, bookTitle: 'בראשית רבה', bookUid: 'id:1'),
        isTrue,
      );
      final both = MarkerBookIndex([
        TextBook(title: 'בראשית רבה', id: 1),
        TextBook(title: 'בראשית', id: 55),
      ]);
      expect(
        both.confirms(mark, bookTitle: 'בראשית רבה', bookUid: 'id:1'),
        isFalse,
      );
    });
  });

  group('loading and linking', () {
    late Directory hiveDir;
    late MarkerRepository repository;
    late ({
      MarkerDatabase db,
      MarkerRepository repository,
      MarkerChanges changes,
    })
    store;
    MarkerBookIndex? catalog;

    setUp(() async {
      hiveDir = await Directory.systemTemp.createTemp('marker_ids_');
      Hive.init(hiveDir.path);
      await Hive.openBox<dynamic>(HiveCache.keyName);
      await Settings.init(cacheProvider: HiveCache());
      MarkerSettings.instance.reload();
      store = openTestMarkerStore();
      repository = store.repository;
      catalog = null;
    });

    tearDown(() async {
      store.db.close();
      await Hive.close();
      await hiveDir.delete(recursive: true);
    });

    MarkerBookCache cacheWith(MarkerBookIndex? index) {
      catalog = index;
      final cache = MarkerBookCache(
        repository: repository,
        changes: store.changes,
        catalog: () => catalog,
      );
      addTearDown(cache.dispose);
      return cache;
    }

    /// הבדיקה היזומה מול [text], הטקסט של כל ספר בקטלוג [index].
    MarkerLibraryCheck check(MarkerBookIndex? index, String text) =>
        MarkerLibraryCheck(
          repository: repository,
          catalog: () async => index,
          readText: (_) async => text,
          renderSettings: (_) async => null,
        );

    Future<List<String>> ids(Future<List<MarkerHighlight>> marks) async => [
      for (final mark in await marks) mark.id,
    ];

    test('the catalog loading builds no cache that was never used', () {
      expect(MarkerBookCache.hasInstance, isFalse);
      MarkerBookCache.catalogChanged();
      expect(MarkerBookCache.hasInstance, isFalse);
    });

    test('a new id shows the marks only once the catalog confirms', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final cache = cacheWith(null);
      MarkerBookCache.instance = cache;
      // בלי קטלוג אין ניחוש: הסימון מוסתר.
      expect(await cache.ensureLoaded('בראשית', 'id:55'), isEmpty);
      expect(await cache.ensureLoaded('שמות', 'id:1'), isEmpty);
      catalog = MarkerBookIndex([TextBook(title: 'בראשית', id: 55)]);
      MarkerBookCache.catalogChanged();
      await pumpEventQueue();
      expect(cache.marksOf('בראשית', 'id:55'), hasLength(1));
      expect(cache.marksOf('שמות', 'id:1'), isEmpty);
    });

    test('personal and official marks of one title stay apart', () async {
      await repository.importHighlights([
        highlightFor('official', [segmentFor(0, _line, 'אלהים')]),
        highlightFor('personal', [
          segmentFor(0, _line, 'השמים'),
        ], uid: 'uid:1'),
      ]);
      final cache = cacheWith(null);
      MarkerBookCache.instance = cache;
      expect(await ids(cache.ensureLoaded('בראשית', 'id:1')), ['official']);
      // מזהה שהתחלף בלי קטלוג: מוסתר, עד שהקטלוג מאשר.
      expect(await cache.ensureLoaded('בראשית', 'id:9'), isEmpty);
      expect(await ids(cache.ensureLoaded('בראשית', 'uid:1')), ['personal']);
      expect(await cache.ensureLoaded('בראשית', 'uid:2'), isEmpty);
      catalog = MarkerBookIndex([
        TextBook(title: 'בראשית', id: 9),
        TextBook(title: 'בראשית', id: 1, source: BookSource.user),
      ]);
      MarkerBookCache.catalogChanged();
      await pumpEventQueue();
      expect(
        [
          for (final mark in cache.marksOf('בראשית', 'id:9')!) mark.id,
        ],
        ['official'],
      );
      expect(
        [
          for (final mark in cache.marksOf('בראשית', 'uid:1')!) mark.id,
        ],
        ['personal'],
      );
    });

    test('a moved id is stored once its text is found in the book', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final index = MarkerBookIndex([TextBook(title: 'בראשית', id: 55)]);
      final cache = cacheWith(index);
      await cache.ensureLoaded('בראשית', 'id:55');
      await check(index, _other).verify((_, _) => true);
      final missing = (await repository.get('a'))!;
      expect(missing.bookUid, 'id:1');
      // אינו מסומן כחסר: אולי הוא שייך לספר אחר.
      expect(missing.status, MarkerAnchorStatus.active);
      await check(index, _line).verify((_, _) => true);
      expect((await repository.get('a'))!.bookUid, 'id:55');
      expect(cache.marksOf('בראשית', 'id:55'), hasLength(1));
    });

    test('a new id and shifted lines: the marks move with the text', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final index = MarkerBookIndex([TextBook(title: 'בראשית', id: 55)]);
      final cache = cacheWith(index);
      await cache.ensureLoaded('בראשית', 'id:55');
      await check(index, 'שורה חדשה\n$_line').verify((_, _) => true);
      final mark = (await repository.get('a'))!;
      expect(mark.bookUid, 'id:55');
      expect(mark.segments.single.sectionIndex, 1);
      expect(mark.segments.single.originalSection, 0);
      expect(mark.version, 1);
      final painted = cache.paint(
        bookTitle: 'בראשית',
        bookUid: 'id:55',
        sectionIndex: 1,
        brightness: Brightness.light,
        sourceText: () => _line,
      );
      expect([for (final piece in painted) piece.highlightId], ['a']);
    });

    test('a renamed book with shifted lines is linked by its text', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final index = MarkerBookIndex([TextBook(title: 'בראשית רבה', id: 1)]);
      await check(index, 'פתיחה\n$_line').verify((_, _) => true);
      final mark = (await repository.get('a'))!;
      expect(mark.bookTitle, 'בראשית רבה');
      expect(mark.segments.single.sectionIndex, 1);
      // החיפוש ברשימה מוצא אותו בשם החדש.
      final found = await repository.query(
        const MarkerQuery(search: 'רבה'),
        offset: 0,
        limit: 10,
      );
      expect([for (final mark in found) mark.id], ['a']);
    });

    test(
      'two books of the title in the catalog: the moved id is neither',
      () async {
        await repository.importHighlights([
          highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
        ]);
        final index = MarkerBookIndex([
          TextBook(title: 'בראשית', id: 55),
          TextBook(title: 'בראשית', id: 56),
        ]);
        final cache = cacheWith(index);
        // שני ספרים באותה כותרת בקטלוג: הסימון של id:1 אינו של אף אחד מהם.
        expect(await cache.ensureLoaded('בראשית', 'id:55'), isEmpty);
        await check(index, _line).verify((_, _) => true);
        expect((await repository.get('a'))!.bookUid, 'id:1');
      },
    );

    test('a renamed book is linked only when the text is found', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final index = MarkerBookIndex([TextBook(title: 'בראשית רבה', id: 1)]);
      final cache = cacheWith(index);
      expect(await cache.ensureLoaded('בראשית רבה', 'id:1'), isEmpty);
      await check(index, _other).verify((_, _) => true);
      expect((await repository.get('a'))!.bookTitle, 'בראשית');
      await check(index, _line).verify((_, _) => true);
      final linked = (await repository.get('a'))!;
      expect(linked.bookTitle, 'בראשית רבה');
      expect(linked.bookUid, 'id:1');
      expect(cache.marksOf('בראשית רבה', 'id:1'), hasLength(1));
    });

    test('an id given to another book does not take the marks', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      // בראשית איננה בקטלוג, והמזהה שלה שייך עכשיו לשמות.
      final index = MarkerBookIndex([TextBook(title: 'שמות', id: 1)]);
      final cache = cacheWith(index);
      expect(await cache.ensureLoaded('שמות', 'id:1'), isEmpty);
      await check(index, _other).verify((_, _) => true);
      expect((await repository.get('a'))!.bookTitle, 'בראשית');
      expect(cache.marksOf('שמות', 'id:1'), isEmpty);
    });

    test('nothing is linked before the catalog is loaded', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final cache = cacheWith(null);
      await cache.ensureLoaded('בראשית רבה', 'id:1');
      showSection(
        cache,
        bookTitle: 'בראשית רבה',
        bookUid: 'id:1',
        sectionIndex: 0,
        sourceText: _line,
      );
      expect(await check(null, _line).verify((_, _) => true), isEmpty);
      expect((await repository.get('a'))!.bookTitle, 'בראשית');
      // כשהקטלוג נטען, הבדיקה מקשרת.
      final index = MarkerBookIndex([TextBook(title: 'בראשית רבה', id: 1)]);
      await check(index, _line).verify((_, _) => true);
      expect((await repository.get('a'))!.bookTitle, 'בראשית רבה');
    });

    test('painting and showing never link a mark', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
        highlightFor('b', [segmentFor(0, _line, 'השמים')], book: 'ישן'),
      ]);
      final cache = cacheWith(
        MarkerBookIndex([TextBook(title: 'בראשית', id: 55)]),
      );
      await cache.ensureLoaded('בראשית', 'id:55');
      cache.paint(
        bookTitle: 'בראשית',
        bookUid: 'id:55',
        sectionIndex: 0,
        brightness: Brightness.light,
        sourceText: () => _line,
      );
      showSection(
        cache,
        bookTitle: 'בראשית',
        bookUid: 'id:55',
        sectionIndex: 0,
        sourceText: _line,
      );
      catalog = MarkerBookIndex([TextBook(title: 'חדש', id: 1)]);
      await cache.ensureLoaded('חדש', 'id:1');
      showSection(
        cache,
        bookTitle: 'חדש',
        bookUid: 'id:1',
        sectionIndex: 0,
        sourceText: _line,
      );
      await pumpEventQueue();
      expect((await repository.get('a'))!.bookUid, 'id:1');
      expect((await repository.get('b'))!.bookTitle, 'ישן');
    });

    test('the import preview does not rename a book by its id', () async {
      final transfer = MarkerTransfer(repository: repository);
      final file = File('${hiveDir.path}/backup.json');
      await file.writeAsBytes(
        await transfer.encodeBackup(
          palette: MarkerPalette.defaults(),
          only: [
            highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
          ],
        ),
      );
      // המזהה הוקצה לשמות, ובראשית קיבלה מזהה חדש.
      final reassigned = await transfer.previewFile(
        file.path,
        books: MarkerBookIndex([
          TextBook(title: 'שמות', id: 1),
          TextBook(title: 'בראשית', id: 55),
        ]),
      );
      expect(reassigned.highlights.single.bookTitle, 'בראשית');
      expect(reassigned.renamedBooks, 0);
      expect(reassigned.unknownBooks, 0);
      // הכותרת איננה, והמזהה מוביל לספר אחר: נשמר בכותרת שלו עד האימות.
      final renamed = await transfer.previewFile(
        file.path,
        books: MarkerBookIndex([TextBook(title: 'שמות', id: 1)]),
      );
      expect(renamed.highlights.single.bookTitle, 'בראשית');
      expect(renamed.renamedBooks, 1);
    });
  });
}

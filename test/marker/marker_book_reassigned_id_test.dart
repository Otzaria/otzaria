import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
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
      return MarkerBookCache(
        repository: repository,
        changes: store.changes,
        catalog: () => catalog,
      );
    }

    void show(
      MarkerBookCache cache,
      String title,
      String uid,
      String text,
    ) => cache.reanchorSection(
      bookTitle: title,
      bookUid: uid,
      sectionIndex: 0,
      sourceText: text,
      display: () => (raw: text, processed: text),
    );

    test(
      'a new id keeps the marks; the old id in another book does not',
      () async {
        await repository.importHighlights([
          highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
        ]);
        final cache = cacheWith(null);
        expect(await cache.ensureLoaded('בראשית', 'id:55'), hasLength(1));
        expect(await cache.ensureLoaded('שמות', 'id:1'), isEmpty);
      },
    );

    test('personal and official marks of one title stay apart', () async {
      await repository.importHighlights([
        highlightFor('official', [segmentFor(0, _line, 'אלהים')]),
        highlightFor('personal', [
          segmentFor(0, _line, 'השמים'),
        ], uid: 'uid:1'),
      ]);
      final cache = cacheWith(null);
      List<String> ids(List<MarkerHighlight> marks) => [
        for (final mark in marks) mark.id,
      ];
      expect(ids(await cache.ensureLoaded('בראשית', 'id:1')), ['official']);
      expect(ids(await cache.ensureLoaded('בראשית', 'id:9')), ['official']);
      expect(ids(await cache.ensureLoaded('בראשית', 'uid:1')), ['personal']);
      expect(await cache.ensureLoaded('בראשית', 'uid:2'), isEmpty);
    });

    test('a moved id is stored once its text is found in the book', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final cache = cacheWith(
        MarkerBookIndex([TextBook(title: 'בראשית', id: 55)]),
      );
      await cache.ensureLoaded('בראשית', 'id:55');
      show(cache, 'בראשית', 'id:55', _other);
      await pumpEventQueue();
      expect((await repository.get('a'))!.bookUid, 'id:1');
      show(cache, 'בראשית', 'id:55', _line);
      await pumpEventQueue();
      expect((await repository.get('a'))!.bookUid, 'id:55');
      expect(cache.marksOf('בראשית', 'id:55'), hasLength(1));
    });

    test(
      'two books of the title in the catalog: the moved id is neither',
      () async {
        await repository.importHighlights([
          highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
        ]);
        final cache = cacheWith(
          MarkerBookIndex([
            TextBook(title: 'בראשית', id: 55),
            TextBook(title: 'בראשית', id: 56),
          ]),
        );
        // שני ספרים באותה כותרת בקטלוג: הסימון של id:1 אינו של אף אחד מהם.
        expect(await cache.ensureLoaded('בראשית', 'id:55'), isEmpty);
        show(cache, 'בראשית', 'id:55', _line);
        await pumpEventQueue();
        expect((await repository.get('a'))!.bookUid, 'id:1');
      },
    );

    test('a renamed book is linked only when the text is found', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final cache = cacheWith(
        MarkerBookIndex([TextBook(title: 'בראשית רבה', id: 1)]),
      );
      expect(await cache.ensureLoaded('בראשית רבה', 'id:1'), isEmpty);
      show(cache, 'בראשית רבה', 'id:1', _other);
      await pumpEventQueue();
      expect((await repository.get('a'))!.bookTitle, 'בראשית');
      show(cache, 'בראשית רבה', 'id:1', _line);
      await pumpEventQueue();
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
      final cache = cacheWith(
        MarkerBookIndex([TextBook(title: 'שמות', id: 1)]),
      );
      expect(await cache.ensureLoaded('שמות', 'id:1'), isEmpty);
      show(cache, 'שמות', 'id:1', _other);
      await pumpEventQueue();
      expect((await repository.get('a'))!.bookTitle, 'בראשית');
      expect(cache.marksOf('שמות', 'id:1'), isEmpty);
    });

    test('nothing is linked before the catalog is loaded', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      final cache = cacheWith(null);
      await cache.ensureLoaded('בראשית רבה', 'id:1');
      show(cache, 'בראשית רבה', 'id:1', _line);
      await pumpEventQueue();
      expect((await repository.get('a'))!.bookTitle, 'בראשית');
      // כשהקטלוג נטען, ההצגה הבאה מקשרת.
      catalog = MarkerBookIndex([TextBook(title: 'בראשית רבה', id: 1)]);
      show(cache, 'בראשית רבה', 'id:1', _line);
      await pumpEventQueue();
      expect((await repository.get('a'))!.bookTitle, 'בראשית רבה');
    });

    test('painting never links a mark', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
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
      await pumpEventQueue();
      expect((await repository.get('a'))!.bookUid, 'id:1');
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

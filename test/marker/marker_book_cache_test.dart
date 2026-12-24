import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;
  late MarkerDatabase db;
  late MarkerRepository repository;
  late MarkerBookCache cache;
  late ({MarkerDatabase db, MarkerRepository repository, MarkerChanges changes})
  store;

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('marker_cache_');
    Hive.init(hiveDir.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
    await Settings.init(cacheProvider: HiveCache());
    MarkerSettings.instance.reload();
    store = openTestMarkerStore();
    db = store.db;
    repository = store.repository;
    cache = MarkerBookCache(repository: repository, changes: store.changes);
  });

  tearDown(() async {
    db.close();
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  List<String> paintedIds({
    String? uid = 'id:1',
    int section = 0,
    String? text,
  }) => [
    for (final piece in cache.paint(
      bookTitle: 'בראשית',
      bookUid: uid,
      sectionIndex: section,
      brightness: Brightness.light,
      sourceText: text == null ? null : () => text,
    ))
      piece.highlightId,
  ];

  test(
    'the first request loads the book, then notifies its listeners',
    () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
      ]);
      var notified = 0;
      cache.listenable('בראשית').addListener(() => notified++);
      expect(paintedIds(), isEmpty);
      await cache.ensureLoaded('בראשית', 'id:1');
      expect(notified, 1);
      expect(paintedIds(), ['a']);
    },
  );

  test('a change in the book reloads it; another book is untouched', () async {
    await cache.ensureLoaded('בראשית', 'id:1');
    await cache.ensureLoaded('שמות', 'id:2');
    var genesis = 0;
    var exodus = 0;
    cache.listenable('בראשית').addListener(() => genesis++);
    cache.listenable('שמות').addListener(() => exodus++);
    await repository.create(
      draftFor([segmentFor(0, _line, 'השמים')]),
      colorOf('green'),
    );
    await pumpEventQueue();
    expect(genesis, 1);
    expect(exodus, 0);
    expect(paintedIds(), hasLength(1));
  });

  test('a note changes the content but does not repaint the book', () async {
    final made = await repository.create(
      draftFor([segmentFor(0, _line, 'השמים')]),
      colorOf('green'),
    );
    await cache.ensureLoaded('בראשית', 'id:1');
    final before = cache.revision;
    var painted = 0;
    var content = 0;
    cache.listenable('בראשית').addListener(() => painted++);
    cache.contentListenable('בראשית').addListener(() => content++);
    await repository.setNote(
      made.highlight.id,
      const MarkerNote(content: 'הערה', plain: 'הערה'),
    );
    await pumpEventQueue();
    expect(painted, 0);
    expect(content, 1);
    expect(cache.revision, before);
    expect(cache.marksOf('בראשית', 'id:1')!.single.note?.plain, 'הערה');
    await repository.setColor([made.highlight.id], colorOf('blue'));
    await pumpEventQueue();
    expect(painted, 1);
    expect(cache.marksOf('בראשית', 'id:1')!.single.colorId, 'blue');
  });

  test('an import reloads the open book from the database', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    var section0 = 0;
    cache
        .sectionListenable(
          bookTitle: 'בראשית',
          bookUid: 'id:1',
          sectionIndex: 0,
        )
        .addListener(() => section0++);
    await repository.importHighlights([
      highlightFor('b', [segmentFor(0, _line, 'הארץ')]),
    ]);
    await pumpEventQueue();
    expect(paintedIds(), unorderedEquals(['a', 'b']));
    expect(section0, 1);
  });

  test('a mark of another book with the same title is not drawn', () async {
    await repository.importHighlights([
      highlightFor('mine', [segmentFor(0, _line, 'אלהים')]),
      highlightFor('theirs', [segmentFor(0, _line, 'הארץ')], uid: 'id:9'),
      highlightFor('legacy', [segmentFor(0, _line, 'בראשית')], uid: null),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    expect(paintedIds(), unorderedEquals(['mine', 'legacy']));
  });

  test(
    'a personal book and an official book with the same title stay apart',
    () async {
      await repository.importHighlights([
        highlightFor('official', [segmentFor(0, _line, 'אלהים')], uid: 'id:5'),
        highlightFor('personal', [segmentFor(0, _line, 'הארץ')], uid: 'uid:5'),
      ]);
      await cache.ensureLoaded('בראשית', 'uid:5');
      expect(paintedIds(uid: 'uid:5'), ['personal']);
    },
  );

  test('a saved mark whose source is another book\'s is not drawn', () async {
    await cache.ensureLoaded('בראשית', 'id:1');
    await repository.create(
      draftFor([segmentFor(0, _line, 'אלהים')]),
      colorOf('green'),
    );
    // ספר אישי באותה כותרת, שהמזהה שלו (נתיב) אינו מעיד על המקור.
    await repository.create(
      MarkerDraft(
        bookTitle: 'בראשית',
        bookUid: '/user/בראשית.txt',
        segments: [segmentFor(0, _line, 'הארץ')],
        text: 'הארץ',
        book: TextBook(title: 'בראשית', id: 5, source: BookSource.user),
      ),
      colorOf('green'),
    );
    await pumpEventQueue();
    expect(paintedIds(), hasLength(1));
  });

  test('a hidden book draws nothing until it is shown again', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    await MarkerSettings.instance.setBookHidden('בראשית', true);
    expect(paintedIds(), isEmpty);
    await MarkerSettings.instance.setBookHidden('בראשית', false);
    expect(paintedIds(), ['a']);
  });

  test('hiding a PDF of the same title leaves the text book shown', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    await MarkerSettings.instance.setBookHidden('בראשית', true, pdf: true);
    expect(MarkerSettings.instance.isBookHidden('בראשית'), isFalse);
    expect(MarkerSettings.instance.isBookHidden('בראשית', pdf: true), isTrue);
    expect(paintedIds(), ['a']);
    expect(
      MarkerSettings.bookOfHiddenKey(
        MarkerSettings.instance.hiddenBooks.single,
      ),
      (title: 'בראשית', uid: null, pdf: true),
    );
    await MarkerSettings.instance.setBookHidden('בראשית', false, pdf: true);
    expect(MarkerSettings.instance.hiddenBooks, isEmpty);
  });

  test('two books with the same title are hidden apart', () async {
    await repository.importHighlights([
      highlightFor('mine', [segmentFor(0, _line, 'אלהים')]),
      highlightFor('theirs', [segmentFor(0, _line, 'הארץ')], uid: 'id:9'),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    await cache.ensureLoaded('בראשית', 'id:9');
    var mine = 0;
    var theirs = 0;
    void countMine() => mine++;
    void countTheirs() => theirs++;
    final mineSection = cache.sectionListenable(
      bookTitle: 'בראשית',
      bookUid: 'id:1',
      sectionIndex: 0,
    )..addListener(countMine);
    final theirSection = cache.sectionListenable(
      bookTitle: 'בראשית',
      bookUid: 'id:9',
      sectionIndex: 0,
    )..addListener(countTheirs);
    addTearDown(() {
      mineSection.removeListener(countMine);
      theirSection.removeListener(countTheirs);
    });

    await MarkerSettings.instance.setBookHidden(
      'בראשית',
      true,
      bookUid: 'id:9',
    );
    expect(paintedIds(uid: 'id:9'), isEmpty);
    expect(paintedIds(), ['mine']);
    expect((mine: mine, theirs: theirs), (mine: 0, theirs: 1));

    await MarkerSettings.instance.setBookHidden(
      'בראשית',
      false,
      bookUid: 'id:9',
    );
    expect(paintedIds(uid: 'id:9'), ['theirs']);
    expect(theirs, 2);
  });

  test('a title hidden before the ids hides each book of it', () async {
    await repository.importHighlights([
      highlightFor('mine', [segmentFor(0, _line, 'אלהים')]),
      highlightFor('theirs', [segmentFor(0, _line, 'הארץ')], uid: 'id:9'),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    await cache.ensureLoaded('בראשית', 'id:9');
    await Settings.setValue<String>(
      MarkerSettings.keyHiddenBooks,
      '["בראשית"]',
    );
    await pumpEventQueue();
    expect(paintedIds(), isEmpty);
    expect(paintedIds(uid: 'id:9'), isEmpty);
  });

  test('a view with changed text paints the mark where its text is', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'השמים')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    const edited = 'פתיחה חדשה. $_line';
    final piece = cache
        .paint(
          bookTitle: 'בראשית',
          bookUid: 'id:1',
          sectionIndex: 0,
          brightness: Brightness.light,
          sourceText: () => edited,
        )
        .single;
    expect(piece.range.start.grapheme, edited.indexOf('השמים'));
    // העוגן השמור הוא הראיה, ואינו משתנה מהציור.
    await pumpEventQueue();
    final saved = (await repository.get('a'))!.segments.single;
    expect(saved.start, _line.indexOf('השמים'));
    expect(saved.status, MarkerAnchorStatus.active);
  });

  test('list formatting is saved once, without moving the anchor', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    var shown = 0;
    final listener = cache.sectionListenable(
      bookTitle: 'בראשית',
      bookUid: 'id:1',
      sectionIndex: 0,
    );
    var notified = 0;
    void count() => notified++;
    listener.addListener(count);
    addTearDown(() => listener.removeListener(count));
    void format() => cache.reanchorSection(
      bookTitle: 'בראשית',
      bookUid: 'id:1',
      sectionIndex: 0,
      sourceText: _line,
      display: () {
        shown++;
        return (raw: _line, processed: _line);
      },
    );
    format();
    format();
    await pumpEventQueue();
    expect(shown, 1);
    expect(notified, 0);
    final saved = (await repository.get('a'))!.segments.single;
    expect(saved.html, 'אלהים');
    expect(saved.start, _line.indexOf('אלהים'));
  });

  test(
    'a mark whose text is gone is not painted, and is not changed',
    () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(0, _line, 'השמים')]),
      ]);
      await cache.ensureLoaded('בראשית', 'id:1');
      expect(paintedIds(text: 'טקסט אחר לגמרי'), isEmpty);
      expect(paintedIds(text: _line), ['a']);
      await pumpEventQueue();
      final saved = (await repository.get('a'))!;
      expect(saved.status, MarkerAnchorStatus.active);
      expect(saved.segments.single.start, _line.indexOf('השמים'));
    },
  );

  test('text that has not loaded yet paints the stored place', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    expect(paintedIds(text: ''), ['a']);
  });

  test('a word that stayed once elsewhere is not painted there', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, 'אלף בית גימל', 'בית')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    expect(paintedIds(text: 'דלת הא ושם בית חדש ו'), isEmpty);
  });

  test('ambiguous text is not guessed', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, 'אלף בית אלף', 'אלף')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    expect(paintedIds(text: 'גימל אלף דלת אלף הא'), isEmpty);
  });

  test('painting never writes to the database', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'השמים')]),
    ]);
    var writes = 0;
    final watched = MarkerBookCache(
      repository: _CountingWrites(repository, () => writes++),
      changes: store.changes,
    );
    addTearDown(watched.dispose);
    await watched.ensureLoaded('בראשית', 'id:1');
    for (final text in [_line, 'פתיחה $_line', 'טקסט אחר', _line]) {
      watched.paint(
        bookTitle: 'בראשית',
        bookUid: 'id:1',
        sectionIndex: 0,
        brightness: Brightness.light,
        sourceText: () => text,
      );
      watched.reanchorSection(
        bookTitle: 'בראשית',
        bookUid: 'id:1',
        sectionIndex: 0,
        sourceText: text,
      );
    }
    await pumpEventQueue();
    expect(writes, 0);
  });

  test('two views with different text each paint their own word', () async {
    const a = 'הקדמה $_line';
    const b = 'הקדמה ארוכה יותר $_line';
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'השמים')]),
    ]);
    await cache.ensureLoaded('בראשית', 'id:1');
    final listener = cache.sectionListenable(
      bookTitle: 'בראשית',
      bookUid: 'id:1',
      sectionIndex: 0,
    );
    var notified = 0;
    void count() => notified++;
    listener.addListener(count);
    addTearDown(() => listener.removeListener(count));
    for (var round = 0; round < 3; round++) {
      for (final text in [a, b]) {
        final piece = cache
            .paint(
              bookTitle: 'בראשית',
              bookUid: 'id:1',
              sectionIndex: 0,
              brightness: Brightness.light,
              sourceText: () => text,
            )
            .single;
        expect(piece.range.start.grapheme, text.indexOf('השמים'));
        cache.reanchorSection(
          bookTitle: 'בראשית',
          bookUid: 'id:1',
          sectionIndex: 0,
          sourceText: text,
        );
      }
    }
    await pumpEventQueue();
    expect(notified, 0);
  });

  test(
    'legacy ids of imported marks are reported for de-duplication',
    () async {
      await repository.importHighlights([
        highlightFor('a', [
          segmentFor(0, _line, 'אלהים', legacyId: 'marker-1'),
        ]),
      ]);
      expect(cache.legacyIds(), isEmpty);
      await pumpEventQueue();
      expect(cache.legacyIds(), {'marker-1'});
    },
  );

  group('per-section notification', () {
    const target = (title: 'בראשית', uid: 'id:1');

    ({List<int> counts, void Function() dispose}) listenTo(List<int> sections) {
      final counts = List.filled(sections.length, 0);
      final listeners = <(Listenable, VoidCallback)>[];
      for (var i = 0; i < sections.length; i++) {
        final listenable = cache.sectionListenable(
          bookTitle: target.title,
          bookUid: target.uid,
          sectionIndex: sections[i],
        );
        void listener() => counts[i]++;
        listenable.addListener(listener);
        listeners.add((listenable, listener));
      }
      return (
        counts: counts,
        dispose: () {
          for (final (listenable, listener) in listeners) {
            listenable.removeListener(listener);
          }
        },
      );
    }

    test(
      'a mark in section 3 does not notify a listener on section 5',
      () async {
        await cache.ensureLoaded(target.title, target.uid);
        final rows = listenTo([3, 5]);
        addTearDown(rows.dispose);
        await repository.create(
          draftFor([segmentFor(3, _line, 'השמים')]),
          colorOf('green'),
        );
        await pumpEventQueue();
        expect(rows.counts, [1, 0]);
        expect(paintedIds(section: 3), hasLength(1));
        expect(paintedIds(section: 5), isEmpty);
      },
    );

    test('recoloring a mark notifies every section it covers', () async {
      await repository.importHighlights([
        highlightFor('a', [
          segmentFor(2, _line, 'אלהים'),
          segmentFor(3, _line, 'בראשית'),
        ]),
      ]);
      await cache.ensureLoaded(target.title, target.uid);
      final rows = listenTo([2, 3, 4]);
      addTearDown(rows.dispose);
      await repository.setColor(['a'], colorOf('blue'));
      await pumpEventQueue();
      expect(rows.counts, [1, 1, 0]);
    });

    test('a note or a tag does not notify any section', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(2, _line, 'אלהים')]),
      ]);
      await cache.ensureLoaded(target.title, target.uid);
      final rows = listenTo([2]);
      addTearDown(rows.dispose);
      await repository.setNote(
        'a',
        const MarkerNote(content: 'הערה', plain: 'הערה'),
      );
      await repository.setTags('a', ['תגית']);
      await pumpEventQueue();
      expect(rows.counts, [0]);
    });

    test('deleting a mark notifies only its section', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(2, _line, 'אלהים')]),
        highlightFor('b', [segmentFor(4, _line, 'הארץ')]),
      ]);
      await cache.ensureLoaded(target.title, target.uid);
      final rows = listenTo([2, 4]);
      addTearDown(rows.dispose);
      await repository.delete(['b']);
      await pumpEventQueue();
      expect(rows.counts, [0, 1]);
      expect(paintedIds(section: 4), isEmpty);
    });

    test('painting against other text notifies no section', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(1, _line, 'השמים')]),
        highlightFor('b', [segmentFor(2, _line, 'הארץ')]),
      ]);
      await cache.ensureLoaded(target.title, target.uid);
      final rows = listenTo([1, 2]);
      addTearDown(rows.dispose);
      cache.paint(
        bookTitle: target.title,
        bookUid: target.uid,
        sectionIndex: 1,
        brightness: Brightness.light,
        sourceText: () => 'פתיחה חדשה. $_line',
      );
      cache.reanchorSection(
        bookTitle: target.title,
        bookUid: target.uid,
        sectionIndex: 1,
        sourceText: 'פתיחה חדשה. $_line',
      );
      await pumpEventQueue();
      expect(rows.counts, [0, 0]);
    });

    test(
      'hiding the book or changing the palette notifies every section',
      () async {
        await repository.importHighlights([
          highlightFor('a', [segmentFor(2, _line, 'אלהים')]),
        ]);
        await cache.ensureLoaded(target.title, target.uid);
        final rows = listenTo([2, 7]);
        addTearDown(rows.dispose);
        await MarkerSettings.instance.setBookHidden(target.title, true);
        expect(rows.counts, [1, 1]);
        await MarkerSettings.instance.setBookHidden(target.title, false);
        expect(rows.counts, [2, 2]);
        final palette = MarkerSettings.instance.palette;
        await MarkerSettings.instance.setPalette(
          MarkerPalette(colors: palette.colors.reversed.toList()),
        );
        expect(rows.counts, [3, 3]);
      },
    );

    test('a listener of another book is not notified', () async {
      await cache.ensureLoaded(target.title, target.uid);
      var exodus = 0;
      final listenable = cache.sectionListenable(
        bookTitle: 'שמות',
        bookUid: 'id:2',
        sectionIndex: 3,
      );
      void listener() => exodus++;
      listenable.addListener(listener);
      addTearDown(() => listenable.removeListener(listener));
      await repository.create(
        draftFor([segmentFor(3, _line, 'השמים')]),
        colorOf('green'),
      );
      await pumpEventQueue();
      expect(exodus, 0);
    });

    test('clearing the cache notifies every listened section', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(2, _line, 'אלהים')]),
      ]);
      await cache.ensureLoaded(target.title, target.uid);
      final rows = listenTo([2, 7]);
      addTearDown(rows.dispose);
      cache.clear();
      expect(rows.counts, [1, 1]);
      // הציור הבא טוען את הספר מחדש, ורק הפסקה שיש בה סימון מצוירת שוב.
      expect(paintedIds(section: 2), isEmpty);
      await pumpEventQueue();
      expect(paintedIds(section: 2), ['a']);
      expect(rows.counts, [2, 1]);
    });

    test(
      'the section index follows adds, edits and deletes',
      () async {
        const edited = 'פתיחה חדשה. $_line';
        await repository.importHighlights([
          highlightFor('a', [segmentFor(1, _line, 'השמים')]),
          highlightFor('b', [
            segmentFor(1, _line, 'אלהים'),
            segmentFor(2, _line, 'בראשית'),
          ], createdAt: DateTime.utc(2026, 1, 2)),
        ]);
        await cache.ensureLoaded(target.title, target.uid);

        // מול מטמון חדש שנטען מהמסד: אותם סימונים, באותו סדר, בכל פסקה.
        Future<void> expectSameAsDatabase() async {
          await pumpEventQueue();
          final fresh = MarkerBookCache(
            repository: repository,
            changes: store.changes,
          );
          addTearDown(fresh.dispose);
          await fresh.ensureLoaded(target.title, target.uid);
          String describe(MarkerBookCache of, int section) => [
            for (final mark in of.marksInSection(
              bookTitle: target.title,
              bookUid: target.uid,
              sectionIndex: section,
            ))
              '${mark.id}/${mark.colorId}/'
                  '${mark.segments.map((s) => s.start).join(',')}',
          ].join(' ');
          for (var section = 0; section < 4; section++) {
            expect(
              describe(cache, section),
              describe(fresh, section),
              reason: 'section $section',
            );
          }
          expect(
            [
              for (final mark in cache.marksOf(target.title, target.uid)!)
                mark.id,
            ],
            [
              for (final mark in fresh.marksOf(target.title, target.uid)!)
                mark.id,
            ],
          );
        }

        await expectSameAsDatabase();
        final made = await repository.create(
          draftFor([segmentFor(2, _line, 'הארץ')]),
          colorOf('green'),
        );
        await expectSameAsDatabase();
        await repository.setColor(['b'], colorOf('blue'));
        await expectSameAsDatabase();
        await repository.setNote(
          'a',
          const MarkerNote(content: 'הערה', plain: 'הערה'),
        );
        await pumpEventQueue();
        expect(
          cache
              .marksInSection(
                bookTitle: target.title,
                bookUid: target.uid,
                sectionIndex: 1,
              )
              .firstWhere((mark) => mark.id == 'a')
              .note
              ?.plain,
          'הערה',
        );
        expect(
          cache
              .paint(
                bookTitle: target.title,
                bookUid: target.uid,
                sectionIndex: 1,
                brightness: Brightness.light,
                sourceText: () => edited,
              )
              .firstWhere((piece) => piece.highlightId == 'a')
              .range
              .start
              .grapheme,
          edited.indexOf('השמים'),
        );
        await expectSameAsDatabase();
        await repository.delete([made.highlight.id, 'b']);
        await expectSameAsDatabase();
        expect(paintedIds(section: 2), isEmpty);
        expect(paintedIds(section: 1), ['a']);
      },
    );

    test('equal section listenables compare equal', () {
      Listenable of(int section) => cache.sectionListenable(
        bookTitle: target.title,
        bookUid: target.uid,
        sectionIndex: section,
      );
      expect(of(3), of(3));
      expect(of(3).hashCode, of(3).hashCode);
      expect(of(3), isNot(of(4)));
    });
  });

  group('failures and limits', () {
    test('a failed load is retried after a wait and repaints its section', () {
      final flaky = _ScriptedRepository(store.db, store.changes)
        ..failLoads = 1
        ..marks = [
          highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
        ];
      fakeAsync((async) {
        final cache = MarkerBookCache(
          repository: flaky,
          changes: store.changes,
        );
        var section0 = 0;
        final listenable = cache.sectionListenable(
          bookTitle: 'בראשית',
          bookUid: 'id:1',
          sectionIndex: 0,
        );
        void listener() => section0++;
        listenable.addListener(listener);
        List<String> painted() => [
          for (final piece in cache.paint(
            bookTitle: 'בראשית',
            bookUid: 'id:1',
            sectionIndex: 0,
            brightness: Brightness.light,
          ))
            piece.highlightId,
        ];

        expect(painted(), isEmpty);
        async.flushMicrotasks();
        expect(flaky.loads, 1);
        // בזמן ההמתנה הספר אינו נחשב טעון, וציור אינו מנסה שוב.
        expect(cache.marksOf('בראשית', 'id:1'), isNull);
        expect(painted(), isEmpty);
        async.flushMicrotasks();
        expect(flaky.loads, 1);

        async.elapse(const Duration(seconds: 2));
        expect(flaky.loads, 2);
        expect(section0, 1);
        expect(painted(), ['a']);

        listenable.removeListener(listener);
        cache.dispose();
      });
    });

    test('a book nobody listens to is retried on its next request', () {
      final flaky = _ScriptedRepository(store.db, store.changes)
        ..failLoads = 2
        ..marks = [
          highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
        ];
      fakeAsync((async) {
        final cache = MarkerBookCache(
          repository: flaky,
          changes: store.changes,
        );
        expect(cache.marksOf('בראשית', 'id:1'), isNull);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 2));
        expect(flaky.loads, 1);
        expect(cache.marksOf('בראשית', 'id:1'), isNull);
        async.flushMicrotasks();
        expect(flaky.loads, 2);
        // הכישלון השני מכפיל את ההמתנה.
        async.elapse(const Duration(seconds: 3));
        expect(cache.marksOf('בראשית', 'id:1'), isNull);
        expect(flaky.loads, 2);
        async.elapse(const Duration(seconds: 1));
        expect(cache.marksOf('בראשית', 'id:1'), isNull);
        async.flushMicrotasks();
        expect(flaky.loads, 3);
        expect(cache.marksOf('בראשית', 'id:1')!.single.id, 'a');
        cache.dispose();
      });
    });

    test('a failed reload keeps the marks already drawn', () async {
      final flaky = _ScriptedRepository(store.db, store.changes)
        ..marks = [
          highlightFor('a', [segmentFor(0, _line, 'אלהים')]),
        ];
      final cache = MarkerBookCache(repository: flaky, changes: store.changes);
      addTearDown(cache.dispose);
      await cache.ensureLoaded('בראשית', 'id:1');
      flaky.failLoads = 1;
      store.changes.notify(const MarkerChange.all());
      await pumpEventQueue();
      expect(cache.marksOf('בראשית', 'id:1')!.single.id, 'a');
    });

    test(
      'clearing while the old plugin ids load drops the stale list',
      () async {
        final gated = _ScriptedRepository(store.db, store.changes);
        final cache = MarkerBookCache(
          repository: gated,
          changes: store.changes,
        );
        addTearDown(cache.dispose);
        expect(cache.legacyIds(), isEmpty);
        expect(gated.legacyCalls, hasLength(1));
        cache.clear();
        expect(cache.legacyIds(), isEmpty);
        expect(gated.legacyCalls, hasLength(2));
        gated.legacyCalls[1].complete({'new'});
        await pumpEventQueue();
        gated.legacyCalls[0].complete({'old'});
        await pumpEventQueue();
        expect(cache.legacyIds(), {'new'});
        expect(gated.legacyCalls, hasLength(2));
      },
    );

    test('an import during the first ids load is not missed', () async {
      final gated = _ScriptedRepository(store.db, store.changes);
      final cache = MarkerBookCache(repository: gated, changes: store.changes);
      addTearDown(cache.dispose);
      var notified = 0;
      cache.listenable('בראשית').addListener(() => notified++);
      expect(gated.legacyCalls, hasLength(1));
      store.changes.notify(const MarkerChange.all());
      await pumpEventQueue();
      expect(gated.legacyCalls, hasLength(2));
      // הקריאה הראשונה קדמה לייבוא, וחוזרת אחרי הקריאה השנייה.
      gated.legacyCalls[1].complete({'imported'});
      await pumpEventQueue();
      gated.legacyCalls[0].complete(<String>{});
      await pumpEventQueue();
      expect(cache.legacyIds(), {'imported'});
      expect(notified, 1);
      // ייבוא נוסף: הרשימה הקודמת נשארת עד שהחדשה מגיעה.
      store.changes.notify(const MarkerChange.all());
      await pumpEventQueue();
      expect(cache.legacyIds(), {'imported'});
      gated.legacyCalls[2].complete({'imported'});
      await pumpEventQueue();
      expect(notified, 1);
    });

    test('a book with listened sections is not evicted', () async {
      await repository.importHighlights([
        highlightFor('a', [segmentFor(3, _line, 'אלהים')]),
      ]);
      final listenable = cache.sectionListenable(
        bookTitle: 'בראשית',
        bookUid: 'id:1',
        sectionIndex: 3,
      );
      void listener() {}
      listenable.addListener(listener);
      await cache.ensureLoaded('בראשית', 'id:1');
      for (var i = 0; i < 100; i++) {
        await cache.ensureLoaded('פרשן $i', 'id:c$i');
      }
      expect(cache.marksOf('בראשית', 'id:1')!.single.id, 'a');
      // ספר שאיש אינו מאזין לו נדחק כרגיל.
      expect(cache.marksOf('פרשן 0', 'id:c0'), isNull);
      listenable.removeListener(listener);
      for (var i = 100; i < 200; i++) {
        await cache.ensureLoaded('פרשן $i', 'id:c$i');
      }
      expect(cache.marksOf('בראשית', 'id:1'), isNull);
    });
  });
}

/// מאגר שהטעינות שלו נכשלות לפי הצורך, ושמזהי התוסף הישן שלו מגיעים כשהבדיקה רוצה.
class _ScriptedRepository extends MarkerRepository {
  _ScriptedRepository(MarkerDatabase db, MarkerChanges changes)
    : super(database: db, changes: changes);

  int failLoads = 0;
  int loads = 0;
  List<MarkerHighlight> marks = const [];
  final List<Completer<Set<String>>> legacyCalls = [];

  @override
  Future<List<MarkerHighlight>> loadBook({
    required String bookTitle,
    String? bookUid,
    bool pdf = false,
  }) async {
    loads++;
    if (failLoads > 0) {
      failLoads--;
      throw StateError('database is locked');
    }
    return marks;
  }

  @override
  Future<Set<String>> allImportedLegacyIds() {
    final call = Completer<Set<String>>();
    legacyCalls.add(call);
    return call.future;
  }
}

/// סופר כל כתיבה של עוגן או עיצוב, כדי לוודא שהציור אינו כותב.
class _CountingWrites extends Fake implements MarkerRepository {
  _CountingWrites(this.inner, this.onWrite);
  final MarkerRepository inner;
  final void Function() onWrite;

  @override
  Future<List<MarkerHighlight>> loadBook({
    required String bookTitle,
    String? bookUid,
    bool pdf = false,
  }) => inner.loadBook(bookTitle: bookTitle, bookUid: bookUid, pdf: pdf);

  @override
  Future<Set<String>> allImportedLegacyIds() => inner.allImportedLegacyIds();

  @override
  Future<void> saveAnchors(
    Map<String, List<MarkerSegment>> segmentsById, {
    Map<String, int> versions = const {},
  }) async => onWrite();

  @override
  Future<void> saveSegmentHtml(
    Map<String, List<MarkerSegment>> segmentsById, {
    Map<String, int> versions = const {},
  }) async => onWrite();
}

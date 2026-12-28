import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/book_common/selection/commentary_passage.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/marker/services/marker_relocate.dart';
import 'package:otzaria/marker/services/marker_selection.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

import 'marker_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory hiveDir;
  late MarkerRepository repository;
  late MarkerBookCache cache;
  late ({MarkerDatabase db, MarkerRepository repository, MarkerChanges changes})
  store;
  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('marker_qa_');
    Hive.init(hiveDir.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
    await Settings.init(cacheProvider: HiveCache());
    MarkerSettings.instance.reload();
    store = openTestMarkerStore();
    repository = store.repository;
    cache = MarkerBookCache(repository: repository, changes: store.changes);
  });
  tearDown(() async {
    store.db.close();
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  // עוגן אמיתי, כפי שהקורא יוצר
  MarkerSegment real(
    int section,
    String source,
    String phrase, {
    int from = 0,
  }) {
    final at = source.indexOf(phrase, from);
    final g = source.substring(0, at).characters.length;
    return MarkerSegment(
      sectionIndex: section,
      range: const ReaderSelectionService().buildRangeAnchor(
        text: source,
        startGrapheme: g,
        endGrapheme: g + phrase.characters.length,
        layer: 'source',
      )!,
    );
  }

  // אחרי התיקון: הציור אינו משנה את העוגן, והמצב הוא תוצאת האיתור בטקסט.
  Future<MarkerSegment> reanchor(
    MarkerSegment seg,
    String now, {
    String text = 'טקסט',
  }) async {
    final location = locateMarkerSegment(seg, now);
    return seg.copyWith(
      range: location.range,
      status: markerStatusOf(location.status),
    );
  }

  test(
    'finding 2: an inserted line with the same opening words is not the mark',
    () async {
      const old = 'אמר רבי יוחנן שלשה דברים נאמרו בצדיקים';
      const other = 'אמר רבי עקיבא חביב אדם שנברא בצלם';
      final r = await reanchor(real(10, old, 'אמר רבי'), other);
      expect(r.status, isNot(MarkerAnchorStatus.active));
    },
  );

  test('finding 4: nikud added by the library keeps the mark', () async {
    final r = await reanchor(
      real(0, 'בראשית ברא אלהים את השמים', 'ברא אלהים'),
      'בְּרֵאשִׁית בָּרָא אֱלֹהִים אֵת הַשָּׁמַיִם',
    );
    expect(r.status, MarkerAnchorStatus.active);
  });

  test('finding 4: one vowel fixed inside the mark keeps it', () async {
    final r = await reanchor(
      real(0, 'וַיֹּאמֶר אֱלֹהִים יְהִי אוֹר', 'אֱלֹהִים'),
      'וַיֹּאמֶר אֱלֹהִים֙ יְהִי אוֹר',
    );
    expect(r.status, MarkerAnchorStatus.active);
  });

  test('finding 7: a repeated phrase with no position hint is refused', () {
    const line = 'אמר רבא הלכה כך אמר רבא מותר';
    final book = TextBook(title: 'ספר', id: 7);
    final d = markerDraftFor(
      book: book,
      bookUid: 'id:7',
      protection: BookProtection.none,
      ref: null,
      lines: knownBookLines({4: line, 5: 'שורה אחרת'}),
      paragraphIndex: 4,
      selectedText: 'אמר רבא',
      anchor: (
        lineStart: 4,
        lineEnd: 5,
        startColumn: null,
        pointerColumn: null,
      ),
      settings: const RenderSettings(formatParentheses: false),
    );
    expect(d, isNull, reason: 'ambiguous, should be refused');
  });

  test('finding 3: a book that got a new id keeps its marks', () async {
    await repository.importHighlights([
      highlightFor('a', [real(0, 'שלום עולם', 'עולם')]),
    ]);
    // בלי קטלוג אין ניחוש; כשהקטלוג מאשר שזה אותו ספר, הסימונים מוצגים.
    expect(await cache.ensureLoaded('בראשית', 'id:55'), isEmpty);
    final confirmed = MarkerBookCache(
      repository: repository,
      changes: store.changes,
      catalog: () => MarkerBookIndex([TextBook(title: 'בראשית', id: 55)]),
    );
    addTearDown(confirmed.dispose);
    expect(await confirmed.ensureLoaded('בראשית', 'id:55'), hasLength(1));
  });

  test(
    'finding 3: an id given to another book does not bring the marks',
    () async {
      await repository.importHighlights([
        highlightFor('a', [real(0, 'שלום עולם', 'עולם')]),
      ]);
      final marks = await cache.ensureLoaded('שמות', 'id:1');
      expect(marks, isEmpty);
    },
  );

  test('finding 3: navigation by a reassigned id opens the right book', () {
    final wrong = TextBook(title: 'שמות', id: 1);
    final right = TextBook(title: 'בראשית', id: 55);
    final found = MarkerBookIndex([wrong, right]).find('בראשית', 'id:1');
    expect(found?.title, 'בראשית');
  });

  test('finding 9: the nearest occurrence with no context is not taken', () {
    const line = 'אמר ליה רב פפא לאביי ואמר ליה אביי לרב פפא';
    final location = locateMarkerSegment(
      real(0, line, 'רב פפא'),
      'שאלו רב פפא ואמר רב פפא',
    );
    expect(location.status, isNot(AnchorMatchStatus.found));
  });

  test(
    'finding 10: a new mark at the offsets of a lost one does not take its note',
    () async {
      const note = MarkerNote(content: 'הערה', plain: 'הערה');
      final old = highlightFor('a', [real(0, 'אבגד הוזח', 'אבגד')], note: note);
      await repository.importHighlights([old]);
      await cache.ensureLoaded('בראשית', 'id:1');
      showSection(
        cache,
        bookTitle: 'בראשית',
        bookUid: 'id:1',
        sectionIndex: 0,
        sourceText: 'שלום לכל',
      );
      await pumpEventQueue();
      final res = await repository.create(
        draftFor([real(0, 'שלום לכל', 'שלום')], text: 'שלום'),
        colorOf('green'),
      );
      expect(res.highlight.note, isNull);
    },
  );

  test(
    'finding 14: painting changed text saves nothing, so nothing can be lost',
    () async {
      final seg = real(0, 'בראשית ברא אלהים', 'אלהים');
      await repository.importHighlights([
        highlightFor('a', [seg]),
      ]);
      final before = await _stored(repository, 'a');
      var changes = 0;
      final sub = store.changes.stream.listen((_) => changes++);
      addTearDown(sub.cancel);
      await cache.ensureLoaded('בראשית', 'id:1');
      for (var i = 0; i < 3; i++) {
        showSection(
          cache,
          bookTitle: 'בראשית',
          bookUid: 'id:1',
          sectionIndex: 0,
          sourceText: 'שוב בראשית ברא אלהים',
        );
        await pumpEventQueue();
      }
      expect(changes, 0);
      expect(await _stored(repository, 'a'), before);
      final painted = cache.paint(
        bookTitle: 'בראשית',
        bookUid: 'id:1',
        sectionIndex: 0,
        brightness: Brightness.light,
        sourceText: () => 'שוב בראשית ברא אלהים',
      );
      expect(painted, hasLength(1));
      expect(painted.single.range.exactText, 'אלהים');
    },
  );

  test('finding 16: an unknown status from a newer file is not active', () {
    expect(
      MarkerAnchorStatus.fromWire('something_new'),
      isNot(MarkerAnchorStatus.active),
    );
  });

  // כמו בקורא: הסימון הוצג פעם אחת מול הטקסט המקורי, ורק אז הטקסט השתנה
  Future<MarkerSegment> shownThenChanged(
    MarkerSegment seg,
    String was,
    String now,
  ) async {
    expect(locateMarkerSegment(seg, was).found, isTrue);
    return reanchor(seg, now);
  }

  test('finding 6: a fresh anchor survives words added before it', () async {
    const base = 'בראשית ברא אלהים את השמים ואת הארץ';
    final r = await reanchor(real(0, base, 'השמים'), 'פתיחה $base');
    expect(r.status, MarkerAnchorStatus.active);
  });
  test('finding 6: a shown mark survives words added before it', () async {
    const base = 'בראשית ברא אלהים את השמים ואת הארץ';
    final r = await shownThenChanged(
      real(0, base, 'השמים'),
      base,
      'פתיחה $base',
    );
    expect(r.status, MarkerAnchorStatus.active);
  });
  test('finding 5: one weak side of context does not move a mark', () async {
    const old = 'תנו רבנן שלשה שותפין יש באדם הקדוש ברוך הוא ואביו ואמו';
    const now = 'מעשה באחד שאמר הוא ואבד את כספו';
    final r = await shownThenChanged(real(0, old, 'הוא'), old, now);
    expect(r.status, isNot(MarkerAnchorStatus.active));
  });
  test(
    'finding 1: two views with different text each paint their own place',
    () async {
      const base = 'בראשית ברא אלהים את השמים ואת הארץ';
      const a = 'הקדמה $base', b = 'הקדמה ארוכה יותר $base';
      await repository.importHighlights([
        highlightFor('a', [real(0, base, 'השמים')]),
      ]);
      await cache.ensureLoaded('בראשית', 'id:1');
      void view(String text) => showSection(
        cache,
        bookTitle: 'בראשית',
        bookUid: 'id:1',
        sectionIndex: 0,
        sourceText: text,
      );
      view(base);
      var rounds = 0;
      var pending = <String>{a, b};
      cache
          .sectionListenable(
            bookTitle: 'בראשית',
            bookUid: 'id:1',
            sectionIndex: 0,
          )
          .addListener(() => pending = {a, b});
      while (pending.isNotEmpty && rounds < 200) {
        final now = pending;
        pending = {};
        for (final t in now) {
          view(t);
        }
        rounds++;
      }
      expect(rounds, lessThan(10));
    },
  );
  test('finding 13: showing an unchanged mark writes nothing', () async {
    const base = 'בראשית ברא אלהים את השמים ואת הארץ';
    await repository.importHighlights([
      highlightFor('a', [real(0, base, 'השמים')]),
    ]);
    var calls = 0;
    final c = MarkerBookCache(
      repository: _Skipping(repository, () => calls++),
      changes: store.changes,
    );
    await c.ensureLoaded('בראשית', 'id:1');
    showSection(
      c,
      bookTitle: 'בראשית',
      bookUid: 'id:1',
      sectionIndex: 0,
      sourceText: base,
    );
    await pumpEventQueue();
    expect(calls, 0);
  });
}

class _Skipping extends Fake implements MarkerRepository {
  _Skipping(this.inner, this.onSave);
  final MarkerRepository inner;
  final void Function() onSave;
  @override
  Future<List<MarkerHighlight>> loadBook({
    required String bookTitle,
    String? bookUid,
    bool pdf = false,
  }) => inner.loadBook(bookTitle: bookTitle, bookUid: bookUid, pdf: pdf);
  @override
  Future<Set<String>> allImportedLegacyIds() => inner.allImportedLegacyIds();
  @override
  Future<List<MarkerHighlight>> saveRelocated(
    List<MarkerRelocated> relocated, {
    Map<String, ({String title, String uid})> relink = const {},
    void Function(String id)? onSkipped,
  }) async {
    onSave();
    return const [];
  }
}

/// הסימון כפי שנשמר: גרסה ומקטעים.
Future<String> _stored(MarkerRepository repository, String id) async {
  final mark = (await repository.get(id))!;
  return '${mark.version} ${[for (final s in mark.segments) s.toJson()]}';
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_library_check.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/marker/services/marker_move_request.dart';
import 'package:otzaria/marker/services/marker_relocate.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/services/marker_transfer.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/marker/storage/marker_pending_checks.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' show HolyNameStyle;
import 'package:otzaria/widgets/smart_text/render_settings.dart';

import 'marker_test_helpers.dart';

const _l0 = 'בראשית ברא אלהים את השמים ואת הארץ';
const _l1 = 'והארץ היתה תהו ובהו וחשך על פני תהום ורוח אלהים מרחפת על פני המים';
const _l2 = 'ויאמר אלהים יהי אור ויהי אור וירא אלהים את האור כי טוב';
const _l3 =
    'ויבדל אלהים בין האור ובין החשך ויקרא אלהים לאור יום ולחשך קרא לילה';
const _l4 = 'ויהי ערב ויהי בקר יום אחד ויאמר אלהים יהי רקיע בתוך המים';

/// שורות מילוי שונות זו מזו, בלי המילים של הסימונים.
List<String> _filler(int count, [String tag = 'מילוי']) => [
  for (var i = 0; i < count; i++) '$tag $i שורה שאין בה דבר מן הנאמר כאן',
];

final List<String> _book = [_l0, _l1, _l2, _l3, _l4, ..._filler(12)];

List<MarkerSegment>? _relocate(
  List<MarkerSegment> segments,
  List<String> lines,
) => relocateMarkerSegments(segments, MarkerParagraphs(lines));

/// הטקסט שהמקטע מצביע עליו בשורות [lines], לפי המיקום הנוכחי שלו.
String _shown(MarkerSegment segment, List<String> lines) =>
    lines[segment.sectionIndex].characters
        .toList()
        .sublist(segment.start, segment.end)
        .join();

/// [segment] כמו שהקורא שומר אותו: עם חתימת הפסקה [source].
MarkerSegment _hashed(MarkerSegment segment, String source) => segment.copyWith(
  range: const ReaderSelectionService().buildRangeAnchor(
    text: source,
    startGrapheme: segment.start,
    endGrapheme: segment.end,
    layer: 'source',
    sourceTextHash: RangeAnchorText.hashOf(source),
  ),
);

void main() {
  group('relocating a paragraph that moved', () {
    test('a line added above: the mark moves down, the original stays', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final lines = ['שורה חדשה בראש הספר', ..._book];
      final next = _relocate([mark], lines)!.single;
      expect(next.sectionIndex, 3);
      expect(next.moved?.sectionIndex, 3);
      expect(next.originalSection, 2);
      expect(next.originalRange.toJson(), mark.range.toJson());
      expect(next.status, MarkerAnchorStatus.active);
      expect(_shown(next, lines), 'כי טוב');
    });

    test('a line deleted above: the mark moves up', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final lines = [..._book]..removeAt(0);
      final next = _relocate([mark], lines)!.single;
      expect(next.sectionIndex, 1);
      expect(_shown(next, lines), 'כי טוב');
    });

    test('a paragraph split: the mark follows its half', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final lines = [..._book]
        ..replaceRange(2, 3, [
          'ויאמר אלהים יהי אור ויהי אור',
          'וירא אלהים את האור כי טוב',
        ]);
      final next = _relocate([mark], lines)!.single;
      expect(next.sectionIndex, 3);
      expect(_shown(next, lines), 'כי טוב');
    });

    test('two paragraphs merged: the mark of the second joins the first', () {
      final mark = segmentFor(4, _l4, 'יום אחד');
      final lines = [..._book]..replaceRange(3, 5, ['$_l3 $_l4']);
      final next = _relocate([mark], lines)!.single;
      expect(next.sectionIndex, 3);
      expect(_shown(next, lines), 'יום אחד');
    });

    test('a paragraph moved far away is found in the whole book', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final lines = [..._book]
        ..removeAt(2)
        ..insert(13, _l2);
      final next = _relocate([mark], lines)!.single;
      expect(next.sectionIndex, 13);
      expect(_shown(next, lines), 'כי טוב');
    });

    test('the same paragraph twice far away: not moved', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final lines = [..._book]
        ..removeAt(2)
        ..insert(10, _l2)
        ..insert(14, _l2);
      final next = _relocate([mark], lines)!.single;
      expect(next.moved, isNull);
      expect(next.status, MarkerAnchorStatus.stale);
    });

    test('a common opening in another paragraph is not the mark', () {
      const said = 'אמר רבי יוחנן שלשה דברים נאמרו בצדיקים ובחסידים';
      final mark = segmentFor(2, said, 'אמר רבי');
      final lines = [
        _l0,
        _l1,
        'שורה אחרת לגמרי במקום הפסקה',
        'אמר רבי עקיבא חביב אדם שנברא בצלם',
        ..._filler(8),
      ];
      final next = _relocate([mark], lines)!.single;
      expect(next.moved, isNull);
      expect(next.sectionIndex, 2);
      expect(next.status, MarkerAnchorStatus.stale);
    });

    test('the same paragraph twice nearby: not moved', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final lines = [..._book]
        ..[2] = 'שורה אחרת לגמרי במקום הפסקה'
        ..insert(1, _l2)
        ..insert(5, _l2);
      final next = _relocate([mark], lines)!.single;
      expect(next.moved, isNull);
      expect(next.status, MarkerAnchorStatus.stale);
    });

    test('words added before the mark in its paragraph: the stored place '
        'follows the text, next to the original', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final lines = [..._book]..[2] = 'פתיחה חדשה $_l2';
      final next = _relocate([mark], lines)!.single;
      expect(next.sectionIndex, 2);
      expect(_shown(next, lines), 'כי טוב');
      expect(next.start, 'פתיחה חדשה '.length + _l2.indexOf('כי טוב'));
      expect(next.originalRange.start.grapheme, mark.start);
      expect(next.status, MarkerAnchorStatus.active);
      // בבדיקה הבאה, באותו טקסט, אין מה לשנות.
      expect(_relocate([next], lines), isNull);
    });

    test('a shared long opening in place, with the own paragraph next to it: '
        'not guessed', () {
      const own = 'אמר רבי יוחנן משום רבי שמעון בן יוחי הלכה כמותו בכל מקום';
      const other =
          'אמר רבי יוחנן משום רבי שמעון בן יוחי אין עושין מלאכה בערב פסח';
      final lines = [..._filler(5), own, ..._filler(6, 'סוף')];
      final mark = segmentFor(5, own, 'אמר רבי יוחנן');
      final now = [..._filler(5), other, own, ..._filler(6, 'סוף')];
      final next = _relocate([mark], now)!.single;
      expect(next.status, MarkerAnchorStatus.stale);
      expect(next.moved, isNull);
      expect(next.originalRange.toJson(), mark.range.toJson());
      expect(lines[5], own);
    });

    test('a small fix next to the mark, with a copy of its paragraph next '
        'to it: not guessed', () {
      const own = 'אמר רבי יוחנן משום רבי שמעון בן יוחי הלכה כמותו בכל מקום';
      const fixed = 'אמר רבי יוחנן משום רבי שמעון בן יוחי הלכתא כמותו בכל מקום';
      final mark = segmentFor(5, own, 'משום רבי');
      // הפסקה המקורית חוזרת בשורה הבאה, ובמקום תוקנה מילה בסוף ההקשר.
      final now = [..._filler(5), fixed, own, ..._filler(6, 'סוף')];
      final next = _relocate([mark], now)!.single;
      expect(next.status, MarkerAnchorStatus.stale);
      expect(next.moved, isNull);
    });

    test('only nikud fixed, with a copy of the paragraph next to it: the mark '
        'stays in place', () {
      const own = 'אמר רבי יוחנן משום רבי שמעון בן יוחי הלכה כמותו בכל מקום';
      final mark = _hashed(segmentFor(5, own, 'משום רבי'), own);
      for (final copies in [1, 2]) {
        final now = [
          ..._filler(5),
          own.replaceFirst('הלכה', 'הֲלָכָה'),
          for (var i = 0; i < copies; i++) own,
          ..._filler(6, 'סוף'),
        ];
        final next = (_relocate([mark], now) ?? [mark]).single;
        expect(next.status, MarkerAnchorStatus.active);
        expect(next.sectionIndex, 5);
      }
    });

    test('a similar line inserted above, and a word fixed next to the mark: '
        'not guessed', () {
      const own = 'אמר רבי יוחנן משום רבי שמעון בן יוחי הלכה כמותו בכל מקום';
      const other =
          'אמר רבי יוחנן משום רבי שמעון בן יוחי אין עושין מלאכה בערב פסח';
      final mark = _hashed(segmentFor(5, own, 'אמר רבי יוחנן'), own);
      final now = [
        ..._filler(5),
        other,
        own.replaceFirst('הלכה', 'הלכתא'),
        ..._filler(6, 'סוף'),
      ];
      final next = _relocate([mark], now)!.single;
      expect(next.status, MarkerAnchorStatus.stale);
      expect(next.moved, isNull);
    });

    test('found in place: nothing changes', () {
      expect(_relocate([segmentFor(2, _l2, 'כי טוב')], _book), isNull);
    });

    test('a stale mark found in place becomes active, without a move', () {
      final mark = segmentFor(
        2,
        _l2,
        'כי טוב',
      ).copyWith(status: MarkerAnchorStatus.stale);
      final next = _relocate([mark], _book)!.single;
      expect(next.status, MarkerAnchorStatus.active);
      expect(next.moved, isNull);
    });

    test('not found anywhere: stale, and the anchor is kept', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final lines = [..._book]..removeAt(2);
      final next = _relocate([mark], lines)!.single;
      expect(next.status, MarkerAnchorStatus.stale);
      expect(next.moved, isNull);
      expect(next.originalRange.toJson(), mark.range.toJson());
    });

    test('a mark over two paragraphs moves whole, in the same layout', () {
      final marks = [
        segmentFor(2, _l2, 'כי טוב'),
        segmentFor(3, _l3, 'ויבדל אלהים'),
      ];
      final lines = [..._filler(2, 'פתיחה'), ..._book];
      final next = _relocate(marks, lines)!;
      expect([for (final s in next) s.sectionIndex], [4, 5]);
      expect([for (final s in next) s.originalSection], [2, 3]);
      expect(_shown(next[1], lines), 'ויבדל אלהים');
    });

    test('a mark over two paragraphs that were pulled apart does not move', () {
      final marks = [
        segmentFor(2, _l2, 'כי טוב'),
        segmentFor(3, _l3, 'ויבדל אלהים'),
      ];
      final lines = [..._book]..insert(3, 'שורה חדשה בין הפסקאות');
      final next = _relocate(marks, lines)!;
      expect(next.every((s) => s.moved == null), isTrue);
      // חלק מהסימון היה נראה כסימון שלם.
      expect(
        next.map((s) => s.status),
        everyElement(MarkerAnchorStatus.stale),
      );
      expect([for (final s in next) s.sectionIndex], [2, 3]);
    });

    test(
      'a doubt of the book-wide check is not undone by an equal paragraph',
      () {
        const text = 'דברי תורה';
        final confirmed = _relocate(
          [
            _hashed(segmentFor(0, text, text), text),
          ],
          [text],
        )!.single;
        final doubtful = _relocate([confirmed], [text, text])!.single;
        expect(doubtful.status, MarkerAnchorStatus.stale);
        expect(locateMarkerSegment(doubtful, text).found, isFalse);
        expect(
          markerTextMissing(highlightFor('a', [doubtful]), [text, text]),
          isTrue,
        );
        // רק בדיקה חדשה מול הספר מחזירה אותו.
        final back = _relocate([doubtful], [text])!.single;
        expect(locateMarkerSegment(back, text).found, isTrue);
      },
    );

    test('an anchor that does not describe its paragraph is not trusted', () {
      const text = 'אב';
      final good = _hashed(segmentFor(0, text, text), text);
      final bad = MarkerSegment(
        sectionIndex: 0,
        range: PluginTextRangeAnchor.fromJson({
          ...good.range.toJson(),
          'exactText': 'גד',
        }),
      );
      expect(
        (_relocate([bad], [text]) ?? [bad]).single.status,
        isNot(MarkerAnchorStatus.active),
      );
    });

    test('a group with a lost fragment is lost as a whole', () {
      List<MarkerSegment> group() => [
        _hashed(segmentFor(0, 'ראשית', 'ראשית'), 'ראשית'),
        _hashed(segmentFor(1, 'סיום', 'סיום'), 'סיום'),
      ];
      final withEvidence = _relocate(group(), ['ראשית', 'סיום'])!;
      expect(withEvidence.first.evidence, isNotNull);
      for (final marks in [group(), withEvidence]) {
        final lost = _relocate(marks, ['ראשית', 'אחר'])!;
        expect(
          lost.map((s) => s.status),
          everyElement(isNot(MarkerAnchorStatus.active)),
        );
        // בקרה: הקבוצה כולה זזה יחד.
        final moved = _relocate(marks, ['פתיחה', 'ראשית', 'סיום']);
        expect(
          (moved ?? marks).map((s) => s.status).toSet(),
          hasLength(1),
          reason: 'אף פעם לא חלק ממנה',
        );
      }
    });

    test('a moved mark that moves again keeps its original anchor', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final once = _relocate([mark], ['חדשה', ..._book])!.single;
      final twice = _relocate([once], ['חדשה', 'עוד אחת', ..._book])!.single;
      expect(twice.sectionIndex, 4);
      expect(twice.originalSection, 2);
      expect(twice.originalRange.toJson(), mark.range.toJson());
      // חזרה לטקסט המקורי: המיקום שזז נמחק.
      final back = _relocate([twice], _book)!.single;
      expect(back.moved, isNull);
      expect(back.sectionIndex, 2);
    });

    test('the book text is split and stripped like the reader does', () {
      final mark = segmentFor(2, _l2, 'כי טוב');
      final content = [
        '<h1>כותרת</h1>',
        ..._book.map((line) => line == _l2 ? '<b>$line</b>' : line),
      ].join('\n');
      final result = relocateMarkerBook([
        (id: 'a', version: 3, segments: [mark.toJson()]),
      ], content);
      expect(result.single.id, 'a');
      expect(result.single.version, 3);
      expect(result.single.segments.single.sectionIndex, 3);
    });
  });

  group('full context in the locator', () {
    const before = 'פתיחה ארוכה של המשפט הזה ממש';
    const line = '$before כי טוב וסוף המשפט נמשך עוד הלאה';
    final mark = segmentFor(0, line, 'כי טוב');

    test('the default is unchanged, full context needs every letter', () {
      const changed =
          'פתיחה ארוכה של המשפט הזא ממש כי טוב וסוף המשפט נמשך עוד הלאה';
      expect(locateMarkerSegment(mark, changed).found, isTrue);
      expect(
        locateMarkerSegment(mark, changed, fullContext: true).status,
        AnchorMatchStatus.uncertain,
      );
    });

    test('context cut where the new paragraph ends is fine', () {
      expect(
        locateMarkerSegment(mark, '$before כי טוב', fullContext: true).found,
        isTrue,
      );
      expect(
        locateMarkerSegment(
          mark,
          'כי טוב וסוף המשפט נמשך עוד הלאה',
          fullContext: true,
        ).found,
        isTrue,
      );
    });

    test('too little context left after the cut is not enough', () {
      expect(
        locateMarkerSegment(mark, 'ממש כי טוב', fullContext: true).found,
        isFalse,
      );
    });
  });

  group('the stored segment', () {
    final moved = MarkerSegment(
      sectionIndex: 2,
      range: anchorFor(_l2, 'כי טוב'),
      moved: (sectionIndex: 3, range: anchorFor(_l2, 'כי טוב')),
      html: '<b>כי טוב</b>',
    );

    test('JSON keeps the moved location beside the original', () {
      final json =
          jsonDecode(jsonEncode(moved.toJson())) as Map<String, dynamic>;
      expect(json['section'], 2);
      expect(json['moved']['section'], 3);
      final back = MarkerSegment.fromJson(json);
      expect(back, moved);
      expect(back.sectionIndex, 3);
    });

    test('a segment written before the moved location reads as not moved', () {
      final json = moved.toJson()..remove('moved');
      final back = MarkerSegment.fromJson(json);
      expect(back.moved, isNull);
      expect(back.sectionIndex, 2);
    });

    test('a damaged moved location falls back to the original', () {
      final json = moved.toJson()..['moved'] = {'section': 'x'};
      expect(MarkerSegment.fromJson(json).sectionIndex, 2);
    });

    test(
      'a new anchor is made in the current place and becomes the original',
      () {
        final edited = moved.copyWith(range: anchorFor(_l2, 'טוב'));
        expect(edited.moved, isNull);
        expect(edited.originalSection, 3);
        expect(moved.copyWith(html: 'x').moved, moved.moved);
        expect(moved.rebased().originalSection, 3);
      },
    );

    test(
      'a backup keeps the moved location, and an old one still loads',
      () async {
        final store = openTestMarkerStore();
        addTearDown(store.db.close);
        final mark = highlightFor('a', [moved]);
        final transfer = MarkerTransfer(repository: store.repository);
        final parsed = parseMarkerBackup(
          jsonDecode(
            utf8.decode(
              await transfer.encodeBackup(
                palette: MarkerSettings.instance.palette,
                only: [mark],
              ),
            ),
          ),
        );
        expect(parsed.highlights.single.segments.single, moved);
        final old = mark.toJson();
        (old['segments'] as List).cast<Map<String, dynamic>>().single.remove(
          'moved',
        );
        final oldParsed = parseMarkerBackup({
          'format': MarkerTransfer.format,
          'schemaVersion': MarkerTransfer.schemaVersion,
          'highlights': [old],
        });
        expect(oldParsed.highlights.single.segments.single.sectionIndex, 2);
      },
    );
  });

  group('checking the marks of changed books', () {
    late Directory hiveDir;
    late ({
      MarkerDatabase db,
      MarkerRepository repository,
      MarkerChanges changes,
    })
    store;
    late Map<String, String> texts;
    late List<MarkerChange> changes;

    late String pendingPath;
    late MarkerPendingChecks pending;

    Future<MarkerBookIndex?> catalogOf() async => MarkerBookIndex([
      TextBook(title: 'בראשית', id: 1),
      TextBook(title: 'שמות', id: 2),
    ]);

    MarkerLibraryCheck check({
      RenderSettings? render = const RenderSettings(formatParentheses: false),
      bool catalog = true,
    }) => MarkerLibraryCheck(
      repository: store.repository,
      catalog: catalog ? catalogOf : () async => null,
      readText: (book) async => texts[book.title] ?? '',
      renderSettings: (_) async => render,
    );

    setUp(() async {
      hiveDir = await Directory.systemTemp.createTemp('marker_relocate_');
      pendingPath = '${hiveDir.path}/pending.json';
      pending = MarkerPendingChecks(path: () async => pendingPath);
      Hive.init(hiveDir.path);
      await Hive.openBox<dynamic>(HiveCache.keyName);
      await Settings.init(cacheProvider: HiveCache());
      MarkerSettings.instance.reload();
      store = openTestMarkerStore();
      MarkerLibraryCheck.pendingStore = pending;
      changes = [];
      store.changes.stream.listen(changes.add);
      texts = {
        'בראשית': ['שורה חדשה', ..._book].join('\n'),
        'שמות': ['שורה חדשה', ..._book].join('\n'),
      };
      await store.repository.importHighlights([
        highlightFor('a', [segmentFor(2, _l2, 'כי טוב')]),
        highlightFor(
          'b',
          [segmentFor(2, _l2, 'כי טוב')],
          book: 'שמות',
          uid: 'id:2',
        ),
      ]);
      changes.clear();
    });

    tearDown(() async {
      await MarkerLibraryCheck.settled;
      store.db.close();
      await Hive.close();
      await hiveDir.delete(recursive: true);
    });

    Future<MarkerHighlight> stored(String id) async =>
        (await store.repository.get(id))!;

    test('after a library update only the changed books are checked', () async {
      MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
      expect(MarkerLibraryCheck.hasPending, isTrue);
      await MarkerLibraryCheck.runPending(check: check());
      expect(MarkerLibraryCheck.hasPending, isFalse);
      expect((await stored('a')).segments.single.sectionIndex, 3);
      expect((await stored('b')).segments.single.sectionIndex, 2);
      expect(changes, hasLength(1));
      expect(changes.single.savedIds, {'a'});
    });

    test('a full download checks every book that has marks', () async {
      MarkerLibraryCheck.recordLibraryUpdate(const {}, all: true);
      await MarkerLibraryCheck.runPending(check: check());
      expect((await stored('a')).segments.single.sectionIndex, 3);
      expect((await stored('b')).segments.single.sectionIndex, 3);
      expect(changes, hasLength(1));
      expect(changes.single.savedIds, {'a', 'b'});
    });

    test('nothing pending: nothing is read', () async {
      var read = 0;
      await MarkerLibraryCheck.runPending(
        check: MarkerLibraryCheck(
          repository: store.repository,
          catalog: () async => null,
          readText: (_) async => '${read++}',
        ),
      );
      expect(read, 0);
      expect(changes, isEmpty);
    });

    test('unchanged text: nothing is written and nobody is told', () async {
      texts = {'בראשית': _book.join('\n'), 'שמות': _book.join('\n')};
      final before = await store.repository.all();
      final saved = await check(render: null).verify((_, _) => true);
      expect(saved, isEmpty);
      expect(changes, isEmpty);
      expect(await store.repository.all(), before);
    });

    test('a mark that is gone becomes stale, and nothing is deleted', () async {
      texts['בראשית'] = _filler(10).join('\n');
      await check().verify((marked, _) => marked.title == 'בראשית');
      final mark = await stored('a');
      expect(mark.status, MarkerAnchorStatus.stale);
      expect(mark.segments.single.moved, isNull);
      expect(await store.repository.countAll(), 2);
    });

    test('an unreadable book is skipped, not marked stale', () async {
      texts['בראשית'] = '';
      await check().verify((_, _) => true);
      expect((await stored('a')).status, MarkerAnchorStatus.active);
    });

    test(
      'a mark edited meanwhile is skipped; one notification for the rest',
      () async {
        final a = await stored('a');
        final b = await stored('b');
        MarkerRelocated moveDown(MarkerHighlight mark) => (
          id: mark.id,
          version: mark.version,
          segments: [
            MarkerSegment(
              sectionIndex: 2,
              range: mark.segments.single.originalRange,
              moved: (sectionIndex: 3, range: anchorFor(_l2, 'כי טוב')),
            ),
          ],
        );
        await store.repository.setFavorite(['a'], true);
        changes.clear();
        final saved = await store.repository.saveRelocated([
          moveDown(a),
          moveDown(b),
        ]);
        expect([for (final mark in saved) mark.id], ['b']);
        expect((await stored('a')).segments.single.moved, isNull);
        expect((await stored('b')).version, b.version);
        expect(changes, hasLength(1));
      },
    );

    test('the database finds a moved mark by its new paragraph', () async {
      await check().verify((_, _) => true);
      final db = (await store.db.existingDatabase)!;
      final found = store.db.loadBook(
        db,
        bookTitle: 'בראשית',
        bookUid: 'id:1',
        span: (first: 3, last: 3),
      );
      expect([for (final mark in found) mark.id], ['a']);
    });

    test('painting uses the moved location', () async {
      final cache = MarkerBookCache(
        repository: store.repository,
        changes: store.changes,
      );
      addTearDown(cache.dispose);
      await cache.ensureLoaded('בראשית', 'id:1');
      List<String> painted(int section, String text) => [
        for (final piece in cache.paint(
          bookTitle: 'בראשית',
          bookUid: 'id:1',
          sectionIndex: section,
          brightness: Brightness.light,
          sourceText: () => text,
        ))
          piece.highlightId,
      ];
      expect(painted(3, _l2), isEmpty);
      await check().verify((_, _) => true);
      await pumpEventQueue();
      expect(painted(3, _l2), ['a']);
      expect(painted(2, _l1), isEmpty);
    });

    test('a legacy import is checked against the book text', () async {
      final legacy = highlightFor('legacy', [
        MarkerSegment(
          sectionIndex: 2,
          range: anchorFor(_l2, 'יהי אור'),
          status: MarkerAnchorStatus.stale,
          legacyId: 'legacy',
        ),
      ]);
      final transfer = MarkerTransfer(
        repository: store.repository,
        check: check(),
      );
      await transfer.apply(MarkerImportPreview(highlights: [legacy]));
      await MarkerLibraryCheck.settled;
      final mark = await stored('legacy');
      expect(mark.status, MarkerAnchorStatus.active);
      expect(mark.segments.single.sectionIndex, 3);
      // רק ספרי הסימונים שיובאו נבדקים.
      expect((await stored('b')).segments.single.sectionIndex, 2);
    });

    test('list formatting is stored once, without moving the anchor', () async {
      texts = {'בראשית': _book.join('\n'), 'שמות': _book.join('\n')};
      final saved = await check().verify((marked, _) => marked.uid == 'id:1');
      expect([for (final mark in saved) mark.id], ['a']);
      final mark = await stored('a');
      expect(mark.segments.single.html, 'כי טוב');
      expect(
        mark.segments.single.start,
        anchorFor(_l2, 'כי טוב').start.grapheme,
      );
      expect(mark.segments.single.moved, isNull);
      expect(mark.version, 1);
      expect(changes, hasLength(1));
      // בפעם השנייה אין מה לחשב.
      expect(
        await check().verify((marked, _) => marked.uid == 'id:1'),
        isEmpty,
      );
      expect(changes, hasLength(1));
    });

    test('list formatting maps a replaced holy name exactly', () async {
      const line = 'ויאמר יהוה יהוה אל משה';
      texts['בראשית'] = [line, ..._book.skip(1)].join('\n');
      await store.repository.importHighlights([
        highlightFor('holy', [segmentFor(0, line, 'ויאמר יהוה')]),
      ]);
      await check(
        render: const RenderSettings(
          replaceHolyNames: true,
          holyNameStyle: HolyNameStyle.hehApostrophe,
          formatParentheses: false,
        ),
      ).verify((marked, _) => marked.uid == 'id:1');
      expect((await stored('holy')).segments.single.html, "ויאמר ה'");
    });

    test(
      'a pending check survives a restart, and is cleared when done',
      () async {
        MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
        await MarkerLibraryCheck.persisted;
        expect((await pending.read()).keys, {'id:1'});
        // הפעלה חדשה: הזיכרון ריק, והקובץ נשאר.
        final restarted = MarkerPendingChecks(path: () async => pendingPath);
        MarkerLibraryCheck.pendingStore = restarted;
        expect(MarkerLibraryCheck.hasPending, isFalse);
        await MarkerLibraryCheck.runPending(check: check());
        expect((await stored('a')).segments.single.sectionIndex, 3);
        expect((await stored('b')).segments.single.sectionIndex, 2);
        await MarkerLibraryCheck.persisted;
        expect((await restarted.read()).keys, isEmpty);
        expect(File(pendingPath).existsSync(), isFalse);
      },
    );

    test('a check that could not run stays pending', () async {
      MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
      await MarkerLibraryCheck.runPending(check: check(catalog: false));
      expect(MarkerLibraryCheck.hasPending, isTrue);
      expect((await stored('a')).segments.single.sectionIndex, 2);
      await MarkerLibraryCheck.persisted;
      expect((await pending.read()).keys, {'id:1'});
      await MarkerLibraryCheck.runPending(check: check());
      expect(MarkerLibraryCheck.hasPending, isFalse);
      expect((await stored('a')).segments.single.sectionIndex, 3);
    });

    test('the first library load does not read the pending file', () async {
      var reads = 0;
      MarkerLibraryCheck.pendingStore = MarkerPendingChecks(
        path: () async {
          reads++;
          return pendingPath;
        },
      );
      addTearDown(MarkerDatabase.instance.clearWhenOpened);
      MarkerLibraryCheck.afterLibraryReload(firstLoad: true);
      await pumpEventQueue();
      expect(reads, 0);
    });

    test('a check saved by an earlier run is not overwritten', () async {
      await pending.write((keys: {'id:2'}, all: false));
      final restarted = MarkerPendingChecks(path: () async => pendingPath);
      MarkerLibraryCheck.pendingStore = restarted;
      MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
      await MarkerLibraryCheck.persisted;
      expect((await restarted.read()).keys, {'id:1', 'id:2'});
      await MarkerLibraryCheck.runPending(check: check());
      expect((await stored('a')).segments.single.sectionIndex, 3);
      expect((await stored('b')).segments.single.sectionIndex, 3);
    });

    test('books being checked stay in the file until the check ends', () async {
      final reading = Completer<void>();
      final release = Completer<void>();
      MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
      final run = MarkerLibraryCheck.runPending(
        check: MarkerLibraryCheck(
          repository: store.repository,
          catalog: catalogOf,
          readText: (book) async {
            if (!reading.isCompleted) reading.complete();
            await release.future;
            return texts[book.title] ?? '';
          },
          renderSettings: (_) async => null,
        ),
      );
      await reading.future;
      MarkerLibraryCheck.recordLibraryUpdate({'id:2'}, all: false);
      await MarkerLibraryCheck.persisted;
      expect((await pending.read()).keys, {'id:1', 'id:2'});
      release.complete();
      await run;
    });

    test('a mark edited during the check is checked again', () async {
      var reads = 0;
      MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
      await MarkerLibraryCheck.runPending(
        check: MarkerLibraryCheck(
          repository: store.repository,
          catalog: catalogOf,
          readText: (book) async {
            // עריכה בזמן שהבדיקה קוראת את הספר.
            if (reads++ == 0) await store.repository.setFavorite(['a'], true);
            return texts[book.title] ?? '';
          },
          renderSettings: (_) async => null,
        ),
      );
      expect(reads, 2);
      final mark = await stored('a');
      expect(mark.favorite, isTrue);
      expect(mark.segments.single.sectionIndex, 3);
      expect(MarkerLibraryCheck.hasPending, isFalse);
    });

    test('a mark without list formatting gets it in the background', () async {
      // כמו אחרי שינוי גבולות: הסימון בטקסט הנוכחי, בלי html.
      texts['בראשית'] = _book.join('\n');
      final mark = await stored('a');
      expect(mark.segments.single.html, isNull);
      await check().afterImport([mark]);
      expect((await stored('a')).segments.single.html, 'כי טוב');
      expect((await stored('a')).segments.single.sectionIndex, 2);
    });

    test('a book that could not be read is checked next time', () async {
      texts['בראשית'] = '';
      MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
      await MarkerLibraryCheck.runPending(check: check());
      expect(MarkerLibraryCheck.hasPending, isTrue);
      await MarkerLibraryCheck.persisted;
      expect((await pending.read()).keys, {'id:1'});
      texts['בראשית'] = ['שורה חדשה', ..._book].join('\n');
      await MarkerLibraryCheck.runPending(check: check());
      expect((await stored('a')).segments.single.sectionIndex, 3);
      expect(MarkerLibraryCheck.hasPending, isFalse);
    });

    test(
      'a relocation is not undone by a view that still shows the old text',
      () async {
        // מטמון שלא שמע על השינוי, כמו תצוגה שנפתחה לפני הבדיקה.
        final stale = MarkerBookCache(
          repository: store.repository,
          changes: MarkerChanges(),
        );
        addTearDown(stale.dispose);
        await stale.ensureLoaded('בראשית', 'id:1');
        await check(render: null).verify((marked, _) => marked.uid == 'id:1');
        expect((await stored('a')).segments.single.sectionIndex, 3);
        for (var i = 0; i < 2; i++) {
          stale.paint(
            bookTitle: 'בראשית',
            bookUid: 'id:1',
            sectionIndex: 2,
            brightness: Brightness.light,
            sourceText: () => _l2,
          );
          showSection(
            stale,
            bookTitle: 'בראשית',
            bookUid: 'id:1',
            sectionIndex: 2,
            sourceText: _l2,
          );
          await pumpEventQueue();
        }
        final kept = await stored('a');
        expect(kept.segments.single.sectionIndex, 3);
        expect(kept.segments.single.moved, isNotNull);
        // בדיקה נוספת משלימה את העיצוב, ואינה מחזירה את הסימון למקומו הישן.
        await check().verify((marked, _) => marked.uid == 'id:1');
        final formatted = await stored('a');
        expect(formatted.segments.single.sectionIndex, 3);
        expect(formatted.segments.single.html, 'כי טוב');
      },
    );

    group('until the check after a library update ends', () {
      late MarkerBookCache cache;
      late int notified;

      Future<void> open({int section = 2}) async {
        cache = MarkerBookCache(
          repository: store.repository,
          changes: store.changes,
        );
        addTearDown(cache.dispose);
        await cache.ensureLoaded('בראשית', 'id:1');
        notified = 0;
        void count() => notified++;
        final listened = cache.sectionListenable(
          bookTitle: 'בראשית',
          bookUid: 'id:1',
          sectionIndex: section,
        )..addListener(count);
        addTearDown(() => listened.removeListener(count));
      }

      List<String> painted(int section, String? text) => [
        for (final piece in cache.paint(
          bookTitle: 'בראשית',
          bookUid: 'id:1',
          sectionIndex: section,
          brightness: Brightness.light,
          sourceText: text == null ? null : () => text,
        ))
          piece.highlightId,
      ];

      /// פסקה שבאה במקום המסומנת, והמילים וההקשר הקרוב זהים בה.
      const similar = 'פתיחה אחרת לגמרי וירא אלהים את האור כי טוב';

      setUp(() async {
        await store.repository.restoreBackup([
          highlightFor('a', [_hashed(segmentFor(2, _l2, 'כי טוב'), _l2)]),
          highlightFor('c', [_hashed(segmentFor(3, _l3, 'ולחשך'), _l3)]),
        ], keepNewerLocal: false);
        changes.clear();
      });

      test('nothing saved before it is painted', () async {
        await open();
        expect(painted(2, similar), ['a']);
        MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
        expect(notified, 0);
        expect(painted(2, similar), isEmpty);
        // גם פסקה זהה יכולה להיות עותק שבא במקום המקור.
        expect(painted(2, _l2), isEmpty);
        // בלי טקסט אין מה להשוות.
        expect(painted(2, null), isEmpty);
        expect(changes, isEmpty);
      });

      test('a copy that took the place of the original stays clean', () async {
        // המקור עבר עם שכניו לסוף הספר, ועותק שלו עומד במקומו.
        const mark = 'c';
        texts['בראשית'] = _book.join('\n');
        await check(render: null).verify((marked, _) => marked.uid == 'id:1');
        texts['בראשית'] = [
          'פתיחה',
          'עוד פתיחה',
          'ועוד אחת',
          _l3,
          ..._book,
        ].join('\n');
        await open(section: 3);
        MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
        expect(painted(3, _l3), isEmpty);
        await MarkerLibraryCheck.runPending(check: check(render: null));
        await pumpEventQueue();
        expect(painted(3, _l3), isEmpty);
        expect(painted(7, _l3), [mark]);
      });

      test('a mark made meanwhile is painted on its own paragraph', () async {
        await open();
        MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
        await store.repository.importHighlights([
          highlightFor(
            'new',
            [_hashed(segmentFor(2, _l2, 'כי טוב'), _l2)],
            createdAt: DateTime.now().toUtc(),
          ),
        ]);
        await pumpEventQueue();
        expect(painted(2, _l2), ['new']);
        expect(painted(2, similar), isEmpty);
      });

      test('the end of the check tells each paragraph once', () async {
        texts['בראשית'] = [..._book.take(2), similar, ..._book.skip(3)].join(
          '\n',
        );
        await open();
        MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
        expect(painted(2, similar), isEmpty);
        await MarkerLibraryCheck.runPending(check: check(render: null));
        await pumpEventQueue();
        expect(notified, 1);
        expect(painted(2, similar), ['a']);
      });

      test('a reload while waiting does not lose a held paragraph', () async {
        texts['בראשית'] = [..._book.take(2), similar, ..._book.skip(3)].join(
          '\n',
        );
        await open();
        MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
        expect(painted(2, similar), isEmpty);
        await store.repository.importHighlights([
          highlightFor('z', [segmentFor(1, _l1, 'תהום')], book: 'אחר'),
        ]);
        await pumpEventQueue();
        notified = 0;
        await MarkerLibraryCheck.runPending(check: check(render: null));
        await pumpEventQueue();
        expect(notified, 1);
        expect(painted(2, similar), ['a']);
      });

      test('a paragraph that was not asked for is not told', () async {
        texts['בראשית'] = _book.join('\n');
        await open(section: 3);
        MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
        expect(painted(2, _l2), isEmpty);
        await MarkerLibraryCheck.runPending(check: check(render: null));
        await pumpEventQueue();
        expect(notified, 0);
        expect(painted(3, _l3), ['c']);
      });

      test('a check that failed leaves the book waiting', () async {
        await open();
        MarkerLibraryCheck.recordLibraryUpdate(const [], all: true);
        await MarkerLibraryCheck.runPending(check: check(catalog: false));
        expect(painted(2, similar), isEmpty);
        texts['בראשית'] = '';
        await MarkerLibraryCheck.runPending(check: check());
        expect(painted(2, similar), isEmpty);
        expect(notified, 0);
        texts['בראשית'] = _book.join('\n');
        await MarkerLibraryCheck.runPending(check: check());
        await pumpEventQueue();
        expect(painted(2, similar), ['a']);
      });

      test('a check left from an earlier run counts from the start', () async {
        await pending.write((keys: {'id:1'}, all: false));
        MarkerLibraryCheck.pendingStore = MarkerPendingChecks(
          path: () async => pendingPath,
        );
        await open();
        expect(painted(2, similar), isEmpty);
        expect(painted(2, _l2), isEmpty);
      });

      test('other books and PDF books are painted as usual', () async {
        MarkerLibraryCheck.recordLibraryUpdate({'id:2'}, all: false);
        await open();
        expect(painted(2, similar), ['a']);
        expect(MarkerLibraryCheck.isWaiting('id:2'), isTrue);
        // מהדורה חלופית חולקת את המזהה עם הספר.
        expect(MarkerLibraryCheck.isWaiting('id:2|version:אחרת'), isTrue);
        expect(MarkerLibraryCheck.isWaiting('id:1'), isFalse);
        final pdf = MarkerHighlight.fromJson({
          ...(await stored('a')).toJson(),
          'id': 'pdf',
          'pdf': true,
        });
        await store.repository.importHighlights([pdf]);
        MarkerLibraryCheck.recordLibraryUpdate(const [], all: true);
        await cache.ensureLoaded('בראשית', 'id:1', pdf: true);
        expect(
          cache.paint(
            bookTitle: 'בראשית',
            bookUid: 'id:1',
            sectionIndex: 2,
            brightness: Brightness.light,
            pdf: true,
            sourceText: () => similar,
          ),
          hasLength(1),
        );
      });

      test(
        'a mark edited during its own check does not hold the book',
        () async {
          await open();
          final edited = MarkerLibraryCheck(
            repository: store.repository,
            catalog: catalogOf,
            readText: (book) async {
              await store.repository.setFavorite(['a'], true);
              return texts[book.title]!;
            },
            renderSettings: (_) async => null,
          );
          await edited.afterImport([await stored('a')]);
          expect(MarkerLibraryCheck.hasPending, isTrue);
          expect(MarkerLibraryCheck.isWaiting('id:1'), isFalse);
          expect(painted(2, similar), ['a']);
          // עדכון שבא אחר כך כן מכניס אותו להמתנה.
          MarkerLibraryCheck.recordLibraryUpdate({'id:1'}, all: false);
          expect(painted(2, similar), isEmpty);
        },
      );
    });

    test('a mark in doubt is not painted, even on the same paragraph', () {
      final mark = _hashed(segmentFor(2, _l2, 'כי טוב'), _l2);
      // הבדיקה ראתה את כל הספר והסתפקה: פסקה זהה יכולה להיות העותק.
      for (final status in [
        MarkerAnchorStatus.stale,
        MarkerAnchorStatus.failed,
      ]) {
        final doubtful = mark.copyWith(status: status);
        expect(locateMarkerSegment(doubtful, _l2).found, isFalse);
        expect(
          locateMarkerSegment(doubtful, _l2, unchangedOnly: true).found,
          isFalse,
        );
      }
      // סימון שנעשה כשהבדיקה עוד מחכה: רק הפסקה הזהה מאשרת אותו.
      expect(locateMarkerSegment(mark, _l2, unchangedOnly: true).found, isTrue);
      expect(
        locateMarkerSegment(mark, '$_l2 ועוד', unchangedOnly: true).found,
        isFalse,
      );
      // עוגן בלי חתימת הפסקה אינו יכול להעיד שזו היא.
      final plain = segmentFor(2, _l2, 'כי טוב');
      expect(
        locateMarkerSegment(plain, _l2, unchangedOnly: true).found,
        isFalse,
      );
    });
  });
}

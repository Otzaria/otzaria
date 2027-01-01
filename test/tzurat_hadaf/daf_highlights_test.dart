import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show StateStreamable;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_highlights.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/search/models/search_engine_types.dart'
    show HighlightPattern;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/search_engine_test_init.dart';
import '../test_helpers/stub_personal_notes_bloc.dart';
import 'talmud_daf_test_support.dart';

const _book = 'ברכות';
const _rashi = 'רש"י על ברכות';
const _gemara4 = 'מאימתי קורין את שמע בערבין משעה שהכהנים';

Map<String, Object?> _line(String cls, List<Object?> runs, {int top = 20}) => {
  'c': ['line', cls],
  'r': 30,
  't': top,
  'w': 40,
  'h': 2,
  'fs': 2,
  'dw': 40,
  'df': 1.0,
  'runs': runs,
};

/// עמוד: שורת גמרא 4 (שתי שורות בעמוד) ושורת רש"י 7 עליה.
Map<String, Object?> _pageJson() => {
  'v': 1,
  'tract': _book,
  'page': '2a',
  'w': 1000,
  'h': 1500,
  'boldEm': 1.0,
  'leadEm': 1.0,
  'srcs': [
    {'ref': 'ברכות ב.', 'title': _book, 'lineIndex': 4},
    {'ref': 'רש"י ברכות ב.', 'title': _rashi, 'lineIndex': 7},
  ],
  'els': [
    _line('g', [
      [
        'מאימתי קורין את שמע',
        <String>[],
        [0, 0],
      ],
    ]),
    _line('g', [
      [
        'בערבין משעה שהכהנים',
        <String>[],
        [0, 4],
      ],
    ], top: 24),
    _line('r', [
      [
        'מאימתי קורין פירוש',
        <String>[],
        [1, 0],
      ],
    ], top: 40),
  ],
};

DafPage _page() => DafPage.fromJson(_pageJson());

TextBookLoaded _state({
  String searchText = '',
  int? highlightedLine,
  int? permanentHighlightLine,
  String highlightText = '',
  TextHighlightRange? highlightRange,
  Map<String, Map<String, bool>> searchOptions = const {},
  List<String>? content,
}) {
  final lines = content ?? (List.filled(8, '')..[4] = _gemara4);
  return TextBookLoaded(
    book: TextBook(title: _book),
    content: lines,
    showLeftPane: false,
    availableCommentators: const [],
    commentatorGroups: const [],
    linksByLine: const {},
    fontSize: 20,
    showSplitView: false,
    activeCommentators: const [],
    links: const [],
    tableOfContents: const [],
    isTanach: false,
    visibleIndices: const [0],
    searchText: searchText,
    searchOptions: searchOptions,
    highlightedLine: highlightedLine,
    permanentHighlightLine: permanentHighlightLine,
    highlightText: highlightText,
    highlightRange: highlightRange,
  );
}

final _palette = DafHighlightPalette.of(const ColorScheme.light());

List<DafDecoration> _decorate(DafHighlightSpec spec) =>
    buildDafDecorations(DafTextIndex(_page()), spec);

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  final noEngine = engineReady ? false : searchEngineSkipReason;

  group('מילות החוזה', () {
    test('br, p, div, li ו-h1–h6 מפרידים מילים; תג אחר וישות אינם', () {
      final words = DafLineWords.of(
        'א<br>ב<p>ג</p>ד<div>ה<LI>ו<h3>ז</h3>ח<td>ט</td>י<b>כ</b>ל&amp;מ&nbsp;נ',
      );
      expect(words.words, ['א', 'ב', 'ג', 'ד', 'ה', 'ו', 'ז', 'חטיכל&מ', 'נ']);
      final raw = words.raw;
      expect(words.spanOfRaw(raw.indexOf('ז'), raw.indexOf('נ') + 1), (6, 9));
      expect(
        words.spanOfRaw(raw.indexOf('<br>'), raw.indexOf('<br>') + 4),
        isNull,
      );
      expect(dafWordSpanForGraphemes('<b>א</b> ב&nbsp;ג', 2, 3), (1, 2));
    });
  });

  group('קישוטי עמוד', () {
    test('חיפוש בטקסט הראשי בלבד, גם על פני שתי שורות', () {
      final state = _state(searchText: 'שמע בערבין');
      final spec = dafHighlightSpecFor(
        state: state,
        searchHitsAt: _hits(state),
        palette: _palette,
        pageLines: const [4],
      );
      final hits = _decorate(spec);
      expect(hits.map((d) => d.range), [
        const DafTextRange(0, 16, 19),
        const DafTextRange(1, 0, 6),
      ]);
      expect(hits.map((d) => d.color).toSet(), {_palette.searchHit});
    }, skip: noEngine);

    test('רק ההתאמה שנבחרה בגוון "נוכחי", האחרות כמו בקורא', () {
      final state = _state(searchText: 'מאימתי', highlightedLine: 4).copyWith(
        alternativeWords: const {
          0: ['בערבין'],
        },
      );
      List<(DafTextRange, Color)> shown(int current) => [
        for (final d in _decorate(
          dafHighlightSpecFor(
            state: state,
            palette: _palette,
            pageLines: const [4],
            searchHitsAt: (line) => dafReaderSearchHits(
              state.content[line],
              dafReaderSearchSettings(state, line, current: current)!,
            ),
          ),
        ))
          (d.range, d.color),
      ];
      // רקע השורה המודגשת לכל השורה, ואחריו ההתאמות.
      expect(shown(-1), [
        (const DafTextRange(0, 0, 19), _palette.line),
        (const DafTextRange(1, 0, 19), _palette.line),
        (const DafTextRange(0, 0, 6), _palette.searchHit),
        (const DafTextRange(1, 0, 6), _palette.searchHit),
      ]);
      expect(shown(1).skip(2), [
        (const DafTextRange(0, 0, 6), _palette.searchHit),
        (const DafTextRange(1, 0, 6), _palette.searchCurrent),
      ]);
    }, skip: noEngine);

    test('מילה שתג מפצל היא הדגשה אחת', () {
      final content = List.filled(8, '')
        ..[4] = 'מאימתי קו<b>רין</b> את שמע בערבין משעה שהכהנים';
      final state = _state(searchText: 'קורין', content: content);
      expect(_hits(state)(4), hasLength(1));
      expect(
        _decorate(
          dafHighlightSpecFor(
            state: state,
            searchHitsAt: _hits(state),
            palette: _palette,
            pageLines: const [4],
          ),
        ).map((d) => d.range),
        [const DafTextRange(0, 7, 12)],
      );
    }, skip: noEngine);

    test('התאמות חלקיות באותה מילה מופרדות ונבחרות לפי ההיסט', () {
      const raw = 'בית <b>אבגאב</b>';
      final state = _state(searchText: 'אב', content: [raw]).copyWith(
        searchWholeWord: false,
      );
      final settings = dafReaderSearchSettings(state, 0)!;
      final hits = dafReaderSearchHits(raw, settings);
      expect(hits.map((hit) => (hit.trim.start, hit.trim.end)), [
        (0, 2),
        (3, 5),
      ]);
      final clean = cleanLineForSearch(raw);
      for (final (index, offset) in [
        clean.indexOf('אב'),
        clean.lastIndexOf('אב'),
      ].indexed) {
        expect(dafLandingFor(state, 0, offset / clean.length)?.match, index);
      }
    }, skip: noEngine);

    test('חיפוש חלקי מדגיש רק את האותיות גם בעמוד בלי כתובות', () {
      const text = 'בית אבגאב';
      final state = _state(searchText: 'אב', content: [text]).copyWith(
        searchWholeWord: false,
      );
      final page = DafPage.fromJson({
        ..._pageJson(),
        'srcs': [],
        'els': [
          _line('g', [
            [text, <String>[]],
          ]),
        ],
      });
      final index = DafTextIndex(page);
      final fallback = DafCoverageFallback(page, index, [
        DafCoveredRun(
          0,
          0,
          DafSourceCoverage.textHash(text),
          source: const DafCoveredSource(1, _book, 0, 0, 'test'),
        ),
      ], stored: (_, _) => text);
      final spec = dafHighlightSpecFor(
        state: state,
        palette: _palette,
        pageLines: const [0],
        searchHitsAt: _hits(state),
      );
      expect(
        buildDafDecorations(
          index,
          spec,
          fallback: fallback,
        ).map((d) => d.range),
        [const DafTextRange(0, 4, 6), const DafTextRange(0, 7, 9)],
      );
    }, skip: noEngine);

    test('סימון קבוע של שורה וטווח סימון לפי מילים', () {
      final whole = dafHighlightSpecFor(
        state: _state(permanentHighlightLine: 4),
        palette: _palette,
        pageLines: const [4],
      );
      expect(_decorate(whole).map((d) => (d.range, d.color)), [
        (const DafTextRange(0, 0, 19), _palette.mark),
        (const DafTextRange(1, 0, 19), _palette.mark),
      ]);
      final content = List.filled(8, '');
      content[4] = 'מאימתי קורין את שמע בערבין משעה שהכהנים';
      final ranged = dafHighlightSpecFor(
        state: _state(
          content: content,
          highlightText: 'קורין את',
          highlightRange: const TextHighlightRange(
            startLine: 4,
            endLine: 4,
            startOffset: 7,
            endOffset: 15,
          ),
        ),
        palette: _palette,
        pageLines: const [4],
      );
      expect(_decorate(ranged).map((d) => d.range), [
        const DafTextRange(0, 7, 15),
      ]);
    });

    test('טקסט קישור בלי טווח: highlightText כמו בקורא הרגיל', () {
      final state = _state(
        searchText: 'שמע',
        permanentHighlightLine: 4,
        highlightText: 'מאימתי',
      );
      final spec = dafHighlightSpecFor(
        state: state,
        searchHitsAt: _hits(state),
        palette: _palette,
        pageLines: const [4],
      );
      // בשורת היעד הקורא מחליף את החיפוש בטקסט הקישור.
      expect(_decorate(spec).map((d) => (d.range, d.color)), [
        (const DafTextRange(0, 0, 6), _palette.mark),
      ]);
    }, skip: noEngine);

    test('הערה אישית מעוגנת: קו תחתון, ולחיצה עליה פותחת אותה', () {
      final content = List.filled(8, '');
      content[4] = 'מאימתי קורין את שמע בערבין משעה שהכהנים';
      final note = PersonalNote(
        id: 'n1',
        bookId: _book,
        lineNumber: 5,
        lastKnownLineNumber: 5,
        status: PersonalNoteStatus.located,
        content: 'הערה',
        contentPlain: 'הערה',
        contentFormat: PersonalNoteContentFormat.plain,
        anchorText: 'בערבין משעה',
        anchorStart: 20,
        anchorEnd: 31,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final spec = dafHighlightSpecFor(
        state: _state(content: content),
        palette: _palette,
        pageLines: const [4],
        notesByLine: {
          5: [note],
        },
      );
      final decorations = _decorate(spec);
      expect(decorations.single.range, const DafTextRange(1, 0, 11));
      expect(decorations.single.style, DafDecorationStyle.underline);
      expect(decorations.single.color, _palette.note);

      final controller = DafHighlightController()..spec = spec;
      int? opened;
      controller.onNoteTap = (line) => opened = line;
      final page = _page();
      expect(
        controller.tapped(
          page,
          const DafHit(
            element: 0,
            run: 0,
            offset: 2,
            runOffset: 2,
            isMark: false,
          ),
        ),
        isFalse,
      );
      expect(
        controller.tapped(
          page,
          const DafHit(
            element: 1,
            run: 0,
            offset: 3,
            runOffset: 3,
            isMark: false,
          ),
        ),
        isTrue,
      );
      expect(opened, 4);
      controller.dispose();
    });

    test('ריחוף על טקסט של הערות: מזהי כל ההערות שתחת הסמן (#8605)', () {
      final content = List.filled(8, '');
      content[4] = 'מאימתי קורין את שמע בערבין משעה שהכהנים';
      PersonalNote note(String id, {String? anchor, int? start, int? end}) =>
          PersonalNote(
            id: id,
            bookId: _book,
            lineNumber: 5,
            lastKnownLineNumber: 5,
            status: PersonalNoteStatus.located,
            content: 'הערה',
            contentPlain: 'הערה',
            contentFormat: PersonalNoteContentFormat.plain,
            anchorText: anchor,
            anchorStart: start,
            anchorEnd: end,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          );
      final controller = DafHighlightController();
      addTearDown(controller.dispose);
      expect(controller.hasNotes, isFalse);
      controller.spec = dafHighlightSpecFor(
        state: _state(content: content),
        palette: _palette,
        pageLines: const [4],
        notesByLine: {
          5: [
            note('n1', anchor: 'בערבין משעה', start: 20, end: 31),
            note('n2', anchor: 'בערבין', start: 20, end: 26),
          ],
        },
      );
      expect(controller.hasNotes, isTrue);
      List<String> at(int element, int offset) => controller.noteIdsAt(
        _page(),
        DafHit(
          element: element,
          run: 0,
          offset: offset,
          runOffset: offset,
          isMark: false,
        ),
      );
      // שתי הערות על אותה מילה: שתיהן בחלונית אחת.
      expect(at(1, 3), ['n1', 'n2']);
      expect(at(1, 9), ['n1']);
      expect(at(0, 2), isEmpty);
    });

    test('הדגשת תוסף לפי היסטי אשכולות, בסגנון ובצבע שלה', () {
      final content = List.filled(8, '');
      content[4] = 'מאימתי קורין את שמע בערבין';
      PluginHighlight highlight(
        String mode, {
        String exact = 'קורין',
      }) => PluginHighlight(
        highlightId: mode,
        ownerPluginId: 'p',
        bookId: _book,
        sectionIndex: 4,
        range: PluginTextRangeAnchor(
          layer: 'source',
          start: const PluginTextOffset(grapheme: 7, codePoint: 7, utf16: 7),
          end: const PluginTextOffset(grapheme: 12, codePoint: 12, utf16: 12),
          exactText: exact,
          beforeText: const PluginAnchorContext(
            raw: '',
            normalized: '',
            maxGraphemes: 0,
            actualGraphemes: 0,
            truncatedAtBoundary: false,
          ),
          afterText: const PluginAnchorContext(
            raw: '',
            normalized: '',
            maxGraphemes: 0,
            actualGraphemes: 0,
            truncatedAtBoundary: false,
          ),
          occurrenceIndexInSection: 0,
          occurrenceCountInSection: 1,
        ),
        style: PluginHighlightStyle(
          backgroundColor: '#ff0000',
          markerMode: mode,
        ),
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final spec = dafHighlightSpecFor(
        state: _state(content: content),
        palette: _palette,
        pageLines: const [4],
        pluginHighlightsAt: (line) =>
            line == 4 ? [highlight('text-background'), highlight('box')] : [],
      );
      final decorations = _decorate(spec);
      expect(decorations.map((d) => (d.range, d.style)), [
        (const DafTextRange(0, 7, 12), DafDecorationStyle.fill),
        (const DafTextRange(0, 7, 12), DafDecorationStyle.outline),
      ]);
      expect(decorations.first.color.r, 1.0);
      // עוגן ישן שהטקסט שלו השתנה אינו מסומן.
      final stale = dafHighlightSpecFor(
        state: _state(content: content),
        palette: _palette,
        pageLines: const [4],
        pluginHighlightsAt: (_) => [highlight('box', exact: 'קוראין')],
      );
      expect(_decorate(stale), isEmpty);
    });

    test('הקשר: לחיצה על שורת גמרא מסמנת את רש"י המקושר, ולהפך', () {
      final link = Link(
        heRef: 'רש"י ברכות ב.',
        index1: 5,
        path2: _rashi,
        index2: 8,
        connectionType: 'commentary',
      );
      final fromGemara = dafHighlightSpecFor(
        state: _state(),
        palette: _palette,
        pageLines: const [4],
        focus: const [
          DafTextSource(ref: 'ברכות ב.', title: _book, lineIndex: 4),
        ],
        pageLinks: [link],
      );
      final ranges = _decorate(fromGemara);
      expect(ranges.map((d) => d.range.element).toSet(), {0, 1, 2});
      expect(ranges.map((d) => d.color).toSet(), {
        AppSurfaces.selectedReaderLine(const ColorScheme.light()),
      });
      final fromRashi = dafHighlightSpecFor(
        state: _state(),
        palette: _palette,
        pageLines: const [4],
        focus: const [
          DafTextSource(ref: 'רש"י ברכות ב.', title: _rashi, lineIndex: 7),
        ],
        pageLinks: [link],
      );
      expect(
        _decorate(fromRashi).map((d) => d.range.element).toSet(),
        {0, 1, 2},
      );
    });

    test('בלי קלט אין קישוטים, ומפרט זהה אינו מחשב מחדש', () {
      final controller = DafHighlightController();
      final page = _page();
      expect(controller.decorationsFor(page), isEmpty);
      var notified = 0;
      controller.addListener(() => notified++);
      DafHighlightSpec spec() => dafHighlightSpecFor(
        state: _state(permanentHighlightLine: 4),
        palette: _palette,
        pageLines: const [4],
      );
      controller.spec = spec();
      final first = controller.decorationsFor(page);
      controller.spec = spec();
      expect(notified, 1);
      expect(identical(controller.decorationsFor(page), first), isTrue);
      controller.dispose();
    });

    test('ערכה כהה: אותם תפקידים מתוך ערכת הצבעים', () {
      const dark = ColorScheme.dark();
      final palette = DafHighlightPalette.of(dark);
      expect(palette.mark, AppSurfaces.permanentMark(dark));
      expect(palette.searchHit, AppSurfaces.pdfSearchHit(dark));
      expect(palette, isNot(_palette));
    });

    test('מדיניות התאמה שאינה רגילה מגבילה לשורות שהמנוע החזיר', () {
      final state = _state(searchText: 'שמע').copyWith(
        matchPolicy: const SearchMatchPolicy(anyOrder: true),
        searchResultLines: const {3},
      );
      final spec = dafHighlightSpecFor(
        state: state,
        searchHitsAt: _hits(state),
        palette: _palette,
        pageLines: const [4],
      );
      expect(_decorate(spec), isEmpty);
    }, skip: noEngine);

    test('קישור-טווח פגום מוגבל ל-64 שורות', () {
      final spec = dafHighlightSpecFor(
        state: _state(),
        palette: _palette,
        pageLines: const [4],
        focus: const [
          DafTextSource(ref: 'ברכות ב.', title: _book, lineIndex: 4),
        ],
        pageLinks: [
          Link(
            heRef: 'x',
            index1: 5,
            path2: _rashi,
            index2: 8,
            index2End: 1 << 30,
            connectionType: 'commentary',
          ),
        ],
      );
      expect(spec.marks.where((m) => m.title == _rashi), hasLength(64));
    });
  });

  group('ספירת מילים מול עמוד אמיתי', () {
    final fixture = jsonDecode(
      File(
        'test/tzurat_hadaf/fixtures/highlights/berakhot_2a_anchored.json',
      ).readAsStringSync(),
    ) as Map<String, dynamic>;
    final page = DafPage.fromJson(fixture['page'] as Map<String, dynamic>);
    final index = DafTextIndex(page);
    final stored = (fixture['lines'] as Map<String, dynamic>).map(
      (title, lines) => MapEntry(title, (lines as Map).cast<String, String>()),
    );
    List<String> words(String title, int line) => utils
        .stripHtmlIfNeeded(stored[title]!['$line']!)
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    String onPage(DafTextRange r) =>
        index.fragments[r.element]!.text.substring(r.start, r.end);

    test('כל מילה מעוגנת בעמוד היא אותה מילה בשורה השמורה', () {
      var checked = 0;
      for (final MapEntry(key: title, value: lines) in stored.entries) {
        for (final key in lines.keys) {
          final line = int.parse(key);
          final expected = words(title, line);
          for (var k = 0; k < expected.length; k++) {
            final ranges = index.rangesForSource(
              title: title,
              lineIndex: line,
              wordStart: k,
              wordEnd: k + 1,
            );
            if (ranges.isEmpty) continue;
            expect(
              _bare(ranges.map(onPage).join(' ')),
              _bare(expected[k]),
              reason: '$title $line word $k',
            );
            checked++;
          }
        }
      }
      expect(checked, 21);
    });

    test('תגים, מקף מפריד וסימני mk אינם משנים את מספור המילים', () {
      // "בערבין</b>." מילה אחת; "–" מילה בשורה, ואינו בעמוד.
      expect(words('רש"י על ברכות', 3)[4], 'בערבין.');
      expect(words('רש"י על ברכות', 3)[10], '–');
      expect(
        index.rangesForSource(
          title: 'רש"י על ברכות',
          lineIndex: 3,
          wordStart: 10,
          wordEnd: 11,
        ),
        isEmpty,
      );
      final raw = stored['רש"י על ברכות']!['3']!;
      final plain = utils.stripHtmlIfNeeded(raw);
      final at = plain.indexOf(' כהנים') + 1;
      final span = dafWordSpanForGraphemes(raw, at, at + 'כהנים'.length);
      final mark = DafSourceMark(
        line: 3,
        title: 'רש"י על ברכות',
        wordStart: span!.$1,
        wordEnd: span.$2,
        color: _palette.mark,
      );
      expect(mark.rangesIn(index, _book).map(onPage), ['כהנים']);
      // מילה אחרי סימן mk ("ג" לפני "אומר") ממוספרת מהעוגן של הריצה שלה.
      expect(
        index
            .rangesForSource(
              title: _book,
              lineIndex: 4,
              wordStart: 2,
              wordEnd: 3,
            )
            .map(onPage),
        ['אומר'],
      );
    });

    test('רווח כמו isSpaceUnit של החבילה; מקף, ניקוד וישויות', () {
      final space = RegExp(r'\s');
      for (var c = 0; c < 0x10000; c++) {
        final text = 'א${String.fromCharCode(c)}ב';
        // isSpaceUnit של החבילה: \s של Dart ועוד U+0085.
        final split = c == 0x85 || space.hasMatch(String.fromCharCode(c));
        expect(dafWordSpan(text, 2, 3), split ? (1, 2) : (0, 1), reason: '$c');
        if (c != 0x3C && c != 0x26) {
          expect(DafLineWords.of(text).words, hasLength(split ? 2 : 1));
        }
      }
      final plain = utils.stripHtmlIfNeeded('עַל־יְדֵי&nbsp;אָדָם&quot;');
      expect(plain.split(' '), ['עַל־יְדֵי', 'אָדָם"']);
      expect(dafWordSpan(plain, plain.indexOf('א'), plain.length), (1, 2));
    });
  });

  group('חיפוש כמו בקורא הרגיל', () {
    final fixture = jsonDecode(
      File(
        'test/tzurat_hadaf/fixtures/highlights/berakhot_2a_anchored.json',
      ).readAsStringSync(),
    ) as Map<String, dynamic>;
    final real = DafPage.fromJson(fixture['page'] as Map<String, dynamic>);
    final realLines = (fixture['lines'] as Map<String, dynamic>)[_book] as Map;

    DafPage simple(String text) => DafPage.fromJson({
      'v': 1,
      'tract': _book,
      'page': '2a',
      'w': 1000,
      'h': 1500,
      'boldEm': 1.0,
      'leadEm': 1.0,
      'srcs': [
        {'ref': 'ברכות ב.', 'title': _book, 'lineIndex': 4},
      ],
      'els': [
        _line('g', [
          [
            text,
            <String>[],
            [0, 0],
          ],
        ]),
      ],
    });

    List<String> shown(
      DafPage page,
      String query, {
      String? stored,
      List<String>? content,
      List<int> lines = const [4],
      Map<String, Map<String, bool>> options = const {},
      TextBookLoaded Function(TextBookLoaded state)? adjust,
    }) {
      final base = _state(
        searchText: query,
        searchOptions: options,
        content: content ?? (List.filled(8, '')..[4] = stored!),
      );
      final index = DafTextIndex(page);
      final state = adjust?.call(base) ?? base;
      final spec = dafHighlightSpecFor(
        state: state,
        searchHitsAt: _hits(state),
        palette: _palette,
        pageLines: lines,
      );
      return [
        for (final d in buildDafDecorations(index, spec))
          index.fragments[d.range.element]!.text.substring(
            d.range.start,
            d.range.end,
          ),
      ];
    }

    test('מילה אחרי סימן mk בעמוד אמיתי, וכל הופעה בשורה שלה', () {
      final content = List.filled(5, '')
        ..[3] = realLines['3'] as String
        ..[4] = realLines['4'] as String;
      expect(shown(real, 'אומר', content: content, lines: [3, 4]), ['אומר']);
      expect(shown(real, 'עד', content: content, lines: [3, 4]), [
        'עד',
        'עד',
      ]);
    });

    test('מילה בתוך צירוף עם מקף', () {
      final page = simple('אמר על־ידי אדם');
      const stored = 'אָמַר עַל־יְדֵי אָדָם';
      expect(shown(page, 'ידי', stored: stored), ['ידי']);
      expect(shown(page, 'על', stored: stored), ['על']);
    });

    test('פיסוק בשאילתה ובעמוד כמו בקורא', () {
      final page = simple("שמע ישראל ה' אלהינו");
      const stored = "שְׁמַע יִשְׂרָאֵל ה' אֱלֹהֵינוּ";
      expect(shown(page, 'שמע.', stored: stored), ['שמע']);
      expect(shown(page, "ה'", stored: stored), ["ה'"]);
    });

    test('קידומות, סיומות, כוכבית, חילופים, מרחק ושם קודש', () {
      expect(
        shown(simple('אמר ושמע כאן'), 'שמע', stored: 'אמר ושמע כאן'),
        isEmpty,
      );
      expect(
        shown(
          simple('אמר ושמע כאן'),
          'שמע',
          stored: 'אמר ושמע כאן',
          options: const {
            'שמע_0': {'קידומות': true},
          },
        ),
        ['שמע'],
      );
      expect(
        shown(
          simple('אמר שמעו כאן'),
          'שמע',
          stored: 'אמר שמעו כאן',
          options: const {
            'שמע_0': {'סיומות': true},
          },
        ),
        ['שמע'],
      );
      expect(shown(simple('שמעון שמע'), 'שמע*', stored: 'שמעון שמע'), ['שמע']);
      expect(
        shown(
          simple('אמר ושמע כאן'),
          'אמר',
          stored: 'אמר ושמע כאן',
          adjust: (s) => s.copyWith(
            alternativeWords: const {
              0: ['כאן'],
            },
          ),
        ),
        ['אמר', 'כאן'],
      );
      expect(
        shown(
          simple('מאימתי קורין את שמע'),
          'מאימתי שמע',
          stored: 'מאימתי קורין את שמע',
          adjust: (s) => s.copyWith(searchDistance: 3),
        ),
        ['מאימתי', 'שמע'],
      );
      expect(
        shown(
          simple('ברוך יהוה אלהינו'),
          'יהוה',
          stored: 'ברוך יְהֹוָה אלהינו',
        ),
        ['יהוה'],
      );
      expect(shown(simple('אמר שלום'), 'שלומ', stored: 'אמר שלום'), isEmpty);
    });
  }, skip: noEngine);

  group('נחיתה על עמוד ההתאמה וכיסוי בלי כתובות', () {
    test('התאמת הקורא לשורה נבדקת בעמוד', () {
      final hits = [
        for (final h in _hits(_state(searchText: 'בערבין'))(4))
          (h.wordStart, h.wordEnd),
      ];
      expect(dafPageHasSearchHit(_page(), _book, 4, hits), isTrue);
      expect(dafPageHasSearchHit(_page(), _book, 5, hits), isFalse);
      final missing = [
        for (final h in _hits(_state(searchText: 'אשמורה'))(4))
          (h.wordStart, h.wordEnd),
      ];
      expect(dafPageHasSearchHit(_page(), _book, 4, missing), isFalse);
      expect(_hits(_state(searchText: '  '))(4), isEmpty);
      // ההתאמה שנבחרה בניווט: המילה שבמיקום היחסי שלה בשורה.
      expect(dafWordAtFraction(_gemara4, 0), 0);
      expect(dafWordAtFraction(_gemara4, 20 / _gemara4.length), 4);
      expect(dafWordAtFraction(_gemara4, 1), 6);
      expect(dafWordAtFraction('', 0.5), isNull);
      final controller = DafHighlightController();
      addTearDown(controller.dispose);
      expect(controller.landsOn(_page(), _book, 4, hits), isTrue);
      expect(controller.landsOn(_page(), _book, 5, hits), isFalse);
    }, skip: noEngine);

    DafPage unaddressed([String run = 'בערבין משעה שהכהנים']) {
      final json = _pageJson();
      json['srcs'] = [
        {'ref': 'ברכות ב.'},
        {'ref': 'רש"י ברכות ב.'},
      ];
      final els = json['els']! as List;
      ((els[1] as Map)['runs'] as List)[0] = [run, <String>[]];
      return DafPage.fromJson(json);
    }

    DafCoveredRun run(int element, int first, int last) => DafCoveredRun(
      element,
      0,
      'hash',
      source: DafCoveredSource(1, _book, first, last, 'sha'),
    );

    test('עמוד בלי title/lineIndex נפתר דרך מפת הכיסוי', () {
      final page = unaddressed();
      final index = DafTextIndex(page);
      final fallback = DafCoverageFallback(page, index, [
        run(0, 4, 4),
        run(1, 4, 4),
        run(2, 6, 7),
        run(9, 4, 4),
      ]);
      expect(fallback.unaddressed(_book), isTrue);
      expect(fallback.ranges(_book, 4, null, null), [
        const DafTextRange(0, 0, 19),
        const DafTextRange(1, 0, 19),
      ]);
      // ריצה בלי firstWord ובלי שורה שמורה: רק סימון של השורה כולה מגיע אליה.
      expect(fallback.ranges(_book, 4, 1, 3), [const DafTextRange(0, 7, 15)]);
      // עם השורה השמורה היא ממוקמת בשורה: "בערבין" היא מילה 4.
      final located = DafCoverageFallback(
        page,
        index,
        fallback.runs,
        stored: (title, line) => title == _book && line == 4 ? _gemara4 : null,
      );
      expect(located.ranges(_book, 4, 1, 3), [const DafTextRange(0, 7, 15)]);
      expect(located.ranges(_book, 4, 5, 6), [const DafTextRange(1, 7, 11)]);
      expect(fallback.ranges(_book, 6, null, null), isEmpty);
      expect(fallback.ranges(_book, 99, null, null), isEmpty);
      final mark = DafSourceMark(line: 4, color: _palette.mark);
      expect(mark.rangesIn(index, _book, fallback: fallback), hasLength(2));
      // עמוד עם כתובות אינו משתמש בכיסוי.
      expect(
        DafCoverageFallback(_page(), DafTextIndex(_page()), [
          run(0, 5, 5),
        ]).ranges(_book, 5, null, null),
        isEmpty,
      );
    });

    test('מיקום בשורה לפי אותיות בלבד, ובלי מיקום יחיד אין סימון מילים', () {
      List<DafTextRange> ranges(String run, String stored, int? a, int? b) {
        final page = unaddressed(run);
        return DafCoverageFallback(
          page,
          DafTextIndex(page),
          [
            DafCoveredRun(
              1,
              0,
              'hash',
              source: DafCoveredSource(1, _book, 4, 4, 'sha'),
            ),
          ],
          stored: (_, _) => stored,
        ).ranges(_book, 4, a, b);
      }

      const vocalized = 'מאימתי קורין את שמע בָּעֲרָבִין? מִשָּׁעָה שהכהנים';
      expect(ranges('בערבין. משעה שהכהנים', vocalized, 5, 6), [
        const DafTextRange(1, 8, 12),
      ]);
      expect(ranges('שמע', 'שמע ישראל שמע', 0, 1), isEmpty);
      expect(ranges('שמע', 'שמע ישראל שמע', null, null), [
        const DafTextRange(1, 0, 3),
      ]);
    });

    test('הבקר משתמש בכיסוי, ומדווח פעם אחת כשאין דרך למפות', () {
      final logs = <String?>[];
      final saved = debugPrint;
      debugPrint = (message, {wrapWidth}) => logs.add(message);
      addTearDown(() => debugPrint = saved);
      final spec = dafHighlightSpecFor(
        state: _state(permanentHighlightLine: 4),
        palette: _palette,
        pageLines: const [4],
      );
      final covered = DafHighlightController()
        ..coverageFor = ((_) => [run(0, 4, 4)])
        ..spec = spec;
      addTearDown(covered.dispose);
      expect(
        covered.decorationsFor(unaddressed()).map((d) => d.range),
        [const DafTextRange(0, 0, 19)],
      );
      expect(logs, isEmpty);
      final blind = DafHighlightController()..spec = spec;
      addTearDown(blind.dispose);
      expect(blind.decorationsFor(unaddressed()), isEmpty);
      expect(blind.decorationsFor(unaddressed()), isEmpty);
      expect(logs.where((m) => m!.contains('no line addresses')), hasLength(1));
    });

    test(
      'עמוד בלי כתובות: התאמה ברמת מילה דרך הכיסוי, ובלי מיקום הריצה מדולגת',
      () {
        DafHighlightController controller(String query, List<String> content) =>
            DafHighlightController()
              ..coverageFor = ((_) => [run(0, 4, 4), run(1, 4, 4)])
              ..spec = dafHighlightSpecFor(
                state: _state(searchText: query, content: content),
                searchHitsAt: _hits(
                  _state(searchText: query, content: content),
                ),
                palette: _palette,
                pageLines: const [4],
              );
        final located = controller('משעה', List.filled(8, '')..[4] = _gemara4);
        addTearDown(located.dispose);
        expect(located.decorationsFor(unaddressed()).map((d) => d.range), [
          const DafTextRange(1, 7, 11),
        ]);
        // הריצה השנייה אינה בשורה השמורה: אין בה סימון מילים.
        final lost = controller(
          'קורין',
          List.filled(8, '')..[4] = 'מאימתי קורין את שמע אחר כך',
        );
        addTearDown(lost.dispose);
        expect(lost.decorationsFor(unaddressed()).map((d) => d.range), [
          const DafTextRange(0, 7, 12),
        ]);
      },
      skip: noEngine,
    );

    test('תוצאת חיפוש נוחתת על ההתאמה שלה בשורות אמיתיות', () {
      final sample = jsonDecode(
        File(
          'test/tzurat_hadaf/fixtures/highlights/real_lines_sample.json',
        ).readAsStringSync(),
      ) as Map<String, dynamic>;
      var checked = 0;
      for (final lines in sample.values) {
        for (final raw in (lines as Map).values.cast<String>()) {
          final clean = cleanLineForSearch(raw);
          final seen = <String>{};
          for (final token in clean.split(' ')) {
            final w = token.replaceAll(RegExp('[^א-ת]'), '');
            if (w.length < 3 || !seen.add(w)) continue;
            final state = _state(searchText: w, content: [raw]);
            final matches = dafReaderSearchMatches(
              raw,
              dafReaderSearchSettings(state, 0)!,
            );
            final found = RegExp(
              '(?<![א-ת])$w(?![א-ת])',
            ).allMatches(clean).toList();
            if (found.length != matches.length) continue;
            for (var k = 0; k < found.length; k++) {
              final f = matchFractionInLine(
                raw,
                w,
                matchOffset: found[k].start,
              );
              final landing = dafLandingFor(state, 0, f);
              // התאמה בתחילת השורה: אין מה לחפש, העמוד הראשון של השורה.
              if (f == 0) {
                expect(landing, isNull);
                continue;
              }
              expect(landing?.match, k, reason: '$w #$k: $raw');
              expect(landing!.words, [
                for (final hit in matches[k]) (hit.wordStart, hit.wordEnd),
              ]);
              checked++;
            }
          }
        }
      }
      expect(checked, greaterThan(500));
      final line = (sample[_book] as Map)['2'] as String;
      final state = _state(searchText: 'שמע', content: [line]);
      final at = cleanLineForSearch(line).indexOf('שמע');
      expect(
        dafLandingFor(
          state,
          0,
          matchFractionInLine(line, 'שמע', matchOffset: at),
        )?.words.first,
        (3, 4),
      );
    }, skip: noEngine);

    test('בלי חיפוש: המילה שבמיקום (הערה), ובלי מיקום אין נחיתה', () {
      final state = _state();
      expect(dafLandingFor(state, 4, 20 / _gemara4.length)?.words, [(4, 5)]);
      expect(dafLandingFor(state, 4, 20 / _gemara4.length)?.match, isNull);
      expect(dafLandingFor(state, 4, 0), isNull);
    });

    test('פתיחה מתוצאת חיפוש: ההתאמה הראשונה, גם במיקום 0', () {
      final state = _state(searchText: 'מאימתי').copyWith(
        alternativeWords: const {
          0: ['בערבין'],
        },
      );
      expect(dafLandingFor(state, 4, 0), isNull);
      for (final fraction in [0.0, 0.9]) {
        final first = dafLandingFor(state, 4, fraction, firstMatch: true);
        expect(first?.match, 0);
        expect(first?.words, [(0, 1)]);
      }
    }, skip: noEngine);

    test('ציטוט צהוב נשאר הדגשה אחת בצבע הסימון, גם בנחיתה במיקום', () {
      final state = _state(
        searchText: 'שמע',
        permanentHighlightLine: 4,
        highlightText: 'שמע בערבין',
      );
      expect(dafLandingFor(state, 4, 16 / _gemara4.length)?.match, isNull);
      final fake = _FakeTextBook(state);
      final binding = DafHighlightBinding(bloc: fake)
        ..palette = _palette
        ..pageLines = const [4];
      addTearDown(binding.dispose);
      addTearDown(fake.close);
      expect(
        _decorate(binding.controller.spec!).map((d) => (d.range, d.color)),
        [
          (const DafTextRange(0, 16, 19), _palette.mark),
          (const DafTextRange(1, 0, 6), _palette.mark),
        ],
      );
    }, skip: noEngine);

    test('עמוד בלי כתובות: חיפוש בזרם הראשי בלבד, לא במפרשים', () {
      final controller = DafHighlightController()
        ..coverageFor = ((_) => [run(0, 4, 4), run(1, 4, 4)])
        ..spec = dafHighlightSpecFor(
          state: _state(searchText: 'מאימתי'),
          searchHitsAt: _hits(_state(searchText: 'מאימתי')),
          palette: _palette,
          pageLines: const [4],
        );
      addTearDown(controller.dispose);
      expect(controller.decorationsFor(unaddressed()).map((d) => d.range), [
        const DafTextRange(0, 0, 6),
      ]);
    }, skip: noEngine);
  });

  group('דפוס שונה מהמקור, תוספות ואותיות ציון', () {
    /// [_gemara4] בדפוס: ציון באמצע "מאימתי", קיצור של "את שמע", ותוספת לפני
    /// "בערבין". בלי [addressed] המקור ידוע רק ממפת הכיסוי.
    DafPage differing({bool addressed = true}) {
      final json = _pageJson();
      if (!addressed) {
        json['srcs'] = [
          {'ref': 'ברכות ב.'},
          {'ref': 'רש"י ברכות ב.'},
        ];
      }
      json['els'] = [
        _line('g', [
          [
            'מאי',
            <String>[],
            [0, 0, 1],
          ],
          [
            'א',
            ['mk'],
            null,
            1,
          ],
          [
            'מתי קורין ',
            <String>[],
            [0, 0, 2],
          ],
          [
            'ק"ש ',
            <String>[],
            [0, 2, 2, 1],
            1,
          ],
          [
            'נמי כן ',
            <String>[],
            [0, 4, 0, 2],
          ],
          [
            'בערבין משעה',
            <String>[],
            [0, 4, 2],
          ],
        ]),
      ];
      return DafPage.fromJson(json);
    }

    List<DafCoveredRun> coverage(DafPage page) => [
      for (final (r, run) in page.elements.single.runs.indexed)
        DafCoveredRun(
          0,
          r,
          'hash',
          source: run.source == null
              ? null
              : const DafCoveredSource(1, _book, 4, 4, 'sha'),
          reviewedUnrestricted: run.source == null,
        ),
    ];

    /// המילים המסומנות בעמוד, לפי הסדר; מקטעים צמודים נקראים יחד.
    String painted(DafPage page, Iterable<DafTextRange> ranges) {
      final text = page.elements.single.text;
      return [
        for (var i = 0; i < text.length; i++)
          if (ranges.any((r) => r.start <= i && i < r.end)) text[i] else ' ',
      ].join().replaceAll(RegExp(' +'), ' ').trim();
    }

    const expected = {
      (0, 1): 'מאי מתי',
      (1, 2): 'קורין',
      // כל חלק של הקטע השונה מסמן את כולו.
      (2, 3): 'ק"ש',
      (3, 4): 'ק"ש',
      (4, 5): 'בערבין',
      (5, 6): 'משעה',
      // מילה שאינה בעמוד.
      (6, 7): '',
      // תוספת נכללת רק בטווח שמקיף אותה משני צדדיה.
      (3, 5): 'ק"ש נמי כן בערבין',
    };

    for (final addressed in [true, false]) {
      test('סימון מילות מקור (כתובות בעמוד: $addressed)', () {
        final page = differing(addressed: addressed);
        final index = DafTextIndex(page);
        final fallback = DafCoverageFallback(page, index, coverage(page));
        String marked(int? a, int? b) => painted(
          page,
          DafSourceMark(
            line: 4,
            wordStart: a,
            wordEnd: b,
            color: _palette.mark,
          ).rangesIn(index, _book, fallback: fallback),
        );
        for (final MapEntry(key: (a, b), value: words) in expected.entries) {
          expect(marked(a, b), words, reason: '$a-$b');
        }
        expect(marked(null, null), 'מאי מתי קורין ק"ש נמי כן בערבין משעה');
      });

      test('חיפוש: קטע שונה כולו, ואות ציון אינה שוברת מילה '
          '(כתובות בעמוד: $addressed)', () {
        final page = differing(addressed: addressed);
        for (final (query, words) in [
          ('מאימתי', 'מאי מתי'),
          ('מאימתי קורין', 'מאי מתי קורין'),
          ('שמע', 'ק"ש'),
          ('בערבין', 'בערבין'),
          ('נמי', ''),
          ('שהכהנים', ''),
        ]) {
          final state = _state(searchText: query);
          final controller = DafHighlightController()
            ..coverageFor = ((_) => coverage(page))
            ..spec = dafHighlightSpecFor(
              state: state,
              searchHitsAt: _hits(state),
              palette: _palette,
              pageLines: const [4],
            );
          addTearDown(controller.dispose);
          expect(
            painted(page, controller.decorationsFor(page).map((d) => d.range)),
            words,
            reason: query,
          );
        }
      }, skip: noEngine);
    }

    test('הערה על חלק מקטע שונה נפתחת מכל הקטע, ולא מהתוספת', () {
      final page = differing();
      final opened = <int>[];
      final controller = DafHighlightController()
        ..onNoteTap = opened.add
        ..spec = dafHighlightSpecFor(
          state: _state(),
          palette: _palette,
          pageLines: const [4],
          notesByLine: {
            5: [_note('שמע', 16)],
          },
        );
      addTearDown(controller.dispose);
      bool tap(String word, int run) => controller.tapped(
        page,
        DafHit(
          element: 0,
          run: run,
          offset: page.elements.single.text.indexOf(word),
          runOffset: 0,
          isMark: false,
        ),
      );
      expect(tap('ק"ש', 3), isTrue);
      expect(tap('נמי', 4), isFalse);
      expect(tap('בערבין', 5), isFalse);
      expect(opened, [4]);
    });

    test('בלי עוגן: חלק מילה שלפני ציון אינו נחשב למילה אחרת', () {
      final json = _pageJson();
      json['srcs'] = [
        {'ref': 'ברכות ב.'},
        {'ref': 'רש"י ברכות ב.'},
      ];
      json['els'] = [
        _line('g', [
          ['בי', <String>[]],
          [
            'א',
            ['mk'],
          ],
          ['תו', <String>[]],
        ]),
      ];
      final page = DafPage.fromJson(json);
      final fallback = DafCoverageFallback(
        page,
        DafTextIndex(page),
        [
          for (final r in [0, 1, 2])
            DafCoveredRun(
              0,
              r,
              'hash',
              source: const DafCoveredSource(1, _book, 4, 4, 'sha'),
            ),
        ],
        stored: (_, _) => 'אמר רבי ביתו בא',
      );
      // "בי" הוא גם סוף "רבי", ו"א" גם סוף "בא".
      expect(painted(page, fallback.ranges(_book, 4, 1, 2)), '');
      expect(painted(page, fallback.ranges(_book, 4, 3, 4)), '');
      expect(painted(page, fallback.ranges(_book, 4, 2, 3)), endsWith('תו'));
    });
  });

  group('עמידות וניקוי', () {
    test('קלט חריג אינו זורק ואינו מסמן שלא לצורך', () {
      final content = List.filled(8, '');
      content[4] = 'מאימתי קורין';
      final bad = PluginHighlight(
        highlightId: 'bad',
        ownerPluginId: 'p',
        bookId: _book,
        sectionIndex: 4,
        range: PluginTextRangeAnchor(
          layer: 'source',
          start: const PluginTextOffset(grapheme: 90, codePoint: 90, utf16: 90),
          end: const PluginTextOffset(grapheme: 95, codePoint: 95, utf16: 95),
          exactText: 'אבגדה',
          beforeText: const PluginAnchorContext(
            raw: '',
            normalized: '',
            maxGraphemes: 0,
            actualGraphemes: 0,
            truncatedAtBoundary: false,
          ),
          afterText: const PluginAnchorContext(
            raw: '',
            normalized: '',
            maxGraphemes: 0,
            actualGraphemes: 0,
            truncatedAtBoundary: false,
          ),
          occurrenceIndexInSection: 0,
          occurrenceCountInSection: 1,
        ),
        style: const PluginHighlightStyle(backgroundColor: 'not-a-color'),
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      for (final query in ['', '   ', '"*?!', '־', 'א' * 5000]) {
        final state = _state(
          searchText: query,
          content: content,
          permanentHighlightLine: 9999,
          highlightText: 'מאימתי',
          highlightRange: const TextHighlightRange(
            startLine: 4,
            endLine: 4,
            startOffset: 50,
            endOffset: 60,
          ),
        );
        final spec = dafHighlightSpecFor(
          state: state,
          searchHitsAt: _hits(state),
          palette: _palette,
          pageLines: const [-1, 4, 9999],
          notesByLine: {
            0: [_note('לא קיים', 3)],
            10000: [_note('מאימתי', 0)],
          },
          pluginHighlightsAt: (_) => [bad],
          focus: const [
            DafTextSource(ref: ''),
            DafTextSource(ref: 'אין', title: _rashi, lineIndex: -5),
          ],
          pageLinks: [
            Link(
              heRef: 'x',
              index1: 5,
              index1End: 1 << 30,
              path2: _rashi,
              index2: 8,
              index2End: 1 << 30,
              connectionType: 'commentary',
            ),
          ],
        );
        expect(() => _decorate(spec), returnsNormally, reason: query);
        expect(
          _decorate(spec).where((d) => d.color == _palette.searchHit),
          isEmpty,
          reason: query,
        );
      }
    }, skip: noEngine);

    test('קישורי העמוד: ניקוי בעמוד חדש וניסיון חוזר אחרי שגיאה', () async {
      final fake = _FakeTextBook(_state());
      var calls = 0;
      final link = Link(
        heRef: 'x',
        index1: 5,
        path2: _rashi,
        index2: 8,
        connectionType: 'commentary',
      );
      final binding =
          DafHighlightBinding(
              bloc: fake,
              loadPageLinks: (_) async {
                if (++calls == 1) throw StateError('offline');
                return [link];
              },
            )
            ..palette = _palette
            ..focus = const [
              DafTextSource(ref: 'ברכות ב.', title: _book, lineIndex: 4),
            ]
            ..pageLines = const [4];
      addTearDown(binding.dispose);
      addTearDown(fake.close);
      bool linked() =>
          binding.controller.spec!.marks.any((m) => m.title == _rashi);
      await Future<void>.delayed(Duration.zero);
      expect((calls, linked()), (1, false));
      binding.pageLines = const [4];
      await Future<void>.delayed(Duration.zero);
      expect((calls, linked()), (2, true));
      binding.pageLines = const [5];
      expect(linked(), isFalse);
    });

    test('ההערות נטענות מהתיקייה של הספר האישי הפתוח', () async {
      final loads = <PersonalNotesEvent>[];
      final notes = _RecordingNotesBloc(loads);
      final fake = _FakeTextBook(
        _state().copyWith(
          book: TextBook(
            title: _book,
            source: BookSource.user,
            categoryId: 20,
          ),
        ),
      );
      final binding = DafHighlightBinding(bloc: fake, notes: notes);
      addTearDown(binding.dispose);
      addTearDown(fake.close);
      addTearDown(notes.close);
      expect(loads, [LoadPersonalNotes('$_book|user', categoryId: 20)]);
    });

    test('תבנית חדשה מהמנוע מרעננת את ההדגשות', () async {
      const options = {
        'שמע_0': {'שגיאות כתיב': true},
      };
      final fake = _FakeTextBook(
        _state(searchText: 'שמע', searchOptions: options),
      );
      final binding = DafHighlightBinding(bloc: fake)
        ..palette = _palette
        ..pageLines = const [4];
      addTearDown(binding.dispose);
      addTearDown(fake.close);
      List<DafTextRange> shown() =>
          _decorate(binding.controller.spec!).map((d) => d.range).toList();
      expect(shown(), isNot(contains(const DafTextRange(1, 0, 6))));
      await utils.primeHighlightPattern(
        searchQuery: 'שמע',
        searchOptions: options,
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => const HighlightPattern(
          combinedPattern: '(?:שמע|בערבין)',
          wordPatterns: ['(?:שמע|בערבין)'],
          wordBoundaryEligible: [true],
        ),
      );
      expect(shown(), contains(const DafTextRange(1, 0, 6)));
    }, skip: noEngine);

    test('ניקוי: המנויים מבוטלים והבקר משוחרר', () async {
      final fake = _FakeTextBook(_state(permanentHighlightLine: 4));
      final binding = DafHighlightBinding(bloc: fake)
        ..palette = _palette
        ..pageLines = const [4];
      expect(binding.controller.spec?.marks, isNotEmpty);
      binding.dispose();
      binding.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(fake.cancelled, isTrue);
      expect(() => binding.controller.addListener(() {}), throwsFlutterError);
      // אחרי הניקוי עדכונים מבחוץ אינם נוגעים בבקר שנסגר.
      fake.emit(_state());
      binding.pageLines = const [4];
      binding.focus = const [DafTextSource(ref: 'ברכות ב.')];
      await Future<void>.delayed(Duration.zero);
      await fake.close();
    });

    test('בקר שנסגר משחרר את המפרט ואת הקישוטים', () {
      final controller = DafHighlightController()
        ..spec = dafHighlightSpecFor(
          state: _state(permanentHighlightLine: 4),
          palette: _palette,
          pageLines: const [4],
        )
        ..onNoteTap = (_) {};
      expect(controller.decorationsFor(_page()), isNotEmpty);
      controller.dispose();
      expect(controller.spec, isNull);
      expect(controller.onNoteTap, isNull);
    });
  });

  group('תצוגת העמוד', () {
    setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

    testWidgets('הקישוטים מגיעים לעמוד ומתעדכנים; לחיצה על הערה פותחת אותה', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = DafHighlightController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: TalmudDafView.withBloc(
                createBloc: () => TalmudDafBloc(
                  tract: _book,
                  initialStem: '2a',
                  openSource: () async => _OnePageSource(),
                  loadFonts: () async => fakeFonts,
                ),
                highlights: controller,
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final pageFinder = find.byType(DafSelectablePage);
      List<DafDecoration> shown() =>
          tester.widget<DafSelectablePage>(pageFinder).decorations;
      expect(shown(), isEmpty);

      controller.spec = dafHighlightSpecFor(
        state: _state(permanentHighlightLine: 4),
        palette: _palette,
        pageLines: const [4],
      );
      await tester.pump();
      expect(shown().map((d) => d.range), [
        const DafTextRange(0, 0, 19),
        const DafTextRange(1, 0, 19),
      ]);

      final content = List.filled(8, '');
      content[4] = 'מאימתי קורין את שמע בערבין משעה שהכהנים';
      controller.spec = dafHighlightSpecFor(
        state: _state(content: content),
        palette: _palette,
        pageLines: const [4],
        notesByLine: {
          5: [_note('בערבין משעה', 20)],
        },
      );
      int? opened;
      controller.onNoteTap = (line) => opened = line;
      await tester.pump();
      expect(shown().single.style, DafDecorationStyle.underline);

      final page = tester.widget<DafSelectablePage>(pageFinder).page;
      final box = page.boxesForRange(1, 0, 11).first;
      final size = tester.getSize(pageFinder);
      await tester.tapAt(
        tester.getTopLeft(pageFinder) + page.fromPage(box.center, size),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(opened, 4);

      controller.spec = null;
      await tester.pump();
      expect(shown(), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}

String _bare(String text) => text
    .replaceAll(RegExp('[\u0591-\u05C7]'), '')
    .replaceAll(RegExp(r'[^\u05D0-\u05EA]'), '');

PersonalNote _note(String anchor, int start) => PersonalNote(
  id: 'n-$start',
  bookId: _book,
  lineNumber: 5,
  lastKnownLineNumber: 5,
  status: PersonalNoteStatus.located,
  content: 'הערה',
  contentPlain: 'הערה',
  contentFormat: PersonalNoteContentFormat.plain,
  anchorText: anchor,
  anchorStart: start,
  anchorEnd: start + anchor.length,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

class _OnePageSource implements TalmudDafPageSource {
  @override
  List<DafTract> get tracts => const [DafTract(_book, 0, 1)];

  @override
  List<DafPageRef> pages(String tract) =>
      tract == _book ? const [DafPageRef(_book, '2a', 0)] : const [];

  @override
  Future<DafPage> load(DafPageRef ref) async => _page();
}

/// התאמות החיפוש של [state] דרך ה-binding, כמו בתצוגה.
List<DafSearchHit> Function(int line) _hits(TextBookLoaded state) {
  final bloc = _FakeTextBook(state);
  final binding = DafHighlightBinding(bloc: bloc);
  addTearDown(bloc.close);
  addTearDown(binding.dispose);
  return (line) => binding.searchHitsAt(state, line);
}

class _RecordingNotesBloc extends StubPersonalNotesBloc {
  _RecordingNotesBloc(this.events);

  final List<PersonalNotesEvent> events;

  @override
  void onEvent(PersonalNotesEvent event) {
    super.onEvent(event);
    events.add(event);
  }
}

class _FakeTextBook implements StateStreamable<TextBookState> {
  _FakeTextBook(this._state);

  TextBookState _state;
  bool cancelled = false;
  late final _controller = StreamController<TextBookState>.broadcast(
    onCancel: () => cancelled = true,
  );

  void emit(TextBookState state) {
    _state = state;
    _controller.add(state);
  }

  Future<void> close() => _controller.close();

  @override
  TextBookState get state => _state;

  @override
  Stream<TextBookState> get stream => _controller.stream;
}

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';

import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_selection.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

void main() {
  const settings = RenderSettings(formatParentheses: false);

  TextBookLoaded state(
    List<String> lines, {
    BookProtection protection = BookProtection.none,
    DivineNameSpans? divineNames,
  }) => TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה', id: 7),
    showLeftPane: false,
    content: lines,
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: null,
    searchText: '',
    protection: protection,
    divineNames: divineNames,
  );

  test('a selection in one paragraph is anchored in the source text', () {
    const lines = ['<b>שלום</b> עולם ומלואו', 'שורה שנייה'];
    final draft = markerDraftFromSelection(
      state: state(lines),
      lines: lines,
      paragraphIndex: 0,
      selectedText: 'עולם',
      anchor: (lineStart: 0, lineEnd: 0, startColumn: 5, pointerColumn: null),
      settings: settings,
    )!;
    final segment = draft.segments.single;
    expect(segment.sectionIndex, 0);
    expect(segment.range.exactText, 'עולם');
    expect(segment.start, 'שלום '.length);
    expect(draft.bookUid, isNotEmpty);
  });

  test('the start column picks the right occurrence of a repeated word', () {
    const lines = ['אלף בית אלף גימל'];
    final draft = markerDraftFromSelection(
      state: state(lines),
      lines: lines,
      paragraphIndex: 0,
      selectedText: 'אלף',
      anchor: (lineStart: 0, lineEnd: 0, startColumn: 8, pointerColumn: null),
      settings: settings,
    )!;
    expect(draft.segments.single.start, 8);
    expect(draft.segments.single.range.occurrenceIndexInSection, 1);
  });

  test('a selection across paragraphs gets one segment per paragraph', () {
    const lines = ['ראשונה אחת', 'שנייה שתיים', 'שלישית'];
    final draft = markerDraftFromSelection(
      state: state(lines),
      lines: lines,
      paragraphIndex: 1,
      selectedText: 'אחת\nשנייה שתיים\nשלישית',
      anchor: (lineStart: 0, lineEnd: 2, startColumn: 7, pointerColumn: null),
      settings: settings,
    )!;
    expect(draft.segments.map((s) => s.sectionIndex), [0, 1, 2]);
    expect(draft.segments.map((s) => s.range.exactText), [
      'אחת',
      'שנייה שתיים',
      'שלישית',
    ]);
  });

  test('a selection hidden niqqud maps to the voweled source', () {
    const lines = ['בְּרֵאשִׁית בָּרָא אֱלֹהִים'];
    final draft = markerDraftFromSelection(
      state: state(lines),
      lines: lines,
      paragraphIndex: 0,
      selectedText: 'ברא',
      anchor: (lineStart: 0, lineEnd: 0, startColumn: null, pointerColumn: 8),
      settings: const RenderSettings(
        formatParentheses: false,
        removeNikud: true,
      ),
    )!;
    expect(draft.segments.single.range.exactText, 'בָּרָא');
  });

  test('text that is not in the paragraph is not marked', () {
    const lines = ['שלום עולם'];
    expect(
      markerDraftFromSelection(
        state: state(lines),
        lines: lines,
        paragraphIndex: 0,
        selectedText: 'לא קיים',
        anchor: (
          lineStart: 0,
          lineEnd: 0,
          startColumn: null,
          pointerColumn: null,
        ),
        settings: settings,
      ),
      isNull,
    );
  });

  test('a divine name shown substituted is anchored to the source name', () {
    const lines = ['ויאמר אלהים יהי אור'];
    final names =
        (DivineNameSpansBuilder()..add(
              0,
              'ויאמר '.length,
              'ויאמר אלהים'.length,
              DivineNameKind.elohim,
            ))
            .build();
    final draft = markerDraftFromSelection(
      state: state(lines, divineNames: names),
      lines: lines,
      paragraphIndex: 0,
      selectedText: 'אלקים יהי',
      anchor: (lineStart: 0, lineEnd: 0, startColumn: 6, pointerColumn: null),
      settings: const RenderSettings(
        formatParentheses: false,
        substituteDivineNames: true,
      ),
    )!;
    final segment = draft.segments.single;
    expect(segment.range.exactText, 'אלהים יהי');
    expect(segment.start, 'ויאמר '.length);
  });

  group('a selection is not guessed', () {
    MarkerDraft? draft(
      Map<int, String> known,
      String selected, {
      required int lineStart,
      required int lineEnd,
      int? startColumn,
    }) => markerDraftFor(
      book: TextBook(title: 'ספר בדיקה', id: 7),
      bookUid: 'id:7',
      protection: BookProtection.none,
      ref: null,
      lines: markerKnownLines(known),
      paragraphIndex: lineStart,
      selectedText: selected,
      anchor: (
        lineStart: lineStart,
        lineEnd: lineEnd,
        startColumn: startColumn,
        pointerColumn: null,
      ),
      settings: settings,
    );

    test('a repeated phrase with no position hint is refused', () {
      expect(
        draft(
          {0: 'אמר רבא הלכה כך אמר רבא מותר'},
          'אמר רבא',
          lineStart: 0,
          lineEnd: 0,
        ),
        isNull,
      );
    });

    test('a phrase that occurs once needs no hint', () {
      final d = draft(
        {0: 'אמר רבא הלכה כך'},
        'הלכה',
        lineStart: 0,
        lineEnd: 0,
      )!;
      expect(d.segments.single.range.exactText, 'הלכה');
    });

    test(
      'in lines of a commentary, a repeated phrase with no hint is refused',
      () {
        expect(
          draft(
            {4: 'אמר רבא הלכה כך אמר רבא מותר', 5: 'שורה אחרת'},
            'אמר רבא',
            lineStart: 4,
            lineEnd: 5,
          ),
          isNull,
        );
      },
    );

    test('the place in the lines marks the occurrence that was selected', () {
      const known = {4: 'אמר רבא הלכה כך אמר רבא מותר', 5: 'שורה אחרת'};
      const shown = 'אמר רבא הלכה כך אמר רבא מותר\nשורה אחרת';
      final second = shown.indexOf('אמר רבא', 1);
      final place = markerSelectionInLines(
        known: known,
        settings: settings,
        shown: shown,
        start: second,
        end: second + 'אמר רבא'.length,
      )!;
      expect(place, (lineStart: 4, lineEnd: 4, startColumn: 16));
      final d = draft(
        known,
        'אמר רבא',
        lineStart: place.lineStart,
        lineEnd: place.lineEnd,
        startColumn: place.startColumn,
      )!;
      expect(d.segments.single.start, 'אמר רבא הלכה כך '.length);
    });

    test('a selection over two lines is placed in both', () {
      const known = {2: 'ראשונה סוף', 3: 'תחילת השנייה'};
      const shown = 'ראשונה סוף\nתחילת השנייה';
      final place = markerSelectionInLines(
        known: known,
        settings: settings,
        shown: shown,
        start: shown.indexOf('סוף'),
        end: shown.indexOf('השנייה'),
      );
      expect(place, (lineStart: 2, lineEnd: 3, startColumn: 7));
    });

    test('shown text that is not the lines gives no place', () {
      expect(
        markerSelectionInLines(
          known: const {0: 'אלף בית', 1: 'גימל'},
          settings: settings,
          shown: 'אלף בית\nדלת',
          start: 0,
          end: 3,
        ),
        isNull,
      );
    });
  });

  group('the anchor is checked before it is saved', () {
    const line = 'אלף בית אלף גימל';
    test('a range that shows the selected letters passes', () {
      final range = const ReaderSelectionService().buildRangeAnchor(
        text: line,
        startGrapheme: 4,
        endGrapheme: 7,
        layer: 'source',
      )!;
      expect(
        markerRangeShowsSelection('ספר', 0, line, settings, range, 'בית'),
        isTrue,
      );
    });

    test('a range that shows other letters fails', () {
      final range = const ReaderSelectionService().buildRangeAnchor(
        text: line,
        startGrapheme: 0,
        endGrapheme: 3,
        layer: 'source',
      )!;
      expect(
        markerRangeShowsSelection('ספר', 0, line, settings, range, 'בית'),
        isFalse,
      );
    });
  });
}

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import '../../test_helpers/plugin_highlight_helpers.dart';

void main() {
  const target = (bookTitle: 'רש"י', bookUid: 'id:7', bookVersion: null);
  const line = 'אמר רבא הלכה כרבי עקיבא מחבירו ולא מחביריו';

  tearDown(clearTestHighlights);

  String shown(PluginHighlight highlight, String source) => source.characters
      .getRange(
        highlight.range.start.grapheme,
        highlight.range.end.grapheme,
      )
      .string;

  group('forSection', () {
    test('הדגשה ממוקמת בטקסט שהתצוגה מציגה, והרשומה אינה משתנה', () {
      final stored = setTestHighlight(
        line,
        'הלכה כרבי',
        bookId: target.bookTitle,
        bookUid: target.bookUid,
        section: 3,
      );
      const moved = 'הקדמה חדשה. $line';
      final painted = ReaderHighlights.forSection(
        target,
        3,
        sourceText: () => moved,
      );
      expect(shown(painted.single, moved), 'הלכה כרבי');
      final record = PluginHighlightRegistry.instance
          .getHighlights(ownerPluginId: kTestHighlightPlugin)
          .single;
      expect(record.version, stored.version);
      expect(record.range.start.grapheme, stored.range.start.grapheme);
    });

    test('מילים שאינן בטקסט אינן מצוירות במקום אחר', () {
      setTestHighlight(
        line,
        'הלכה כרבי',
        bookId: target.bookTitle,
        bookUid: target.bookUid,
        section: 3,
      );
      expect(
        ReaderHighlights.forSection(
          target,
          3,
          sourceText: () => 'אמר רבא אין זה נכון כלל וכלל',
        ),
        isEmpty,
      );
      expect(
        ReaderHighlights.forSection(target, 3, sourceText: () => ''),
        isEmpty,
      );
    });

    test('נוסח ביניים אינו משנה את המקום בנוסח האחרון', () {
      PluginHighlight set() => setTestHighlight(
        line,
        'הלכה כרבי',
        bookId: target.bookTitle,
        bookUid: target.bookUid,
        section: 3,
      );
      const last = 'תוספת, $line בשם אומרו';
      // הביניים דומה דיו כדי לעגן אליו, והקשר שלו כבר אינו זה שנשמר.
      for (final middle in [
        'ועוד הלכה כרבי עקיבא מחבירו ולא מחביריו',
        'אמר רבא הלכה כרבי',
        'אין כאן דבר',
      ]) {
        (int, int, bool) place({required bool through}) {
          set();
          if (through) {
            ReaderHighlights.reanchorSection(target, 3, sourceText: middle);
          }
          final painted = ReaderHighlights.forSection(
            target,
            3,
            sourceText: () => last,
          );
          ReaderHighlights.reanchorSection(target, 3, sourceText: last);
          final stored = PluginHighlightRegistry.instance
              .getHighlights(
                ownerPluginId: kTestHighlightPlugin,
                includeStale: true,
              )
              .single;
          clearTestHighlights();
          return (
            painted.firstOrNull?.range.start.grapheme ?? -1,
            stored.range.start.grapheme,
            stored.status == 'active',
          );
        }

        final direct = place(through: false);
        expect(place(through: true), direct, reason: middle);
        expect(direct.$1, direct.$2, reason: 'הציור והקפיצה מסכימים');
        expect(direct.$3, isTrue);
      }
    });

    test('בנייה חוזרת מקבלת את אותו מופע', () {
      setTestHighlight(
        line,
        'רבא',
        bookId: target.bookTitle,
        bookUid: target.bookUid,
        section: 3,
      );
      PluginHighlight painted() => ReaderHighlights.forSection(
        target,
        3,
        sourceText: () => line,
      ).single;
      expect(painted(), same(painted()));
    });
  });

  test('עמוד PDF ושורה בספר טקסט באותה זהות אינם מתערבבים', () {
    setTestHighlight(
      line,
      'רבא',
      bookId: target.bookTitle,
      bookUid: target.bookUid,
      page: 5,
      id: 'pdf',
    );
    setTestHighlight(
      line,
      'עקיבא',
      bookId: target.bookTitle,
      bookUid: target.bookUid,
      section: 5,
      id: 'text',
    );
    final pdf = PdfBook(title: target.bookTitle, path: '', id: 7);
    List<String> ids(List<PluginHighlight> highlights) => [
      for (final highlight in highlights) highlight.highlightId,
    ];
    expect(ids(ReaderHighlights.forSection(target, 5)), ['text']);
    expect(ids(ReaderHighlights.forPdfPage(pdf, 5)), ['pdf']);

    // עיגון השורה מחדש אינו נוגע בהדגשה של העמוד.
    ReaderHighlights.reanchorSection(target, 5, sourceText: 'טקסט אחר לגמרי');
    expect(ids(ReaderHighlights.forPdfPage(pdf, 5)), ['pdf']);
    expect(ReaderHighlights.forSection(target, 5), isEmpty);
  });

  test('קטע של כמה שורות: כל הדגשה במקומה בטקסט המחובר', () {
    const lines = [
      (section: 10, raw: 'אמר <b>רבא</b> דבר ראשון'),
      (section: 11, raw: 'ועוד אמר רבא דבר שני'),
    ];
    setTestHighlight(
      'ועוד אמר רבא דבר שני',
      'אמר רבא',
      bookId: target.bookTitle,
      bookUid: target.bookUid,
      section: 11,
    );
    final spans = readerLineSpans(
      lines,
      lines.map((line) => line.raw).join('<br>'),
    )!;
    final painted = ReaderHighlights.forLines(
      target,
      spans.joined,
      spans.lines,
    );
    final range = painted.single.range;
    expect(shown(painted.single, spans.joined), 'אמר רבא');
    expect(
      spans.joined.substring(range.start.utf16, range.end.utf16),
      'אמר רבא',
    );
    expect(range.start.utf16, spans.lines.last.start + 'ועוד '.length);
  });

  test('טקסט שאינו חיבור השורות אינו מתחלק לשורות', () {
    expect(
      readerLineSpans(const [(section: 1, raw: 'א')], 'א<br>ב'),
      isNull,
    );
  });

  test('מהדורה חלופית אינה מעגנת מחדש את הרשומות של הספר', () {
    setTestHighlight(line, 'רבא', bookId: 'ספר', section: 0);
    final registry = PluginHighlightRegistry.instance;
    for (final version in ['מהדורה אחרת', null]) {
      ReaderHighlights.reanchorSection(
        (bookTitle: 'ספר', bookUid: null, bookVersion: version),
        0,
        sourceText: 'נוסח אחר לגמרי',
      );
      expect(
        registry.getAllHighlights(bookId: 'ספר', sectionIndex: 0),
        version == null ? isEmpty : hasLength(1),
      );
    }
  });

  test('ניקוי שורה בספר טקסט אינו מנקה עמוד PDF באותו מספר', () {
    setTestHighlight(line, 'רבא', bookId: 'ספר', section: 5, id: 'text');
    setTestHighlight(line, 'רבא', bookId: 'ספר', page: 5, id: 'pdf');
    final registry = PluginHighlightRegistry.instance;
    registry.clearAll(
      ownerPluginId: kTestHighlightPlugin,
      bookId: 'ספר',
      sectionIndex: 5,
    );
    expect(
      registry
          .getHighlights(ownerPluginId: kTestHighlightPlugin)
          .map((highlight) => highlight.highlightId),
      ['pdf'],
    );
  });

  group('setHighlight בספר PDF', () {
    Map<String, dynamic> payload(Map<String, dynamic> place) {
      final range = setTestHighlight(
        line,
        'רבא',
        bookId: 'ספר',
        page: 1,
      ).range;
      return {
        'bookId': 'ספר',
        ...place,
        'range': range.toJson(),
        'style': {'backgroundColor': '#FFEB3B'},
      };
    }

    PluginHighlight set(Map<String, dynamic> place) =>
        PluginHighlightRegistry.instance.setHighlight(
          ownerPluginId: kTestHighlightPlugin,
          payload: payload(place),
        );

    test('pageNumber קובע את הקטע ונמסר בחזרה', () {
      expect(set({'pageNumber': 4}).toJson(), containsPair('pageNumber', 4));
      expect(set({'pageNumber': 4}).sectionIndex, 4);
      expect(set({'pageNumber': 4, 'sectionIndex': 4}).pageNumber, 4);
      expect(
        set({'sectionIndex': 4}).toJson().containsKey('pageNumber'),
        isFalse,
      );
    });

    test('עמוד שגוי, או שורה אחרת לצדו, נדחים', () {
      for (final place in [
        {'pageNumber': 0},
        {'pageNumber': '4'},
        {'pageNumber': 4, 'sectionIndex': 3},
      ]) {
        expect(
          () => set(place),
          throwsA(isA<PluginHighlightException>()),
          reason: '$place',
        );
      }
    });
  });
}

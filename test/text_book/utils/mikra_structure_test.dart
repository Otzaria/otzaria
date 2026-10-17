/// מצב קריאה רציף לספרי מקרא: פרקים ופסוקים בגליון, חיתוך רק בפתוחה ובשם ספר.
/// הנתונים סינתטיים (אותיות מדומות), במבנה השורות של המסד.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/mikra_structure.dart';
import 'package:otzaria/text_book/utils/reading_layout.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';

const String _pe = '<span class="mam-spi-pe">{פ}</span><br>';
const String _samekh = '<span class="mam-spi-samekh">{ס}</span><br>';

List<String> _book() => [
  '<h1>ספר</h1>', // 0
  '<h2>פרק א</h2>', // 1
  '(א) אבג דהו', // 2
  '(ב) זחט יכל $_samekh', // 3
  '(ג) מנס עפצ $_pe', // 4
  '(ד) קרש תאב', // 5
  '<h2>פרק ב</h2>', // 6
  '(א) גדה וזח', // 7
  '(ב) טיכ למנ $_pe', // 8
  '(ג) סעפ צקר', // 9
];

void main() {
  group('parseHebrewNumeral', () {
    test('אותיות לערך', () {
      expect(parseHebrewNumeral('א'), 1);
      expect(parseHebrewNumeral('יא'), 11);
      expect(parseHebrewNumeral('טו'), 15);
      expect(parseHebrewNumeral("ט״ז"), 16);
      expect(parseHebrewNumeral('קנ'), 150);
    });
  });

  group('MikraStructure.parse', () {
    test('מזהה ספר, פרקים ופסוקים', () {
      final m = MikraStructure.parse(_book())!;
      expect(m.bookTitleLines, [0]);
      expect(m.kindAt(1), MikraLineKind.chapterTitle);
      expect(m.isHiddenLine(1), isTrue);
      expect(m.isHiddenLine(2), isFalse);
      expect(m.lines[5].chapter, 1);
      expect(m.lines[9].chapter, 2);
      expect(m.lines[9].verse, 3);
    });

    test('הפרק מופיע בגליון רק בפסוק הראשון בו', () {
      final m = MikraStructure.parse(_book())!;
      expect(
        m.gutterLabelAt(2),
        const MikraGutterLabel(chapter: 'א', verse: 'א'),
      );
      expect(m.gutterLabelAt(3), const MikraGutterLabel(verse: 'ב'));
      expect(
        m.gutterLabelAt(7),
        const MikraGutterLabel(chapter: 'ב', verse: 'א'),
      );
      expect(m.gutterLabelAt(1), isNull);
      expect(m.gutterLabelAt(0), isNull);
    });

    test('פתוחה חותכת פסקה; סתומה אינה', () {
      final m = MikraStructure.parse(_book())!;
      expect(m.paragraphEndLines, [4, 8]);
      expect(m.setumaAt(3), isTrue);
      expect(m.petuchaAt(3), isFalse);
    });

    test('ספר שאינו במבנה כותרת/פרק/פסוק נשאר כמות שהוא', () {
      expect(
        MikraStructure.parse(['<h1>ספר</h1>', 'שורה חופשית', 'עוד שורה']),
        isNull,
      );
      expect(MikraStructure.parse(['(א) אבג', '(ב) דהו', '(ג) זחט']), isNull);
    });
  });

  group('mikraDisplayHtml', () {
    test('מסיר את מספר הפסוק ושומר על התגיות שלפניו', () {
      expect(stripMikraVersePrefix('(יא) אבג'), 'אבג');
      expect(stripMikraVersePrefix('<b>(ב)</b> אבג'), startsWith('<b>'));
    });

    test('פתוחה: בלי שבירת שורה וסימון באפור', () {
      final html = mikraDisplayHtml('(ג) מנס $_pe');
      expect(html, isNot(contains('<br')));
      expect(html, contains('{פ}'));
      expect(html, contains(kMikraMarkColor));
      expect(html, isNot(contains('(ג)')));
    });

    test('סתומה: ריווח ברצף ובלי שבירת שורה', () {
      final html = mikraDisplayHtml('(ב) זחט $_samekh');
      expect(html, isNot(contains('<br')));
      expect(html, contains('{ס}'));
      expect(html, endsWith('    '));
    });
  });

  group('כתיב וקרי', () {
    // הצורות שבמסד (בראשית ח, יז; לו, ה; במדבר כג, יג; ישעיהו כו, כ).
    const both =
        '(יז) <span class="mam-kq"><span class="mam-kq-k">(הוצא)</span> '
        '<span class="mam-kq-q">[הַיְצֵ֣א]</span></span> אִתָּ֑ךְ';
    const qereFirst =
        '(ה) <span class="mam-kq"><span class="mam-kq-q">[יְע֥וּשׁ]</span> '
        '<span class="mam-kq-k">(יעיש)</span></span> וְאֶת־יַעְלָ֖ם';
    const maqafInQere =
        '(יג) אבג <span class="mam-kq"><span class="mam-kq-k">(לך)</span> '
        '<span class="mam-kq-q">[לְכָה־]</span></span>נָּ֨א אִתִּ֜י';
    const maqafBetween =
        '(כ) עַד־<span class="mam-kq"><span class="mam-kq-k">(יעבור)</span>־'
        '<span class="mam-kq-q">[יַעֲבׇר־]</span></span>זָֽעַם׃';
    const ketivOnly = '(ב) אבג <span class="mam-kq-k">(אם)</span> דהו';
    const qereOnly = '(ג) אבג <span class="mam-kq-q">[בְּנֵ֣י]</span> דהו';
    const trivial = '(ד) <span class="mam-kq-trivial">אׇֽהֳלֹה֙</span> בַּתְּחִלָּ֔ה';

    String text(String html) =>
        mikraDisplayHtml(html).replaceAll(RegExp(r'<[^>]*>'), '');

    test('בגוף — הכתיב בלי סוגריים; הקרי אינו בגוף', () {
      expect(text(both), 'הוצא אִתָּ֑ךְ');
      expect(text(qereFirst), 'יעיש וְאֶת־יַעְלָ֖ם');
      expect(mikraQereOf(both), [
        const MikraQere(letterOffset: 0, qere: 'הַיְצֵ֣א'),
      ]);
      expect(mikraQereOf(qereFirst).single.qere, 'יְע֥וּשׁ');
    });

    test('מקף שבקרי — רווח; מקף בין הכתיב לקרי — נשאר', () {
      expect(text(maqafInQere), 'אבג לך נָּ֨א אִתִּ֜י');
      expect(mikraQereOf(maqafInQere).single.qere, 'לְכָה');
      expect(text(maqafBetween), 'עַד־יעבור־זָֽעַם׃');
      expect(mikraQereOf(maqafBetween).single.qere, 'יַעֲבׇר');
    });

    test('מיקום הכתיב — מספר האותיות שלפניו, בלי מספר הפסוק', () {
      expect(mikraQereOf(maqafInQere).single.letterOffset, 3);
      expect(mikraQereOf(maqafBetween).single.letterOffset, 2);
    });

    test('כתיב ולא קרי, וקרי ולא כתיב', () {
      expect(text(ketivOnly), 'אבג אם דהו');
      expect(mikraQereOf(ketivOnly), [
        const MikraQere(letterOffset: 3, note: kMikraKetivOnly),
      ]);
      expect(mikraDisplayHtml(qereOnly), contains(kMikraQereGap));
      expect(text(qereOnly), isNot(contains('בְּנֵ֣י')));
      expect(mikraQereOf(qereOnly), [
        const MikraQere(letterOffset: 3, qere: 'בְּנֵ֣י', note: kMikraQereOnly),
      ]);
    });

    test('קרי וכתיב זהים (trivial) — כמות שהוא, בלי גליון', () {
      expect(text(trivial), 'אׇֽהֳלֹה֙ בַּתְּחִלָּ֔ה');
      expect(mikraQereOf(trivial), isEmpty);
    });

    test('הקרי נשמר במבנה לפי השורה', () {
      final m = MikraStructure.parse([
        '<h1>ספר</h1>',
        '<h2>פרק א</h2>',
        '(א) אבג דהו',
        maqafInQere.replaceFirst('(יג)', '(ב)'),
      ])!;
      expect(m.qereAt(2), isEmpty);
      expect(m.qereAt(3).single.qere, 'לְכָה');
    });
  });

  group('נקוד על', () {
    // נקודה עליונה על כל אות מנוקדת (U+05C4), ותחתונה (U+05C5).
    const line = '(ד) אבג ד\u05C4ה\u05C4ו זח\u05C5ט';

    test('הנקודות מוסרות מן הטקסט המוצג', () {
      final html = mikraDisplayHtml(line);
      expect(html, isNot(contains('\u05C4')));
      expect(html, isNot(contains('\u05C5')));
      expect(html, 'אבג דהו זחט');
    });

    test('מקום כל נקודה לפי האות שלה', () {
      expect(mikraNekudotOf(line), const [
        MikraNekuda(letterOffset: 3),
        MikraNekuda(letterOffset: 4),
        MikraNekuda(letterOffset: 7, above: false),
      ]);
      expect(mikraNekudotOf('(א) אבג'), isEmpty);
    });

    test('הנקודות נשמרות במבנה לפי השורה', () {
      final m = MikraStructure.parse(['<h1>ספר</h1>', '<h2>פרק א</h2>', line])!;
      expect(m.nekudotAt(2), hasLength(3));
      expect(m.nekudotAt(1), isEmpty);
    });
  });

  group('ReadingLayout', () {
    test('ללא splitAfter — כמו קודם: שורת שבירה היא פריט לבדה', () {
      final layout = ReadingLayout.continuous(
        lineCount: 10,
        breakLines: [0, 6],
      );
      expect(
        [for (var i = 0; i < layout.itemCount; i++) layout.firstLineOf(i)],
        [0, 1, 6, 7],
      );
    });

    test('מקרא: רק שם הספר שובר, והפתוחה חותכת אחריה', () {
      final m = MikraStructure.parse(_book())!;
      final layout = ReadingLayout.continuous(
        lineCount: _book().length,
        breakLines: m.bookTitleLines,
        splitAfterLines: m.paragraphEndLines,
      );
      final starts = [
        for (var i = 0; i < layout.itemCount; i++) layout.firstLineOf(i),
      ];
      // ספר | שורות 1–4 (פרק א ועד הפתוחה) | שורות 5–8 (חוצה פרק) | שורה 9
      expect(starts, [0, 1, 5, 9]);
      // כותרת פרק ב באמצע פסקה, לא שוברת אותה.
      expect(layout.itemForLine(6), layout.itemForLine(5));
    });

    test('splitAfter על השורה האחרונה אינו יוצר פריט ריק', () {
      final layout = ReadingLayout.continuous(
        lineCount: 3,
        breakLines: const [],
        splitAfterLines: const [2],
      );
      expect(layout.itemCount, 1);
    });
  });

  group('גליון', () {
    testWidgets('הקרי בגובה שורת התצוגה שבה הכתיב', (tester) async {
      // שורה ארוכה שנשברת לכמה שורות תצוגה; כתיב בתחילתה ואחד בסופה.
      const words =
          'אבג דהו זחט יכל מנס עפצ קרש תאב גדה וזח טיכ למנ סעפ צקר '
          'אבג דהו זחט יכל מנס עפצ קרש תאב גדה וזח טיכ למנ סעפ צקר';
      final letters = RegExp('[\u05D0-\u05EA]').allMatches(words).length;
      final lines = [
        ReaderParagraphLineData(
          lineIndex: 2,
          range: const TextRange(start: 0, end: words.length),
          qere: [
            const MikraQere(letterOffset: 3, qere: 'קרי'),
            MikraQere(letterOffset: letters - 3, note: kMikraKetivOnly),
          ],
        ),
      ];
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: 160,
              child: ReaderParagraphLines(
                lines: lines,
                qereStyle: const TextStyle(fontSize: 10),
                child: const Text(words, style: TextStyle(fontSize: 14)),
              ),
            ),
          ),
        ),
      );
      final render = tester.renderObject<RenderReaderParagraphLines>(
        find.byType(ReaderParagraphLines),
      );
      final entries = render.qereEntries();
      expect(entries.map((e) => e.qere.qere ?? e.qere.note), [
        'קרי',
        kMikraKetivOnly,
      ]);
      expect(entries.first.top, 0);
      // הכתיב השני בשורת התצוגה האחרונה, מתחת לראשון.
      expect(entries.last.top, greaterThan(entries.first.bottom - 1));
      expect(entries.last.bottom, closeTo(render.size.height, 1));
    });

    testWidgets('ציון לכל שורת תצוגה; פסוקים באותה שורה — טווח', (
      tester,
    ) async {
      const text =
          'אבג דהו זחט יכל מנס עפצ קרש תאב גדה וזח טיכ למנ סעפ צקר '
          'אבג דהו זחט יכל מנס עפצ קרש תאב גדה וזח טיכ למנ סעפ צקר';
      // שלושה פסוקים: הראשון והשני קצרים (שורה אחת), השלישי ארוך.
      const first = 'אבג דהו';
      const second = ' זחט יכל';
      const third = ' $text';
      final lines = [
        const ReaderParagraphLineData(
          lineIndex: 2,
          range: TextRange(start: 0, end: first.length),
          gutter: MikraGutterLabel(chapter: 'א', verse: 'א'),
        ),
        ReaderParagraphLineData(
          lineIndex: 3,
          range: TextRange(
            start: first.length + 1,
            end: first.length + second.length,
          ),
          gutter: const MikraGutterLabel(verse: 'ב'),
        ),
        ReaderParagraphLineData(
          lineIndex: 4,
          range: TextRange(
            start: first.length + second.length + 1,
            end: first.length + second.length + third.length,
          ),
          gutter: const MikraGutterLabel(verse: 'ג'),
        ),
      ];
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: 160,
              child: ReaderParagraphLines(
                lines: lines,
                gutterStyle: const TextStyle(fontSize: 10),
                child: const Text(
                  first + second + third,
                  style: TextStyle(fontSize: 16, height: 1.5),
                ),
              ),
            ),
          ),
        ),
      );
      final render = tester.renderObject<RenderReaderParagraphLines>(
        find.byType(ReaderParagraphLines),
      );
      final entries = render.gutterEntries();
      // הפסוקים א׳ וב׳ באותה שורה → ציון אחד שהוא טווח; ג׳ מתחיל באותה שורה
      // או מתחתיה, ואין שני ציונים באותו גובה.
      expect(entries.first.first.chapter, 'א');
      expect(entries.first.top, 0);
      final tops = entries.map((e) => e.top).toList();
      expect(tops.toSet().length, tops.length);
      expect(entries.length, lessThanOrEqualTo(3));
    });
  });

  group('שימור מזהי השורות', () {
    test('הפריסה מחלקת את כל שורות המקור לפריטים רצופים, בלי חפיפה', () {
      final content = _book();
      final m = MikraStructure.parse(content)!;
      final layout = ReadingLayout.continuous(
        lineCount: content.length,
        breakLines: m.bookTitleLines,
        splitAfterLines: m.paragraphEndLines,
      );
      var expected = 0;
      for (var item = 0; item < layout.itemCount; item++) {
        expect(layout.firstLineOf(item), expected);
        expected = layout.lastLineOf(item) + 1;
      }
      expect(expected, content.length);
      for (var line = 0; line < content.length; line++) {
        final item = layout.itemForLine(line);
        expect(layout.firstLineOf(item) <= line, isTrue);
        expect(line <= layout.lastLineOf(item), isTrue);
      }
    });

    test('הניתוח והתצוגה אינם משנים את שורות המקור', () {
      final content = List<String>.unmodifiable(_book());
      final before = List<String>.of(content);
      final m = MikraStructure.parse(content)!;
      for (var i = 0; i < content.length; i++) {
        mikraDisplayHtml(content[i]);
      }
      expect(content, before);
      // כותרת הפרק נשארת שורה במקומה (מוסתרת בתצוגה), לא נמחקת ולא מוזזת.
      expect(m.lines.length, content.length);
      expect(m.kindAt(1), MikraLineKind.chapterTitle);
    });
  });
}

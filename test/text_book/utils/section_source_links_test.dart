import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/text_book/utils/section_source_links.dart';

const _bookKey = 'source-book-key';

Link _source({
  int sourceLine = 2,
  String title = 'שולחן ערוך יורה דעה',
  int targetLine = 1,
  int? targetEnd,
  int rank = 2,
  BookSource source = BookSource.official,
  String type = LinkTypes.source,
}) => Link(
  heRef: 'שולחן ערוך יורה דעה, א, א',
  index1: sourceLine,
  path2: title,
  index2: targetLine,
  index2End: targetEnd,
  connectionType: type,
  targetCategoryId: 3,
  targetBookId: 383,
  targetFileType: 'text',
  targetSource: source,
  baseProvenance: rank,
);

String _url(String value) => html
    .parseFragment(value)
    .querySelector('a.section-source')!
    .attributes['href']!;

void main() {
  group('בחירת מקור לפי קשרי הספרייה', () {
    test('יחס בסיס מוצהר גובר על קישור צדדי ועל מפרש', () {
      final base = _source();
      expect(
        declaredSectionSourceForLine([
          _source(title: 'ציטוט צדדי', rank: 0),
          _source(title: 'מפרש אחר', type: LinkTypes.commentary),
          base,
        ]),
        same(base),
      );
      expect(declaredSectionSourceForLine(null), isNull);
    });

    test('מקור בדירוג בלתי מוכר אינו מסתיר בסיס מוצהר', () {
      final base = _source();
      expect(
        declaredSectionSourceForLine([
          base,
          _source(title: 'מקור בלתי מוכר', rank: 3),
        ]),
        same(base),
      );
    });

    test('שני מקורות שונים אינם יעד אוטומטי', () {
      expect(
        declaredSectionSourceForLine([_source(), _source(title: 'מקור אחר')]),
        isNull,
      );
    });

    test('קישור COMMENTARY הפוך בדרגה 0 אינו מזהה בסיס מוצהר', () {
      final tur = _source(title: 'טור חושן משפט', rank: 0);
      final maharik = _source(title: 'שו״ת מהרי״ק', rank: 0);
      final quotation = _source(
        title: 'שו״ת מהרי״ק',
        rank: 0,
        type: LinkTypes.linker,
      );
      expect(declaredSectionSourceForLine([tur, maharik, quotation]), isNull);
      expect(declaredSectionSourceForLine([maharik, quotation]), isNull);
    });

    test('כפל רשומות של אותו יעד אינו עמימות', () {
      final first = _source();
      expect(declaredSectionSourceForLine([first, _source()]), same(first));
    });

    test('המסד והטווח הם חלק מזהות יעד המקור', () {
      for (final other in [
        _source(source: BookSource.attached('external')),
        _source(source: BookSource.user),
        _source(targetEnd: 2),
      ]) {
        expect(declaredSectionSourceForLine([_source(), other]), isNull);
      }
    });

    test('מקור עם טווח או כתובת לא תקינים אינו מוצג', () {
      for (final link in [
        _source(targetLine: 0),
        _source(targetLine: 2, targetEnd: 1),
        _source(title: ''),
      ]) {
        expect(declaredSectionSourceForLine([link]), isNull);
      }
    });
  });

  group('שורת התוכן של החלוקה', () {
    test('סמן מוזרק שייך לשורה שלו, לא למספר המודפס', () {
      expect(sectionSourceLine(['טקסט', 'תוכן'], 1, marker: 'סעיף ג'), 1);
    });

    test('כותרת מוצאת פסקה ראשונה ומדלגת על רווחי HTML', () {
      expect(
        sectionSourceLine([
          '<h3 class="part"><b>סעיף ג</b></h3>',
          ' ',
          '<br>',
          '&nbsp;',
          '<p>תוכן הסעיף</p>',
        ], 0),
        4,
      );
    });

    test('חיפוש אחרי הכותרת נעצר בתחילת טווח שטרם נטען', () {
      final visited = <int>[];
      expect(
        sectionSourceLine(
          ['<h3>סעיף ג</h3>', '', '', 'תוכן מסעיף אחר'],
          0,
          isLineLoaded: (line) {
            visited.add(line);
            return line != 2;
          },
        ),
        isNull,
      );
      expect(visited, [1, 2]);
    });

    test('כותרת נוספת עוצרת גם כשלא נמצא תוכן לפניה', () {
      for (var level = 1; level <= 6; level++) {
        expect(
          sectionSourceLine([
            '<h3>סעיף ג</h3>',
            '<br>',
            '<h$level>חלוקה אחרת</h$level>',
            'תוכן אחר',
          ], 0),
          isNull,
        );
      }
    });

    test('כותרת ספר, שורה רגילה וטווח מחוץ לספר אינם חלוקה לחיצה', () {
      for (final lines in [
        ['<h1>ספר</h1>', 'תוכן'],
        ['טקסט רגיל', 'תוכן'],
        ['<h3>כותרת ללא תוכן</h3>'],
        ['<h3>כותרת</h3> תוספת', 'תוכן'],
      ]) {
        expect(sectionSourceLine(lines, 0), isNull);
      }
      expect(sectionSourceLine(['תוכן'], -1, marker: 'א'), isNull);
      expect(sectionSourceLine(['תוכן'], 1, marker: 'א'), isNull);
    });
  });

  group('קישור הסמן והכותרת', () {
    test('סעיפים א–ה נפתחים לפי הקשר הסמנטי, כולם בסעיף א של הבסיס', () {
      final lines = ['פירוש א', 'פירוש ב', 'פירוש ג', 'פירוש ד', 'פירוש ה'];
      for (var line = 0; line < lines.length; line++) {
        final source = _source(sourceLine: line + 1);
        final label = ['א', 'ב', 'ג', 'ד', 'ה'][line];
        final rendered = decorateSectionSource(
          html: lines[line],
          lines: lines,
          lineIndex: line,
          marker: label,
          sourceBookKey: _bookKey,
          sourceAt: (index) => index == line ? source : null,
        );
        final url = _url(rendered);
        expect(Uri.parse(url).queryParameters['sourceLine'], '$line');
        expect(
          sectionSourceLinkFromUrl(url, (_) => source, sourceBookKey: _bookKey),
          same(source),
        );
        expect(source.index2, 1);
        expect(html.parseFragment(rendered).text, '[$label] ${lines[line]}');
      }
    });

    test('תג הכותרת, תכונותיו וההדגשה נשמרים', () {
      const heading = ' <h3 id="seif" class="part"><b>סעיף ג</b></h3> ';
      final source = _source();
      final rendered = decorateSectionSource(
        html: heading,
        lines: [heading, 'תוכן'],
        lineIndex: 0,
        sourceBookKey: _bookKey,
        sourceAt: (line) => line == 1 ? source : null,
      );
      final fragment = html.parseFragment(rendered);
      final h3 = fragment.querySelector('h3')!;
      expect(h3.attributes, {'id': 'seif', 'class': 'part'});
      expect(h3.querySelector('a.section-source > b')?.text, 'סעיף ג');
      expect(Uri.parse(_url(rendered)).queryParameters['sourceLine'], '1');
      expect(
        sectionSourceLinkFromUrl(
          _url(rendered),
          (_) => source,
          sourceBookKey: _bookKey,
        ),
        same(source),
      );
    });

    test('כותרת דף מעל כמה דיבורים מקשרת לכל הדף (issue #6967)', () {
      const heading = '<h3>דף ב עמוד א</h3>';
      final lines = [
        heading,
        'דיבור א',
        'דיבור ב',
        'דיבור ג',
        '<h3>דף ב עמוד ב</h3>',
        'דיבור ד',
      ];
      final sources = {
        1: _source(sourceLine: 2, targetLine: 3),
        2: _source(sourceLine: 3, targetLine: 5, targetEnd: 6),
        3: _source(sourceLine: 4, targetLine: 9),
        5: _source(sourceLine: 6, targetLine: 12),
      };
      final rendered = decorateSectionSource(
        html: heading,
        lines: lines,
        lineIndex: 0,
        sourceBookKey: _bookKey,
        sourceAt: (line) => sources[line],
      );
      final link = sectionSourceLinkFromUrl(
        _url(rendered),
        (line) => sources[line],
        sourceBookKey: _bookKey,
      );
      expect(link?.path2, sources[1]!.path2);
      expect((link?.index2, link?.index2End), (3, 9));
    });

    test('סמן סעיף תחת כותרת סימן מקשר רק לסעיף שלו, והכותרת לכל הסימן', () {
      // כמו בט"ז: <h2>סימן א</h2> ומתחתיו סעיפים (א), (ב) עם סמנים מוזרקים.
      const heading = '<h2>סימן א</h2>';
      final lines = [heading, '(א) דיבור', '(ב) דיבור'];
      final sources = {
        1: _source(sourceLine: 2, targetLine: 5),
        2: _source(sourceLine: 3, targetLine: 9),
      };
      final seif = decorateSectionSource(
        html: '(ב) דיבור',
        lines: lines,
        lineIndex: 2,
        marker: 'ב',
        sourceBookKey: _bookKey,
        sourceAt: (line) => sources[line],
      );
      expect(
        sectionSourceLinkFromUrl(
          _url(seif),
          (line) => sources[line],
          sourceBookKey: _bookKey,
        ),
        same(sources[2]),
      );
      final siman = decorateSectionSource(
        html: heading,
        lines: lines,
        lineIndex: 0,
        sourceBookKey: _bookKey,
        sourceAt: (line) => sources[line],
      );
      final link = sectionSourceLinkFromUrl(
        _url(siman),
        (line) => sources[line],
        sourceBookKey: _bookKey,
      );
      expect((link?.index2, link?.index2End), (5, 9));
    });

    test('דיבור המקושר לספר אחר אינו מרחיב את טווח הכותרת', () {
      const heading = '<h3>דף ב עמוד א</h3>';
      final first = _source(targetLine: 3);
      final sources = {
        1: first,
        2: _source(targetLine: 40, source: BookSource.user),
      };
      final rendered = decorateSectionSource(
        html: heading,
        lines: [heading, 'דיבור א', 'דיבור ב'],
        lineIndex: 0,
        sourceBookKey: _bookKey,
        sourceAt: (line) => sources[line],
      );
      expect(
        sectionSourceLinkFromUrl(
          _url(rendered),
          (line) => sources[line],
          sourceBookKey: _bookKey,
        ),
        same(first),
      );
    });

    test('כותרת שסוף הסעיף שלה טרם נטען אינה מקבלת קישור חלקי', () {
      const heading = '<h3>דף ב עמוד א</h3>';
      expect(
        decorateSectionSource(
          html: heading,
          lines: [heading, 'דיבור א', 'דיבור ב'],
          lineIndex: 0,
          sourceBookKey: _bookKey,
          sourceAt: (_) => _source(),
          isLineLoaded: (line) => line != 2,
        ),
        heading,
      );
    });

    test('לא נוצר קישור מקונן ולא עוטפים כותרות משולבות', () {
      for (final heading in [
        '<h3><a href="https://example.com">סעיף ג</a></h3>',
        '<h3>סעיף ג<h4>תת סעיף</h4></h3>',
        '<h3>סעיף ג</h3><h3>סעיף ד</h3>',
      ]) {
        expect(
          decorateSectionSource(
            html: heading,
            lines: [heading, 'תוכן'],
            lineIndex: 0,
            sourceBookKey: _bookKey,
            sourceAt: (_) => _source(),
          ),
          heading,
        );
      }
    });

    test('מקור חסר משאיר סמן מודגש וכותרת רגילה', () {
      expect(
        decorateSectionSource(
          html: 'תוכן',
          lines: ['תוכן'],
          lineIndex: 0,
          marker: 'סעיף ג',
          sourceBookKey: _bookKey,
          sourceAt: (_) => null,
        ),
        prependSectionMarker('תוכן', 'סעיף ג'),
      );
      const heading = '<h3>סעיף ג</h3>';
      expect(
        decorateSectionSource(
          html: heading,
          lines: [heading, 'תוכן'],
          lineIndex: 0,
          sourceBookKey: _bookKey,
          sourceAt: (_) => null,
        ),
        heading,
      );
    });

    test('סמן נכנס לאחר עוגנים קיימים בלי לשנות את HTML התוכן', () {
      const anchored = '<span data-offset="0">א</span><b>תוכן</b>';
      final rendered = decorateSectionSource(
        html: anchored,
        lines: ['תוכן'],
        lineIndex: 0,
        marker: 'ג',
        sourceBookKey: _bookKey,
        sourceAt: (_) => _source(sourceLine: 1),
      );
      expect(rendered.endsWith(anchored), isTrue);
      expect(
        html.parseFragment(rendered).querySelectorAll('[data-offset]'),
        hasLength(1),
      );
    });

    test('תווים מיוחדים בזהות המקור נשמרים דרך URI ו-HTML', () {
      final source = _source(title: 'ספר "מיוחד" & <מקור>');
      final rendered = decorateSectionSource(
        html: 'תוכן',
        lines: ['תוכן'],
        lineIndex: 0,
        marker: 'ג',
        sourceBookKey: _bookKey,
        sourceAt: (_) => source,
      );
      final fragment = html.parseFragment(rendered);
      expect(fragment.querySelectorAll('a'), hasLength(1));
      expect(
        sectionSourceLinkFromUrl(
          _url(rendered),
          (_) => source,
          sourceBookKey: _bookKey,
        ),
        same(source),
      );
      expect(fragment.querySelector('מקור'), isNull);
    });
  });

  group('פתרון חוזר של יעד ישן', () {
    test('שינוי, הסרה או עמימות ביעד משאירים URL ישן ללא פעולה', () {
      final source = _source();
      final url = _url(
        decorateSectionSource(
          html: 'תוכן',
          lines: ['תוכן'],
          lineIndex: 0,
          marker: 'ג',
          sourceBookKey: _bookKey,
          sourceAt: (_) => source,
        ),
      );
      expect(
        sectionSourceLinkFromUrl(url, (_) => source, sourceBookKey: _bookKey),
        same(source),
      );
      expect(
        sectionSourceLinkFromUrl(url, (_) => null, sourceBookKey: _bookKey),
        isNull,
      );
      expect(
        sectionSourceLinkFromUrl(
          url,
          (_) => _source(targetLine: 2),
          sourceBookKey: _bookKey,
        ),
        isNull,
      );
      expect(
        sectionSourceLinkFromUrl(
          url,
          (_) => _source(source: BookSource.attached('different')),
          sourceBookKey: _bookKey,
        ),
        isNull,
      );
    });

    test('אותו יעד בשורה זהה בספר אחר אינו מפעיל כתובת ישנה', () {
      final source = _source();
      final url = _url(
        decorateSectionSource(
          html: 'תוכן',
          lines: ['תוכן'],
          lineIndex: 0,
          marker: 'ג',
          sourceBookKey: _bookKey,
          sourceAt: (_) => source,
        ),
      );
      expect(
        sectionSourceLinkFromUrl(
          url,
          (_) => source,
          sourceBookKey: 'other-source-book',
        ),
        isNull,
      );
    });

    test('קישור סעיף דורש הצהרה גם כשהיעד עצמו לא השתנה', () {
      final declared = _source();
      final url = _url(
        decorateSectionSource(
          html: 'תוכן',
          lines: ['תוכן'],
          lineIndex: 0,
          marker: 'סעיף ג',
          sourceBookKey: _bookKey,
          sourceAt: (_) => declared,
        ),
      );
      for (final link in [
        _source(rank: 0),
        _source(rank: 1),
        _source(rank: 3),
        _source(type: LinkTypes.reference),
      ]) {
        expect(link.contentIdentityKey, declared.contentIdentityKey);
        expect(
          sectionSourceLinkFromUrl(url, (_) => link, sourceBookKey: _bookKey),
          isNull,
        );
        expect(
          decorateSectionSource(
            html: 'תוכן',
            lines: ['תוכן'],
            lineIndex: 0,
            marker: 'סעיף ג',
            sourceBookKey: _bookKey,
            sourceAt: (_) => link,
          ),
          prependSectionMarker('תוכן', 'סעיף ג'),
        );
        const heading = '<h3>סעיף ג</h3>';
        expect(
          decorateSectionSource(
            html: heading,
            lines: [heading, 'תוכן'],
            lineIndex: 0,
            sourceBookKey: _bookKey,
            sourceAt: (_) => link,
          ),
          heading,
        );
      }
    });

    test('URL זר, חסר או שלילי אינו פותר שורה אחרת', () {
      final visited = <int>[];
      for (final url in [
        'https://example.com',
        'otzaria://inline-link?sourceLine=0',
        'otzaria://anchor?ref=0_0',
        'otzaria://anchor?sourceLine=-1',
        'otzaria://anchor?sourceLine=not-a-number',
        'otzaria://anchor?sourceBook=$_bookKey&sourceLine=0&sourceTarget=stale',
      ]) {
        expect(
          sectionSourceLinkFromUrl(url, (line) {
            visited.add(line);
            return _source();
          }, sourceBookKey: _bookKey),
          isNull,
        );
      }
      expect(visited, [0]);
    });
  });
}

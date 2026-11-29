import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/file/toc_parser.dart';
import 'package:otzaria/utils/text/ref_helper.dart';

// אורקל: זיהוי הכותרות הקודם, שהוריד אותיות לכל שורה והריץ regex על כולן.
List<(String, int, int)> _oracleHeaders(String content) {
  final lines = content.split('\n');
  final headers = <(String, int, int)>[];
  for (int i = 0; i < lines.length; i++) {
    final line = lines[i].trimLeft();
    final md = RegExp(r'^(#{1,6})\s+(.+?)\s*$').firstMatch(line);
    if (md != null) {
      final text = md.group(2)!.trim();
      if (text.isNotEmpty) headers.add((text, i, md.group(1)!.length));
      continue;
    }
    final lower = line.toLowerCase();
    if (lower.startsWith('<h') && lower.length > 3) {
      final c = lower[2];
      final code = c.codeUnitAt(0);
      if (code >= '1'.codeUnitAt(0) && code <= '6'.codeUnitAt(0)) {
        if (isTocExcludedHeadingLine(lower)) continue;
        final text = line.replaceAll(RegExp(r'<[^>]*>'), '').trim();
        if (text.isNotEmpty) headers.add((text, i, int.tryParse(c) ?? 1));
        continue;
      }
    }
  }
  return headers;
}

List<(String, int, int)> _flatten(List<TocEntry> entries) => [
  for (final entry in entries) ...[
    (entry.text, entry.index, entry.level),
    ..._flatten(entry.children),
  ],
];

void main() {
  group('TocParser.parseEntriesFromContent', () {
    test('parses HTML headings with leading whitespace', () {
      final content = '''
        <h1>כותרת ראשית</h1>
        טקסט רגיל
          <h2>כותרת משנה</h2>
        עוד טקסט
      ''';

      final toc = TocParser.parseEntriesFromContent(content);

      expect(toc.length, 1);
      expect(toc.first.text, 'כותרת ראשית');
      expect(toc.first.level, 1);
      expect(toc.first.children.length, 1);
      expect(toc.first.children.first.text, 'כותרת משנה');
      expect(toc.first.children.first.level, 2);
    });

    test('כותרת עם $kTocExcludeAttr מדולגת (תוכן עניינים מוטמע קובע)', () {
      final content =
          '<h1>ראשית</h1>\n'
          '<h2 $kTocExcludeAttr>כותרת עיצובית</h2>\n'
          '<h2>כותרת אמיתית</h2>';

      final toc = TocParser.parseEntriesFromContent(content);

      expect(toc.length, 1);
      expect(toc.first.children.map((e) => e.text), ['כותרת אמיתית']);
    });

    for (var level = 1; level <= 6; level++) {
      test('h$level אינו מצרף לתווית טקסט שאחרי התג הסוגר', () {
        final content =
            '\r\n\t<h$level><b>כותרת $level</b></h$level>'
            'פסקת גוף <b>מודגשת</b>\r\n'
            '<h$level>הכותרת הבאה</h$level>\r\n';

        expect(_flatten(TocParser.parseEntriesFromContent(content)), [
          ('כותרת $level', 1, level),
          ('הכותרת הבאה', 2, level),
        ]);
      });
    }

    test('גבול הכותרת תומך במאפיינים, אותיות גדולות ורווח בתג הסוגר', () {
      const content =
          '<H4 class="heading">כותרת İ <em>ארבע</em></h4 \t>'
          '<p>גוף הפסקה</p>';

      expect(_flatten(TocParser.parseEntriesFromContent(content)), [
        ('כותרת İ ארבע', 0, 4),
      ]);
    });

    test('הכותרת הראשונה בשורה אינה כוללת כותרת נוספת הצמודה אליה', () {
      final toc = TocParser.parseEntriesFromContent(
        '<h4>ראשונה</h4><h4>שנייה</h4>גוף',
      );

      expect(_flatten(toc), [('ראשונה', 0, 4)]);
    });

    test('גוף שאחרי כותרת ריקה אינו הופך לכותרת בעצמו', () {
      final toc = TocParser.parseEntriesFromContent(
        '<h4><b> </b></h4>גוף\n<h4>כותרת בהמשך</h4>',
      );

      expect(_flatten(toc), [('כותרת בהמשך', 1, 4)]);
    });

    test('הגבול משמר entities ומסיר הערות שוליים רק מתוכן הכותרת', () {
      final toc = TocParser.parseEntriesFromContent(
        '<h4><b>פרק &lt;א&gt;</b> &amp;'
        '<sup class="footnote-marker">1</sup>'
        '<i class="footnote">הערה <i>מקוננת</i></i> סוף</h4>'
        'גוף<sup class="footnote-marker">2</sup>'
        '<i class="footnote">הערת גוף</i>',
      );

      expect(toc.single.text, 'פרק &lt;א&gt; &amp; סוף');
    });

    test('מעבר שורה פנימי ותג סגירה ברמה אחרת נשארים בתוך הכותרת', () {
      final toc = TocParser.parseEntriesFromContent(
        '<h4>כותרת<br> המשך</h3> וסוף &lt;/h4&gt;</h4>גוף',
      );

      expect(toc.single.text, 'כותרת המשך וסוף &lt;/h4&gt;');
    });

    test('כותרות ללא תג סגירה תואם שומרות על פירוש השורה הקיים', () {
      const content =
          '<h4>ללא סגירה\n'
          '<h4>סגירה ברמה אחרת</h3> והמשך\n'
          '<h4>כותרת בשורה הראשונה\n'
          'גוף בשורה השנייה</h4>';

      expect(_flatten(TocParser.parseEntriesFromContent(content)), [
        ('ללא סגירה', 0, 4),
        ('סגירה ברמה אחרת והמשך', 1, 4),
        ('כותרת בשורה הראשונה', 2, 4),
      ]);
    });

    test('הכותרות המתוקנות שומרות על ההיררכיה ונתיב המיקום', () {
      final toc = TocParser.parseEntriesFromContent(
        '<h1>ספר</h1>גוף\n'
        '<h2>פרק א</h2>גוף\n'
        '<h4>סעיף א</h4>גוף\n'
        'המשך הפסקה\n'
        '<h2>פרק ב</h2>גוף',
      );

      expect(flattenToc(toc).map((entry) => entry.index), [0, 1, 2, 4]);
      expect(refFromTocList(3, toc), 'ספר, פרק א, סעיף א');
      expect(refFromTocList(4, toc), 'ספר, פרק ב');
    });

    test('parses Markdown headings (#..######)', () {
      final content = '''
# פרק א
טקסט
## סעיף א
עוד טקסט
### תת סעיף
      ''';

      final toc = TocParser.parseEntriesFromContent(content);

      expect(toc.length, 1);
      expect(toc.first.text, 'פרק א');
      expect(toc.first.level, 1);
      expect(toc.first.children.length, 1);
      expect(toc.first.children.first.text, 'סעיף א');
      expect(toc.first.children.first.level, 2);
      expect(toc.first.children.first.children.length, 1);
      expect(toc.first.children.first.children.first.text, 'תת סעיף');
      expect(toc.first.children.first.children.first.level, 3);
    });

    test('כותרת אחרי דילוג רמה נתלית בכותרת הקודמת הקרובה ברמה נמוכה יותר', () {
      // המבנה של "סוד קיומנו או המחנך": h3 לפני הפרק הראשון, ואז h2 ו-h4.
      const content =
          '<h1>ספר</h1>\n'
          '<h3>הקדמה</h3>\n'
          '<h2>פרק א</h2>\n'
          '<h4>ברכה</h4>\n'
          '<h2>פרק ב</h2>\n'
          '<h4>ניסן</h4>\n'
          'טקסט';

      final toc = TocParser.parseEntriesFromContent(content);
      final flat = flattenToc(toc);

      expect(flat.map((e) => e.index), [0, 1, 2, 3, 4, 5]);
      expect(flat[1].parent?.text, 'ספר');
      expect(flat[3].parent?.text, 'פרק א');
      expect(flat[5].parent?.text, 'פרק ב');
      expect(refFromTocList(6, toc), 'ספר, פרק ב, ניסן');
    });

    test('does not treat hash-without-space as heading', () {
      final content = '###בלי רווח\nטקסט';
      final toc = TocParser.parseEntriesFromContent(content);
      expect(toc, isEmpty);
    });

    test(
      'מהכותרת יורדת רק ההערה; מספרים ו-<sup> רגיל נשארים (issue #3320)',
      () {
        final toc = TocParser.parseEntriesFromContent(
          '<h2>פרק 1 שנת 1948 x<sup>2</sup>'
          '<sup class="footnote-marker">3</sup><i class="footnote">גוף</i>'
          ' סוף</h2>\n'
          '<h2>פרק 2<sup>*</sup></h2>',
        );
        expect(toc.map((e) => e.text), ['פרק 1 שנת 1948 x2 סוף', 'פרק 2*']);
      },
    );

    test('הסרת הערה שומרת entities ותגי עיצוב רגילים בכותרת', () {
      for (final note in [
        '',
        '<sup class="footnote-marker">1</sup>'
            '<i class="footnote">הערה <i>מקוננת</i> זנב</i>',
      ]) {
        final toc = TocParser.parseEntriesFromContent(
          '<h2><i>פרק &lt;א&gt;</i> &amp;$note סוף</h2>',
        );
        expect(toc.single.text, 'פרק &lt;א&gt; &amp; סוף');
      }
    });

    test('זהה לזיהוי הקודם על שורות אקראיות (perf)', () {
      const pieces = [
        '#',
        '##',
        '#######',
        ' ',
        '\t',
        '\r',
        '<h',
        '<H',
        '1',
        '3',
        '6',
        '7',
        '0',
        '>',
        '</h1>',
        '<b>',
        'r>',
        ' data-toc="none"',
        ' DATA-TOC="NONE"',
        'İ',
        'א',
        'כותרת',
        'x',
      ];
      final random = Random(11);
      for (var round = 0; round < 300; round++) {
        final content = [
          for (var line = 0; line < 30; line++)
            [
              for (var i = random.nextInt(8); i > 0; i--)
                pieces[random.nextInt(pieces.length)],
            ].join(),
        ].join('\n');
        expect(
          _flatten(TocParser.parseEntriesFromContent(content)),
          _oracleHeaders(content),
          reason: content,
        );
      }
    });

    test('every first code unit of a line matches the oracle (perf)', () {
      for (var c = 0; c <= 0xFFFF; c++) {
        final ch = String.fromCharCode(c);
        final content = '$ch<h2>א</h2>\n$ch## ב\n$chג\n$ch\n\r<h1>ד</h1>\r';
        expect(
          _flatten(TocParser.parseEntriesFromContent(content)),
          _oracleHeaders(content),
          reason: c.toRadixString(16),
        );
      }
    });
  });
}

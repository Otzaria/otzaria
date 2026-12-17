/// צורות השירה במקרא: חיתוך שורה לפי אותיות, הרכבת שורות התאים, והשירה
/// כפריט אחד בפריסה הרציפה.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/mikra_songs.dart';
import 'package:otzaria/text_book/utils/mikra_songs.g.dart';
import 'package:otzaria/text_book/utils/mikra_structure.dart';

void main() {
  group('mikraSplitByLetters', () {
    test('חיתוך לפני האות, והרווח שבשולי החיתוך נגזם', () {
      expect(mikraSplitByLetters('אבג דהו זחט', [3, 6]), ['אבג', 'דהו', 'זחט']);
    });

    test('מספר הפסוק, {פ}/{ס} והערות אינם נספרים', () {
      expect(mikraSplitByLetters('(יא) אבג דהו', [3]), ['(יא) אבג', 'דהו']);
      expect(
        mikraSplitByLetters(
          'אבג <span class="mam-spi-samekh">{ס}</span> דהו',
          [3],
        ),
        ['אבג <span class="mam-spi-samekh">{ס}</span>', 'דהו'],
      );
      expect(
        mikraSplitByLetters(
          'אבג<sup class="footnote-marker">א</sup><i class="footnote">הערה</i> דהו',
          [3],
        ).last,
        'דהו',
      );
    });

    test('תגית פתוחה בשעת החיתוך נסגרת ונפתחת מחדש', () {
      expect(mikraSplitByLetters('<b>אבג דהו</b>', [3]), [
        '<b>אבג</b>',
        '<b>דהו</b>',
      ]);
      expect(mikraSplitByLetters('<big>א</big>בג דהו', [1]), [
        '<big>א</big>',
        'בג דהו',
      ]);
    });

    test('הכתיב והקרי נספרים שניהם, כבנתוני השירה', () {
      const html =
          'אב <span class="mam-kq"><span class="mam-kq-k">(גד)</span> '
          '<span class="mam-kq-q">[גְּדָה]</span></span> הו';
      final parts = mikraSplitByLetters(html, [7]);
      expect(parts.last, 'הו');
      expect(parts.first, contains('mam-kq-q'));
    });
  });

  group('mikraSongRows', () {
    // שירה סינתטית: שורה 2 נחתכת לשני תאים, ושורה 3 כולה בתא אחד ממורכז.
    final content = [
      '<h1>ספר</h1>',
      '<h2>פרק א</h2>',
      '(א) אבג דהו',
      '(ב) זחט',
    ];
    const song = MikraSong(
      name: 'שירה',
      from: (2, 0),
      to: (4, 0),
      rows: [
        [
          MikraSongCell(
            align: MikraSongAlign.right,
            width: 50,
            from: (2, 0),
            to: (2, 3),
          ),
          MikraSongCell(
            align: MikraSongAlign.left,
            width: 50,
            from: (2, 3),
            to: (3, 0),
          ),
        ],
        [
          MikraSongCell(
            align: MikraSongAlign.center,
            from: (3, 0),
            to: (4, 0),
          ),
        ],
      ],
    );

    test('תאים לפי הנתונים, וכל קטע נושא את שורתו', () {
      final rows = mikraSongRows(song, content);
      expect(rows, hasLength(2));
      expect(rows[0].map((c) => c.width), [0.5, 0.5]);
      expect(rows[0][0].pieces.single.html, '(א) אבג');
      expect(rows[0][0].pieces.single.fromStart, isTrue);
      expect(rows[0][1].pieces.single, (
        line: 2,
        html: 'דהו',
        fromStart: false,
      ));
      expect(rows[1].single.width, 1.0);
      expect(rows[1].single.pieces.single.line, 3);
      expect(song.lastLine, 3);
    });

    test('שירה שמתחילה באמצע שורה — מה שלפניה בשורה משלו', () {
      const mid = MikraSong(
        name: 'שירה',
        from: (2, 3),
        to: (3, 2),
        rows: [
          [
            MikraSongCell(
              align: MikraSongAlign.right,
              from: (2, 3),
              to: (3, 2),
            ),
          ],
        ],
      );
      final rows = mikraSongRows(mid, content);
      expect(rows.first.single.pieces.single.html, '(א) אבג');
      // קטע שפותח שורה נושא את מספר הפסוק; התצוגה מסירה אותו.
      expect(rows[1].single.pieces.map((p) => p.html), ['דהו', '(ב) זח']);
      expect(rows.last.single.pieces.single.html, 'ט');
    });
  });

  group('הנתונים', () {
    test('שמונה צורות; כל תא בתחום השירה, והרוחב אינו עולה על השורה', () {
      final songs = [for (final list in kMikraSongs.values) ...list];
      expect(songs, hasLength(8));
      int pos((int, int) at) => at.$1 * 10000 + at.$2;
      for (final song in songs) {
        expect(song.rows, isNotEmpty, reason: song.name);
        for (final row in song.rows) {
          final width = row.fold<int>(0, (sum, c) => sum + (c.width ?? 0));
          expect(width, lessThanOrEqualTo(100), reason: song.name);
          for (final cell in row) {
            if (cell.from == null) continue;
            expect(pos(cell.from!), greaterThanOrEqualTo(pos(song.from)));
            expect(pos(cell.to!), lessThanOrEqualTo(pos(song.to)));
            expect(pos(cell.to!), greaterThan(pos(cell.from!)));
          }
        }
      }
      expect(mikraSongsOf('שמות').single.name, 'שירת הים');
      expect(mikraSongsOf('ויקרא'), isEmpty);
    });
  });

  group('השירה בפריסה', () {
    // ספר סינתטי באורך שמות, כדי ששירת הים (שורות 404–422) תיכנס בו.
    List<String> exodus() => [
      '<h1>שמות</h1>',
      '<h2>פרק א</h2>',
      for (var i = 2; i < 430; i++)
        i == 410 ? '(א) אבג <span class="mam-spi-pe">{פ}</span>' : '(א) אבג',
    ];

    test('השירה פריט אחד: חיתוך לפניה ובסופה', () {
      final m = MikraStructure.parse(exodus(), bookTitle: 'שמות')!;
      final song = m.songAt(404)!;
      expect(song.name, 'שירת הים');
      expect(m.paragraphEndLines, containsAll([403, song.lastLine]));
      // פתוחה בתוך השירה אינה חותכת אותה.
      expect(m.paragraphEndLines, isNot(contains(410)));
    });

    test('בלי שם ספר, או בספר בלי שירה — כמו קודם', () {
      final m = MikraStructure.parse(exodus())!;
      expect(m.songs, isEmpty);
      expect(m.paragraphEndLines, isNot(contains(403)));
      expect(m.paragraphEndLines, contains(410));
    });
  });
}

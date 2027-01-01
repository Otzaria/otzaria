import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';

/// תוכן עניינים כמו של מסכת באוצריא: שורש בשם המסכת, וילדים "דף X." / "דף X:".
List<TocEntry> tocOf(String title, List<({String label, int index})> pages) {
  final root = TocEntry(text: title, index: 0, level: 0);
  root.children = [
    for (final p in pages)
      TocEntry(text: p.label, index: p.index, level: 1, parent: root),
  ];
  return [root];
}

void main() {
  group('TalmudDafPosition', () {
    test('stem and TOC label round trip for every amud up to the last daf', () {
      for (var daf = 2; daf <= TalmudDafPosition.maxDaf; daf++) {
        for (final bet in [false, true]) {
          final pos = TalmudDafPosition(daf, isAmudBet: bet);
          expect(TalmudDafPosition.fromStem(pos.stem), pos);
          expect(TalmudDafPosition.fromTocLabel(pos.tocLabel), pos);
        }
      }
    });

    test('15 and 16 are written טו / טז', () {
      expect(const TalmudDafPosition(15, isAmudBet: false).stem, 'טו-א');
      expect(const TalmudDafPosition(16, isAmudBet: true).tocLabel, 'דף טז:');
      expect(TalmudDafPosition.fromStem('טז-ב')?.daf, 16);
    });

    test('rejects what is not a page stem or a daf label', () {
      for (final s in ['', 'ב', 'ב-ג', '-א', 'ב-א-ב', 'abc-א', 'תמיד-א']) {
        expect(TalmudDafPosition.fromStem(s), isNull, reason: s);
      }
      for (final s in ['תמיד', 'פרק א', 'ב.', 'הקדמה']) {
        expect(TalmudDafPosition.fromTocLabel(s), isNull, reason: s);
      }
    });

    test('orders amud alef before amud bet', () {
      final a = TalmudDafPosition.fromStem('כה-א')!;
      final b = TalmudDafPosition.fromStem('כה-ב')!;
      final c = TalmudDafPosition.fromStem('כו-א')!;
      expect(a.compareTo(b), lessThan(0));
      expect(b.compareTo(c), lessThan(0));
    });
  });

  group('TalmudDafIndexMap', () {
    const stems = ['ב-א', 'ב-ב', 'ג-א', 'ג-ב', 'ד-א'];
    final toc = tocOf('ברכות', [
      (label: 'דף ב.', index: 1),
      (label: 'דף ב:', index: 10),
      (label: 'דף ג.', index: 20),
      // דף ג: חסר בתוכן העניינים, כמו ביומא פח: באוצריא.
      (label: 'דף ד.', index: 40),
    ]);

    test('a line belongs to the page of the anchor before it', () {
      final map = TalmudDafIndexMap.fromToc(stems, toc);
      expect(map.isUsable, isTrue);
      expect(map.anchorCount, 4);
      expect(map.pageAt(0), 0, reason: 'before the first anchor');
      expect(map.pageAt(1), 0);
      expect(map.pageAt(9), 0);
      expect(map.pageAt(10), 1);
      expect(map.pageAt(39), 2);
      expect(map.pageAt(40), 4);
      expect(map.pageAt(1 << 30), 4);
    });

    test('a page goes back to its first line, or to the page before it', () {
      final map = TalmudDafIndexMap.fromToc(stems, toc);
      expect(map.textIndexOf(0), (index: 1, exact: true));
      expect(map.textIndexOf(2), (index: 20, exact: true));
      expect(map.textIndexOf(3), (index: 20, exact: false));
      expect(map.textIndexOf(4), (index: 40, exact: true));
      expect(map.textIndexOf(5), isNull);
      expect(map.textIndexOf(-1), isNull);
    });

    test('round trip page -> line -> page for every anchored page', () {
      final map = TalmudDafIndexMap.fromToc(stems, toc);
      for (var page = 0; page < stems.length; page++) {
        final target = map.textIndexOf(page)!;
        final back = map.pageAt(target.index);
        expect(back, target.exact ? page : lessThan(page));
      }
    });

    test('a TOC label without a page in the db maps to the page before it', () {
      final map = TalmudDafIndexMap.fromToc(
        const ['ב-א', 'ב-ב'],
        tocOf('x', [
          (label: 'דף ב.', index: 1),
          (label: 'דף ב:', index: 5),
          (label: 'דף ג.', index: 9),
        ]),
      );
      expect(map.pageAt(9), 1);
    });

    test('no daf headings: not usable', () {
      final map = TalmudDafIndexMap.fromToc(
        stems,
        tocOf('x', [(label: 'פרק א', index: 1)]),
      );
      expect(map.isUsable, isFalse);
      expect(map.pageAt(3), isNull);
      expect(map.textIndexOf(0), isNull);
    });
  });

  // issue #8633: מקראות גדולות, בראשית בספרייה 45. עמודים א–טז הם הקדמות
  // המפרשים, יז פותח בפסוק א, יח–יט פירושים, כ הוא פסוקים א–ב, כא פירושים.
  group('titleForPages (issue #8633)', () {
    const stems = [
      'א', 'ב', 'ג', 'ד', 'ה', 'ו', 'ז', 'ח', 'ט', 'י', 'יא', //
      'יב', 'יג', 'יד', 'טו', 'טז', 'יז', 'יח', 'יט', 'כ', 'כא',
    ];
    final map = TalmudDafIndexMap.fromSourceRanges(
      stems,
      {
        16: [(2, 2)],
        19: [(2, 2), (3, 3)],
      },
      toc: tocOf('בראשית', [(label: 'פרק א', index: 1)]),
    );
    const refs = {2: 'בראשית, א, א', 3: 'בראשית, א, ב'};
    Future<String?> refOf(int line) async => refs[line];
    int page(String stem) => stems.indexOf(stem);

    test('an introduction page says introductions, not a later page', () async {
      expect(await map.titleForPages([page('טז')], refOf), 'הקדמות');
      expect(
        await map.titleForPages([page('טז'), page('יז')], refOf),
        'הקדמות–בראשית, א, א',
      );
    });

    test('a page with verses shows the verses on it', () async {
      expect(await map.titleForPages([page('יז')], refOf), 'בראשית, א, א');
      expect(await map.titleForPages([page('כ')], refOf), 'בראשית, א, א–ב');
    });

    test('a commentary page belongs to the verse before it', () async {
      expect(
        await map.titleForPages([page('יח'), page('יט')], refOf),
        'בראשית, א, א',
      );
      expect(
        await map.titleForPages([page('כ'), page('כא')], refOf),
        'בראשית, א, א–ב',
      );
    });

    test('a range across chapters keeps the chapter of its end', () async {
      final across = TalmudDafIndexMap.fromSourceRanges(
        const ['a', 'b'],
        {
          0: [(10, 11)],
          1: [(12, 12)],
        },
      );
      const refs = {
        10: 'בראשית, א, ל',
        11: 'בראשית, א, לא',
        12: 'בראשית, ב, א',
      };
      expect(
        await across.titleForPages([0, 1], (line) async => refs[line]),
        'בראשית, א, ל–ב, א',
      );
    });

    test(
      'no reference for the lines: null, the caller keeps its label',
      () async {
        expect(await map.titleForPages([page('כ')], (_) async => null), isNull);
      },
    );
  });

  group('talmudDafTractFor', () {
    const tracts = ['ברכות', 'בבא קמא'];

    test('a Bavli tractate whose title is a tract in the db', () {
      final book = TextBook(
        title: 'בבא קמא',
        categoryPath: 'תלמוד בבלי/סדר נזיקין',
      );
      expect(talmudDafTractFor(book, tracts), 'בבא קמא');
    });

    test('a commentary under the Bavli root, or an unknown title, is not', () {
      expect(
        talmudDafTractFor(
          TextBook(title: 'ברכות', categoryPath: 'תלמוד בבלי/ראשונים'),
          tracts,
        ),
        isNull,
      );
      expect(
        talmudDafTractFor(
          TextBook(title: 'שקלים', categoryPath: 'תלמוד בבלי/סדר מועד'),
          tracts,
        ),
        isNull,
      );
      expect(
        talmudDafTractFor(
          TextBook(title: 'ברכות', categoryPath: 'משנה/סדר זרעים'),
          tracts,
        ),
        isNull,
      );
    });
  });

  // ב-seforim.db (v42) תוכן העניינים של הבבלי הוא רק "דף …"; הפרקים במבנה Chapters.
  test('chapter navigation uses the chapter structure lines', () {
    const chapters = [40, 0];
    int? chapter(int first, int last, bool forward) =>
        talmudChapterLine(chapters, first: first, last: last, forward: forward);
    expect(chapter(10, 12, true), 40);
    expect(chapter(41, 45, false), 40);
    expect(chapter(40, 45, false), 0);
    expect(chapter(41, 45, true), isNull);
    // פרק שמתחיל באמצע העמוד (שורות 35–45) כבר גלוי: מדלגים עליו בלחיצה אחת.
    expect(chapter(35, 45, true), isNull);
    expect(chapter(35, 45, false), 0);
  });
}

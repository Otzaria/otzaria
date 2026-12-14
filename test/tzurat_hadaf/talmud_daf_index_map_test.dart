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

  test('chapter navigation skips daf headings', () {
    final root = TocEntry(text: 'ברכות', index: 0, level: 0);
    final first = TocEntry(text: 'פרק ראשון', index: 0, level: 1, parent: root);
    final second = TocEntry(text: 'פרק שני', index: 40, level: 1, parent: root);
    first.children = [
      TocEntry(text: 'דף ב.', index: 1, level: 2, parent: first),
      TocEntry(text: 'דף ב:', index: 10, level: 2, parent: first),
    ];
    second.children = [
      TocEntry(text: 'דף יג.', index: 41, level: 2, parent: second),
    ];
    root.children = [first, second];
    final toc = [root];
    int? chapter(int first, int last, bool forward) =>
        talmudChapterLine(toc, first: first, last: last, forward: forward);
    expect(chapter(10, 12, true), 40);
    expect(chapter(41, 45, false), 40);
    expect(chapter(40, 45, false), 0);
    expect(chapter(41, 45, true), isNull);
    // פרק שמתחיל באמצע העמוד (שורות 35–45) כבר גלוי: מדלגים עליו בלחיצה אחת.
    expect(chapter(35, 45, true), isNull);
    expect(chapter(35, 45, false), 0);
  });
}

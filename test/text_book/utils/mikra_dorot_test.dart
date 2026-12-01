/// «קורא הדורות» במקרא: השנה לבריאת העולם בגליון, באותיות זהב.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/mikra_dorot.dart';
import 'package:otzaria/text_book/utils/mikra_dorot.g.dart';
import 'package:otzaria/text_book/utils/mikra_structure.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';

void main() {
  group('הנתונים', () {
    test('רק קטעים מאומתים, לפי סדר הפסוקים בכל ספר', () {
      final all = [for (final list in kMikraDorot.values) ...list];
      // הקטעים, ועוד נקודות מגוף «סדר הדורות» ו«סדר עולם רבה».
      expect(all.where((s) => !s.point).length, greaterThan(200));
      expect(all.where((s) => s.point).length, greaterThan(300));
      for (final entry in kMikraDorot.entries) {
        final list = entry.value;
        for (var i = 1; i < list.length; i++) {
          final a = list[i - 1];
          final b = list[i];
          expect(
            a.chapter < b.chapter ||
                (a.chapter == b.chapter && a.verse <= b.verse),
            isTrue,
            reason: '${entry.key} ${b.chapter}:${b.verse}',
          );
        }
        expect(list.every((s) => s.years.isNotEmpty), isTrue);
      }
    });

    test('מה שאישר גוף «סדר הדורות» — בפנים', () {
      String? years(String book, int chapter, int verse) => mikraDorotOf(book)
          .where((s) => s.chapter == chapter && s.verse == verse)
          .firstOrNull
          ?.years;
      expect(years('בראשית', 14, 1), startsWith('ב׳כ״א')); // מלחמת המלכים
      expect(years('יהושע', 23, 1), startsWith('ב׳תקט״ז')); // מות יהושע
      expect(years('שמואל א', 31, 1), startsWith('ב׳תתפ״ד')); // מות שאול
      // תוקנו לשנת הספר: «שרה מתה בת קכ"ז» (ב פד); מות עלי (ב תתע).
      expect(years('בראשית', 23, 1), startsWith('ב׳פ״ד'));
      expect(years('שמואל א', 4, 1), startsWith('ב׳תת״ע'));
    });

    test('מחלוקת שהספר מביא — שתי הדעות, כל אחת ומקורה', () {
      final terah = mikraDorotOf('בראשית')
          .firstWhere((s) => s.chapter == 11 && s.verse == 24);
      expect(terah.opinions, contains('לפי'));
      final label = MikraDorotLabel(
        years: terah.years,
        what: terah.what,
        opinions: terah.opinions,
      );
      expect(label.items, hasLength(2));
      expect(label.items.every((i) => i.source != null), isTrue);
      expect(
        mikraDorotOf('בראשית').where((s) => s.opinions != null).length,
        greaterThan(5),
      );
    });
  });

  group('MikraDorotLabel.items', () {
    test('כל שנה ומקורה; שנה בלי דעה — בלי מקור', () {
      const label = MikraDorotLabel(
        years: 'א׳תתקט״ז · א׳תתק״נ · א׳תתקמ״ח',
        what: 'לידת הרן · לידת אברם',
        opinions: 'א׳תתקט״ז (לפי סדר הדורות) · א׳תתק״נ (לפי חז"ל)',
      );
      expect(label.items, [
        (year: 'א׳תתקט״ז', source: 'לפי סדר הדורות'),
        (year: 'א׳תתק״נ', source: 'לפי חז"ל'),
        (year: 'א׳תתקמ״ח', source: null),
      ]);
      expect(
        const MikraDorotLabel(years: 'ב׳כ״א', what: 'מלחמה').items,
        [(year: 'ב׳כ״א', source: null)],
      );
    });
  });

  group('mikraDorotSegmentAt', () {
    const segments = [
      MikraDorotSegment(chapter: 1, verse: 1, years: 'א׳', what: 'ראשון'),
      MikraDorotSegment(chapter: 3, verse: 5, years: 'ב׳', what: 'שני'),
    ];

    test('הקטע שהפסוק בתוכו, ואם הוא מתחיל בו', () {
      expect(mikraDorotSegmentAt(segments, 1, 1)!.start, isTrue);
      expect(mikraDorotSegmentAt(segments, 2, 7)!.segment.what, 'ראשון');
      expect(mikraDorotSegmentAt(segments, 3, 4)!.segment.what, 'ראשון');
      expect(mikraDorotSegmentAt(segments, 3, 5)!.start, isTrue);
      expect(mikraDorotSegmentAt(segments, 9, 1)!.segment.what, 'שני');
      expect(mikraDorotSegmentAt(const [], 1, 1), isNull);
    });

    test('נקודה — רק בפסוק שלה; אחריה ממשיך הקטע', () {
      const withPoint = [
        MikraDorotSegment(chapter: 1, verse: 1, years: 'א׳', what: 'קטע'),
        MikraDorotSegment(
          chapter: 2,
          verse: 3,
          years: 'ב׳',
          what: 'מאורע',
          point: true,
        ),
      ];
      final at = mikraDorotSegmentAt(withPoint, 2, 3)!;
      expect(at.segment.what, 'מאורע');
      expect(at.start, isTrue);
      // ראש פרק אחרי הנקודה — עדיין הקטע.
      expect(mikraDorotSegmentAt(withPoint, 3, 1)!.segment.what, 'קטע');
      expect(mikraDorotSegmentAt(withPoint, 2, 4)!.segment.what, 'קטע');
    });
  });

  group('השנה בשורה', () {
    // בראשית: פרק א (3 פסוקים), פרק ב (2 פסוקים).
    final content = [
      '<h1>בראשית</h1>',
      '<h2>פרק א</h2>',
      '(א) אבג',
      '(ב) דהו',
      '(ג) זחט',
      '<h2>פרק ב</h2>',
      '(א) יכל',
      '(ב) מנס',
    ];

    test('בפסוק שהקטע מתחיל בו, ובראש פרק — הקטע שהפרק בתוכו', () {
      final m = MikraStructure.parse(content, bookTitle: 'בראשית')!;
      final first = mikraDorotOf('בראשית').first;
      expect(first.chapter, 1);
      expect(m.hasDorot, isTrue);
      expect(m.dorotAt(2), MikraDorotLabel(years: first.years, what: first.what));
      expect(m.dorotAt(3), isNull);
      // פרק ב, פסוק א: אם אין קטע שמתחיל בו — המשך, מעומעם.
      final at = mikraDorotSegmentAt(mikraDorotOf('בראשית'), 2, 1)!;
      expect(m.dorotAt(6)!.years, at.segment.years);
      expect(m.dorotAt(6)!.start, at.start);
      expect(m.dorotAt(7), isNull);
      expect(m.dorotAt(5), isNull); // כותרת פרק
    });

    test('בלי שם ספר — אין שנים', () {
      final m = MikraStructure.parse(content)!;
      expect(m.hasDorot, isFalse);
      expect(m.dorotAt(2), isNull);
    });
  });

  testWidgets('השנה מצוירת בגליון השמאלי, בגובה השורה', (tester) async {
    const first = 'אבג דהו זחט';
    const second = ' יכל מנס עפצ';
    final lines = [
      const ReaderParagraphLineData(
        lineIndex: 2,
        range: TextRange(start: 0, end: first.length),
        dorot: MikraDorotLabel(years: 'ב׳כ״א', what: 'מלחמת המלכים'),
      ),
      ReaderParagraphLineData(
        lineIndex: 3,
        range: TextRange(
          start: first.length + 1,
          end: first.length + second.length,
        ),
        dorot: const MikraDorotLabel(years: 'ב׳כ״ב', what: 'אחר', start: false),
      ),
    ];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            width: 400,
            child: ReaderParagraphLines(
              lines: lines,
              dorotStyle: const TextStyle(fontSize: 10, color: Colors.amber),
              child: const Text(first + second, style: TextStyle(fontSize: 14)),
            ),
          ),
        ),
      ),
    );
    final render = tester.renderObject<RenderReaderParagraphLines>(
      find.byType(ReaderParagraphLines),
    );
    final entries = render.dorotEntries();
    expect(entries.map((e) => e.label.years), ['ב׳כ״א', 'ב׳כ״ב']);
    expect(entries.first.top, 0);
  });
}

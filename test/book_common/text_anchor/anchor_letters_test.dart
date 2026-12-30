import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';

String _slice(String text, AnchorLetters letters, int first, int last) =>
    text.substring(letters.starts[first], letters.ends[last - 1]);

void main() {
  test('אותיות בלי ניקוד, פיסוק, תגיות ותווים שקופים, במקומן בשורה', () {
    const html = '<b>אָמַ֛ר</b> רב\u200Fא&nbsp;"הל\u00ADכה"&quot;, 2';
    final letters = AnchorLetters.ofHtml(html);
    expect(letters.joined, 'אמררבאהלכה2');
    expect(_slice(html, letters, 0, 3), 'אָמַ֛ר');
    expect(_slice(html, letters, 3, 6), 'רב\u200Fא');
    expect(
      [
        for (var i = 0; i < letters.length; i++)
          if (letters.startsWord[i]) i,
      ],
      [0, 3, 6, 10],
    );
    expect(AnchorLetters.joinedOfHtml(html), letters.joined);
  });

  test('צורות תצוגה מתקפלות לאותיות', () {
    expect(
      AnchorLetters.ofText('\uFB2A\uFB4B\uFB31 \uFB4F \uFB3B').joined,
      'שובאלכ',
    );
  });

  test('גרשיים הם חלק מהמילה, ומקף מפריד', () {
    final letters = AnchorLetters.ofText('רש"י אל־משה ד\' ב');
    expect(
      [
        for (var i = 0; i < letters.length; i++)
          if (letters.startsWord[i]) String.fromCharCode(letters.keys[i]),
      ].join(),
      'ראמדב',
    );
  });

  test('בטקסט בלי תגיות "<" ו-"&" הם תווים', () {
    final letters = AnchorLetters.ofHtml('א<ב>&gt;', plainText: true);
    expect(letters.joined, 'אבgt');
  });

  test('בלי גוף ההערה המוטמעת', () {
    const html =
        'רבא<sup class="footnote-marker">1</sup><i class="footnote">כן הוא</i>'
        ' הלכה';
    final letters = AnchorLetters.ofHtml(html);
    expect(letters.joined, 'רבא1כןהואהלכה');
    final shown = letters.withoutInlineNotes(html);
    expect(shown.joined, 'רבא1הלכה');
    expect(_slice(html, shown, 4, 8), 'הלכה');
    expect(shown.startsWord[4], isTrue);
  });

  group('locateFrom', () {
    ({int first, int last})? locate(String shown, String source, String word) {
      final from = AnchorLetters.ofHtml(source);
      final first = from.joined.indexOf(word);
      return AnchorLetters.ofHtml(
        shown,
        injected: false,
      ).locateFrom(from, first, first + word.length);
    }

    test('סמן שהתצוגה הוסיפה אינו מזיז את המקום', () {
      const source = 'אמר רבא הלכה אמר אביי';
      expect(
        locate(
          'אמר <a class="link-anchor x">א</a>רבא '
              '<b class="section-marker">ב</b> הלכה אמר אביי',
          source,
          'אביי',
        ),
        (first: 13, last: 17),
      );
    });

    test('תוספת שאינה מוכרת, גם כשהיא פותחת באות של הטקסט שאחריה', () {
      const source = 'אמר רבא הלכה כן';
      expect(locate('אבג אמר רבא הלכה כן', source, 'אמר'), (
        first: 3,
        last: 6,
      ));
      expect(locate('אמר רבא (ה) הלכה כן', source, 'הלכה'), (
        first: 7,
        last: 11,
      ));
    });

    test('טקסט שאינו בתצוגה', () {
      expect(locate('אמר הלכה כן', 'אמר רבא הלכה כן', 'רבא'), isNull);
    });
  });
}

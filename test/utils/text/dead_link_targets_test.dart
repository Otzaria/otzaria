import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/otzaria_markup.dart';

void main() {
  test('יעד שאין לקורא מה לפתוח בו מוסר, והתג ושאר המאפיינים נשארים', () {
    const cases = {
      '<a data-ref="Rashi on Genesis 1:1" href="/Rashi_on_Genesis.1.1">א</a>':
          '<a data-ref="Rashi on Genesis 1:1">א</a>',
      '<a class="refLink" data-ref="X" href="/X">א</a>':
          '<a class="refLink" data-ref="X">א</a>',
      '<a href="chapter2.html">א</a>': '<a>א</a>',
      '<a href="./a/b.md#x">א</a>': '<a>א</a>',
      '<a href="/Zohar?p=1:2">א</a>': '<a>א</a>',
      '<a href="פרק: ב">א</a>': '<a>א</a>',
      '<a href="">א</a>': '<a>א</a>',
      '<a href>א</a>': '<a>א</a>',
      "<A title='>' HREF = '/x' >א</A>": "<A title='>' >א</A>",
      '<a href=/x class=y>א</a>': '<a class=y>א</a>',
    };
    cases.forEach((html, expected) {
      expect(stripDeadLinkTargets(html), expected, reason: html);
    });
  });

  test('יעד שהקורא יודע לפתוח נשאר כמות שהוא', () {
    for (final href in [
      'otzaria://anchor?ref=3_1&range=1',
      'otzaria://inline-link?path=%D7%90.txt&index=2&ref=x',
      'otzaria://open/book/12',
      'book://בית יוסף: אורח חיים [א]#סימן א',
      '#footnote-1',
      '#דף ג',
      'https://example.com/a?b=1&amp;c=2',
      'HTTP://example.com',
      'mailto:a@b.co',
      '//example.com/x',
      ' https://example.com',
      'book&#58;//ברכות',
    ]) {
      final html = 'לפני <a data-ref="/x" href="$href">קישור</a> אחרי';
      expect(stripDeadLinkTargets(html), html, reason: href);
    }
  });

  test('רק מאפיין href של תג a נבדק', () {
    for (final html in [
      'טקסט: href="/x" בלי תג',
      '<abbr href="/x">א</abbr>',
      '<a name="x" title=\'href="/x"\'>א</a>',
      '<a data-href="/x" href="#y">א</a>',
      '<a href="/x"',
      '<a title="א < ב" href="/x">א</a>',
      'א < ב <b>ג</b>',
    ]) {
      expect(stripDeadLinkTargets(html), html, reason: html);
    }
  });

  test('שורה עם אלפי תגים שבורים נסרקת בזמן לינארי', () {
    final html = '<a href="/x' * 20000;
    final stopwatch = Stopwatch()..start();
    expect(stripDeadLinkTargets(html), html);
    // סריקה ריבועית של הקלט הזה נמשכת עשרות שניות.
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}

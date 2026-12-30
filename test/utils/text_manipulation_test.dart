import 'package:otzaria/search/models/search_engine_types.dart';

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

import '../support/search_engine_test_init.dart';

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  group(
    'highLight',
    () {
      test('repeated affixes with an absent ending stay bounded', () {
        final text = List.filled(100, 'ואמר').join(' ');
        const query = 'אמר אמר אמר אמר גיטין';
        final options = {
          for (var i = 0; i < 4; i++) 'אמר_$i': {'קידומות': true},
        };
        final watch = Stopwatch()..start();
        expect(
          computeHighlightRanges(
            text,
            query,
            searchOptions: options,
            searchDistance: 30,
          ),
          isEmpty,
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      });

      test('short spelling variant keeps its own affix allowance', () {
        const text = 'אמר אאבתרה';
        final ranges = computeHighlightRanges(
          text,
          'אמר תורה',
          searchOptions: const {
            'תורה_1': {'חלק ממילה': true, 'כתיב מלא/חסר': true},
          },
        );
        expect(
          [for (final range in ranges) text.substring(range[0], range[1])],
          ['אמר', 'תרה'],
        );
      });

      test('continuous highlighting handles unterminated markup linearly', () {
        final text = 'תורה ${List.filled(100000, '<').join()} מצוות';
        final watch = Stopwatch()..start();
        final highlighted = highLight(
          text,
          'תורה מצוות',
          yellowBackground: true,
        );
        expect(
          highlighted,
          contains('background-color: otzaria-mark'),
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      });

      test('native UTF-16 ranges preserve emoji, marks and inline tags', () {
        const text = '😀 תּ<b>וֹרָ</b>ה מִצְווֹת';
        final ranges = computeHighlightRanges(text, 'תורה מצוות');
        expect(ranges.length, 2);
        expect(text.substring(ranges[0][0], ranges[0][1]), 'תּ<b>וֹרָ</b>ה');
        expect(text.substring(ranges[1][0], ranges[1][1]), 'מִצְווֹת');
        final highlighted = highLight(text, 'תורה מצוות');
        expect(highlighted.startsWith('😀 '), isTrue);
        expect(
          highlighted,
          contains(
            '<b><span style="color: otzaria-search-hit">וֹרָ</span></b>',
          ),
        );
        expect(
          highlighted,
          contains('<span style="color: otzaria-search-hit">מִצְווֹת</span>'),
        );
      });

      test('word highlighting preserves inline HTML nesting', () {
        expect(
          highLight('ת<b>ור</b>ה', 'תורה'),
          '<span style="color: otzaria-search-hit">ת</span><b>'
          '<span style="color: otzaria-search-hit">ור</span></b>'
          '<span style="color: otzaria-search-hit">ה</span>',
        );
      });

      test('single word - highlights the word', () {
        const text = 'כל יום טוב';
        final result = highLight(text, 'יום');
        expect(
          result,
          'כל <span style="color: otzaria-search-hit">יום</span> טוב',
        );
      });

      test('multi-word query - highlights only the complete sequence', () {
        // "כל היום" should be highlighted only where both words appear together
        const text = 'היה זה כל היום טוב';
        final result = highLight(text, 'כל היום');
        // המילה "היה" לא אמורה להיות מודגשת
        expect(
          result,
          isNot(contains('<span style="color: otzaria-search-hit">היה')),
        );
        // רק מילות החיפוש עצמן אמורות להיות מודגשות
        expect(
          result,
          contains(
            '<span style="color: otzaria-search-hit">כל</span> <span style="color: otzaria-search-hit">היום</span>',
          ),
        );
        // "היה", "זה", "טוב" לא אמורים להיות מודגשים
        expect(
          result,
          isNot(contains('<span style="color: otzaria-search-hit">טוב')),
        );
      });

      test('multi-word query - does not highlight lone words from query', () {
        // אם מחפשים "כל היום", מילה בודדת "כל" לא אמורה להיות מודגשת
        const text = 'כל הספרים היו שם';
        final result = highLight(text, 'כל היום');
        // אין מופע של "כל היום" יחד - לכן לא אמור להיות highlighting כלל
        expect(result, isNot(contains('<span')));
      });

      test(
        'single word - does not highlight inside another word by default',
        () {
          const text = 'ויאמר משה';
          final result = highLight(text, 'אמר');

          expect(result, isNot(contains('<span')));
        },
      );

      test('single word - can highlight inside another word when enabled', () {
        const text = 'ויאמר משה';
        final result = highLight(
          text,
          'אמר',
          searchOptions: const {
            'אמר_0': {'חלק ממילה': true},
          },
        );

        expect(
          result,
          contains('<span style="color: otzaria-search-hit">אמר</span>'),
        );
      });

      test('multi-word query with spacing - highlights spaced phrase', () {
        const text = 'היה זה כל דבר היום טוב';
        final result = highLight(
          text,
          'כל היום',
          spacingValues: const {'0-1': '1'},
        );

        expect(
          result,
          contains(
            '<span style="color: otzaria-search-hit">כל</span> דבר <span style="color: otzaria-search-hit">היום</span>',
          ),
        );
        expect(
          result,
          isNot(contains('<span style="color: otzaria-search-hit">דבר</span>')),
        );
      });

      test('multi-word query with spacing - respects spacing limit', () {
        const text = 'היה זה כל דבר נוסף היום טוב';
        final result = highLight(
          text,
          'כל היום',
          spacingValues: const {'0-1': '1'},
        );

        expect(result, isNot(contains('<span')));
      });

      test(
        'multi-word query with spacing - ignores punctuation between words',
        () {
          const text = 'אמר ליה רבי יוחנן: הוא אפילו תינוקות';
          final result = highLight(
            text,
            'אמר רבי יוחנן הוא',
            spacingValues: const {'0-1': '1'},
          );

          expect(
            result,
            contains(
              '<span style="color: otzaria-search-hit">אמר</span> ליה <span style="color: otzaria-search-hit">רבי</span> <span style="color: otzaria-search-hit">יוחנן</span>: <span style="color: otzaria-search-hit">הוא</span>',
            ),
          );
          expect(
            result,
            isNot(
              contains('<span style="color: otzaria-search-hit">ליה</span>'),
            ),
          );
        },
      );

      test(
        'multi-word query with explicit spacing for each gap',
        () {
          const text = 'אמר רבי שמעון בן לקיש';
          final result = highLight(
            text,
            'אמר שמעון לקיש',
            spacingValues: const {'0-1': '1', '1-2': '1'},
          );

          expect(
            result,
            contains(
              '<span style="color: otzaria-search-hit">אמר</span> רבי <span style="color: otzaria-search-hit">שמעון</span> בן <span style="color: otzaria-search-hit">לקיש</span>',
            ),
          );
          expect(
            result,
            isNot(
              contains('<span style="color: otzaria-search-hit">רבי</span>'),
            ),
          );
          expect(
            result,
            isNot(
              contains('<span style="color: otzaria-search-hit">בן</span>'),
            ),
          );
        },
      );

      test(
        'a custom gap does not widen a different missing gap',
        () {
          const text = 'אמר רבי שמעון בן לקיש';
          expect(
            highLight(
              text,
              'אמר שמעון לקיש',
              spacingValues: const {'0-1': '1'},
            ),
            text,
          );
        },
      );

      test(
        'a missing gap uses the global distance rather than another override',
        () {
          const text = 'אמר שמעון בן לקיש';
          final result = highLight(
            text,
            'אמר שמעון לקיש',
            searchDistance: 1,
            spacingValues: const {'0-1': '0'},
          );
          expect(
            result,
            '<span style="color: otzaria-search-hit">אמר</span> '
            '<span style="color: otzaria-search-hit">שמעון</span> בן '
            '<span style="color: otzaria-search-hit">לקיש</span>',
          );
        },
      );

      test('single word with nikud in text - highlights correctly', () {
        const text = 'הָיָה כָּל הַיּוֹם';
        final result = highLight(text, 'כל');
        expect(
          result,
          'הָיָה <span style="color: otzaria-search-hit">כָּל</span> הַיּוֹם',
        );
      });

      test('multi-word with nikud and spacing - highlights both words', () {
        const text = 'וְעַתָּה יֵרֶא פַּרְעֹה אִישׁ נָבוֹן וְחָכָם';
        final result = highLight(
          text,
          'פרעה נבון',
          spacingValues: const {'0-1': '1'},
        );

        expect(
          result,
          contains('<span style="color: otzaria-search-hit">פַּרְעֹה</span>'),
        );
        expect(
          result,
          contains('<span style="color: otzaria-search-hit">נָבוֹן</span>'),
        );
      });

      test('multi-word separated by maqaf - highlights all words', () {
        // מקף (maqaf) בין מילים בטקסט מנוקד אינו ניקוד הצמוד לאות אלא מפריד —
        // אסור שייבלע לתוך גבול המילה ויפסול את ההדגשה.
        const text = 'עֵ֣קֶב אֲשֶׁר־שָׁמַ֣ע אַבְרָהָ֖ם בְּקֹלִ֑י';
        final result = highLight(text, 'עקב אשר שמע אברהם');

        expect(
          result,
          contains('<span style="color: otzaria-search-hit">אֲשֶׁר</span>'),
        );
        expect(
          result,
          contains('<span style="color: otzaria-search-hit">שָׁמַ֣ע</span>'),
        );
        expect(
          result,
          contains('<span style="color: otzaria-search-hit">אַבְרָהָ֖ם</span>'),
        );
      });

      test('yellowBackground - הדגשה רציפה אחת כולל הרווחים בין המילים', () {
        const text = 'אמר רבי יוחנן משום רבי שמעון בן יוחאי';
        final result = highLight(
          text,
          'רבי יוחנן משום',
          yellowBackground: true,
        );

        expect(
          result,
          contains(
            '<span style="background-color: otzaria-mark; color: otzaria-on-mark">רבי יוחנן משום</span>',
          ),
        );
      });

      test('yellowBackground - פיסוק בין המילים נכלל בהדגשה הרציפה', () {
        const text = 'אמר ליה רבי יוחנן: הוא אפילו תינוקות';
        final result = highLight(
          text,
          'רבי יוחנן הוא',
          yellowBackground: true,
        );

        expect(
          result,
          contains(
            '<span style="background-color: otzaria-mark; color: otzaria-on-mark">רבי יוחנן: הוא</span>',
          ),
        );
      });

      test('yellowBackground - ציטוט שנקטע באמצע מילה עדיין מודגש', () {
        // קישור ?m= נבנה מטקסט מסומן, וגרירה יכולה לעצור באמצע מילה.
        const text = 'אִם כְּמָה שֶׁנָּדַרְתָּ עָשִׂיתָ – יְהֵא נֶדֶר';
        final result = highLight(
          text,
          'שֶׁנָּדַרְתָּ עָשִׂיתָ – יְה',
          yellowBackground: true,
        );

        // הסימון נגמר אחרי הניקוד של האות האחרונה, כדי לא להפריד ניקוד מאותו.
        expect(
          result,
          'אִם כְּמָה <span style="background-color: otzaria-mark; '
          'color: otzaria-on-mark">שֶׁנָּדַרְתָּ עָשִׂיתָ – יְהֵ</span>א נֶדֶר',
        );
      });

      test('yellowBackground - תגי HTML בתוך הקטע נשארים מחוץ ל-span', () {
        const text = 'אמר <b>רבי</b> יוחנן';
        final result = highLight(
          text,
          'אמר רבי יוחנן',
          yellowBackground: true,
        );

        expect(
          result,
          equals(
            '<span style="background-color: otzaria-mark; color: otzaria-on-mark">אמר </span>'
            '<b><span style="background-color: otzaria-mark; color: otzaria-on-mark">רבי</span></b>'
            '<span style="background-color: otzaria-mark; color: otzaria-on-mark"> יוחנן</span>',
          ),
        );
      });

      test(
        'multi-word with nikud and searchDistance - highlights both words',
        () {
          const text = 'וְעַתָּה יֵרֶא פַּרְעֹה אִישׁ נָבוֹן וְחָכָם';
          final result = highLight(
            text,
            'פרעה נבון',
            searchDistance: 1,
          );

          expect(
            result,
            contains('<span style="color: otzaria-search-hit">פַּרְעֹה</span>'),
          );
          expect(
            result,
            contains('<span style="color: otzaria-search-hit">נָבוֹן</span>'),
          );
        },
      );
    },
    skip: engineReady
        ? false
        : 'ספריית מנוע החיפוש הנייטיבית לא נמצאה — הריצו cargo build בחבילה',
  );

  group('stripHtmlIfNeeded', () {
    test('מפענח ישויות רווח לרווח רגיל ומונע מיזוג מילים', () {
      expect(
        stripHtmlIfNeeded('לאמר&nbsp;&nbsp;שירה&thinsp;חדשה'),
        equals('לאמר  שירה חדשה'),
      );
    });

    test('מפענח ישויות תוכן כפי שמנוע ה-HTML מציג אותן', () {
      expect(
        stripHtmlIfNeeded('רבי א &amp; רבי ב אמרו &quot;שלום&quot;'),
        equals('רבי א & רבי ב אמרו "שלום"'),
      );
    });

    test('פענוח אחרי הסרת התגים — &lt;b&gt; נשאר טקסט גלוי', () {
      expect(stripHtmlIfNeeded('<b>מודגש</b> &lt;b&gt;'), equals('מודגש <b>'));
    });

    test('מפענח ישויות מספריות (עשרוני והקסדצימלי)', () {
      expect(stripHtmlIfNeeded('דבר&#x27;ו ו&#39;עוד'), equals("דבר'ו ו'עוד"));
    });

    test('אמפרסנד בודד שאינו ישות אינו בולע את המשך הטקסט', () {
      // הרגקס הישן (&[^;]+;) מחק את כל הקטע שבין & לנקודה-פסיק הבאה.
      expect(
        stripHtmlIfNeeded('רבי א & רבי ב; וכן'),
        equals('רבי א & רבי ב; וכן'),
      );
    });

    test('ישות לא מוכרת נמחקת כמו כל markup', () {
      expect(stripHtmlIfNeeded('א&zzz;ב'), equals('אב'));
    });

    test('תג שבירה הופך לרווח — מילים במעבר שורה לא נדבקות', () {
      // Otzaria/otzaria#949 — כמו strip_html_for_indexing במנוע.
      expect(stripHtmlIfNeeded('המורים<br>כי'), equals('המורים כי'));
      expect(stripHtmlIfNeeded('המורים<br/>כי'), equals('המורים כי'));
      expect(stripHtmlIfNeeded('המורים<BR />כי'), equals('המורים כי'));
      expect(stripHtmlIfNeeded('א</p><p>ב'), equals('א  ב'));
      expect(
        stripHtmlIfNeeded('<h2 class="x">כותרת</h2>גוף'),
        equals(' כותרת גוף'),
      );
    });

    test('תג inline נמחק נטו — מילה שפוצלה בעיצוב נשארת אחת', () {
      expect(stripHtmlIfNeeded('מי<b>לה'), equals('מילה'));
      expect(stripHtmlIfNeeded('מי<big>לה'), equals('מילה'));
      // שם ששבירה היא רק קידומת שלו אינו תג שבירה.
      expect(stripHtmlIfNeeded('א<param>ב'), equals('אב'));
      expect(stripHtmlIfNeeded('א<h7>ב'), equals('אב'));
    });

    test('תגי sup/sub מפרידים מילים, חוץ מאות תלויה — כמו המנוע', () {
      // הטבלה של strip_html_script_tags_are_word_boundaries במנוע.
      const cases = {
        'תורה<sup>30</sup> המשך': 'תורה 30  המשך',
        'תורה<sub>30</sub> המשך': 'תורה 30  המשך',
        'תורה<sup>א</sup> מסוף': 'תורה א  מסוף',
        'תורה.<sup>30</sup>': 'תורה. 30 ',
        'תורה&nbsp;<sup>30</sup>&nbsp;המשך': 'תורה  30  המשך',
        'תורה<sup class="x">30</sup>המשך': 'תורה 30 המשך',
        'תורה<SUP>30</SUP>המשך': 'תורה 30 המשך',
        'תורה<b><sup>30</sup></b>המשך': 'תורה 30 המשך',
        'תורה<sup>30המשך': 'תורה 30המשך',
        'תּוֹרָה<sup>30</sup>הֶמְשֵׁךְ': 'תּוֹרָה 30 הֶמְשֵׁךְ',
        'תחלה<sup>31</sup>א': 'תחלה 31 א',
        'גוף<sup class="footnote-marker">א</sup><i class="footnote">הרי זה</i>':
            'גוף א הרי זה',
        'א<supx>ב': 'אב',
        'מי<b>לה</b>': 'מילה',
        'מְ<sup>נַ</sup>שֶּׁה': 'מְנַשֶּׁה',
        'מִיָּ֑<sup>עַ</sup>ר': 'מִיָּ֑עַר',
        'ו<sup>ג</sup>וש': 'וגוש',
        'ו<SUB>ג</SUB>וש': 'וגוש',
        'ו<sup>ג</sub>וש': 'ו ג וש',
        'ו<sup>גד</sup>וש': 'ו גד וש',
        'ו <sup>ג</sup>וש': 'ו  ג וש',
        'ו<sup>ג</sup> וש': 'ו ג  וש',
        'גוף<sup class="footnote-marker">א</sup>המשך': 'גוף א המשך',
        'גוף<SUP CLASS="x Footnote-Marker">א</SUP>המשך': 'גוף א המשך',
        'גוף<sup class="footnote-markers">א</sup>המשך': 'גוףאהמשך',
        'שׁ<sup>נ</sup>ה': 'שׁנה',
        'מ<sup>שׁ</sup>ה': 'משׁה',
        'מ<sup>נ</sup>בּ': 'מנבּ',
        'מ<sup>ﭏ</sup>ה': 'מ ﭏ ה',
      };
      cases.forEach((html, stripped) {
        expect(stripHtmlForSearch(html), stripped, reason: html);
      });
    });

    test(
      'זהה להסרה בשני ביטויים רגולריים על כל תו ועל צירופים אקראיים (perf)',
      () {
        // אורקל: המימוש הקודם.
        final tags = RegExp(r'<[^>]*>');
        final breaking = RegExp(
          r'</?(?:address|article|aside|blockquote|br|caption|center|dd|div|dl'
          r'|dt|figcaption|figure|footer|h[1-6]|header|hr|li|main|nav|ol|p|pre'
          r'|section|table|tbody|td|tfoot|th|thead|tr|ul)(?:[^>a-zA-Z0-9][^>]*)?>',
          caseSensitive: false,
        );
        String oracle(String text) => decodeHtmlEntities(
          text.replaceAll(breaking, ' ').replaceAll(tags, ''),
        );

        final inputs = <String>[
          for (var c = 0; c <= 0xFFFF; c++) ...[
            'א<${String.fromCharCode(c)}>ב',
            'א<br${String.fromCharCode(c)}>ב',
            'א</t${String.fromCharCode(c)}>ב<',
          ],
        ];
        const pieces = [
          '<', '>', '/', '</', 'br', 'BR', 'Br', 'p', 'P', 'h1', 'H6', 'h7', //
          'th', 'thead', 'tHeAd', 'ul', 'div', 'big', 'b', 'param', ' ', '=', //
          '"', 'x', '1', 'א', 'שלום', '&amp;', '&lt;', '&nbsp;', '&', ';', //
          'ſ', '\u212A', '\n', '<b>', '</p>', '<br/>', '<h2 class="x">', //
        ];
        final random = Random(5);
        for (var i = 0; i < 20000; i++) {
          inputs.add(
            [
              for (var j = random.nextInt(14); j > 0; j--)
                pieces[random.nextInt(pieces.length)],
            ].join(),
          );
        }
        for (final input in inputs) {
          expect(stripHtmlIfNeeded(input), oracle(input), reason: input);
        }
      },
    );
  });

  group('stripHtmlPreservingBreaks', () {
    test('ממיר <br> למעבר שורה במקום לדחוס לרצף', () {
      expect(
        stripHtmlPreservingBreaks('שורה ראשונה<br>שורה שנייה'),
        equals('שורה ראשונה\nשורה שנייה'),
      );
    });

    test('תומך בגרסאות <br/> ו-<BR> ומסיר שאר תגים', () {
      expect(
        stripHtmlPreservingBreaks('א<br/>ב<BR>ג <b>ד</b>'),
        equals('א\nב\nג ד'),
      );
    });
  });

  group('removePunctuation', () {
    test('keeps dot and colon inside nested parentheses', () {
      const input = 'שלום: עולם! (א:ב. (ג:ד.))';

      final result = removePunctuation(input);

      expect(result, equals('שלום עולם (א:ב. (ג:ד.))'));
    });

    test('keeps allowed punctuation at end of line', () {
      const input = 'משפט עם נקודה.';

      final result = removePunctuation(input);

      expect(result, equals('משפט עם נקודה.'));
    });

    test('שומר גרשיים בראשי תיבות (אות אחת אחרי הגרשיים)', () {
      expect(removePunctuation('רש"י'), equals('רש"י'));
      expect(removePunctuation('שו"ע'), equals('שו"ע'));
      expect(removePunctuation('ב"ה'), equals('ב"ה'));
      expect(removePunctuation('רמב"ם'), equals('רמב"ם'));
    });

    test('מסיר מירכאות ציטוט (שתי אותיות אחרי הגרשיים)', () {
      expect(removePunctuation('ב"כי יותן'), equals('בכי יותן'));
      expect(
        removePunctuation('הרי הן ב"כי יותן.'),
        equals('הרי הן בכי יותן.'),
      );
    });

    test('שומר ראשי תיבות גם כשהאותיות מנוקדות', () {
      // ניקוד אחרי האות לא ייחשב בטעות כאות שנייה, וניקוד לפני הגרשיים לא
      // יסתיר את האות הקודמת.
      expect(removePunctuation('רַשִׁ"י'), equals('רַשִׁ"י'));
      expect(removePunctuation('רַמבַּ"ם'), equals('רַמבַּ"ם'));
    });

    test('מסיר מירכאות ציטוט גם בטקסט מנוקד', () {
      // לפני התיקון: ב"כִּי נשמר בטעות כראשי תיבות כי הניקוד הסתיר את האות
      // השנייה אחרי הגרשיים.
      expect(removePunctuation('ב"כִּי'), equals('בכִּי'));
    });

    test('issue #1528: שומר ראשי תיבות שפיסוק צמוד אליהם', () {
      // בלי הפיסוק הגרשיים נראים כמירכאות — ההכרעה עליהם חייבת להיעשות על
      // השורה המקורית.
      expect(removePunctuation('רש"י,ובגמ\' איתא'), equals('רש"י ובגמ\' איתא'));
      expect(removePunctuation('ע"ש.וכן כתב'), equals('ע"ש וכן כתב'));
      expect(removePunctuation('ז"ל-והנה'), equals('ז"ל והנה'));
      // פיסוק בתוך ראשי התיבות (שגיאת הקלדה במקור) לא מבטל אותם.
      expect(removePunctuation('לכן א,"א להיות'), equals('לכן א"א להיות'));
      expect(removePunctuation('יש ג״.כ גליא'), equals('יש ג״כ גליא'));
    });

    test('issue #1528: שומר גרשיים בין שני תגי הדגשה (הערות על חברותא)', () {
      expect(
        removePunctuation('אולם <b>ברמב</b>"<b>ן</b> [סהמ"צ ל"ת ל-ה]'),
        equals('אולם <b>ברמב</b>"<b>ן</b> [סהמ"צ ל"ת ל ה]'),
      );
      expect(
        removePunctuation('וראה <b>בחידושי הגרי</b>"<b>ז</b> למנחות'),
        equals('וראה <b>בחידושי הגרי</b>"<b>ז</b> למנחות'),
      );
    });

    test('issue #1528: שומר ראשי תיבות שתג HTML נופל בתוכם', () {
      expect(
        removePunctuation('רש"<span class="a">י</span> כתב'),
        equals('רש"<span class="a">י</span> כתב'),
      );
      // גבול של ציטוט לינקר בין האות לגרשיים.
      expect(
        removePunctuation(
          'רש<a href="otzaria://anchor?ref=0_1&range=1">"י</a>',
        ),
        equals('רש<a href="otzaria://anchor?ref=0_1&range=1">"י</a>'),
      );
      expect(
        removePunctuation('<a class="link-anchor-range">שו</a>"ע או"ח'),
        equals('<a class="link-anchor-range">שו</a>"ע או"ח'),
      );
      expect(
        removePunctuation('ב"<b>כי</b> יותן'),
        equals('ב<b>כי</b> יותן'),
      );
    });

    test('לא פוגע ב-href של קישור inline מוטמע (linker)', () {
      // לפני התיקון: ה-":" וה-"-" בתוך otzaria://inline-link וה-"?" נמחקו,
      // וגרשי ה-href הוסרו - מה שהשאיר קישור <a> שבור ולא-פעיל.
      const input =
          'שלום <a href="otzaria://inline-link?path=Tosafot.txt&index=5&'
          'ref=xyz" style="text-decoration: underline;">תוס\' פ\' כלל גדול</a>'
          ' עולם.';

      final result = removePunctuation(input);

      expect(
        result,
        equals(
          'שלום <a href="otzaria://inline-link?path=Tosafot.txt&index=5&'
          'ref=xyz" style="text-decoration: underline;">תוס\' פ\' כלל גדול</a>'
          ' עולם.',
        ),
      );
    });
  });

  group('removePunctuation — ישויות HTML', () {
    // ה-";" של ישות HTML אינו סימן פיסוק אלא חלק מהתחביר. אם הוא נמחק,
    // הישות נשארת כטקסט גלוי ("&thinsp") במקום להתפענח לרווח.

    test('שורה אמיתית מבראשית: פסק ב-<small> עם &thinsp; משני צדדיו', () {
      const input =
          'וַיִּקְרָ֨א אֱלֹהִ֤ים&thinsp;<small>׀</small>&thinsp;לָאוֹר֙ '
          'י֔וֹם אֶחָֽד׃&nbsp;<span class="mam-spi-pe">{פ}</span>';

      final result = removePunctuation(input);

      expect(result, equals(input));
      expect(result, isNot(contains('&thinsp<')));
      expect(result, isNot(contains('&nbsp<')));
    });

    test('שורה אמיתית מבראשית: פסק ב-<b> עם &thinsp; בודד', () {
      const input = 'אֶת־כׇּל־עֵ֣שֶׂב&thinsp;<b>׀</b> זֹרֵ֣עַ זֶ֗רַע';

      expect(removePunctuation(input), equals(input));
    });

    test('הישות שורדת גם אחרי הסרת ניקוד ופענוח HTML (המסלול המלא)', () {
      const input = 'אֱלֹהִ֤ים&thinsp;<small>׀</small>&thinsp;לָאוֹר֙';

      final rendered = removeVolwels(
        stripHtmlIfNeeded(removePunctuation(input)),
      );

      expect(rendered, isNot(contains('thinsp')));
      expect(rendered, isNot(contains('&')));
    });

    test('גרשיים לפני sup: התג מפריד כמו באינדקס, ואין כאן ראשי תיבות', () {
      expect(
        removePunctuation('אמר ר"<sup>א</sup> כך'),
        'אמר ר<sup>א</sup> כך',
      );
    });

    test('ישות מספרית עשרונית והקסדצימלית נשמרות במלואן', () {
      expect(removePunctuation('אב&#1470;גד'), equals('אב&#1470;גד'));
      expect(removePunctuation('אב&#x05C0;גד'), equals('אב&#x05C0;גד'));
    });

    test('&amp; ושאר ישויות שמיות נשמרות', () {
      expect(removePunctuation('דוד&amp;יונתן'), equals('דוד&amp;יונתן'));
      expect(removePunctuation('א&hellip;ב'), equals('א&hellip;ב'));
      expect(removePunctuation('א&ndash;ב'), equals('א&ndash;ב'));
    });

    test('ישות באותיות גדולות נשמרת (הרגקס אינו תלוי רישיות)', () {
      expect(removePunctuation('א&NBSP;ב'), equals('א&NBSP;ב'));
    });

    test('פיסוק שסמוך לישות עדיין מוסר', () {
      expect(
        removePunctuation('שלום&nbsp;עולם, וגם; כאן'),
        equals('שלום&nbsp;עולם וגם כאן'),
      );
    });

    test('שתי ישויות רצופות נשמרות', () {
      expect(
        removePunctuation('א&thinsp;&thinsp;ב'),
        equals('א&thinsp;&thinsp;ב'),
      );
    });

    test('"&" בודד שאינו ישות אינו מונע הסרת פיסוק אחריו', () {
      expect(removePunctuation('א & ב, ג'), equals('א & ב ג'));
      expect(removePunctuation('א &? ב'), equals('א & ב'));
    });

    test('ישות בתוך סוגריים נשמרת ולא נבלעת בכלל "בסוגריים שומרים . ו-:"', () {
      expect(
        removePunctuation('(ראה&nbsp;שם: כך, וכך)'),
        equals('(ראה&nbsp;שם: כך וכך)'),
      );
    });

    test('ישות ב-attribute של תג נשמרת (התג כולו מדולג)', () {
      const input = '<a href="x?a=1&amp;b=2">קישור</a>, וכאן';

      expect(
        removePunctuation(input),
        equals('<a href="x?a=1&amp;b=2">קישור</a> וכאן'),
      );
    });

    test('ישות בסוף שורה אינה נחשבת לפיסוק-סיום מותר', () {
      // ה-";" של הישות אינו "." או ":" ולכן אינו הופך את השורה למסתיימת
      // בפיסוק מותר — מעבר השורה נמחק כרגיל.
      expect(
        removePunctuation('שורה ראשונה&nbsp;\nשורה שניה'),
        equals('שורה ראשונה&nbsp; שורה שניה'),
      );
    });

    test('ישות שנמצאת בשורה עם <br> נשמרת וה-<br> משוחזר', () {
      final result = removePunctuation('אחד&thinsp;שתים.<br>שלוש&nbsp;ארבע');

      expect(result, equals('אחד&thinsp;שתים.<br>שלוש&nbsp;ארבע'));
    });
  });

  group('removePunctuation — התנהגות בסיסית (רגרסיה)', () {
    test('מסיר את כל סימני הפיסוק באמצע השורה', () {
      expect(
        removePunctuation('א! ב: ג; ד. ה, ו? ז- ח— ט– י'),
        equals('א ב ג ד ה ו ז ח ט י'),
      );
    });

    test('שומר נקודתיים בסוף שורה', () {
      expect(removePunctuation('סוף הקטע:'), equals('סוף הקטע:'));
    });

    test('סוף פסוק (׃) אינו סימן פיסוק ואינו מוסר', () {
      expect(removePunctuation('וַיְהִי כֵן׃'), equals('וַיְהִי כֵן׃'));
    });

    test('מקף עברי (־) אינו מוסר', () {
      expect(removePunctuation('כׇּל־הָאָרֶץ'), equals('כׇּל־הָאָרֶץ'));
    });

    test('מחרוזת ריקה מוחזרת כמו שהיא', () {
      expect(removePunctuation(''), equals(''));
    });

    test('שורה בלי פיסוק אינה משתנה', () {
      expect(removePunctuation('שלום עולם'), equals('שלום עולם'));
    });

    test('מאחד שורות שאינן מסתיימות בפיסוק מותר', () {
      expect(removePunctuation('אחד\nשתים'), equals('אחד שתים'));
    });

    test('שומר מעבר שורה כשהשורה מסתיימת בנקודה', () {
      expect(removePunctuation('אחד.\nשתים'), equals('אחד.\nשתים'));
    });
  });

  group('normalizeForFindRefMatch', () {
    test('מחרוזת ריקה מחזירה ריקה', () {
      expect(normalizeForFindRefMatch(''), equals(''));
    });

    test('רווחים בלבד מחזירים מחרוזת ריקה', () {
      expect(normalizeForFindRefMatch('   '), equals(''));
      expect(normalizeForFindRefMatch('\t \n'), equals(''));
    });

    test('גרשיים כפולים (ASCII) מוסרים ללא הוספת רווח', () {
      // קריטי: "שו"ע" → "שוע" (לא "שו ע") כדי שראשי-תיבות יעבדו.
      expect(normalizeForFindRefMatch('שו"ע'), equals('שוע'));
      expect(normalizeForFindRefMatch('מ"ב'), equals('מב'));
    });

    test('גרשיים עבריים (״) מוסרים ללא הוספת רווח', () {
      expect(normalizeForFindRefMatch('שו״ע'), equals('שוע'));
      expect(normalizeForFindRefMatch('רמב״ם'), equals('רמבם'));
    });

    test('גרש בודד (\') מוסר ללא הוספת רווח', () {
      expect(normalizeForFindRefMatch("ה'"), equals('ה'));
    });

    test('גרש עברי (׳) מוסר ללא הוספת רווח', () {
      expect(normalizeForFindRefMatch('ה׳'), equals('ה'));
    });

    test('ניקוד עברי מוסר', () {
      expect(normalizeForFindRefMatch('בְּרֵאשִׁית'), equals('בראשית'));
      expect(normalizeForFindRefMatch('שָׁלוֹם'), equals('שלום'));
    });

    test('טעמי מקרא מוסרים', () {
      // טעם דרגא (U+05A7) על "בְּ"
      expect(normalizeForFindRefMatch('בְּ֧רֵאשִׁ֖ית'), equals('בראשית'));
    });

    test('אותיות אנגלית הופכות לאותיות קטנות', () {
      expect(normalizeForFindRefMatch('Genesis'), equals('genesis'));
      expect(normalizeForFindRefMatch('GENESIS'), equals('genesis'));
    });

    test('רווחים מרובים מתכווצים לרווח אחד', () {
      expect(normalizeForFindRefMatch('א   ב'), equals('א ב'));
      expect(normalizeForFindRefMatch('א\t\tב'), equals('א ב'));
    });

    test('תווים מיוחדים הופכים לרווח', () {
      expect(normalizeForFindRefMatch('א-ב'), equals('א ב'));
      expect(normalizeForFindRefMatch('א,ב'), equals('א ב'));
      expect(normalizeForFindRefMatch('א.ב'), equals('א ב'));
      expect(normalizeForFindRefMatch('א/ב'), equals('א ב'));
    });

    test('רווחים מובילים וסוגרים מקוצצים', () {
      expect(normalizeForFindRefMatch('  שלום  '), equals('שלום'));
    });

    test('ספרות נשמרות', () {
      expect(normalizeForFindRefMatch('פרק 1'), equals('פרק 1'));
      expect(normalizeForFindRefMatch('סימן 42'), equals('סימן 42'));
    });

    test('אותיות עבריות נשמרות', () {
      expect(
        normalizeForFindRefMatch('אבגדהוזחטיכלמנסעפצקרשת'),
        equals('אבגדהוזחטיכלמנסעפצקרשת'),
      );
    });

    test('שילוב: ניקוד+גרשיים+טעמים+רווחים', () {
      // "שוּ״ע - אוֹ״ח" → "שוע אוח"
      expect(normalizeForFindRefMatch('שוּ״ע - אוֹ״ח'), equals('שוע אוח'));
    });

    group('סימון עמוד גמרא (ב. / ב:)', () {
      test('נקודה אחרי 1–3 אותיות עבריות בסוף מחרוזת → עמוד א', () {
        expect(normalizeForFindRefMatch('ב.'), equals('ב א'));
        expect(normalizeForFindRefMatch('לט.'), equals('לט א'));
        expect(normalizeForFindRefMatch('קמד.'), equals('קמד א'));
      });

      test('נקודתיים אחרי 1–3 אותיות עבריות בסוף מחרוזת → עמוד ב', () {
        expect(normalizeForFindRefMatch('ב:'), equals('ב ב'));
        expect(normalizeForFindRefMatch('לט:'), equals('לט ב'));
      });

      test('נקודה/נקודתיים בסוף טוקן (לפני רווח) → עמוד', () {
        expect(normalizeForFindRefMatch('שבת ב.'), equals('שבת ב א'));
        expect(normalizeForFindRefMatch('שבת ב:'), equals('שבת ב ב'));
        expect(normalizeForFindRefMatch('ברכות לט.'), equals('ברכות לט א'));
      });

      test('נקודה בין אותיות (לא סוף טוקן) — לא מורחבת', () {
        // "א.ב" — נקודה שאינה בגבול מילה → נותרת ריווח רגיל
        expect(normalizeForFindRefMatch('א.ב'), equals('א ב'));
      });

      test('נקודה אחרי יותר מ-3 אותיות — לא מורחבת (לא מספר דף)', () {
        // "ראשי." — 4 אותיות, לא מספר דף
        expect(normalizeForFindRefMatch('ראשי.'), equals('ראשי'));
      });

      test('קיצור עם גרש לפני הנקודה — לא מורחב (פ"א. / רמ"א.)', () {
        // "פ"א." ← גרש לפני האות; לא ציון דף אלא קיצור
        expect(normalizeForFindRefMatch('פ"א.'), equals('פא'));
        expect(normalizeForFindRefMatch('רמ"א.'), equals('רמא'));
        expect(normalizeForFindRefMatch('מ"ב.'), equals('מב'));
      });
    });
  });

  group('titleTokenWithoutConjunction', () {
    test('ה\' הידיעה מוסרת', () {
      expect(titleTokenWithoutConjunction('הטור', allowVav: false), 'טור');
      expect(titleTokenWithoutConjunction('הקצר', allowVav: false), 'קצר');
    });

    test('ו\' החיבור מוסרת רק כש-allowVav דלוק', () {
      expect(titleTokenWithoutConjunction('וברכת', allowVav: true), 'ברכת');
      expect(titleTokenWithoutConjunction('וברכת', allowVav: false), isNull);
    });

    test('טוקן קצר מ-3 תווים אינו מזוהה — שארית של אות אחת עלולה להיות '
        'טוקן מיקום', () {
      expect(titleTokenWithoutConjunction('וב', allowVav: true), isNull);
      expect(titleTokenWithoutConjunction('הא', allowVav: false), isNull);
    });

    test('אות פותחת אחרת אינה אות חיבור', () {
      expect(titleTokenWithoutConjunction('משנה', allowVav: true), isNull);
      expect(titleTokenWithoutConjunction('בראשית', allowVav: true), isNull);
    });
  });

  group('titleMatchTokens', () {
    test('מוסיף את הגרסאות בלי אות-חיבור', () {
      expect(
        titleMatchTokens('משנה תורה הלכות תפילה וברכת כהנים'),
        containsAll(<String>['וברכת', 'ברכת', 'הלכות', 'לכות']),
      );
      expect(
        titleMatchTokens('ספר המצות הקצר'),
        containsAll(<String>['מצות', 'קצר']),
      );
    });

    test('ו\' שפותחת את הכותרת אינה אות חיבור ("ויקרא" נשאר שלם)', () {
      expect(titleMatchTokens('ויקרא רבה'), equals(<String>{'ויקרא', 'רבה'}));
    });

    test('ו\' שאינה פותחת כן מזוהה, גם כשהכותרת מתחילה ב-ו\'', () {
      expect(
        titleMatchTokens('ויקרא רבה ותוספות'),
        equals(<String>{'ויקרא', 'רבה', 'ותוספות', 'תוספות'}),
      );
    });
  });

  group('tocTextMatchesRef', () {
    test('הפניית תוסף עם גרשיים וע"ב מתאימה לכותרת TOC עם נקודתיים', () {
      expect(tocTextMatchesRef('דף סד:', 'ס"ד ע"ב'), isTrue);
    });

    test('הפניית ע"א מתאימה לעמוד א ולא לעמוד ב', () {
      expect(tocTextMatchesRef('דף סד.', 'ס"ד ע"א'), isTrue);
      expect(tocTextMatchesRef('דף סד:', 'ס"ד ע"א'), isFalse);
      expect(tocTextMatchesRef('דף סד.', 'ס"ד ע"ב'), isFalse);
    });

    test('אינה מתאימה דף אות-בודדת לדף עם סיומת זהה', () {
      // "ב ע"ב" לא יתאים ל"דף כב:" (התאמת טוקנים, לא substring)
      expect(tocTextMatchesRef('דף כב:', 'ב ע"ב'), isFalse);
      expect(tocTextMatchesRef('דף ב:', 'ב ע"ב'), isTrue);
    });

    test('הסדר מבדיל בין מספר הדף לציון העמוד', () {
      // "ב ע"א" (דף ב, עמוד א) — הטוקנים ב,א מול א,ב של "דף א:"
      expect(tocTextMatchesRef('דף א:', 'ב ע"א'), isFalse);
      expect(tocTextMatchesRef('דף ב.', 'ב ע"א'), isTrue);
      expect(tocTextMatchesRef('דף ב:', 'ב ע"א'), isFalse);
    });

    test('התאמה גולמית נשמרת ו-ref ריק לא מתאים', () {
      expect(tocTextMatchesRef('דף סד:', 'דף סד:'), isTrue);
      expect(tocTextMatchesRef('דף סד:', ''), isFalse);
    });
  });

  group('primeHighlightPattern', () {
    // תבנית "מבוססת אינדקס" מזויפת: מדגישה גם את וריאנט שגיאת הכתיב מסה,
    // שה-fallback (שמכיר רק את צורת השאילתה משה) לעולם לא היה מדגיש.
    final primedPattern = HighlightPattern(
      combinedPattern: '(?:משה|מסה)',
      wordPatterns: ['(?:משה|מסה)'],
      wordBoundaryEligible: [true],
    );

    test('highLight משתמש בתבנית שהוזנה מראש לאותם פרמטרים', () async {
      const query = 'משה';
      const options = {
        'משה_0': {'שגיאות כתיב': true},
      };

      await primeHighlightPattern(
        searchQuery: query,
        searchOptions: options,
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => primedPattern,
      );

      final result = highLight(
        'ויקח מסה גדולה',
        query,
        searchOptions: options,
      );
      expect(
        result,
        contains('<span style="color: otzaria-search-hit">מסה</span>'),
      );
    });

    test('פרמטרים שונים לא פוגעים בתבנית שהוזנה — מפתח לפי פרמטרים', () async {
      const query = 'משה אמר';
      await primeHighlightPattern(
        searchQuery: query,
        searchOptions: const {},
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => primedPattern,
      );

      // distance שונה → מפתח שונה → אין פגיעת מטמון, וזו לא שגיאה.
      final miss = highLight('ויקח מסה', query, searchDistance: 3);
      expect(miss, isNot(contains('<span')));

      // הפרמטרים המקוריים עדיין מוצאים את התבנית שהוזנה.
      final hit = highLight('ויקח מסה', query);
      expect(
        hit,
        contains('<span style="color: otzaria-search-hit">מסה</span>'),
      );
    });

    test('כשל בהבאה נבלע וה-fallback ממשיך לשרת', () async {
      const query = 'שלום';
      await primeHighlightPattern(
        searchQuery: query,
        searchOptions: const {},
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => throw StateError('index unavailable'),
      );

      // ה-fallback הסינכרוני (תבנית מבוססת-שאילתה) עדיין עובד.
      final result = highLight('שלום עולם', query);
      expect(
        result,
        contains('<span style="color: otzaria-search-hit">שלום</span>'),
      );
    });

    test('תבנית advanced אינה משמשת רינדור fuzzy — המצב חלק מהמפתח', () async {
      const query = 'משה רבנו';
      await primeHighlightPattern(
        searchQuery: query,
        searchOptions: const {},
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => primedPattern,
      );

      // רינדור במצב fuzzy עם אותם פרמטרים לא מוצא את תבנית ה-advanced,
      // ונופל ל-fallback (שדורש את שתי המילים — אין התאמה כאן).
      final fuzzyRender = highLight('ויקח מסה', query, isFuzzy: true);
      expect(fuzzyRender, isNot(contains('<span')));

      // רינדור advanced כן פוגע בתבנית.
      final advancedRender = highLight('ויקח מסה', query);
      expect(
        advancedRender,
        contains('<span style="color: otzaria-search-hit">מסה</span>'),
      );
    });

    test('קידומת בתוך ההתאמה אינה פוסלת הדגשה — "מיעוט" ב"במיעוט"', () async {
      const query = 'מיעוט';
      await primeHighlightPattern(
        searchQuery: query,
        searchOptions: const {},
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => HighlightPattern(
          combinedPattern: '(?:[בכלמהוש])?מיעוט',
          wordPatterns: ['מיעוט'],
          wordBoundaryEligible: [true],
        ),
      );

      final result = highLight('ראה במיעוט גדול', query);
      // רק "מיעוט" מודגש; ה"ב" של הקידומת נשאר מחוץ להדגשה.
      expect(
        result,
        contains('ב<span style="color: otzaria-search-hit">מיעוט</span>'),
      );
    });

    test(
      'תת-מחרוזת אקראית עדיין נדחית — "מיעוט" ב"שמיעוטי" לא מודגש',
      () async {
        const query = 'זריזות';
        await primeHighlightPattern(
          searchQuery: query,
          searchOptions: const {},
          alternativeWords: const {},
          spacingValues: const {},
          searchDistance: 0,
          isFuzzy: false,
          fetch: () async => HighlightPattern(
            combinedPattern: 'מיעוט',
            wordPatterns: ['מיעוט'],
            wordBoundaryEligible: [true],
          ),
        );

        // התבנית מתאימה את "מיעוט" בתוך "שמיעוטי", אך הגבול בקצה ההתאמה נכשל
        // (לפניו "ש", אחריו "י") — אין הדגשה.
        final result = highLight('ראה שמיעוטי כאן', query);
        expect(result, isNot(contains('<span')));
      },
    );

    test('הזנת תבנית חדשה מעדכנת את גרסת ההדגשה לרינדור-מחדש', () async {
      final before = highlightPatternRevision.value;
      await primeHighlightPattern(
        searchQuery: 'דוד המלך',
        searchOptions: const {},
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => primedPattern,
      );
      expect(highlightPatternRevision.value, greaterThan(before));
    });
  }, skip: engineReady ? false : searchEngineSkipReason);

  group('replaceHolyNames', () {
    test('שם הקודש בתוך פסוק מוחלף', () {
      expect(
        replaceHolyNames('ויאמר יהוה אל משה'),
        equals('ויאמר יקוק אל משה'),
      );
    });

    test('שם הקודש מנוקד מוחלף', () {
      expect(replaceHolyNames('לַֽיהֹוָֽה'), equals('לַֽיקֹוָֽק'));
    });

    test('"ויגביהוהו" אינה מוחלפת — 3 אותיות עבריות רצופות לפני התבנית', () {
      // https://otzaria.org/forum/post/6829 - "יהוה" בתוך מילה חילונית
      expect(replaceHolyNames('ויגביהוהו'), equals('ויגביהוהו'));
    });

    test('מילה חילונית דומה נוספת אינה מוחלפת', () {
      expect(replaceHolyNames('מגביהוהי'), equals('מגביהוהי'));
    });

    test('"ניהוה" הארמית (סוטה י ע"א) אינה מוחלפת - #6848', () {
      const line = 'וְדִלְמָא בְּזַרְעַיְיהוּ נִיהְוָה הֲוָה?';
      for (final style in HolyNameStyle.values) {
        expect(replaceHolyNames(line, style: style), line);
      }
    });

    test('מילים רגילות עם "יהוה" אחרי אות שאינה אות שימוש אינן מוחלפות', () {
      for (final w in [
        'ניהוה',
        'תיהוה',
        'איהוה',
        'זיהוה',
        'הגיהוה',
        'הניהוהו',
        'למיהוה',
        'כשיהוה',
        'ושיהוה',
        'דמיהוה',
        'דליהוה',
        'דתיהוה',
        'שתיהוה',
      ]) {
        expect(replaceHolyNames(w), w, reason: w);
      }
    });

    test('תחיליות אמיתיות לפני שם הקודש - מוחלפות', () {
      expect(replaceHolyNames('בריך יקרא דיהוה'), 'בריך יקרא דיקוק');
      expect(replaceHolyNames('היהוה אין בציון'), 'היקוק אין בציון');
      expect(replaceHolyNames('הליהוה תגמלו'), 'הליקוק תגמלו');
      expect(replaceHolyNames('ומיהוה אשה משכלת'), 'ומיקוק אשה משכלת');
      expect(replaceHolyNames('אשרי העם שיהוה אלהיו'), 'אשרי העם שיקוק אלהיו');
      for (final w in [
        'ליהוה',
        'ביהוה',
        'ויהוה',
        'מיהוה',
        'כיהוה',
        'וליהוה',
        'וביהוה',
        'מליהוה',
        'שביהוה',
      ]) {
        expect(replaceHolyNames(w), w.replaceFirst('יהוה', 'יקוק'), reason: w);
      }
    });

    test('טווחי השמות נשמרים עם תגיות, ניקוד וטעמים', () {
      const name = 'יְהוָ֖ה';
      const line = '<b>נִיהְוָה, וְלַֽ$name</b>־$name';
      const style = HolyNameStyle.hehApostrophe;

      final matches = findReplaceableHolyNames(line);

      expect(matches.map((match) => match.start), [
        line.indexOf(name),
        line.lastIndexOf(name),
      ]);
      expect(matches.map((match) => match.end), [
        line.indexOf(name) + name.length,
        line.length,
      ]);
      expect(
        replaceHolyNames(line, style: style),
        "<b>נִיהְוָה, וְלַֽה'</b>־ה'",
      );
    });

    test('שם בתחילת השורה מוחלף', () {
      expect(replaceHolyNames('יהוה אלהים'), equals('יקוק אלהים'));
    });

    test('שתי אותיות מנוקדות לפני השם — מוחלף; שלוש — לא', () {
      expect(replaceHolyNames('וּבַיהוָה'), equals('וּבַיקוָק'));
      expect(replaceHolyNames('גוּבַיהוָה'), equals('גוּבַיהוָה'));
    });

    group("סגנון ה'", () {
      test('שם הקודש בתוך פסוק מוחלף בה\'', () {
        expect(
          replaceHolyNames(
            'ויאמר יהוה אל משה',
            style: HolyNameStyle.hehApostrophe,
          ),
          equals("ויאמר ה' אל משה"),
        );
      });

      test('הניקוד והטעמים של השם מושמטים, אות השימוש נשמרת', () {
        expect(
          replaceHolyNames('לַֽיהֹוָֽה', style: HolyNameStyle.hehApostrophe),
          equals("לַֽה'"),
        );
      });
    });

    group('סגנון יי', () {
      test('ניקוד ה-ו וה-ה האחרונה עובר ל-י השנייה', () {
        expect(
          replaceHolyNames(
            'ויאמר יְהוָה אל משה',
            style: HolyNameStyle.doubleYod,
          ),
          equals('ויאמר יְיָ אל משה'),
        );
        expect(
          replaceHolyNames('לַֽיהֹוָֽה', style: HolyNameStyle.doubleYod),
          equals('לַֽייָֽ'),
        );
      });
    });

    group('סגנון ידוד', () {
      test('שם הקודש בתוך פסוק מוחלף בידוד', () {
        expect(
          replaceHolyNames(
            'ויאמר יהוה אל משה',
            style: HolyNameStyle.daletDalet,
          ),
          equals('ויאמר ידוד אל משה'),
        );
      });

      test('הניקוד והטעמים של השם נשמרים, כמו ביקוק', () {
        expect(
          replaceHolyNames('לַֽיהֹוָֽה', style: HolyNameStyle.daletDalet),
          equals('לַֽידֹוָֽד'),
        );
      });

      test('שתי אותיות שימוש מנוקדות לפני השם — מוחלף; שלוש — לא', () {
        expect(
          replaceHolyNames('וּבַיהוָה', style: HolyNameStyle.daletDalet),
          equals('וּבַידוָד'),
        );
        expect(
          replaceHolyNames('גוּבַיהוָה', style: HolyNameStyle.daletDalet),
          equals('גוּבַיהוָה'),
        );
      });
    });

    test('מילה חילונית אינה מוחלפת באף סגנון', () {
      for (final style in HolyNameStyle.values) {
        expect(
          replaceHolyNames('ויגביהוהו', style: style),
          equals('ויגביהוהו'),
          reason: '$style',
        );
      }
    });

    test('replaceHolyNamesMapped: אותה תוצאה, וטווח כל החלפה בקלט ובפלט', () {
      const text = 'יְהוָ֣ה ׀ יְהוָ֗ה אֵ֥ל, <b>ליהוה</b> ויגביהוהו';
      for (final style in HolyNameStyle.values) {
        final mapped = replaceHolyNamesMapped(text, style: style);
        expect(mapped.text, replaceHolyNames(text, style: style));
        expect(mapped.replacements, hasLength(3), reason: '$style');
        var inputCursor = 0, outputCursor = 0;
        for (final r in mapped.replacements) {
          // מה שבין ההחלפות לא השתנה.
          expect(
            mapped.text.substring(outputCursor, r.outputStart),
            text.substring(inputCursor, r.start),
          );
          expect(
            mapped.text.substring(r.outputStart, r.outputEnd),
            replaceHolyNames(text.substring(r.start, r.end), style: style),
          );
          inputCursor = r.end;
          outputCursor = r.outputEnd;
        }
        expect(
          mapped.text.substring(outputCursor),
          text.substring(inputCursor),
        );
      }
      expect(replaceHolyNamesMapped('אין שם').replacements, isEmpty);
    });

    group('HolyNameStyle.fromStorage', () {
      test('ממפה מפתחות שמורים ומחזיר יקוק כברירת מחדל', () {
        expect(HolyNameStyle.fromStorage('dalet'), HolyNameStyle.daletDalet);
        expect(HolyNameStyle.fromStorage('heh'), HolyNameStyle.hehApostrophe);
        expect(HolyNameStyle.fromStorage('yy'), HolyNameStyle.doubleYod);
        expect(HolyNameStyle.fromStorage('kuf'), HolyNameStyle.kufKuf);
        expect(HolyNameStyle.fromStorage(null), HolyNameStyle.kufKuf);
        expect(HolyNameStyle.fromStorage('אחר'), HolyNameStyle.kufKuf);
      });
    });
  });

  group(
    'גבולות מילה מול מפרידים עבריים',
    () {
      test('סוף-פסוק דבוק אינו נבלע בגבול המילה', () {
        // ׃ (U+05C3) מפריד מילים כמו במנוע — "ברא" לפני ׃ הוא טוקן שלם
        // וההדגשה חייבת לעבור את בדיקת הגבול, גם ללא רווח אחרי ה-׃.
        final result = highLight('בְּרֵאשִׁית ברא\u{05C3}והארץ היתה', 'ברא');
        expect(
          result,
          contains('<span style="color: otzaria-search-hit">ברא</span>'),
        );
      });

      test('נו"ן הפוכה אינה נבלעת בגבול המילה', () {
        final result = highLight('פסוק\u{05C6} אחר', 'פסוק');
        expect(
          result,
          contains('<span style="color: otzaria-search-hit">פסוק</span>'),
        );
      });

      test('ליגטורת יידיש לפני התאמה אינה נחשבת גבול מילה', () {
        final result = highLight('אב\u{05F0}שלום', 'שלום');
        expect(result, isNot(contains('<span')));
      });

      test('צורת תצוגה עברית לפני התאמה אינה נחשבת גבול מילה', () {
        final result = highLight('אב\u{FB1D}שלום', 'שלום');
        expect(result, isNot(contains('<span')));
      });
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  group(
    'מקף ופסק כמפרידי מילים בספירת המרווח',
    () {
      const verse = 'ויאמר לאברם ידע תדע כי־גר יהיה זרעך בארץ';

      test('מקף נספר כשתי מילים — מרווח 2 אינו מספיק', () {
        // האינדקס מפצל "כי־גר" לשתי מילים; ההדגשה סימנה כאן כבר במרווח 2
        // והמשתמש ראה מילים מודגשות לצד "אין תוצאות" בחלונית החיפוש.
        expect(
          computeHighlightRanges(verse, 'תדע זרעך', searchDistance: 2),
          isEmpty,
        );
      });

      test('מרווח 3 מתאים — כמו במנוע', () {
        final ranges = computeHighlightRanges(
          verse,
          'תדע זרעך',
          searchDistance: 3,
        );
        expect(ranges, hasLength(2));
        expect(
          [for (final range in ranges) verse.substring(range[0], range[1])],
          ['תדע', 'זרעך'],
        );
      });

      test('מילים שהמקף מחבר ביניהן מודגשות בנפרד', () {
        final result = highLight('תדע כי־גר יהיה', 'כי גר');
        expect(
          result,
          contains('<span style="color: otzaria-search-hit">כי</span>'),
        );
        expect(
          result,
          contains('<span style="color: otzaria-search-hit">גר</span>'),
        );
      });

      test('המקף נשמר בטקסט המודגש', () {
        expect(highLight('תדע כי־גר יהיה', 'כי גר'), contains('־'));
      });

      test('פסק בין המילים אינו נספר כמילה', () {
        expect(
          computeHighlightRanges(
            'תדע כי ׀ גר זרעך',
            'תדע זרעך',
            searchDistance: 3,
          ),
          hasLength(2),
        );
      });
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  group('formatTextWithSquareBrackets', () {
    const open = '<span style="font-size: 0.9167em">';
    const close = '</span>';
    String format(String text) =>
        formatTextWithSquareBrackets(formatTextWithParentheses(text));

    test('מקטין את הטקסט שבמרובעים, עם הסוגריים', () {
      expect(format('אמר [ועיין שם] כאן'), 'אמר $open[ועיין שם]$close כאן');
    });

    test('בלי מרובעים הטקסט אינו משתנה', () {
      expect(format('אמר (רש"י) שם'), 'אמר <small>(רש"י)</small> שם');
      expect(format('א &amp; ב'), 'א &amp; ב');
    });

    group('קינון', () {
      test('ההקטנה נגמרת בסוגר החיצוני, גם כשבפנים עגולים ומרובעים', () {
        expect(
          format('[א (ב [ג] ד) ה] חוץ'),
          '$open[א $close<small>(ב [ג] ד)</small>$open ה]$close חוץ',
        );
      });

      test('מרובעים בתוך מרובעים הם חלק מן החיצוניים', () {
        expect(format('א [ב [ג] ד] ה'), 'א $open[ב [ג] ד]$close ה');
      });

      test('זוג פנימי שהחיצוני שלו יתום — רק הפנימי מוקטן', () {
        expect(format('[א [ב] ג'), '[א $open[ב]$close ג');
      });

      test('עגולים בתוך מרובעים אינם מוקטנים פעמיים', () {
        expect(
          format('א [ב (ג) ד] ה'),
          'א $open[ב $close<small>(ג)</small>$open ד]$close ה',
        );
      });

      test('מרובעים בתוך עגולים — כשאר העגולים', () {
        expect(format('א (ב [ג] ד) ה'), 'א <small>(ב [ג] ד)</small> ה');
      });

      test('"דור המלקטים על אורח חיים", שורה 47331: הנקודה שאחרי הסוגר', () {
        const line =
            r'''ב) תנורים שלנו (oven) - או בלעך, או מבושל, [או שאר מקרים שנכנס בגדר טח בטיט (כגון "מצב שבת" [Shabbos mode] המצוי בארה"ב, שא"א להגדיל או להקטין האש ע"י הכפתורים), עי' סי' רנ"ד].''';
        final out = format(line);
        expect(out, endsWith(']$close.'));
        expect(
          out.replaceAll(open, '').replaceAll(close, ''),
          formatTextWithParentheses(line),
        );
      });
    });

    group('פסקה אחת בלבד', () {
      test('סוגר שאין לו זוג באותה פסקה — אינו מקטין', () {
        expect(format('א [ב ג'), 'א [ב ג');
        expect(format('א ב] ג'), 'א ב] ג');
        expect(format('א [ב<br>ג] ד'), 'א [ב<br>ג] ד');
        expect(format('<p>א [ב</p><p>ג] ד</p>'), '<p>א [ב</p><p>ג] ד</p>');
        expect(
          format('א [ב<h2>כותרת</h2>ד] ה'),
          'א [ב<h2>כותרת</h2>ד] ה',
        );
      });

      test('הזיווג אינו עובר תגי בלוק סמנטיים', () {
        for (final tag in ['section', 'aside', 'dd']) {
          final input = 'א [ב<$tag>ג</$tag>ד] ה';
          expect(format(input), input, reason: tag);
          final output = format('<$tag>[א]</$tag> [ב]');
          expect(output, '<$tag>$open[א]$close</$tag> $open[ב]$close');
        }
      });

      test('זוגות בפסקאות נפרדות מוקטנים כל אחד בפסקתו', () {
        expect(
          format('א [ב]<br>[ג] ד'),
          'א $open[ב]$close<br>$open[ג]$close ד',
        );
      });

      test('החישוב לשורה לבדה, בלי מצב משורות אחרות', () {
        expect(format('א [ב'), 'א [ב');
        expect(format('ג] ד'), 'ג] ד');
      });
    });

    group('תגים ומאפיינים', () {
      test('תג שחוצה את הסוגר נשמר, וההקטנה בכל צומת טקסט', () {
        expect(
          format('<b>לפני [התחלה</b> המשך] חוץ'),
          '<b>לפני $open[התחלה$close</b>$open המשך]$close חוץ',
        );
      });

      test('ערך מאפיין אינו נוגע, גם כשיש בו סוגריים ותגים', () {
        const titled = '<span title="[א] <b>">ב</span> [ג]';
        expect(
          format(titled),
          '<span title="[א] <b>">ב</span> $open[ג]$close',
        );
        const halfTitled = '<span title="[א">ב</span> ג]';
        expect(format(halfTitled), halfTitled);
      });

      test('סוגריים בקישורים ובציוני מפרש אינם נעטפים', () {
        const link = '<a href="otzaria://open?ref=[א]">כאן</a>';
        expect(format(link), link);
      });

      test('בכל קלט: מספר התגים הפותחים והסוגרים שווה', () {
        const inputs = [
          '<b>[א</b> ב] <i>[ג <u>ד</u>] ה</i>',
          '<p>[א <b>ב</p><p>ג]</b></p>',
          '[א <small>(ב [ג)</small> ד] ה',
        ];
        for (final input in inputs) {
          final out = format(input);
          expect(
            RegExp('<span').allMatches(out).length,
            RegExp('</span>').allMatches(out).length,
            reason: input,
          );
        }
      });
    });

    group('חוזי הטקסט (סקירת #7738)', () {
      test('`<` מילולי: השורה אינה משתנה, והטקסט הקנוני נשמר', () {
        for (final input in [
          'א < 3 [ב] ג',
          'א [ב] ג < 3',
          'א <!-- [ב] ג',
          'א <b [ב] ג',
        ]) {
          expect(
            format(input),
            formatTextWithParentheses(input),
            reason: input,
          );
          expect(
            removeHtmlTags(format(input)),
            removeHtmlTags(formatTextWithParentheses(input)),
            reason: input,
          );
        }
      });

      test('`<!--` רבים שלא נסגרו: זמן ליניארי', () {
        final input = '[א] ${'<!-- ' * 20000}[ב]';
        final watch = Stopwatch()..start();
        expect(formatTextWithSquareBrackets(input), input);
        expect(watch.elapsedMilliseconds, lessThan(200));
      });

      test('תגי טקסט גולמי: אין הזרקה לתוכם ואין זיווג עמם', () {
        const textarea = '<textarea>[א]</textarea> ב';
        expect(format(textarea), textarea);
        expect(
          format('<textarea/>[א]</textarea> [ב]'),
          '<textarea/>[א]</textarea> $open[ב]$close',
        );
        expect(
          format('<plaintext>[א]</plaintext> [ב]'),
          '<plaintext>[א]</plaintext> [ב]',
        );
        const style = '<style>a[x]{} [</style>א] ב';
        expect(format(style), style);
        expect(
          formatTextWithSquareBrackets('<script>if(a<b)x=[1];</script> [ג] ד'),
          '<script>if(a<b)x=[1];</script> $open[ג]$close ד',
        );
      });

      test('תג סגירה מדומה בטקסט גולמי בתוך ציון', () {
        for (final markerClass in ['raised-sup', 'link-anchor']) {
          final marker =
              '<span class="$markerClass">'
              '<script>const close = "</span>";</script>'
              '[א]</span>';
          expect(format('$marker [ב]'), '$marker $open[ב]$close');
        }
      });

      test('ציון הערה בתוך מרובעים: הציון עצמו אינו נעטף', () {
        expect(
          format('א [ב<sup class="footnote-marker">547</sup>] ג'),
          'א $open[ב$close<sup class="footnote-marker">547</sup>$open]$close ג',
        );
        expect(
          format('[א <span class="raised-sup">1</span>]'),
          '$open[א $close<span class="raised-sup">1</span>$open]$close',
        );
        // ציון בראש קטע מפרש (#7669) נושא סוגריים משלו.
        const head =
            '<span class="link-anchor-head link-anchor-3">[ג]</span> ד';
        expect(format(head), head);
        const unclosed = '[א <sup>1] ב';
        expect(format(unclosed), unclosed);
      });

      test('מיקרופדיה תלמודית, שורות 3026 ו-12833: אין span בתוך ה-sup', () {
        for (final line in const [
          r'''האומנים שהציבור ממנה אותם, שהפסידו, כגון: נוטע אילנות שקלקל; טבח [שוחט] שניבל; אומן [מקיז דם (שיטה מקובצת בבא מציעא קט א) או מוהל (רש"י שם)<sup class="footnote-marker">547</sup>] שחבל<sup class="footnote-marker">548</sup>; סופר שטעה בשטרות; מלמד תינוקות שפשע בתינוקות ולא לימד, או שלימד בטעות (כל אלה בבבא מציעא קט א). נחלקו הדעות אימתי מותר לסלקם:''',
          r'''לדעת הסוברים שנקלף מקצתו כשר, יש אומרים שאפילו נשאר כל שהוא (רמב"ם ושו"ע שם), ויש אומרים דוקא כשנשאר כשיעור סלע [ראה ערכו<sup class="footnote-marker">1970</sup>] (תוספות שם, בשם רבינו חננאל; רא"ש שם; שו"ע שם, בשם יש אומרים). למכשירים כשנקלף מקצתו, אם על ידי הקילוף השתנה ממראה שאר האתרוג:''',
        ]) {
          final out = format(line);
          expect(out, contains(open));
          expect(
            RegExp(r'<sup[^>]*>[^<]*<span').hasMatch(out),
            isFalse,
            reason: line,
          );
        }
      });
    });

    group('ישויות HTML', () {
      test('סוגריים כישויות מספריות ושמיות', () {
        expect(format('א &#91;ב&#93; ג'), 'א $open&#91;ב&#93;$close ג');
        expect(format('א &#x5B;ב&#x5d; ג'), 'א $open&#x5B;ב&#x5d;$close ג');
        expect(format('א &lsqb;ב&rsqb; ג'), 'א $open&lsqb;ב&rsqb;$close ג');
        expect(format('א &lbrack;ב] ג'), 'א $open&lbrack;ב]$close ג');
      });

      test('ישות אחרת אינה סוגר', () {
        expect(format('א &#92;ב] ג'), 'א &#92;ב] ג');
      });
    });
  });

  group('formatTextWithParentheses', () {
    test('עוטף טקסט בסוגריים ב-small', () {
      expect(
        formatTextWithParentheses('אמר (רש"י) שם'),
        'אמר <small>(רש"י)</small> שם',
      );
    });

    test('סוגריים מקוננים - רק הפנימיים נעטפים', () {
      expect(
        formatTextWithParentheses('א (ב (ג) ד) ה'),
        'א (ב <small>(ג)</small> ד) ה',
      );
    });

    test('סוגר פותח בלי סוגר סוגר נשאר כפי שהוא', () {
      expect(formatTextWithParentheses('אמר (רש"י שם'), 'אמר (רש"י שם');
    });

    test('סוגריים ב-style אינם נעטפים - rgb', () {
      const input = '<span style="color:rgb(200,30,30);">אדום</span>';
      expect(formatTextWithParentheses(input), input);
    });

    test('סוגריים ב-style אינם נעטפים - rgba ו-hsl', () {
      const rgba = '<span style="background-color:rgba(255,0,0,0.2);">א</span>';
      const hsl = '<span style="color:hsl(120,60%,35%);">ב</span>';
      expect(formatTextWithParentheses(rgba), rgba);
      expect(formatTextWithParentheses(hsl), hsl);
    });

    test('סוגריים ב-href אינם נעטפים', () {
      const input = '<a href="otzaria://inline-link?ref=בראשית (א)">כאן</a>';
      expect(formatTextWithParentheses(input), input);
    });

    test('סוגריים בתג עם סוגר זוויתי במאפיין אינם נעטפים', () {
      const input = '<span title="> (א)">טקסט</span>';
      expect(formatTextWithParentheses(input), input);
    });

    test('סוגריים אחרי סימני השוואה אינם נחשבים תג HTML', () {
      expect(
        formatTextWithParentheses('א < (ב) > ג'),
        'א < <small>(ב)</small> > ג',
      );
    });

    test('סוגריים בתגובת HTML אינם נעטפים', () {
      const input = '<!-- (הערה) --> אמר (רש"י)';
      expect(
        formatTextWithParentheses(input),
        '<!-- (הערה) --> אמר <small>(רש"י)</small>',
      );
    });

    test('סוגריים בטקסט נעטפים גם כשלתג שעוטף אותם יש סוגריים ב-style', () {
      expect(
        formatTextWithParentheses(
          '<span style="color:rgb(1,2,3);">אמר (רש"י) שם</span>',
        ),
        '<span style="color:rgb(1,2,3);">אמר <small>(רש"י)</small> שם</span>',
      );
    });

    test('תג בתוך הסוגריים אינו מפריע לזיהוי הסוגר הסוגר', () {
      expect(
        formatTextWithParentheses('(אמר <b>רש"י</b>) שם'),
        '<small>(אמר <b>רש"י</b>)</small> שם',
      );
    });

    test('סמן link-anchor שומר את הסוגריים שלו ללא small נוסף', () {
      const marker =
          '<a class="link-anchor link-anchor-0" '
          'href="otzaria://anchor?ref=3_0">(א)</a>';
      expect(formatTextWithParentheses('טקסט $marker'), 'טקסט $marker');
    });

    test('סמן link-anchor אינו נחשב קינון של סוגריים חיצוניים', () {
      const input = '(פסקה <a class="link-anchor">(א)</a>)';
      expect(
        formatTextWithParentheses(input),
        '<small>(פסקה <a class="link-anchor">(א)</a>)</small>',
      );
    });

    test('סוגריים בתוך קישור רגיל ממשיכים להיות מוקטנים', () {
      expect(
        formatTextWithParentheses('<a href="x">(עיין)</a>'),
        '<a href="x"><small>(עיין)</small></a>',
      );
    });

    test('סוגר סוגר שנמצא רק בתוך תג אינו נחשב סוגר', () {
      const input = '(אמר <span style="color:rgb(1,2,3);">רש"י</span> שם';
      expect(formatTextWithParentheses(input), input);
    });

    test('סימן קטן-מ בודד בלי תג אינו בולע את השורה', () {
      expect(
        formatTextWithParentheses('א < ב (ג) ד'),
        'א < ב <small>(ג)</small> ד',
      );
    });

    test('כמה פותחים לפני סוגר אחד - רק הפנימי נעטף', () {
      expect(
        formatTextWithParentheses('(א (ב (ג) ד'),
        '(א (ב <small>(ג)</small> ד',
      );
    });

    test('סוגר בודד לפני הסוגריים אינו משפיע', () {
      expect(
        formatTextWithParentheses('א) ב (ג)'),
        'א) ב <small>(ג)</small>',
      );
    });

    test('שני זוגות פנימיים בתוך חיצוני נעטפים בנפרד', () {
      expect(
        formatTextWithParentheses('(א (ב) (ג))'),
        '(א <small>(ב)</small> <small>(ג)</small>)',
      );
    });

    test('שורה ארוכה עם פותחים רבים בלי סוגר מעובדת בזמן ליניארי', () {
      final text = '${'ראה (שם ' * 2000}סוף (א)';
      final stopwatch = Stopwatch()..start();
      final result = formatTextWithParentheses(text);
      stopwatch.stop();

      expect(result, '${'ראה (שם ' * 2000}סוף <small>(א)</small>');
      expect(stopwatch.elapsedMilliseconds, lessThan(300));
    });
  });

  group('פסק — רווח יחיד (#6935)', () {
    // קלט → פלט זהה ל-removeVolwels ול-removeTeamim (אין ניקוד וטעמים).
    const shared = {
      'א ׀ ב': 'א ב',
      'א׀ב': 'א ב',
      'א׀': 'א ',
      '׀': ' ',
      'א&thinsp;<small>׀</small>&thinsp;ב': 'א<small> </small>ב',
      'א&thinsp;<b>׀</b> ב': 'א<b></b> ב',
      'א\u2009׀\u2009ב': 'א ב',
      'א־׀ב': 'א ב',
      'א׀׀ב': 'א ב',
      'א ׀ ׀ ב': 'א ב',
      'א&nbsp;׀&nbsp;ב': 'א&nbsp;ב',
      'א\u00A0׀ ב': 'א\u00A0ב',
      'אל ׀ שמעה': 'אל שמעה',
    };

    test('removeVolwels: רצף עם פסק הופך לרווח יחיד', () {
      for (final MapEntry(key: input, value: expected) in shared.entries) {
        expect(removeVolwels(input), expected, reason: input);
      }
      expect(removeVolwels('אֲ ׀ בַ֣'), 'א ב');
      expect(removeVolwels('א |׀ ב'), 'א ב');
    });

    test('removeTeamim: רצף עם פסק הופך לרווח יחיד והניקוד נשמר', () {
      for (final MapEntry(key: input, value: expected) in shared.entries) {
        expect(removeTeamim(input), expected, reason: input);
      }
      expect(removeTeamim('אֲ ׀ בַ֣'), 'אֲ בַ');
      // | אינו רווח בהסרת טעמים בלבד; מקף כן.
      expect(removeTeamim('א |׀ ב'), 'א | ב');
      expect(removeTeamim('אֲ־׀בְ'), 'אֲ בְ');
    });

    test('תגים שומרים מאפיינים ופסק אינו חוצה מעבר שורה', () {
      for (final clean in [removeVolwels, removeTeamim]) {
        expect(
          clean('א&thinsp;<small title="x> ׀ y">׀</small>&thinsp;ב'),
          'א<small title="x> ׀ y"> </small>ב',
        );
        for (final boundary in ['<br>', '<BR />', '</p><p>', '<hr>']) {
          expect(clean('א $boundary׀ ב'), 'א $boundary ב');
        }
      }
    });

    test('רווחי HTML מספריים מסביב לפסק שקולים לישויות בשמן', () {
      for (final clean in [removeVolwels, removeTeamim]) {
        expect(clean('א&#8201;<b>׀</b>&#x2009;ב'), 'א<b> </b>ב');
        expect(clean('א&#xA0;<b>׀</b>&#160;ב'), 'א&#xA0;<b></b>ב');
      }
    });

    test('היסטים קיימים נשמרים גם בתג קישור עם סימני פיסוק', () {
      const anchor = '<a href="x>y|z">';
      const source = 'א&thinsp;$anchor׀</a>&thinsp;ב';
      const expected = 'א$anchor </a>ב';
      final map = List<int>.generate(source.length, (i) => 50 + 3 * i);

      expect(removeVolwels(source, sourceOffsets: map), expected);
      expect(map, [
        50,
        for (var i = 0; i < anchor.length; i++)
          50 + 3 * (source.indexOf(anchor) + i),
        50 + 3 * source.indexOf('׀'),
        for (var i = 0; i < 4; i++) 50 + 3 * (source.indexOf('</a>') + i),
        50 + 3 * (source.length - 1),
      ]);
    });

    test('removeMarks לפי הדגלים', () {
      for (final input in [...shared.keys, 'אֲ ׀ בַ֣', 'א |׀ ב']) {
        expect(
          removeMarks(input, nikud: true, teamim: true),
          removeVolwels(input),
          reason: input,
        );
        expect(
          removeMarks(input, nikud: false, teamim: true),
          removeTeamim(input),
          reason: input,
        );
      }
      // הפסק שייך לטעמים: הסרת ניקוד בלבד משאירה אותו.
      expect(removeMarks('אֲ ׀ בַ֣', nikud: true, teamim: false), 'א ׀ ב֣');
      expect(removeMarks('אֲ ׀ ב', nikud: false, teamim: false), 'אֲ ׀ ב');
    });

    test('שורות אמיתיות מדניאל', () {
      // דניאל ד, כ: פסק ב-<small> בין שני &thinsp;.
      const daniel4 =
          '(כ) וְדִ֣י חֲזָ֣ה מַלְכָּ֡א עִ֣יר וְקַדִּ֣ישׁ '
          'נָחִ֣ת&thinsp;<small>׀</small>&thinsp;מִן־שְׁמַיָּ֡א וְאָמַר֩ '
          'גֹּ֨דּוּ אִֽילָנָ֜א וְחַבְּל֗וּהִי בְּרַ֨ם עִקַּ֤ר '
          'שׇׁרְשׁ֙וֹהִי֙ בְּאַרְעָ֣א שְׁבֻ֔קוּ וּבֶאֱסוּר֙ דִּֽי־פַרְזֶ֣ל '
          'וּנְחָ֔שׁ בְּדִתְאָ֖א דִּ֣י בָרָ֑א וּבְטַ֧ל שְׁמַיָּ֣א '
          'יִצְטַבַּ֗ע וְעִם־חֵיוַ֤ת בָּרָא֙ חֲלָקֵ֔הּ עַ֛ד דִּֽי־שִׁבְעָ֥ה '
          'עִדָּנִ֖ין יַחְלְפ֥וּן עֲלֽוֹהִי׃';
      expect(
        removeVolwels(daniel4),
        '(כ) ודי חזה מלכא עיר וקדיש נחת<small> </small>מן שמיא ואמר גדו '
        'אילנא וחבלוהי ברם עקר שרשוהי בארעא שבקו ובאסור די פרזל ונחש '
        'בדתאא די ברא ובטל שמיא יצטבע ועם חיות ברא חלקה עד די שבעה עדנין '
        'יחלפון עלוהי',
      );
      expect(
        removeTeamim(daniel4),
        '(כ) וְדִי חֲזָה מַלְכָּא עִיר וְקַדִּישׁ נָחִת<small> '
        '</small>מִן שְׁמַיָּא וְאָמַר גֹּדּוּ אִילָנָא וְחַבְּלוּהִי '
        'בְּרַם עִקַּר שׇׁרְשׁוֹהִי בְּאַרְעָא שְׁבֻקוּ וּבֶאֱסוּר דִּי '
        'פַרְזֶל וּנְחָשׁ בְּדִתְאָא דִּי בָרָא וּבְטַל שְׁמַיָּא '
        'יִצְטַבַּע וְעִם חֵיוַת בָּרָא חֲלָקֵהּ עַד דִּי שִׁבְעָה '
        'עִדָּנִין יַחְלְפוּן עֲלוֹהִי׃',
      );
      expect(removeVolwels(daniel4), contains('נחת<small> </small>מן שמיא'));

      // דניאל ב, כד: פסק ב-<b> אחרי &thinsp; בודד; רצף &nbsp; בלי פסק נשמר.
      const daniel2 =
          '(כד) כׇּל־קֳבֵ֣ל דְּנָ֗ה דָּֽנִיֵּאל֙ עַ֣ל עַל־אַרְי֔וֹךְ דִּ֚י '
          'מַנִּ֣י מַלְכָּ֔א לְהוֹבָדָ֖ה לְחַכִּימֵ֣י בָבֶ֑ל '
          'אֲזַ֣ל&thinsp;<b>׀</b> וְכֵ֣ן אֲמַר־לֵ֗הּ לְחַכִּימֵ֤י בָבֶל֙ '
          'אַל־תְּהוֹבֵ֔ד הַעֵ֙לְנִי֙ קֳדָ֣ם מַלְכָּ֔א וּפִשְׁרָ֖א '
          'לְמַלְכָּ֥א אֲחַוֵּֽא׃&nbsp;<span '
          'class="mam-spi-samekh">{ס}</span>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;';
      expect(
        removeVolwels(daniel2),
        '(כד) כל קבל דנה דניאל על על אריוך די מני מלכא להובדה לחכימי בבל '
        'אזל<b></b> וכן אמר לה לחכימי בבל אל תהובד העלני קדם מלכא ופשרא '
        'למלכא אחוא&nbsp;<span '
        'class="mam-spi-samekh">{ס}</span>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;',
      );
      expect(
        removeTeamim(daniel2),
        '(כד) כׇּל קֳבֵל דְּנָה דָּנִיֵּאל עַל עַל אַרְיוֹךְ דִּי מַנִּי '
        'מַלְכָּא לְהוֹבָדָה לְחַכִּימֵי בָבֶל אֲזַל<b></b> וְכֵן אֲמַר '
        'לֵהּ לְחַכִּימֵי בָבֶל אַל תְּהוֹבֵד הַעֵלְנִי קֳדָם מַלְכָּא '
        'וּפִשְׁרָא לְמַלְכָּא אֲחַוֵּא׃&nbsp;<span '
        'class="mam-spi-samekh">{ס}</span>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;',
      );
      for (final line in [daniel4, daniel2]) {
        for (final cleaned in [removeVolwels(line), removeTeamim(line)]) {
          expect(cleaned, isNot(contains('׀')));
          expect(cleaned, isNot(contains('thinsp')));
          expect(cleaned, isNot(contains('  ')));
        }
      }
    });

    test('sourceOffsets: אורך כאורך הפלט, עולה ומצביע לתו המקור', () {
      List<int> offsetsOf(
        String input,
        String Function(String, {List<int>? sourceOffsets}) clean,
      ) {
        final offsets = List<int>.generate(input.length, (i) => i);
        final out = clean(input, sourceOffsets: offsets);
        expect(offsets, hasLength(out.length), reason: input);
        for (var k = 0; k < out.length; k++) {
          if (k > 0) expect(offsets[k], greaterThan(offsets[k - 1]));
          final source = input[offsets[k]];
          if (out[k] != source) {
            // יחידה שהוחלפה ברווח: מקף, | או הפסק עצמו.
            expect(out[k], ' ', reason: '$input @ $k');
            expect('־|׀', contains(source), reason: '$input @ $k');
          }
        }
        return offsets;
      }

      for (final clean in [removeVolwels, removeTeamim]) {
        expect(offsetsOf('א ׀ ב', clean), [0, 1, 4]);
        expect(offsetsOf('א׀ב', clean), [0, 1, 2]);
        expect(offsetsOf('א־׀ב', clean), [0, 1, 3]);
        expect(offsetsOf('א\u2009׀\u2009ב', clean), [0, 2, 4]);
        // 'א' 0, &thinsp; 1–8, <small> 9–15, ׀ 16, </small> 17–24, &thinsp; 25–32.
        expect(offsetsOf('א&thinsp;<small>׀</small>&thinsp;ב', clean), [
          0,
          for (var i = 9; i <= 24; i++) i,
          33,
        ]);
        // 'א' 0, &thinsp; 1–8, <b> 9–11, ׀ 12, </b> 13–16, ' ' 17, 'ב' 18.
        expect(offsetsOf('א&thinsp;<b>׀</b> ב', clean), [
          0,
          9, 10, 11, //
          13, 14, 15, 16, 17, 18,
        ]);
        expect(offsetsOf('א&nbsp;׀&nbsp;ב', clean), [0, 1, 2, 3, 4, 5, 6, 14]);
        for (final input in [
          'אֲ ׀ בַ֣',
          'אֲדֹנָ֤י&thinsp;<small>׀</small>&thinsp;שֵׁנִית֙',
          'הָיָ֣ה&thinsp;<b>׀</b> בַּיּ֣וֹם',
        ]) {
          offsetsOf(input, clean);
        }
      }

      // ההיסטים עוברים דרך המיפוי הקיים, לא רק אינדקסים.
      const input = 'א ׀ ב';
      final shifted = [100, 105, 107, 110, 111];
      expect(removeVolwels(input, sourceOffsets: shifted), 'א ב');
      expect(shifted, [100, 105, 111]);
    });

    test('קלט בלי פסק אינו משתנה, ובלי שינוי מוחזר אותו מופע', () {
      for (final input in [
        'שלום עולם',
        'שלום&thinsp;עולם',
        'א\u2009ב',
        'א&nbsp;&nbsp;ב',
        'א <b> </b> ב',
      ]) {
        expect(identical(removeVolwels(input), input), isTrue, reason: input);
        expect(identical(removeTeamim(input), input), isTrue, reason: input);
      }
      const nikudOnly = 'אֲ\u2009בְּ  ג';
      expect(identical(removeTeamim(nikudOnly), nikudOnly), isTrue);
      // רווח דק ורווחים כפולים בלי פסק נשארים; רק הסימנים נמחקים.
      expect(removeVolwels('אֲ\u2009בְּ  ג'), 'א\u2009ב  ג');
      expect(removeTeamim('אֲ֣\u2009בְּ  ג'), 'אֲ\u2009בְּ  ג');
    });

    test('< שאינו תג אינו שובר את הכיווץ', () {
      for (final clean in [removeVolwels, removeTeamim]) {
        expect(clean('a < b ׀ c'), 'a < b c');
        expect(clean('a <׀ b'), 'a < b');
        expect(clean('1<2 ׀ 3>0'), '1<2 3>0');
        expect(clean('a < b ׀ c > d'), 'a < b c > d');
      }
    });
  });
}

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart' as notes;
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

import '../../support/search_engine_test_init.dart';
import 'literal_pattern_test_helper.dart';

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  tearDown(() async {
    await resetSectionSearchWorkerForTesting();
  });

  group('searchInContent - הגבלה לטווח (issue #1093)', () {
    const content = [
      '<h2>פרק א</h2>',
      'שמים ראשון',
      '<h2>פרק ב</h2>',
      'שמים שני',
      'שמים שלישי',
      '<h2>פרק ג</h2>',
      'שמים רביעי',
    ];

    test('מוצאות רק הופעות שבתוך הטווח, עם כתובת הקטע', () async {
      final results = await searchInContent(
        content: content,
        query: 'שמים',
        patternSource: literalPatternSource('שמים'),
        range: (start: 2, end: 5),
      );
      expect(results.map((r) => r.index), [3, 4]);
      expect(results.first.address.trim(), 'פרק ב');
    });

    test('end null — עד סוף הספר', () async {
      final results = await searchInContent(
        content: content,
        query: 'שמים',
        patternSource: literalPatternSource('שמים'),
        range: (start: 5, end: null),
      );
      expect(results.map((r) => r.index), [6]);
    });
  });

  test(
    'שאילתה ארוכה מאוד אינה מפילה את ה-worker ב-Stack overflow של RegExp',
    () async {
      final queries = [
        'אבגדהוזחטי' * 300,
        List.filled(600, 'אבגדה').join(' '),
      ];
      for (final query in queries) {
        for (final wholeWord in [true, false]) {
          final results = await searchInContent(
            content: ['את השמים $query ואת הארץ'],
            query: query,
            wholeWord: wholeWord,
          );
          expect(results, isEmpty);
        }
      }
    },
    skip: !engineReady,
  );

  group('searchInContent - התאמה חלקית (issue #1046)', () {
    test('"שמים" נמצא בתוך "השמים"', () async {
      final results = await searchInContent(
        content: ['בראשית ברא אלהים את השמים ואת הארץ'],
        query: 'שמים',
        wholeWord: false,
        patternSource: literalPatternSource('שמים', wholeWord: false),
      );
      expect(results.length, 1);
      expect(results.first.snippet, contains('השמים'));
    });

    test('אותו חיפוש במצב מילים שלמות אינו מוצא', () async {
      final results = await searchInContent(
        content: ['בראשית ברא אלהים את השמים ואת הארץ'],
        query: 'שמים',
        patternSource: literalPatternSource('שמים'),
      );
      expect(results, isEmpty);
    });

    test('תוצאה לכל הופעה — שלמה וחלקית באותה שורה', () async {
      final results = await searchInContent(
        content: ['שמים ושמים והשמים'],
        query: 'שמים',
        wholeWord: false,
        patternSource: literalPatternSource('שמים', wholeWord: false),
      );
      expect(results.length, 3);
    });

    // issue #1229 — שתי הופעות צמודות ("חכם אחכם") פוצלו לקטעים קטומים:
    // ה-snippet של כל הופעה נחתך באמצע הדרך להופעה השכנה, וכך תוצאה שלמה
    // הפכה ל"אחכם!" בלבד.
    test('הופעות צמודות באותה שורה — כל תוצאה מציגה את ההקשר המלא', () async {
      const line = 'קשיא גוים אגוים, קשיא חכם אחכם! לא קשיא הא במותיב פירקי';
      final results = await searchInContent(
        content: [line],
        query: 'חכם',
        wholeWord: false,
        patternSource: literalPatternSource('חכם', wholeWord: false),
      );
      expect(results.length, 2);
      for (final result in results) {
        expect(result.snippet, contains('קשיא חכם אחכם! לא קשיא'));
      }
    });

    test('גבול באמצע מילה בין הופעות — כל תוצאה מציגה הקשר מלא', () async {
      const line = 'אבג מילה אבג';
      final results = await searchInContent(
        content: [line],
        query: 'אבג',
        patternSource: literalPatternSource('אבג'),
      );
      expect(results.length, 2);
      for (final result in results) {
        expect(result.snippet, line);
      }
      // issue #3083 — שתי הופעות נשמרות לניווט, אך מוצגות כשורה אחת.
      expect(results.map((r) => r.matchOffset), [0, 9]);
      expect(results[1].sharesSnippetWith(results[0]), isTrue);
    });

    test('הופעות צמודות בשורה ארוכה חולקות קטע (issue #3083)', () async {
      final filler = List.filled(60, 'מילה').join(' ');
      final line = 'אבג מילה אבג $filler';
      final results = await searchInContent(
        content: [line],
        query: 'אבג',
        patternSource: literalPatternSource('אבג'),
      );
      expect(results.map((r) => r.matchOffset), [0, 9]);
      expect(results[0].snippet, startsWith('אבג מילה אבג'));
      expect(results[1].sharesSnippetWith(results[0]), isTrue);
    });

    test(
      'קבוצה עד 90 תווים בשורה ארוכה — שתי ההופעות בקטע (issue #3083)',
      () async {
        final words = List.filled(40, 'מילה').join(' ');
        final mid = List.filled(14, 'דבר').join(' ');
        final results = await searchInContent(
          content: ['$words אבג $mid אבג $words'],
          query: 'אבג',
          patternSource: literalPatternSource('אבג'),
        );
        expect(results.length, 2);
        expect(results[1].sharesSnippetWith(results[0]), isTrue);
        expect('אבג'.allMatches(results[0].snippet).length, 2);
      },
    );

    test(
      'בתקרה — הקטע האחרון אינו מציג הופעה שלא נספרה (issue #3083)',
      () async {
        final results = await searchInContent(
          content: [for (var i = 0; i < 999; i++) 'אבג', 'אבג מילה ועוד אבג'],
          query: 'אבג',
          patternSource: literalPatternSource('אבג'),
        );
        expect(results.length, 1000);
        expect(results.last.index, 999);
        expect('אבג'.allMatches(results.last.snippet).length, 1);
      },
    );

    test('טקסט מחזורי אינו מחבר קבוצות רחוקות בשרשרת', () async {
      final results = await searchInContent(
        content: ['אבג ' * 400],
        query: 'אבג',
        patternSource: literalPatternSource('אבג'),
      );
      final starts = [
        for (var i = 0; i < results.length; i++)
          if (i == 0 || !results[i].sharesSnippetWith(results[i - 1])) i,
      ];
      expect(starts.length, greaterThan(10));
      for (var group = 0; group < starts.length; group++) {
        final first = starts[group];
        final end = group + 1 < starts.length
            ? starts[group + 1]
            : results.length;
        expect(
          results[end - 1].matchOffset! - results[first].matchOffset!,
          lessThanOrEqualTo(90),
        );
      }
    });

    test('הופעות רחוקות באותה שורה ארוכה אינן מאוחדות (issue #3083)', () async {
      final filler = List.filled(60, 'מילה').join(' ');
      final line = 'אבג $filler אבג';
      final results = await searchInContent(
        content: [line],
        query: 'אבג',
        patternSource: literalPatternSource('אבג'),
      );
      expect(results.length, 2);
      expect(results[1].sharesSnippetWith(results[0]), isFalse);
    });

    test('רק קבוצת מקור מפורשת באותה שורה מאוחדת (issue #3083)', () {
      TextSearchResult result(int index, int offset, {int? groupOffset}) =>
          TextSearchResult(
            snippet: 'אבג מילה אבג',
            index: index,
            query: 'אבג',
            address: 'א',
            matchOffset: offset,
            snippetGroupOffset: groupOffset,
          );
      final first = result(1, 0, groupOffset: 0);
      expect(result(1, 9, groupOffset: 0).sharesSnippetWith(first), isTrue);
      expect(result(2, 0, groupOffset: 0).sharesSnippetWith(first), isFalse);
      expect(result(1, 40, groupOffset: 40).sharesSnippetWith(first), isFalse);
      expect(result(1, 9).sharesSnippetWith(first), isFalse);
      expect(result(1, 9).sharesSnippetWith(result(1, 0)), isFalse);
    });

    test('היסט ההתאמה מצביע על הופעה בתוך המילה', () async {
      final results = await searchInContent(
        content: ['את השמים'],
        query: 'שמים',
        wholeWord: false,
        patternSource: literalPatternSource('שמים', wholeWord: false),
      );
      expect(results.single.matchOffset, 4);
    });
  });

  group('searchInContent - whole word matching', () {
    test(
      'finds whole words in every position, rejects partial words',
      () async {
        // (שם, שורה, שאילתה, מספר תוצאות צפוי)
        const cases = <(String, String, String, int)>[
          ('finds exact whole-word match', 'שמע ישראל', 'שמע', 1),
          (
            'does not match partial word (query is prefix of longer word)',
            'שמעון',
            'שמע',
            0,
          ),
          (
            'does not match partial word (query is suffix of longer word)',
            'ושמע',
            'שמע',
            0,
          ),
          (
            'does not match partial word (query is infix of longer word)',
            'ושמעון',
            'שמע',
            0,
          ),
          ('finds word at beginning of line', 'ישראל עם', 'ישראל', 1),
          ('finds word at end of line', 'עם ישראל', 'ישראל', 1),
          ('finds word surrounded by punctuation', '(שמע)', 'שמע', 1),
          (
            'does not match when query appears only as partial in all occurrences',
            'שמעון ושמעיהו',
            'שמע',
            0,
          ),
          (
            'finds match when one occurrence is whole word and another is partial',
            'שמע ושמעון',
            'שמע',
            1,
          ),
        ];
        for (final (name, line, query, expected) in cases) {
          final results = await searchInContent(
            content: [line],
            query: query,
            patternSource: literalPatternSource(query),
          );
          expect(results.length, expected, reason: name);
        }
      },
    );

    test('מוצא מילה מנוקדת הצמודה לגרשיים עבריים (״)', () async {
      final results = await searchInContent(
        content: ['דִּכְתִיב: ״וַאֲשֶׁר הֲרֵעֹתִי״.'],
        query: 'הרעתי',
        patternSource: literalPatternSource('הרעתי'),
      );
      expect(results.length, 1);
    });

    test('מוצא מילה מנוקדת גם כשהשאילתה עצמה מנוקדת', () async {
      final results = await searchInContent(
        content: ['דִּכְתִיב: ״וַאֲשֶׁר הֲרֵעֹתִי״.'],
        query: 'הֲרֵעֹתִי',
        patternSource: literalPatternSource('הֲרֵעֹתִי'),
      );
      expect(results.length, 1);
    });

    test('מוצא מילה הצמודה לגרש עברי (׳)', () async {
      final results = await searchInContent(
        content: ['ר׳ עקיבא'],
        query: 'ר',
        patternSource: literalPatternSource('ר'),
      );
      expect(results.length, 1);
    });

    test('ליגטורת יידיש (װ) נחשבת אות — לא שוברת מילה שלמה', () async {
      final results = await searchInContent(
        content: ['אװ שלום'],
        query: 'אװ',
        patternSource: literalPatternSource('אװ'),
      );
      expect(results.length, 1);
    });

    test('ליגטורת יידיש צמודה פוסלת התאמה חלקית', () async {
      final results = await searchInContent(
        content: ['שמעװ'],
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
      );
      expect(results, isEmpty);
    });

    test('returns empty for empty content', () async {
      final results = await searchInContent(
        content: [],
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
      );
      expect(results, isEmpty);
    });

    test('returns empty for empty query', () async {
      final results = await searchInContent(content: ['שמע ישראל'], query: '');
      expect(results, isEmpty);
    });
  });

  group('searchInContent - הופעות מרובות באותה שורה', () {
    test('שתי הופעות באותה שורה — שתי תוצאות על אותו אינדקס', () async {
      final results = await searchInContent(
        content: ['אמר רבי יהודה דבר אחד ועוד אמר יהודה בן גרוש דבר אחר'],
        query: 'יהודה',
        patternSource: literalPatternSource('יהודה'),
      );
      expect(results.length, 2);
      expect(results[0].index, 0);
      expect(results[1].index, 0);
    });

    test('כל תוצאה נושאת את אורך השורה הנקייה לגלילה בלי התוכן', () async {
      const line = 'אמר רבי יהודה דבר אחד ועוד אמר יהודה בן גרוש דבר אחר';
      final results = await searchInContent(
        content: [line],
        query: 'יהודה',
        patternSource: literalPatternSource('יהודה'),
      );
      expect(results.length, 2);
      for (final result in results) {
        expect(result.lineLength, line.length);
        expect(
          matchFractionFromLineLength(
            matchOffset: result.matchOffset,
            lineLength: result.lineLength,
          ),
          matchFractionInLine(
            line,
            'יהודה',
            matchOffset: result.matchOffset,
            pattern: literalPattern('יהודה'),
          ),
        );
      }
    });

    test('הופעות קרובות חולקות קטע אחד שמכיל את שתיהן (issue #3083)', () async {
      final results = await searchInContent(
        content: ['אמר רבי יהודה דבר אחד ועוד אמר יהודה בן גרוש דבר אחר'],
        query: 'יהודה',
        patternSource: literalPatternSource('יהודה'),
      );
      expect(results.map((r) => r.matchOffset), [8, 31]);
      expect('יהודה'.allMatches(results[0].snippet).length, 2);
      expect(results[0].snippet, contains('רבי'));
      expect(results[0].snippet, contains('בן גרוש'));
      expect(results[1].sharesSnippetWith(results[0]), isTrue);
    });

    test('בשורה ארוכה — כל תוצאה מקבלת snippet סביב ההופעה שלה', () async {
      final padding = List.generate(60, (i) => 'מלל$i').join(' ');
      final results = await searchInContent(
        content: ['יהודה בתחילה $padding יהודה בסוף'],
        query: 'יהודה',
        patternSource: literalPatternSource('יהודה'),
      );
      expect(results.length, 2);
      expect(results[0].snippet, contains('בתחילה'));
      expect(results[0].snippet, isNot(contains('בסוף')));
      expect(results[1].snippet, contains('בסוף'));
      expect(results[1].snippet, isNot(contains('בתחילה')));
    });

    test('כל תוצאה נושאת את היסט ההופעה שלה בשורה', () async {
      final results = await searchInContent(
        content: ['אמר רבי יהודה דבר אחד ועוד אמר יהודה בן גרוש דבר אחר'],
        query: 'יהודה',
        patternSource: literalPatternSource('יהודה'),
      );
      expect(results.length, 2);
      expect(results[0].matchOffset, 8);
      expect(results[1].matchOffset, 31);
    });

    test('שורה קצרה — ה-snippet הוא השורה המלאה', () async {
      final results = await searchInContent(
        content: ['שמע ישראל'],
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
      );
      expect(results.single.snippet, 'שמע ישראל');
    });

    test('תקרת 1000 התוצאות נאכפת גם על הופעות באותה שורה', () async {
      final line = List.filled(1005, 'שמע').join(' ');
      final results = await searchInContent(
        content: [line],
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
      );
      expect(results.length, 1000);
    });
  });

  group('searchInContent - רענון תוכן', () {
    Future<List<int>> search(List<String> content) async => [
      for (final result in await searchInContent(
        content: content,
        query: 'אור',
        patternSource: literalPatternSource('אור'),
      ))
        result.index,
    ];

    test(
      'טעינה חוזרת זהה ואחריה עדכון באותו אורך מחפשים בתוכן הנכון',
      () async {
        const content = ['אור ראשון', 'חושך'];
        expect(await search(content), [0]);
        expect(await search(List.of(content)), [0]);
        expect(await search(['חושך', 'אור שני']), [1]);
      },
    );

    test('שגיאה ב-worker מאפשרת לשלוח שוב את אותה רשימת תוכן', () async {
      const content = ['אור'];
      await expectLater(
        searchInContent(content: content, query: 'אור', patternSource: '('),
        throwsA(isA<StateError>()),
      );
      expect(await search(content), [0]);
    });

    test('בקשה שהתיישנה בזמן אתחול אינה נשלחת ל-worker', () async {
      final old = searchInContent(
        content: const ['אור ישן'],
        query: 'אור',
        patternSource: literalPatternSource('אור'),
        isCurrent: () => false,
      );
      expect(await search(const ['חושך', 'אור חדש']), [1]);
      expect(await old, isEmpty);
    });
  });

  group('searchInContent - whitespace normalization', () {
    test('מוצא ביטוי כשיש תג HTML עם רווחים סביבו', () async {
      final results = await searchInContent(
        content: ['<b>כמשה </b> מפי הגבורה'],
        query: 'כמשה מפי הגבורה',
        patternSource: literalPatternSource('כמשה מפי הגבורה'),
      );
      expect(results.length, 1);
    });

    test('מוצא ביטוי כשמקף עברי מפריד מילים', () async {
      final results = await searchInContent(
        content: ['אשר־שמע משה'],
        query: 'אשר שמע',
        patternSource: literalPatternSource('אשר שמע'),
      );
      expect(results.length, 1);
    });

    test('מוצא ביטוי כשהשאילתה מכילה רווח כפול', () async {
      final results = await searchInContent(
        content: ['שמע ישראל'],
        query: 'שמע  ישראל',
        patternSource: literalPatternSource('שמע  ישראל'),
      );
      expect(results.length, 1);
    });

    test('מוצא ביטוי כשהמקף במילת החיפוש עצמה', () async {
      final results = await searchInContent(
        content: ['אשר־שמע משה'],
        query: 'אשר־שמע',
        patternSource: literalPatternSource('אשר־שמע'),
      );
      expect(results.length, 1);
    });

    test('מוצא מילה כששאילתה מסתיימת בגרשיים (הרעתי")', () async {
      final results = await searchInContent(
        content: ['דכתיב: ״ואשר הרעתי״.'],
        query: 'הרעתי"',
        patternSource: literalPatternSource('הרעתי"'),
      );
      expect(results.length, 1);
    });

    test('מוצא ביטוי רב-מילים עם גרש פנימי (ר׳ עקיבא)', () async {
      final results = await searchInContent(
        content: ['אמר ר׳ עקיבא שלום'],
        query: 'ר׳ עקיבא',
        patternSource: literalPatternSource('ר׳ עקיבא'),
      );
      expect(results.length, 1);
    });

    test('גרשיים פנימי אינו גבול — "רש" לא נמצא בתוך רש״י', () async {
      final results = await searchInContent(
        content: ['אמר רש״י כאן'],
        query: 'רש',
        patternSource: literalPatternSource('רש'),
      );
      expect(results, isEmpty);
    });

    test('זוג גרשים (\'\') נחשב גרשיים — "אב" לא נמצא בתוך אב\'\'ג', () async {
      final results = await searchInContent(
        content: ["דף עם אב''ג בתוכו"],
        query: 'אב',
        patternSource: literalPatternSource('אב'),
      );
      expect(results, isEmpty);
    });

    test('סימן צמוד אחרי גרשיים אינו עוקף את הגבול', () async {
      final results = await searchInContent(
        content: ['דף עם אב״ֿג בתוכו'],
        query: 'אב',
        patternSource: literalPatternSource('אב'),
      );
      expect(results, isEmpty);
    });

    test('רצפי-ציטוט משורשרים בסימנים (רמב'
        'ְ"ם) — טוקן אחד', () async {
      final results = await searchInContent(
        content: [
          'דף עם רמב'
              'ְ"ם בתוכו',
        ],
        query: 'רמב',
        patternSource: literalPatternSource('רמב'),
      );
      expect(results, isEmpty);
    });
  });

  group('searchInContent - ההופעות שסביב השורה הפתוחה (issue #8405)', () {
    final content = [for (var i = 0; i < 6000; i++) 'שורה $i שמע ישראל'];

    test('בטווח — 1000 סביב השורה, חצי לפניה, הכל בתוך הטווח', () async {
      bool? truncated;
      bool? skipped;
      final results = await searchInContent(
        content: content,
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        range: (start: 1000, end: 4000),
        anchorLine: 3000,
        onTruncated: (t) => truncated = t,
        onSkippedBefore: (s) => skipped = s,
      );
      expect(results.first.index, 2500);
      expect(results.last.index, 3499);
      expect(results.length, 1000);
      expect(truncated, isTrue);
      expect(skipped, isTrue);
    });

    test('שורה פתוחה אחרי סוף הטווח — 1000 האחרונות שבו', () async {
      bool? skipped;
      final results = await searchInContent(
        content: content,
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        range: (start: 0, end: 5000),
        anchorLine: 5500,
        onSkippedBefore: (s) => skipped = s,
      );
      expect(results.first.index, 4000);
      expect(results.last.index, 4999);
      expect(skipped, isTrue);
    });
  });

  group('searchInContent - תקרת התוצאות (issue #1053)', () {
    test('מעל התקרה — מוחזרות 1000 ו-onTruncated מדווח true', () async {
      bool? truncated;
      final results = await searchInContent(
        content: List.filled(1005, 'שמע ישראל'),
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        onTruncated: (t) => truncated = t,
      );
      expect(results.length, 1000);
      expect(
        truncated,
        isTrue,
        reason: 'החיפוש נעצר לפני סוף הספר — המסך חייב לדעת',
      );
    });

    test('מתחת לתקרה — onTruncated מדווח false', () async {
      bool? truncated;
      final results = await searchInContent(
        content: List.filled(5, 'שמע ישראל'),
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        onTruncated: (t) => truncated = t,
      );
      expect(results.length, 5);
      expect(truncated, isFalse);
    });

    test('בדיוק על התקרה — כל ההופעות נמצאו, לא מסומן כחתוך', () async {
      bool? truncated;
      final results = await searchInContent(
        content: List.filled(1000, 'שמע ישראל'),
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        onTruncated: (t) => truncated = t,
      );
      expect(results.length, 1000);
      expect(truncated, isFalse);
    });

    test('בדיוק על התקרה ואחריה שורות בלי התאמות — לא מסומן כחתוך', () async {
      bool? truncated;
      final results = await searchInContent(
        content: [...List.filled(1000, 'שמע ישראל'), 'שורה ללא התאמה'],
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        onTruncated: (t) => truncated = t,
      );
      expect(results.length, 1000);
      expect(truncated, isFalse);
    });

    test('הופעות עודפות באותה שורה אחרונה — מסומן כחתוך', () async {
      bool? truncated;
      final results = await searchInContent(
        content: [
          ...List.filled(999, 'שמע ישראל'),
          'שמע ואחר כך שמע ושוב שמע',
        ],
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        onTruncated: (t) => truncated = t,
      );
      expect(results.length, 1000);
      expect(truncated, isTrue);
    });
  });

  group('searchInContent - ביטוי שנמשך לשורה הבאה (issue #1703)', () {
    const content = [
      '<h2>פרק א</h2>',
      'ויבדל בין המים אשר מתחת לרקיע ובין המים',
      '(ג) ויאמר אלהים יקוו המים',
      '<h2>פרק ב</h2>',
      'ויאמר אלהים יהי מאורת',
    ];

    test('נמצא פעם אחת, בשורה שבה הוא מתחיל, עם שתי השורות בקטע', () async {
      final results = await searchInContent(
        content: content,
        query: 'ובין המים ויאמר אלהים',
        patternSource: literalPatternSource('ובין המים ויאמר אלהים'),
      );
      expect(results, hasLength(1));
      final result = results.single;
      expect(result.index, 1);
      expect(result.continuesToNextLine, isTrue);
      expect(result.snippet, contains('ובין המים\nויאמר אלהים'));
      expect(result.snippet, isNot(contains('(ג)')));
      expect(result.matchOffset, content[1].indexOf('ובין'));
    });

    test('הופעה בתוך שורה אינה מסומנת כנמשכת', () async {
      final results = await searchInContent(
        content: content,
        query: 'יקוו המים',
        patternSource: literalPatternSource('יקוו המים'),
      );
      expect(results.map((r) => (r.index, r.continuesToNextLine)), [
        (2, false),
      ]);
    });

    test('כותרת עוצרת ביטוי', () async {
      final results = await searchInContent(
        content: content,
        query: 'המים פרק',
        patternSource: literalPatternSource('המים פרק'),
      );
      expect(results, isEmpty);
      final across = await searchInContent(
        content: content,
        query: 'יקוו המים ויאמר',
        patternSource: literalPatternSource('יקוו המים ויאמר'),
      );
      expect(across, isEmpty);
    });

    test('ביטוי שנמשך אל מחוץ לטווח אינו נספר', () async {
      final results = await searchInContent(
        content: content,
        query: 'ובין המים ויאמר',
        patternSource: literalPatternSource('ובין המים ויאמר'),
        range: (start: 0, end: 2),
      );
      expect(results, isEmpty);
    });

    test('רק שאילתה של כמה מילים נבדקת מעבר לשורה', () {
      expect(queryCanCrossLines('המים'), isFalse);
      expect(queryCanCrossLines('  המים  '), isFalse);
      expect(queryCanCrossLines('ובין המים'), isTrue);
      expect(queryCanCrossLines('אשר־שמע'), isTrue);
      expect(queryCanCrossLines('הלכה\u0085ברורה'), isTrue);
      expect(queryCanCrossLines('\u0085הלכה\u0085'), isFalse);
      expect(queryCanCrossLines('הלכה\uFEFFברורה'), isFalse);
    });

    for (final wholeWord in [true, false]) {
      test(
        'מפריד NEL מוצא ביטוי בין שורות עם המנוע, wholeWord=$wholeWord',
        () async {
          final results = await searchInContent(
            content: const ['<h2>פרק א</h2>', 'תחילת הלכה', 'ברורה סוף'],
            query: 'הלכה\u0085ברורה',
            wholeWord: wholeWord,
          );
          expect(
            results.map(
              (r) => (r.index, r.matchOffset, r.continuesToNextLine),
            ),
            [(1, 6, true)],
          );
          expect(results.single.snippet, contains('הלכה\nברורה'));
        },
        skip: engineReady ? false : searchEngineSkipReason,
      );
    }

    test('מילה בסוף שורה ובתחילת הבאה — תוצאה לכל הופעה, בלי המשך', () async {
      final results = await searchInContent(
        content: content,
        query: 'המים',
        patternSource: literalPatternSource('המים'),
      );
      expect(results.map((r) => (r.index, r.continuesToNextLine)), [
        (1, false),
        (1, false),
        (2, false),
      ]);
    });

    test('שאילתה של מילה אחת אינה סורקת מעבר לשורה', () async {
      // תבנית-גשש שמתאימה רק מעבר לשורה: תוצאה בה מוכיחה שהסריקה רצה.
      const probe = 'המים\\nויאמר';
      final oneWord = await searchInContent(
        content: content,
        query: 'המים',
        patternSource: probe,
      );
      expect(oneWord, isEmpty);

      final phrase = await searchInContent(
        content: content,
        query: 'המים ויאמר',
        patternSource: probe,
      );
      expect(phrase.map((r) => (r.index, r.continuesToNextLine)), [
        (1, true),
      ]);
    });

    test('עצירת הסריקה במעבר השורה אינה משנה את הביטוי הנמשך', () {
      const pairs = [
        ('אמר רבי יוחנן אמר', 'רבי יוחנן'),
        ('ויאמר משה', 'אמר רבי יוחנן'),
        ('אמר רבי', 'יוחנן אמר רבי'),
        ('ובין המים (ג)', '(ד) ויאמר אלהים'),
        ('אמר\nרבי אמר', 'רבי יוחנן'),
        ('', 'אמר רבי'),
      ];
      final sources = [
        for (final query in ['אמר רבי', 'רבי יוחנן', 'המים ויאמר'])
          for (final wholeWord in [true, false])
            literalPatternSource(query, wholeWord: wholeWord),
        // צורת _phraseFirst של בניית התבנית: lookahead לפני גבול המילה.
        '(?=${stripWordBoundaryWrapper(literalPatternSource('אמר רבי'))})'
            '${literalPatternSource('אמר רבי')}',
        // תבניות שמתאימות במעבר השורה עצמו, לפניו או אחריו, או התאמה ריקה.
        'x*',
        '',
        r'\n',
        r'\s',
        r'\s\S+\s\S+',
        r'(?=\n)',
        r'(?<=\n)\S+',
        r'[^>]*יוחנן',
        r'.+',
        r'אמר\nרבי',
      ];
      var crossings = 0;
      for (final source in sources) {
        for (final (line, nextLine) in pairs) {
          ({int offset, String snippet})? find(RegExp pattern) =>
              crossLineMatch(
                pattern,
                rawLine: line,
                rawNextLine: nextLine,
                line: line,
                nextLine: nextLine,
              );
          final expected = find(compileLiteralPattern(source));
          if (expected != null) crossings++;
          expect(
            find(crossLinePattern(source)),
            expected,
            reason: '$source | $line | $nextLine',
          );
        }
      }
      expect(crossings, greaterThan(5));
    });
  });

  group('matchFractionInLine', () {
    test('מילה בתחילת השורה — שבר 0', () {
      expect(
        matchFractionInLine(
          'ישראל עם קדוש',
          'ישראל',
          pattern: literalPattern('ישראל'),
        ),
        0,
      );
    });

    test('מילה בסוף השורה — שבר גבוה', () {
      expect(
        matchFractionInLine(
          'שמע ישראל',
          'ישראל',
          pattern: literalPattern('ישראל'),
        ),
        greaterThan(0.3),
      );
    });

    test('שאילתה מנוקדת מול שורה מנוקדת', () {
      final fraction = matchFractionInLine(
        'בְּרֵאשִׁית בָּרָא אֱלֹהִים',
        'אלהים',
        pattern: literalPattern('אלהים'),
      );
      expect(fraction, greaterThan(0.5));
    });

    test('אין התאמה — שבר 0', () {
      expect(
        matchFractionInLine('שמע ישראל', 'משה', pattern: literalPattern('משה')),
        0,
      );
    });

    test('מילה מנוקדת הצמודה לגרשיים — נמצאת בחישוב השבר', () {
      expect(
        matchFractionInLine(
          'דִּכְתִיב: ״וַאֲשֶׁר הֲרֵעֹתִי״.',
          'הרעתי',
          pattern: literalPattern('הרעתי'),
        ),
        greaterThan(0),
      );
    });

    test('שורה ריקה — שבר 0', () {
      expect(matchFractionInLine('', 'שמע', pattern: literalPattern('שמע')), 0);
    });

    test('matchOffset מפורש גובר על ההופעה הראשונה', () {
      const line = 'יהודה אמר ועוד אמר יהודה דבר';
      final firstFraction = matchFractionInLine(
        line,
        'יהודה',
        matchOffset: 0,
        pattern: literalPattern('יהודה'),
      );
      final secondFraction = matchFractionInLine(
        line,
        'יהודה',
        matchOffset: 19,
        pattern: literalPattern('יהודה'),
      );
      expect(firstFraction, 0);
      expect(secondFraction, greaterThan(0.5));
    });

    test('שבר גלילה מתעלם מתג HTML עם רווחים בין המילים', () {
      final fraction = matchFractionInLine(
        'בראשית <b>ברא </b> אלהים',
        'ברא אלהים',
        pattern: literalPattern('ברא אלהים'),
      );
      expect(fraction, greaterThan(0));
    });

    test(
      'אות אחת בחלק ממילה — גלילה למילה השלמה, כמו החיפוש',
      () {
        expect(matchFractionInLine('הארץ ה', 'ה', wholeWord: false), 5 / 6);
        expect(matchFractionInLine('הארץ ה', 'הא', wholeWord: false), 0);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );
  });

  group('matchFractionFromLineLength', () {
    test('שבר מחושב מההיסט ומאורך השורה', () {
      expect(
        matchFractionFromLineLength(matchOffset: 25, lineLength: 100),
        0.25,
      );
    });

    test('היסט בתחילת השורה — שבר 0', () {
      expect(matchFractionFromLineLength(matchOffset: 0, lineLength: 100), 0);
    });

    test('נתונים חסרים — שבר 0', () {
      expect(matchFractionFromLineLength(matchOffset: 25, lineLength: null), 0);
      expect(
        matchFractionFromLineLength(matchOffset: null, lineLength: 100),
        0,
      );
      expect(matchFractionFromLineLength(matchOffset: 25, lineLength: 0), 0);
    });

    test('היסט מעבר לאורך השורה נחתך ל-1', () {
      expect(matchFractionFromLineLength(matchOffset: 200, lineLength: 100), 1);
    });

    test('מסכים עם החישוב מטקסט השורה כשהשורה זמינה', () {
      const line = 'יהודה אמר ועוד אמר יהודה דבר';
      final fromText = matchFractionInLine(
        line,
        'יהודה',
        matchOffset: 19,
        pattern: literalPattern('יהודה'),
      );
      final fromLength = matchFractionFromLineLength(
        matchOffset: 19,
        lineLength: line.length,
      );
      expect(fromLength, closeTo(fromText, 0.001));
    });
  });

  group('bracketMarkerFractionInLine (issue #3181)', () {
    const line = 'אלף בית <b>[דף ו טור א]</b> גימל דלת <b>[דף ז טור א]</b> הא';

    test('כותרת דף נוחתת על סמן הטור הראשון שלה', () {
      final clean = cleanLineForSearch(line);
      expect(
        bracketMarkerFractionInLine(line, 'דף ז'),
        closeTo(clean.indexOf('[דף ז') / clean.length, 0.001),
      );
      expect(
        bracketMarkerFractionInLine(line, 'דף ו'),
        lessThan(bracketMarkerFractionInLine(line, 'דף ז')),
      );
    });

    test('סמן שלם וכותרת שהיא תחילית של מספר אחר', () {
      expect(bracketMarkerFractionInLine(line, 'דף ו טור א'), greaterThan(0));
      expect(bracketMarkerFractionInLine('א [דף וי] ב', 'דף ו'), 0);
    });

    test('בלי סמן נשארים בתחילת השורה', () {
      expect(bracketMarkerFractionInLine(line, 'דף ח'), 0);
      expect(bracketMarkerFractionInLine(line, ''), 0);
      expect(bracketMarkerFractionInLine('דף ז בלי סוגריים', 'דף ז'), 0);
    });

    test('הפניה בסוגריים עגולים בכותרת שאינה עמוד — נשארים בתחילת השורה', () {
      expect(bracketMarkerFractionInLine('אלף בית (סעיף א) גימל', 'סעיף א'), 0);
      expect(bracketMarkerFractionInLine('אלף (דף ז) בית', 'דף ז'), 0);
    });
  });

  group(
    'bracketMarkerFractionInLine — ערכי "סעיפי שולחן ערוך" בטור (#5748)',
    () {
      const line =
          'אלף <b data-otzaria-tur-seif="true">[סעיף ב]</b> בית '
          '<b data-otzaria-tur-seif="true">[סעיף ו]</b> גימל [סעיפים ז, ח] דלת';

      test('ערך הניווט נוחת על הסמן שבתוך הפסקה', () {
        final clean = cleanLineForSearch(line);
        expect(
          bracketMarkerFractionInLine(line, 'סעיף ו'),
          closeTo(clean.indexOf('[סעיף ו]') / clean.length, 0.001),
        );
      });

      test('סעיף בלי סמן בפסקה נשאר בתחילתה', () {
        expect(bracketMarkerFractionInLine(line, 'סעיף ה'), 0);
        expect(bracketMarkerFractionInLine(line, 'סעיף ז'), 0);
      });
    },
  );

  group('bracketMarkerFractionForReference (issue #5748)', () {
    const line =
        '[סעיף א] אלף בית [סעיף ב] גימל [ו] דלת [סעיף ו] הא [סעיף וא] וו';
    double at(String marker) {
      final clean = cleanLineForSearch(line);
      return clean.indexOf(marker) / clean.length;
    }

    test('הסיומת הארוכה ביותר של ההפניה שיש לה סמן בשורה', () {
      expect(
        bracketMarkerFractionForReference(line, 'טור אורח חיים סימן שח סעיף ו'),
        closeTo(at('[סעיף ו]'), 0.001),
      );
      expect(
        bracketMarkerFractionForReference(line, 'טור אורח חיים סימן שח סעיף א'),
        0,
      );
    });

    test('בלי סמן נשארים בתחילת השורה', () {
      expect(bracketMarkerFractionForReference(line, 'סימן שח סעיף ט'), 0);
      expect(bracketMarkerFractionForReference('בלי סמנים', 'סעיף ו'), 0);
      expect(bracketMarkerFractionForReference(line, ''), 0);
    });
  });

  group('bracketMarkerFractionInLine — דפי הגמרא ברי"ף (issue #5506)', () {
    const rif =
        "<b><big>גמ'</big></b> (דף ב:) תנו רבנן אלף בית גימל (דף ח: ע\"ש) "
        'דלת הא (דף ח.) וו זין (דף ח:) חית טית';
    double at(String marker) {
      final clean = cleanLineForSearch(rif);
      return clean.indexOf(marker) / clean.length;
    }

    test('כותרת עמוד רגילה עדיין מזהה רק סוגריים מרובעים', () {
      expect(bracketMarkerFractionInLine('א (דף ח:) ב', 'דף ח:'), 0);
    });

    test('סיומת אחרי מקף במבנה רגיל היא חלק מהסמן', () {
      expect(
        bracketMarkerFractionInLine('א [פרק א – מבוא] ב', 'פרק א – מבוא'),
        greaterThan(0),
      );
      expect(bracketMarkerFractionInLine('א [פרק א] ב', 'פרק א – מבוא'), 0);
    });

    test('סמן בסוגריים עגולים בתוך שורה עם HTML', () {
      expect(
        bracketMarkerFractionInLine(rif, 'דף ב:', gemaraDapim: true),
        closeTo(at('(דף ב:)'), 0.001),
      );
      expect(
        bracketMarkerFractionInLine(rif, 'דף ב:', gemaraDapim: true),
        greaterThan(0),
      );
    });

    test('עמוד א ועמוד ב נבדלים, והפניה "ע"ש" מתעלמת', () {
      expect(
        bracketMarkerFractionInLine(rif, 'דף ח.', gemaraDapim: true),
        closeTo(at('(דף ח.)'), 0.001),
      );
      expect(
        bracketMarkerFractionInLine(rif, 'דף ח:', gemaraDapim: true),
        closeTo(at('(דף ח:)'), 0.001),
      );
      expect(bracketMarkerFractionInLine(rif, 'דף ט:', gemaraDapim: true), 0);
    });

    test('כותרת משנה עם מיקום אחרי מקף', () {
      expect(
        bracketMarkerFractionInLine(
          rif,
          'דף ח: – רי"ף דף ג:',
          gemaraDapim: true,
        ),
        closeTo(at('(דף ח:)'), 0.001),
      );
    });

    test('צורת ע"א / ע"ב, בגרשיים ובמירכאות', () {
      const line = 'אלף בית (דף יז ע"א) גימל (דף ג ע״ב) דלת';
      final clean = cleanLineForSearch(line);
      expect(
        bracketMarkerFractionInLine(line, 'דף יז.', gemaraDapim: true),
        closeTo(clean.indexOf('(דף יז') / clean.length, 0.001),
      );
      expect(
        bracketMarkerFractionInLine(line, 'דף ג:', gemaraDapim: true),
        closeTo(clean.indexOf('(דף ג ') / clean.length, 0.001),
      );
      expect(bracketMarkerFractionInLine(line, 'דף ג.', gemaraDapim: true), 0);
      expect(bracketMarkerFractionInLine(line, 'דף יז:', gemaraDapim: true), 0);
    });
  });

  group('noteAnchorFractionInLine (issue #2532)', () {
    PersonalNote note({String? anchorText, int? anchorStart}) => PersonalNote(
      id: 'n',
      bookId: 'ספר',
      lineNumber: 1,
      anchorText: anchorText,
      anchorStart: anchorStart,
      lastKnownLineNumber: 1,
      status: PersonalNoteStatus.located,
      content: 'תוכן',
      contentPlain: 'תוכן',
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

    test('המיקום נמדד בטקסט הנקי ולא באורך ה-HTML הגולמי', () {
      final line =
          '<span style="color: red; font-weight: bold">${'א' * 10}</span> '
          'יעד ${List.filled(20, 'סוף').join(' ')}';
      final fraction = noteAnchorFractionInLine(
        line,
        note(anchorText: 'יעד', anchorStart: line.indexOf('יעד')),
      );
      final clean = cleanLineForSearch(line);
      expect(fraction, closeTo(clean.indexOf('יעד') / clean.length, 0.03));
      expect(fraction, lessThan(line.indexOf('יעד') / line.length - 0.2));
    });

    test('בוחר את המופע שעליו נכתבה ההערה כשהביטוי חוזר', () {
      final line = 'יעד ${List.filled(30, 'מילה').join(' ')} יעד סוף';
      final fraction = noteAnchorFractionInLine(
        line,
        note(anchorText: 'יעד', anchorStart: line.lastIndexOf('יעד')),
      );
      expect(fraction, greaterThan(0.9));
    });

    test('הערת שורה שלמה או עוגן שלא נמצא — שבר 0', () {
      const line = 'שמע ישראל ה אלהינו ה אחד';
      expect(noteAnchorFractionInLine(line, note()), 0);
      expect(noteAnchorFractionInLine(line, note(anchorText: 'משה')), 0);
    });
  });

  group('queryMatchesInlineNoteOnly', () {
    const noteLine =
        'שלום עולם '
        '<sup class="footnote-marker">1</sup>'
        '<i class="footnote">כאן מופיע דין מיוחד</i>';

    test('מונח שנמצא רק בגוף ההערה — אמת', () {
      expect(
        queryMatchesInlineNoteOnly(
          noteLine,
          'דין',
          pattern: literalPattern('דין'),
        ),
        isTrue,
      );
    });

    test('מונח שנמצא בטקסט הראשי — שקר (אין צורך בחלונית ההערות)', () {
      expect(
        queryMatchesInlineNoteOnly(
          noteLine,
          'שלום',
          pattern: literalPattern('שלום'),
        ),
        isFalse,
      );
    });

    test('ספר מהמסד: גוף ההערה בטבלה — המונח נמצא בה בלבד', () {
      const stored = 'שלום עולם <sup class="footnote-marker">1</sup>';
      expect(
        queryMatchesInlineNoteOnly(
          stored,
          'דין',
          dbNotes: const [
            (
              noteIndex: 0,
              charPos: -1,
              marker: '1',
              body: 'כאן מופיע דין מיוחד',
            ),
          ],
          pattern: literalPattern('דין'),
        ),
        isTrue,
      );
      expect(
        queryMatchesInlineNoteOnly(
          stored,
          'דין',
          pattern: literalPattern('דין'),
        ),
        isFalse,
      );
    });

    test('מונח שאינו קיים כלל — שקר', () {
      expect(
        queryMatchesInlineNoteOnly(
          noteLine,
          'משה',
          pattern: literalPattern('משה'),
        ),
        isFalse,
      );
    });

    test('שורה ללא הערת שוליים — שקר', () {
      expect(
        queryMatchesInlineNoteOnly(
          'שלום עולם דין',
          'דין',
          pattern: literalPattern('דין'),
        ),
        isFalse,
      );
    });

    test('התאמה חלקית בהערה (תת-מחרוזת) אינה נספרת', () {
      expect(
        queryMatchesInlineNoteOnly(
          noteLine,
          'די',
          pattern: literalPattern('די'),
        ),
        isFalse,
      );
    });

    test('במצב התאמה חלקית ההערה כן נספרת', () {
      expect(
        queryMatchesInlineNoteOnly(
          noteLine,
          'די',
          wholeWord: false,
          pattern: literalPattern('די', wholeWord: false),
        ),
        isTrue,
      );
    });

    test('מונח מנוקד מול הערה — מתעלם מניקוד', () {
      const vocalized =
          'פתיחה '
          '<sup class="footnote-marker">2</sup>'
          '<i class="footnote">אֱלֹהִים חיים</i>';
      expect(
        queryMatchesInlineNoteOnly(
          vocalized,
          'אלהים',
          pattern: literalPattern('אלהים'),
        ),
        isTrue,
      );
    });

    test('שאילתה ריקה — שקר', () {
      expect(queryMatchesInlineNoteOnly(noteLine, ''), isFalse);
    });
  });
  test('cleanLineForSearch: sup מפריד מילים, אות תלויה ממשיכה את המילה', () {
    expect(
      cleanLineForSearch(
        'גוף<sup class="footnote-marker">א</sup>'
        '<i class="footnote">הערה</i>המשך',
      ),
      'גוף המשך',
    );
    expect(
      cleanLineForSearch('גוף<sup class="footnote-marker">א</sup>המשך'),
      'גוף המשך',
    );
    expect(cleanLineForSearch('תורה<sup>30</sup>המשך'), 'תורה 30 המשך');
    expect(cleanLineForSearch('מְ<sup>נַ</sup>שֶּׁה'), 'מנשה');
  });

  test('cleanLineForSearch זהה לכיווץ הרווחים ב-regex (perf)', () {
    // אורקל: המימוש הקודם.
    String oracle(String rawLine) => utils
        .removeVolwels(
          utils.stripHtmlForSearch(notes.stripInlineNotesForSearch(rawLine)),
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final inputs = <String>[
      // כל יחידת קוד, לבד ובין אותיות ורווחים.
      for (var c = 0; c <= 0xFFFF; c++) ...[
        'א${String.fromCharCode(c)}ב',
        'א ${String.fromCharCode(c)}${String.fromCharCode(c)}ב',
      ],
    ];
    const pieces = [
      ' ',
      '  ',
      '\t',
      '\n',
      '\r\n',
      '\u00A0',
      '\u2003',
      '\u3000',
      '\uFEFF',
      '\u0085',
      '\u180E',
      'א',
      'שלום',
      'וַיֹּאמֶר',
      '־',
      '|',
      '<b>',
      '</b>',
      '<br>',
      '&nbsp;',
      'x',
    ];
    final random = Random(3);
    for (var i = 0; i < 5000; i++) {
      inputs.add(
        [
          for (var j = random.nextInt(12); j > 0; j--)
            pieces[random.nextInt(pieces.length)],
        ].join(),
      );
    }
    for (final input in inputs) {
      expect(cleanLineForSearch(input), oracle(input), reason: input);
    }
  });
}

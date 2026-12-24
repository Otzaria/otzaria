import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';

import 'literal_pattern_test_helper.dart';

/// עוטף את [SectionSearchWorkerRuntime] עם [ReceivePort] שאוסף את
/// ההודעות היוצאות, ומאפשר להזרים בקשות אל ה־runtime ישירות בלי isolate.
class _RuntimeHarness {
  _RuntimeHarness() {
    _port = ReceivePort();
    _runtime = SectionSearchWorkerRuntime(
      _port.sendPort,
      cleanLine: (rawLine) {
        cleanedRawLines.add(rawLine);
        return cleanLineForSearch(rawLine);
      },
    );
    _port.listen(messages.add);
  }

  late final ReceivePort _port;
  late final SectionSearchWorkerRuntime _runtime;
  final List<dynamic> messages = [];
  final List<String> cleanedRawLines = [];

  Future<Map<String, dynamic>> search({
    required int requestId,
    int? contentId,
    List<String>? content,
    String query = 'אור',
    bool wholeWord = true,
    String? narrowKey,
    String? patternSource,
    ({int start, int? end})? range,
  }) {
    deliver({
      'type': 'search',
      'requestId': requestId,
      'contentId': contentId,
      'content': ?content,
      'query': query,
      'patternSource':
          patternSource ?? literalPatternSource(query, wholeWord: wholeWord),
      'narrowKey': narrowKey,
      'rangeStart': range?.start,
      'rangeEnd': range?.end,
    });
    return waitForMessage(requestId: requestId);
  }

  void deliver(Map<String, dynamic> message) => _runtime.onMessage(message);

  void dispose() => _port.close();

  Future<Map<String, dynamic>> waitForMessage({
    required int requestId,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      for (final raw in messages) {
        if (raw is Map && raw['requestId'] == requestId) {
          return Map<String, dynamic>.from(raw);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('לא התקבלה הודעה עבור requestId=$requestId בתוך $timeout');
  }
}

void main() {
  group('SectionSearchWorkerRuntime', () {
    test('מנקה רק את הטווח ומרחיב את המטמון בלי ניקוי חוזר', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      const content = [
        '<h1>ספר</h1>',
        '<h2>פרק א</h2>',
        '<b>אוֹר</b> ברכה אור',
        'ברכה שנייה',
        '<h2>פרק ב</h2>',
        'אור נוסף',
      ];
      const clean = 'אור ברכה אור';
      final first = await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
        range: (start: 2, end: 4),
      );
      expect(first, {
        'type': 'result',
        'requestId': 1,
        'results': [
          for (final offset in [0, clean.lastIndexOf('אור')])
            {
              'index': 2,
              'snippet': clean,
              'snippetGroupOffset': 0,
              'address': ' פרק א ',
              'query': 'אור',
              'matchOffset': offset,
              'lineLength': clean.length,
            },
        ],
        'truncated': false,
      });
      expect(harness.cleanedRawLines, content.sublist(2, 4));

      final repeated = await harness.search(
        requestId: 2,
        contentId: 1,
        query: 'ברכה',
        range: (start: 2, end: 4),
      );
      expect(repeated['results'] as List, hasLength(2));
      expect(harness.cleanedRawLines, content.sublist(2, 4));

      final extended = await harness.search(
        requestId: 3,
        contentId: 1,
        range: (start: 4, end: null),
      );
      expect((extended['results'] as List).single['address'], ' פרק ב ');
      expect(harness.cleanedRawLines, content.sublist(2));

      final full = await harness.search(requestId: 4, contentId: 1);
      expect(full['results'] as List, hasLength(3));
      expect(harness.cleanedRawLines, unorderedEquals(content));
      await harness.search(requestId: 5, contentId: 1, query: 'ברכה');
      expect(harness.cleanedRawLines, unorderedEquals(content));
    });

    test('רשימה חדשה של אותן שורות משמרת ניקוי וכותרות ומרחיבה טווח', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      const content = ['<h2>פרק א</h2>', '<b>אוֹר</b>', 'אור נוסף'];
      await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
        range: (start: 1, end: 2),
      );
      final copied = await harness.search(
        requestId: 2,
        contentId: 2,
        content: List.of(content),
        range: (start: 1, end: null),
      );
      expect(copied['results'] as List, hasLength(2));
      expect((copied['results'] as List).last['address'], ' פרק א ');
      expect(harness.cleanedRawLines, content.sublist(1));
      await harness.search(requestId: 3, contentId: 2);
      expect(harness.cleanedRawLines, unorderedEquals(content));
    });

    test('ביטול וטעינה חוזרת זהה משמרים את השורות שכבר נוקו', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      final content = List.generate(300, (i) => 'שורה $i');
      await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
        range: (start: 0, end: 0),
      );
      final canceled = harness.search(requestId: 2, contentId: 1, query: 'מחט');
      final latest = await harness.search(
        requestId: 3,
        contentId: 2,
        content: List.of(content),
        query: 'מחט',
      );
      expect((await canceled)['type'], 'canceled');
      expect(latest['type'], 'result');
      expect(latest['results'], isEmpty);
      expect(harness.cleanedRawLines, content);
    });

    test('תוכן שונה באותו אורך מחליף גם ניקוי וגם כותרות', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      const first = ['<h2>פרק א</h2>', 'אור'];
      const updated = ['<h2>פרק ב</h2>', 'נר'];
      await harness.search(requestId: 1, contentId: 1, content: first);
      final result = await harness.search(
        requestId: 2,
        contentId: 2,
        content: updated,
        query: 'נר',
      );
      expect((result['results'] as List).single['address'], ' פרק ב ');
      expect((result['results'] as List).single['snippet'], 'נר');
      expect(harness.cleanedRawLines, [...first, ...updated]);
    });

    test('שורות ריקות והערות פנימיות נשמרות לאחר ניקוי', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      const content = [
        '<h2>פרק</h2>',
        '<b>  </b>',
        '<sup class="footnote-marker">א</sup>'
            '<i class="footnote">אור נסתר</i>',
        'אוֹר<sup class="footnote-marker">ב</sup>'
            '<i class="footnote">אור נסתר</i>טוב',
      ];
      final first = await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
        range: (start: 1, end: null),
      );
      expect(first['results'] as List, hasLength(1));
      expect((first['results'] as List).single['snippet'], 'אור טוב');
      final second = await harness.search(
        requestId: 2,
        contentId: 1,
        query: 'נסתר',
        range: (start: 1, end: null),
      );
      expect(second['results'], isEmpty);
      expect(harness.cleanedRawLines, content.sublist(1));
    });

    test('חיפוש חוצה שורות מנקה את השכנה רק בתוך הטווח', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      const content = ['<h2>פרק</h2>', 'לפני אור', 'טוב אחרי', 'מחוץ לטווח'];
      final bounded = await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
        query: 'אור טוב',
        range: (start: 1, end: 2),
      );
      expect(bounded['results'], isEmpty);
      expect(harness.cleanedRawLines, [content[1]]);

      final crossing = await harness.search(
        requestId: 2,
        contentId: 1,
        query: 'אור טוב',
        range: (start: 1, end: 3),
      );
      expect(crossing['results'], [
        {
          'index': 1,
          'snippet': 'לפני אור\nטוב אחרי',
          'address': ' פרק ',
          'query': 'אור טוב',
          'matchOffset': content[1].indexOf('אור'),
          'lineLength': content[1].length,
          'continuesToNextLine': true,
        },
      ]);
      expect(harness.cleanedRawLines, content.sublist(1, 3));
    });

    test('כתובת משותפת לתוצאות עד להשתנות הכותרות', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      const content = [
        '<h2>פֶּרֶק א</h2>',
        '<h3><b>סִימָן א</b></h3>',
        'אור טוב',
        'אור',
        'טוב',
        '<h3><b>סִימָן א</b></h3>',
        'אור טוב',
        '<h2>פֶּרֶק א</h2>',
        'אור טוב',
        '<h2>פרק ב</h2>',
        'אור טוב',
      ];
      final response = await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
        query: 'אור טוב',
        range: (start: 2, end: null),
      );
      final results = (response['results'] as List).cast<Map>();
      expect(results.map((result) => result['index']), [2, 3, 6, 8, 10]);
      expect(results[1]['continuesToNextLine'], isTrue);
      expect(
        results.map(
          (result) => (result['address'] as String)
              .split(',')
              .map((heading) => heading.trim())
              .join(', '),
        ),
        ['פרק א, סימן א', 'פרק א, סימן א', 'פרק א, סימן א', 'פרק א', 'פרק ב'],
      );
    });

    test('טווח ריק אינו מנקה ושינוי גבול הסיום נשאר תחום לספר', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      const content = ['אור ראשון', 'אור שני'];
      final empty = await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
        range: (start: 1, end: 1),
      );
      expect(empty['results'], isEmpty);
      expect(harness.cleanedRawLines, isEmpty);
      final beyondEnd = await harness.search(
        requestId: 2,
        contentId: 1,
        range: (start: 8, end: 10),
      );
      expect(beyondEnd['results'], isEmpty);
      expect(harness.cleanedRawLines, isEmpty);
      final clamped = await harness.search(
        requestId: 3,
        contentId: 1,
        range: (start: 1, end: 10),
      );
      expect((clamped['results'] as List).single['index'], 1);
      expect(harness.cleanedRawLines, [content[1]]);
    });

    test('החלפת תוכן מפנה גם מטמון שנוקה רק בחלקו', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      const firstBook = ['<h2>ראשון</h2>', 'אור ראשון', 'אור נוסף'];
      const secondBook = ['<h2>שני</h2>', 'אור שני', 'שורה אחרת'];
      for (final (requestId, contentId, content, address) in [
        (1, 1, firstBook, ' ראשון '),
        (2, 2, secondBook, ' שני '),
        (3, 1, firstBook, ' ראשון '),
        (4, null, secondBook, ' שני '),
        (5, null, firstBook, ' ראשון '),
      ]) {
        final response = await harness.search(
          requestId: requestId,
          contentId: contentId,
          content: content,
          range: (start: 1, end: 2),
        );
        expect((response['results'] as List).single['snippet'], content[1]);
        expect((response['results'] as List).single['address'], address);
        expect(harness.cleanedRawLines, hasLength(requestId));
      }
    });

    test('ביטול סריקה משאיר רק שורות שכבר נוקו לשאילתה הבאה', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      final content = List.generate(300, (i) => 'שורה $i אור');
      await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
        range: (start: 0, end: 0),
      );
      expect(harness.cleanedRawLines, isEmpty);

      final superseded = harness.search(requestId: 2, contentId: 1);
      final latest = harness.search(
        requestId: 3,
        contentId: 1,
        query: 'שורה',
        range: (start: 128, end: 130),
      );
      expect((await superseded)['type'], 'canceled');
      expect((await latest)['results'] as List, hasLength(2));
      expect(harness.cleanedRawLines, content.sublist(0, 130));

      await harness.search(requestId: 4, contentId: 1);
      expect(harness.cleanedRawLines, content);
    });

    test('תקרת התוצאות עוצרת גם את ניקוי השורות שנותרו', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      final content = List.generate(1100, (i) => 'אור $i');
      final response = await harness.search(
        requestId: 1,
        contentId: 1,
        content: content,
      );
      expect(response['results'] as List, hasLength(1000));
      expect(response['truncated'], isTrue);
      expect(harness.cleanedRawLines, content.sublist(0, 1001));
    });

    test('סריקה מדלגת על התאמות ריקות ושומרת על סדר ההופעות', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      harness.deliver({
        'type': 'search',
        'requestId': 1,
        'content': ['לפני אור אור', 'שורה אחרת', 'גם אור כאן'],
        'query': 'אור',
        'patternSource': '^|אור',
      });

      final response = await harness.waitForMessage(requestId: 1);
      final results = (response['results'] as List).cast<Map>();
      expect(results.map((result) => result['index']), [0, 0, 2]);
      expect(results.map((result) => result['matchOffset']), [5, 9, 3]);
      expect(results.map((result) => result['snippetGroupOffset']), [5, 5, 3]);
      expect(response['truncated'], isFalse);
    });

    test('משדר error עם requestId כשבקשה נכשלת', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);

      // content הוא int במקום List — יגרום ל־TypeError בתוך לולאת העיבוד.
      harness.deliver({
        'type': 'search',
        'requestId': 7,
        'content': 123,
        'query': 'בראשית',
        'patternSource': literalPatternSource('בראשית'),
      });

      final response = await harness.waitForMessage(requestId: 7);

      expect(response['type'], 'error');
      expect(response['requestId'], 7);
      expect(response['message'], isNotNull);
    });

    test('בקשה תקינה לאחר בקשה שנכשלת עדיין מעובדת', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);

      harness.deliver({
        'type': 'search',
        'requestId': 1,
        'content': 'not-a-list',
        'query': 'אברהם',
        'patternSource': literalPatternSource('אברהם'),
      });

      final errorResponse = await harness.waitForMessage(requestId: 1);
      expect(errorResponse['type'], 'error');
      expect(errorResponse['requestId'], 1);

      harness.deliver({
        'type': 'search',
        'requestId': 2,
        'content': <String>['בראשית ברא אלוהים', 'את השמים ואת הארץ'],
        'query': 'בראשית',
        'patternSource': literalPatternSource('בראשית'),
      });

      final okResponse = await harness.waitForMessage(requestId: 2);
      expect(okResponse['type'], 'result');
      expect(okResponse['requestId'], 2);
      final results = okResponse['results'] as List;
      expect(results, hasLength(1));
      expect((results.first as Map)['index'], 0);
    });

    test('משתמש ב-cache לפי contentId כשנשלחת בקשה ללא content', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);

      // בקשה ראשונה כוללת content + contentId — בונה cache.
      harness.deliver({
        'type': 'search',
        'requestId': 1,
        'contentId': 1,
        'content': <String>['אברהם הלך', 'יצחק גר בארץ'],
        'query': 'אברהם',
        'patternSource': literalPatternSource('אברהם'),
      });
      final first = await harness.waitForMessage(requestId: 1);
      expect(first['type'], 'result');
      expect(first['results'] as List, hasLength(1));

      // בקשה שנייה לאותו contentId ללא content — חייבת להשתמש ב-cache
      // ובכל זאת להחזיר תוצאה נכונה לשאילתה החדשה.
      harness.deliver({
        'type': 'search',
        'requestId': 2,
        'contentId': 1,
        'query': 'יצחק',
        'patternSource': literalPatternSource('יצחק'),
      });
      final second = await harness.waitForMessage(requestId: 2);
      expect(second['type'], 'result');
      final results = second['results'] as List;
      expect(results, hasLength(1));
      expect((results.first as Map)['index'], 1);
    });

    test('מחליף את ה-cache כשמגיע contentId חדש עם תוכן חדש', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);

      harness.deliver({
        'type': 'search',
        'requestId': 1,
        'contentId': 1,
        'content': <String>['<h2>פרק א</h2>', 'אברהם'],
        'query': 'אברהם',
        'patternSource': literalPatternSource('אברהם'),
      });
      expect((await harness.waitForMessage(requestId: 1))['type'], 'result');

      // תוכן חדש (contentId=2) שאין בו 'אברהם' — מאמת invalidation.
      harness.deliver({
        'type': 'search',
        'requestId': 2,
        'contentId': 2,
        'content': <String>['יצחק', '<h2>פרק ב</h2>', 'יעקב'],
        'query': 'אברהם',
        'patternSource': literalPatternSource('אברהם'),
      });
      final afterSwap = await harness.waitForMessage(requestId: 2);
      expect(afterSwap['type'], 'result');
      expect(
        afterSwap['results'] as List,
        isEmpty,
        reason: 'ה-cache הוחלף — אין לחפש עוד בתוכן הישן',
      );

      // אותו contentId חדש ללא content — מגיע מה-cache החדש.
      harness.deliver({
        'type': 'search',
        'requestId': 3,
        'contentId': 2,
        'query': 'יעקב',
        'patternSource': literalPatternSource('יעקב'),
      });
      final reuse = await harness.waitForMessage(requestId: 3);
      expect(reuse['type'], 'result');
      expect(reuse['results'] as List, hasLength(1));
      // גם הכותרות שבונות את כתובת התוצאה הוחלפו יחד עם התוכן.
      expect(
        (((reuse['results'] as List).single as Map)['address'] as String)
            .trim(),
        'פרק ב',
      );
    });

    test('בקשה ללא תוכן שמחליפה בתור את בקשת התוכן מחפשת בספר הנכון', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      // ספר ראשון גדול מגודל ה-chunk, כדי שהסריקה שלו תיעצר לבקשות החדשות.
      final firstBook = List.generate(300, (i) => 'אור ראשון $i');
      const secondBook = ['חושך', 'אור שני'];
      await harness.search(requestId: 1, contentId: 1, content: firstBook);

      harness.deliver({
        'type': 'search',
        'requestId': 2,
        'contentId': 1,
        'query': 'אור',
        'patternSource': literalPatternSource('אור'),
      });
      harness.deliver({
        'type': 'search',
        'requestId': 3,
        'contentId': 2,
        'content': secondBook,
        'query': 'אור',
        'patternSource': literalPatternSource('אור'),
      });
      final latest = await harness.search(requestId: 4, contentId: 2);

      expect(latest['type'], 'result');
      expect((latest['results'] as List).single['snippet'], 'אור שני');
      expect((await harness.waitForMessage(requestId: 2))['type'], 'canceled');
      expect((await harness.waitForMessage(requestId: 3))['type'], 'canceled');
    });

    test('contentId לא מוכר ללא content מחזיר error', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);

      harness.deliver({
        'type': 'search',
        'requestId': 1,
        'contentId': 9,
        'query': 'אברהם',
        'patternSource': literalPatternSource('אברהם'),
      });
      final response = await harness.waitForMessage(requestId: 1);
      expect(response['type'], 'error');
      expect(response['requestId'], 1);
    });

    test('contentId לא מוכר אינו מחפש בספר אחר שבמטמון', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);
      await harness.search(
        requestId: 1,
        contentId: 1,
        content: const ['אור בספר הראשון'],
      );

      final response = await harness.search(requestId: 2, contentId: 2);

      expect(response['type'], 'error');
    });

    test('בניית cache נפסקת כשמגיע תוכן אחר באמצע ועדיין מעבדת אותו', () async {
      final harness = _RuntimeHarness();
      addTearDown(harness.dispose);

      // תוכן גדול מגודל ה-chunk (128) כדי שתהיה נקודת yield באמצע הבנייה,
      // שבה ה-worker מזהה שהגיעה בקשה לתוכן אחר ומפסיק.
      final bigOld = List<String>.generate(400, (i) => 'שורה $i אברהם');
      final newContent = <String>['יצחק בלבד'];

      // שתי בקשות ברצף סינכרוני: בניית התוכן הישן עוצרת ב-await הראשון,
      // ואז הבקשה לתוכן החדש נכנסת לתור לפני שהבנייה הישנה מסתיימת.
      harness.deliver({
        'type': 'search',
        'requestId': 1,
        'contentId': 1,
        'content': bigOld,
        'query': 'אברהם',
        'patternSource': literalPatternSource('אברהם'),
      });
      harness.deliver({
        'type': 'search',
        'requestId': 2,
        'contentId': 2,
        'content': newContent,
        'query': 'יצחק',
        'patternSource': literalPatternSource('יצחק'),
      });

      // הבקשה החדשה מעובדת נכון על התוכן החדש.
      final second = await harness.waitForMessage(requestId: 2);
      expect(second['type'], 'result');
      final results = second['results'] as List;
      expect(results, hasLength(1));
      expect((results.first as Map)['index'], 0);

      // הבקשה הישנה בוטלה (בבנייה או בחיפוש) ולא הניבה תוצאות.
      final first = await harness.waitForMessage(requestId: 1);
      expect(first['type'], 'canceled');
    });

    group('שאילתה שמתארכת', () {
      const content = [
        '<h2>פרק א</h2>',
        'שולחן ערוך',
        'שולחנות רבים',
        'שולי הגליון',
        '<h2>פרק ב</h2>',
        'שול',
        'בלי התאמה',
        'השולחן הטהור והשולחן',
      ];

      Future<Map<String, dynamic>> typed(
        _RuntimeHarness harness,
        int requestId,
        String query, {
        bool narrow = true,
        int contentId = 1,
        List<String>? lines,
        ({int start, int? end})? range,
      }) => harness.search(
        requestId: requestId,
        contentId: contentId,
        content: lines ?? (requestId == 1 ? content : null),
        query: query,
        wholeWord: false,
        narrowKey: narrow ? query : null,
        range: range,
      );

      // עד: מפתח שמאריך את הקודם עם תבנית שמתאימה לכל שורה — התוצאות הן
      // בדיוק השורות שהתבנית רצה עליהן.
      Future<List<int>> scanned(
        _RuntimeHarness harness,
        int requestId,
        String key, {
        int contentId = 1,
        List<String>? lines,
        ({int start, int? end})? range,
      }) async {
        final message = await harness.search(
          requestId: requestId,
          contentId: contentId,
          content: lines,
          query: key,
          wholeWord: false,
          narrowKey: key,
          patternSource: '.+',
          range: range,
        );
        return [
          for (final r in message['results'] as List)
            (r as Map)['index'] as int,
        ];
      }

      const all = [0, 1, 2, 3, 4, 5, 6, 7];

      test('סורקת רק את שורות התוצאות הקודמות, והתוצאות זהות', () async {
        final harness = _RuntimeHarness();
        final fresh = _RuntimeHarness();
        addTearDown(harness.dispose);
        addTearDown(fresh.dispose);
        await typed(harness, 1, 'שול');
        expect(await scanned(harness, 2, 'שולח'), [1, 2, 3, 5, 7]);

        await typed(harness, 3, 'שול');
        final narrowed4 = await typed(harness, 4, 'שולח');
        expect(await scanned(harness, 5, 'שולחן'), [1, 2, 7]);
        await typed(harness, 6, 'שולח');
        final narrowed5 = await typed(harness, 7, 'שולחן');

        final full4 = await typed(fresh, 1, 'שולח', narrow: false);
        final full5 = await typed(fresh, 2, 'שולחן', narrow: false);
        expect(narrowed4['results'], full4['results']);
        expect(narrowed5['results'], full5['results']);
        expect(narrowed5['results'] as List, hasLength(3));
      });

      test(
        'בלי מפתח, בתוכן או בטווח אחר, או אחרי מחיקה — סריקה מלאה',
        () async {
          final harness = _RuntimeHarness();
          addTearDown(harness.dispose);
          await typed(harness, 1, 'שול');
          await typed(harness, 2, 'שולח', narrow: false);
          expect(await scanned(harness, 3, 'שולחן'), all);

          await typed(harness, 4, 'שול');
          expect(
            await scanned(harness, 5, 'שולח', range: (start: 1, end: null)),
            all.skip(1),
          );

          await typed(harness, 6, 'שול');
          await typed(harness, 7, 'שולח');
          expect(await scanned(harness, 8, 'שול'), all);

          await typed(harness, 9, 'שול');
          expect(
            await scanned(harness, 10, 'שולח', contentId: 2, lines: content),
            all,
          );
        },
      );

      test('אחרי תוצאות קטועות בתקרה — סריקה מלאה', () async {
        final harness = _RuntimeHarness();
        addTearDown(harness.dispose);
        final many = [for (var i = 0; i < 1001; i++) 'שולחן', 'בלי התאמה'];
        await harness.search(
          requestId: 1,
          contentId: 1,
          content: many,
          query: 'שול',
          wholeWord: false,
          narrowKey: 'שול',
        );
        final next = await harness.search(
          requestId: 2,
          contentId: 1,
          query: 'שולח',
          wholeWord: false,
          narrowKey: 'שולח',
          patternSource: literalPatternSource('בלי', wholeWord: false),
        );
        expect(
          [
            for (final r in next['results'] as List) (r as Map)['index'],
          ],
          [1001],
        );
      });
    });
  });

  test('מפתח הצמצום: רק אותיות, בתוך מילה ובלי כינוי שם', () {
    expect(inBookNarrowKey('שולח', wholeWord: false), 'שולח');
    expect(inBookNarrowKey('שֻׁלְחָן', wholeWord: false), 'שלחן');
    for (final query in [
      'ש',
      'שולחן ערוך',
      ' שולח',
      'שולח ',
      'רש"י',
      'ה\'',
      'יקוק',
      'ויקוקים',
      'צבקות',
      'abc',
    ]) {
      expect(inBookNarrowKey(query, wholeWord: false), isNull, reason: query);
    }
    expect(inBookNarrowKey('שולח', wholeWord: true), isNull);
  });
}

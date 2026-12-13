import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';

int _referenceInsertionPoint(String html, int visible) {
  var seen = 0;
  var i = 0;
  while (i < html.length && seen < visible) {
    if (html[i] == '<') {
      final close = html.indexOf('>', i);
      if (close < 0) return html.length;
      i = close + 1;
      continue;
    }
    if (html[i] == '&') {
      final end = html.indexOf(';', i + 1);
      i = end > 0 && end < i + 10 ? end + 1 : i + 1;
    } else {
      i++;
    }
    seen++;
  }
  if (seen < visible) return html.length;
  for (final sup in RegExp(
    r'<sup\b[^>]*>.*?</sup>',
    caseSensitive: false,
    dotAll: true,
  ).allMatches(html)) {
    if (sup.start >= i) break;
    if (i < sup.end) {
      i = sup.end;
      break;
    }
  }
  final inlineClose = RegExp(
    r'</(?:b|i|em|strong|u|s|strike|span|sup|sub|small|big|font|del|ins|a|abbr|acronym|cite|code|dfn|kbd|q|samp|tt|var|mark|bdi|bdo|ruby|rt|rp)\s*>',
    caseSensitive: false,
  );
  while (i < html.length) {
    final close = inlineClose.matchAsPrefix(html, i);
    if (close == null) break;
    i = close.end;
  }
  return i;
}

void main() {
  test('מיפוי אופסטים משותף זהה לסריקה נפרדת גם בסדר הערות הפוך', () {
    for (final line in [
      '',
      'אב&amp;ג&לאסגור',
      '<p><b>אב</b><sup>גד</sup><sup><i>הו</i></sup>ז</p>',
      '<sup></sup>א<b>ב</b></i></span>ג',
      'אב<לאסגור',
      'א&abcdefghij;ב',
    ]) {
      final positions = [for (var pos = line.length + 2; pos >= 0; pos--) pos];
      final notes = <BookNote>[
        for (var k = 0; k < positions.length; k++)
          (noteIndex: k, charPos: positions[k], marker: null, body: '[$k]'),
      ];
      final inserts =
          [
            for (var k = 0; k < positions.length; k++)
              (at: _referenceInsertionPoint(line, positions[k]), order: k),
          ]..sort(
            (a, b) => a.at == b.at
                ? a.order.compareTo(b.order)
                : a.at.compareTo(b.at),
          );
      final expected = StringBuffer();
      var last = 0;
      for (final insert in inserts) {
        expected
          ..write(line.substring(last, insert.at))
          ..write('<i class="footnote">[${insert.order}]</i>');
        last = insert.at;
      }
      expected.write(line.substring(last));
      expect(
        rehydrateInlineNotes(line, notes),
        expected.toString(),
        reason: line,
      );
    }
  });

  test('שורה ארוכה נסרקת פעם אחת למאות הערות ולמיקומים כפולים', () {
    final line = List.filled(1000, '<b>א&amp;ב</b>').join();
    final notes = <BookNote>[
      for (var i = 0; i <= 3000; i += 3)
        for (var duplicate = 0; duplicate < 2; duplicate++)
          (noteIndex: i + duplicate, charPos: i, marker: null, body: 'גוף'),
    ];
    debugInlineNoteScanChars = 0;
    final restored = rehydrateInlineNotes(line, notes);
    expect(debugInlineNoteScanChars, lessThanOrEqualTo(line.length));
    expect(stripInlineNotes(restored), line);
    expect(
      RegExp('<i class="footnote">גוף</i>').allMatches(restored),
      hasLength(notes.length),
    );
  });

  test('הסרת גופים אינה מסירה הערה פנימית ב-sup בין גופים רבים', () {
    const marker = '<sup>א<i class="footnote">סמן</i></sup>';
    final line = List.filled(100, '$marker<i class="footnote">גוף</i>').join();
    expect(stripInlineNotes(line), List.filled(100, marker).join());
    const noBody = '<span class="footnote">ללא גוף</span>';
    expect(identical(stripInlineNotes(noBody), noBody), isTrue);
  });

  test('תג הערה בתוך sup אינו גוף שכבר שוחזר', () {
    const stored =
        'א<sup class="footnote-marker">1<i class="footnote"></i></sup> ב';
    final notes =
        (BookNotesBuilder()
              ..add(0, 0, '1<i class="footnote"></i>', 'זרזיר', charPos: 2))
            .build();
    final restored = rehydrateInlineNotes(stored, notes.notesAt(0));
    expect(restored, contains('</sup><i class="footnote">זרזיר</i>'));
    expect(rehydrateInlineNotes(restored, notes.notesAt(0)), restored);
    expect(notesForLines([stored], [0], dbNotes: notes), hasLength(1));
    expect(stripInlineNotes(restored), stored);
    expect(
      addInlineNotePreviewLinks(stored, lineIndex: 0, dbNotes: notes),
      contains('line=0&note=0'),
    );
  });

  test('sup רגיל עם תג הערה פנימי אינו חוסם הערה לא מעוגנת', () {
    const stored = 'א<sup>1<i class="footnote">סמן</i></sup> ב';
    final notes =
        (BookNotesBuilder()..add(0, 0, null, 'הערה רחוקה', charPos: 7)).build();
    final restored = rehydrateInlineNotes(stored, notes.notesAt(0));
    expect(restored, contains('הערה רחוקה'));
    expect(restored, contains('<sup>1<i class="footnote">סמן</i></sup>'));
    expect(rehydrateInlineNotes(restored, notes.notesAt(0)), restored);
  });

  for (final marker in ['1<i class="footnote"></i>', '']) {
    test('הערות צמודות באותו אופסט נשארות מחוץ לסמן ובסדרן: $marker', () {
      final stored = '<sup class="footnote-marker">$marker</sup>';
      final notes =
          (BookNotesBuilder()
                ..add(0, 0, marker, 'ראשונה', charPos: marker.isEmpty ? 0 : 1)
                ..add(0, 1, null, 'שנייה', charPos: marker.isEmpty ? 0 : 1))
              .build();
      final restored = rehydrateInlineNotes(stored, notes.notesAt(0));
      expect(
        restored,
        '$stored<i class="footnote">ראשונה</i><i class="footnote">שנייה</i>',
      );
      expect(rehydrateInlineNotes(restored, notes.notesAt(0)), restored);
    });
  }

  for (final adjacent in [false, true]) {
    test('סמן ריק אחרי תגי פתיחה בלבד: adjacent=$adjacent', () {
      const stored = '<p><b><sup class="footnote-marker"></sup>המשך</b></p>';
      final builder = BookNotesBuilder()..add(0, 0, '', 'גוף', charPos: 0);
      if (adjacent) builder.add(0, 1, null, 'שנייה', charPos: 0);
      final notes = builder.build().notesAt(0);
      final restored = rehydrateInlineNotes(stored, notes);
      final second = adjacent ? '<i class="footnote">שנייה</i>' : '';
      expect(
        restored,
        '<p><b><sup class="footnote-marker"></sup><i class="footnote">גוף</i>$second'
        'המשך</b></p>',
      );
      expect(rehydrateInlineNotes(restored, notes), restored);
    });
  }

  test('הערה לא מעוגנת נשארת לפני sup שמוקדם לו רצף תגי פתיחה', () {
    const stored = '<p><b><sup class="footnote-marker"></sup>המשך</b></p>';
    final notes = (BookNotesBuilder()..add(0, 0, null, 'לפני', charPos: 0))
        .build();
    expect(
      rehydrateInlineNotes(stored, notes.notesAt(0)),
      '<i class="footnote">לפני</i>$stored',
    );
  });

  for (final visiblePrefix in [' ', '\n', '&nbsp;']) {
    test('קידומת שאינה tags-only אינה מתירה קפיצה לסמן: $visiblePrefix', () {
      final stored =
          '<p><b>$visiblePrefix<sup class="footnote-marker"></sup>המשך</b></p>';
      final notes = (BookNotesBuilder()..add(0, 0, '', 'לפני', charPos: 0))
          .build();
      expect(
        rehydrateInlineNotes(stored, notes.notesAt(0)),
        '<i class="footnote">לפני</i>$stored',
      );
    });
  }

  test('סמן ריק מעוגן עובר סגירות inline ונשאר בתוך הפסקה', () {
    const stored = '<p><b>א<sup class="footnote-marker"></sup></b></p>';
    final notes = (BookNotesBuilder()..add(0, 0, '', 'הערה', charPos: 1))
        .build();
    final restored = rehydrateInlineNotes(stored, notes.notesAt(0));
    expect(
      restored,
      '<p><b>א<sup class="footnote-marker"></sup></b><i class="footnote">הערה</i></p>',
    );
    expect(rehydrateInlineNotes(restored, notes.notesAt(0)), restored);
  });

  test('שחזור בסוף פסקה נשאר לפניה ושומר על גבול המילה', () {
    const stored =
        '<p>ראשון<sup class="footnote-marker">א</sup></p><p>המשך</p>';
    final notes = (BookNotesBuilder()..add(0, 0, 'א', 'הערה', charPos: 6))
        .build();
    expect(
      rehydrateInlineNotes(stored, notes.notesAt(0)),
      '<p>ראשון<sup class="footnote-marker">א</sup><i class="footnote">הערה</i></p><p>המשך</p>',
    );
  });

  group('addInlineNotePreviewLinks', () {
    test('מחליף את הסמן הצמוד בקישור להערה', () {
      const line =
          'גוף<sup class="footnote-marker">א</sup>'
          '<i class="footnote">תוכן</i>';

      final result = addInlineNotePreviewLinks(line, lineIndex: 7);

      expect(result, contains('href="otzaria://book-note?line=7&note=0"'));
      expect(result, contains('>א</a><i class="footnote">תוכן</i>'));
    });

    test('מרקר מספרי עובר באותו קישור מורם כמו מרקר אות', () {
      // issue #1236: ספרות-עילית יוניקוד נפלו לגופן מערכת ב-4–9.
      const line =
          'גוף<sup class="footnote-marker">3</sup>'
          '<i class="footnote">תוכן</i>';

      final result = addInlineNotePreviewLinks(line, lineIndex: 7);

      expect(result, contains('class="book-note-marker"'));
      expect(result, contains('href="otzaria://book-note?line=7&note=0"'));
      expect(result, contains('>3</a>'));
      expect(result, isNot(contains('<sup')));
    });

    test('מחלץ את ההערה לפי כתובת הריחוף', () {
      const content = [
        'גוף<sup class="footnote-marker">א</sup>'
            '<i class="footnote">ראשונה</i>'
            '<sup class="footnote-marker">ב</sup>'
            '<i class="footnote">שנייה</i>',
      ];

      expect(
        inlineNoteFromPreviewUrl(content, 'otzaria://book-note?line=0&note=1'),
        contains('שנייה'),
      );
    });

    test('רשימה ארוכה של הערות נשמרת כסדרה במעבר אחד', () {
      final source = StringBuffer('פתיחה');
      for (var i = 0; i < 120; i++) {
        source.write(
          ' קטע$i<sup class="footnote-marker">$i</sup>'
          '<i class="footnote">גוף$i</i>',
        );
      }
      final input = source.toString();
      final rendered = addInlineNotePreviewLinks(input, lineIndex: 4);
      expect('class="book-note-marker"'.allMatches(rendered).length, 120);
      for (var i = 0; i < 120; i++) {
        final url = 'otzaria://book-note?line=4&note=$i';
        expect(rendered, contains('href="$url">$i</a>'));
        expect(
          inlineNoteFromPreviewUrl(['', '', '', '', input], url),
          '<sup class="footnote-marker">$i</sup> גוף$i',
        );
      }
      expect(rendered, contains('<i class="footnote">גוף119</i>'));
      expect(rendered, startsWith('פתיחה'));
    });

    test('קישורי inline וטבלה שומרים את סדר המספור ואת תוכן השורה', () {
      const input =
          'פתיחה<sup class="footnote-marker">א</sup>'
          '<i class="footnote">inline</i>'
          ' אמצע<sup class="footnote-marker">ב</sup> סוף';
      final dbNotes = (BookNotesBuilder()..add(0, 0, 'ב', 'db')).build();

      expect(
        addInlineNotePreviewLinks(input, lineIndex: 0, dbNotes: dbNotes),
        'פתיחה<a class="book-note-marker" '
        'href="otzaria://book-note?line=0&note=0">א</a>'
        '<i class="footnote">inline</i>'
        ' אמצע<a class="book-note-marker" '
        'href="otzaria://book-note?line=0&note=1">ב</a> סוף',
      );
    });

    test('סמן טבלה מוקדם נשמר לפני inline שממוספר ראשון', () {
      const input =
          '<sup class="footnote-marker">ב</sup> אמצע'
          '<sup class="footnote-marker">א</sup>'
          '<i class="footnote">inline</i> סוף';
      final dbNotes = (BookNotesBuilder()..add(0, 0, 'ב', 'db')).build();

      expect(
        addInlineNotePreviewLinks(input, lineIndex: 0, dbNotes: dbNotes),
        '<a class="book-note-marker" '
        'href="otzaria://book-note?line=0&note=1">ב</a> אמצע'
        '<a class="book-note-marker" '
        'href="otzaria://book-note?line=0&note=0">א</a>'
        '<i class="footnote">inline</i> סוף',
      );
    });
  });

  group('stripInlineNotes', () {
    test('מסיר <i class="footnote"> מהשורה ומשאיר את <sup>', () {
      const input =
          'גוף הטקסט<sup class="footnote-marker">א</sup><i class="footnote">תוכן ההערה</i>. המשך';
      final result = stripInlineNotes(input);
      expect(result, contains('גוף הטקסט'));
      expect(result, contains('<sup class="footnote-marker">א</sup>'));
      expect(result, contains('. המשך'));
      expect(result, isNot(contains('<i')));
      expect(result, isNot(contains('תוכן ההערה')));
    });

    test('מטפל במספר הערות באותה שורה', () {
      const input =
          'א<sup>1</sup><i class="footnote">ראשונה</i>, ב<sup>2</sup><i class="footnote">שנייה</i>.';
      final result = stripInlineNotes(input);
      expect(result, isNot(contains('ראשונה')));
      expect(result, isNot(contains('שנייה')));
      expect(result, contains('<sup>1</sup>'));
      expect(result, contains('<sup>2</sup>'));
    });

    test('משאיר שורות ללא הערות ללא שינוי', () {
      const input = 'שורה פשוטה ללא הערה';
      expect(stripInlineNotes(input), input);
    });

    test('מטפל ב-<i> שאינו footnote ולא נוגע בו', () {
      const input =
          'טקסט עם <i>italic רגיל</i> והערה <i class="footnote">הערה</i>';
      final result = stripInlineNotes(input);
      expect(result, contains('<i>italic רגיל</i>'));
      expect(result, isNot(contains('הערה</i>')));
    });
  });

  group('bookNotesForExport', () {
    test('השורה בלי גופי ההערות, וכל הערה עם הסימן שלה', () {
      const input =
          'א<sup>1</sup><i class="footnote">ראשונה</i>, '
          'ב<sup>2</sup><i class="footnote">שנייה</i>. ג<i class="footnote">בלי סימן</i>';
      final notes = bookNotesForExport(input);
      expect(
        stripBookNotesForExport(input, notes),
        'א<sup>1</sup>, ב<sup>2</sup>. ג',
      );
      expect(notes.map((note) => bookNotePlainText(input, note)), [
        '1 ראשונה',
        '2 שנייה',
        'בלי סימן',
      ]);
    });

    test('סמן עטוף בתגים (נתינת הדורות) — ההערה עם הסימן שלה', () {
      const input =
          'וחווה<span><small><sup class="footnote-marker">1</sup></small></span>'
          '<i class="footnote">ביום השישי</i> – א׳';
      final notes = bookNotesForExport(input);
      expect(
        stripBookNotesForExport(input, notes),
        isNot(contains('ביום השישי')),
      );
      expect(bookNotePlainText(input, notes.single), '1 ביום השישי');
    });

    test('שורה בלי הערות — כפי שהיא', () {
      const input = 'שורה <i>רגילה</i>';
      expect(identical(stripBookNotesForExport(input), input), isTrue);
      expect(bookNotesForExport(input), isEmpty);
    });
  });

  group('stripInlineNotesFromHeading', () {
    test('מסיר הערה מקוננת בשלמותה ושומר עיצוב וטקסט שסביבה', () {
      const input =
          '<h2><i>פרק &lt;א&gt; &amp; x<sup>2</sup></i>'
          '<sup class="footnote-marker">1</sup>'
          '<i class="footnote">גוף <i>נטוי <i>עמוק</i></i> זנב</i>'
          '<i class="footnote-extra"> סוף</i></h2>';
      expect(
        stripInlineNotesFromHeading(input),
        '<h2><i>פרק &lt;א&gt; &amp; x<sup>2</sup></i>'
        '<i class="footnote-extra"> סוף</i></h2>',
      );
    });

    test('מסיר הערות מרובות עם עיצוב פנימי בלי למחוק טקסט ביניהן', () {
      const input =
          '<h2>ראשון<sup class="footnote-marker">א</sup>'
          '<i class="footnote"><i>א</i> זנב</i>'
          ' אמצע<sup class="footnote-marker">ב</sup>'
          '<i class="footnote">ב <b><i>נטוי</i></b></i> סוף</h2>';
      expect(stripInlineNotesFromHeading(input), '<h2>ראשון אמצע סוף</h2>');
    });

    test('כותרת בלי הערה אינה משתנה', () {
      const input = '<H2 data-x="footnote-extra">פרק &#1488; &lt;א&gt;</H2>';
      expect(stripInlineNotesFromHeading(input), input);
    });
  });

  group('stripInlineNotesForSearch', () {
    test('מסיר גם את אות ההפניה (<sup>) וגם את גוף ההערה', () {
      const input =
          'גוף הטקסט<sup class="footnote-marker">א</sup><i class="footnote">תוכן ההערה</i>. המשך';
      final result = stripInlineNotesForSearch(input);
      expect(result, contains('גוף הטקסט'));
      expect(result, contains('. המשך'));
      expect(result, isNot(contains('<sup')));
      expect(result, isNot(contains('<i')));
      // האות א של ה-marker וגם תוכן ההערה הוסרו לגמרי
      expect(result, isNot(contains('תוכן ההערה')));
      expect(result, 'גוף הטקסט . המשך');
    });

    test('אות ההפניה מפרידה מילים, כמו תג sup של הערה באינדקס', () {
      const input =
          'גוף<sup class="footnote-marker">א</sup><i class="footnote">הערה</i>המשך';
      expect(stripInlineNotesForSearch(input), 'גוף המשך');
    });

    test('מטפל במספר הערות באותה שורה', () {
      const input =
          'א<sup class="footnote-marker">1</sup><i class="footnote">ראשונה</i>, '
          'ב<sup class="footnote-marker">2</sup><i class="footnote">שנייה</i>.';
      final result = stripInlineNotesForSearch(input);
      expect(result, isNot(contains('<sup')));
      expect(result, isNot(contains('ראשונה')));
      expect(result, isNot(contains('שנייה')));
      expect(result, 'א , ב .');
    });

    test('משאיר שורות ללא הערות ללא שינוי', () {
      const input = 'שורה פשוטה ללא הערה';
      expect(stripInlineNotesForSearch(input), input);
    });

    test('לא נוגע ב-<sup> שאינו footnote-marker', () {
      const input = 'טקסט עם <sup>מעריך</sup> רגיל';
      expect(stripInlineNotesForSearch(input), input);
    });
  });

  group('hasInlineNotes', () {
    test('מחזיר true כשיש לפחות שורה אחת עם <i class="footnote">', () {
      final content = [
        'שורה רגילה',
        'שורה<sup>1</sup><i class="footnote">הערה</i>',
        'שורה אחרונה',
      ];
      expect(hasInlineNotes(content), isTrue);
    });

    test('מחזיר false כשאין הערות בשום שורה', () {
      final content = ['א', 'ב', 'ג'];
      expect(hasInlineNotes(content), isFalse);
    });

    test('מחזיר false לרשימה ריקה', () {
      expect(hasInlineNotes(const []), isFalse);
    });
  });

  group('notesForLines', () {
    test('מחזיר את ה-marker והגוף עבור הערה צמודה ל-<sup>', () {
      final content = [
        'גוף<sup class="footnote-marker">א</sup><i class="footnote">תוכן</i>.',
      ];
      final result = notesForLines(content, [0]);
      expect(result.length, 1);
      expect(result.first, contains('<sup class="footnote-marker">א</sup>'));
      expect(result.first, contains('תוכן'));
    });

    test('מחלץ מספר הערות באותה שורה — כל הערה רק עם ה-<sup> הצמוד שלה', () {
      final content = [
        'א<sup>1</sup><i class="footnote">ראשונה</i> ב<sup>2</sup><i class="footnote">שנייה</i>.',
      ];
      final result = notesForLines(content, [0]);
      expect(result.length, 2);
      expect(result[0], contains('<sup>1</sup>'));
      expect(result[0], contains('ראשונה'));
      expect(result[0], isNot(contains('<sup>2</sup>')));
      expect(result[0], isNot(contains('שנייה')));

      expect(result[1], contains('<sup>2</sup>'));
      expect(result[1], contains('שנייה'));
      // regression: אסור שהערה שנייה תכיל את ה-marker או הגוף של הראשונה
      expect(result[1], isNot(contains('<sup>1</sup>')));
      expect(result[1], isNot(contains('ראשונה')));
    });

    test('מחלץ 4 הערות עם markers אותיות עבריות שונות (Beit Yaakov pattern)', () {
      final content = [
        'גוף<sup class="footnote-marker">א</sup><i class="footnote">A</i>'
            '. עוד<sup class="footnote-marker">ב</sup><i class="footnote">B</i>'
            '. עוד<sup class="footnote-marker">ג</sup><i class="footnote">C</i>'
            '. עוד<sup class="footnote-marker">ד</sup><i class="footnote">D</i>',
      ];
      final result = notesForLines(content, [0]);
      expect(result.length, 4);
      expect(result[0], contains('>א</sup>'));
      expect(result[0], contains('A'));
      expect(result[1], contains('>ב</sup>'));
      expect(result[1], contains('B'));
      expect(result[1], isNot(contains('>א</sup>')));
      expect(result[2], contains('>ג</sup>'));
      expect(result[2], isNot(contains('>ב</sup>')));
      expect(result[3], contains('>ד</sup>'));
      expect(result[3], isNot(contains('>ג</sup>')));
    });

    test('מסנן אינדקסים מחוץ לתחום', () {
      final content = ['<sup>1</sup><i class="footnote">תוכן</i>'];
      expect(notesForLines(content, [-1, 5]), isEmpty);
    });

    test('מחזיר רק את ההערות של האינדקסים המבוקשים', () {
      final content = [
        '<sup>1</sup><i class="footnote">הראשונה</i>',
        '<sup>2</sup><i class="footnote">השנייה</i>',
        '<sup>3</sup><i class="footnote">השלישית</i>',
      ];
      final result = notesForLines(content, [1]);
      expect(result.length, 1);
      expect(result.first, contains('השנייה'));
      expect(result.first, isNot(contains('הראשונה')));
      expect(result.first, isNot(contains('השלישית')));
    });

    test('מחלץ הערה ללא <sup> צמוד (orphan)', () {
      final content = ['טקסט <i class="footnote">הערה יתומה</i>.'];
      final result = notesForLines(content, [0]);
      expect(result.length, 1);
      expect(result.first, 'הערה יתומה');
    });

    test('הערה בתחילת השורה לא נצמדת לסמן מאוחר יותר', () {
      const line =
          '<i class="footnote">יתומה</i>'
          '<sup class="footnote-marker">א</sup> \n'
          '<i class="footnote">צמודה</i>';
      expect(notesForLines([line], [0]), [
        'יתומה',
        '<sup class="footnote-marker">א</sup> צמודה',
      ]);
      expect(
        addInlineNotePreviewLinks(line, lineIndex: 0),
        '<i class="footnote">יתומה</i>'
        '<a class="book-note-marker" '
        'href="otzaria://book-note?line=0&note=1">א</a> \n'
        '<i class="footnote">צמודה</i>',
      );
    });

    test('מתעלם משורות ללא הערות', () {
      final content = ['שורה רגילה', 'שורה אחרת'];
      expect(notesForLines(content, [0, 1]), isEmpty);
    });
  });

  group('הערות מהמסד (line_note) — גוף ההערה אינו בשורה', () {
    // השורה כפי שנשמרה בסכמה 7: ה-<sup> נשאר, הגוף בטבלה.
    const stripped =
        'גוף<sup class="footnote-marker">א</sup> המשך'
        '<sup class="footnote-marker">ב</sup> סוף';
    final dbNotes =
        (BookNotesBuilder()
              ..add(4, 0, 'א', 'ראשונה')
              ..add(4, 1, null, 'נספחת')
              ..add(4, 2, 'ב', 'שנייה'))
            .build();

    test('notesForLines ו-hasInlineNotes רואים את הערות הטבלה', () {
      final content = List.filled(6, 'שורה');
      content[4] = stripped;
      expect(hasInlineNotes(content), isFalse);
      expect(hasInlineNotes(content, dbNotes: dbNotes), isTrue);
      expect(notesForLines(content, [4], dbNotes: dbNotes), [
        '<sup class="footnote-marker">א</sup> ראשונה',
        'נספחת',
        '<sup class="footnote-marker">ב</sup> שנייה',
      ]);
    });

    test('ה-<sup> ה-k-י מקושר להערה ה-k-ית שיש לה marker', () {
      final result = addInlineNotePreviewLinks(
        stripped,
        lineIndex: 4,
        dbNotes: dbNotes,
      );
      expect(result, contains('note=0">א</a>'));
      expect(result, contains('note=2">ב</a>'));
      expect(result, isNot(contains('<sup')));

      final content = List.filled(6, '');
      content[4] = stripped;
      expect(
        inlineNoteFromPreviewUrl(
          content,
          'otzaria://book-note?line=4&note=2',
          dbNotes: dbNotes,
        ),
        '<sup class="footnote-marker">ב</sup> שנייה',
      );
    });

    test('בלי הערות מהמסד — השורה ללא שינוי', () {
      expect(addInlineNotePreviewLinks(stripped, lineIndex: 4), stripped);
    });

    test('rehydrate מחזיר את הגוף אחרי ה-<sup> שלו, ואת היתר לסוף', () {
      expect(
        rehydrateInlineNotes(stripped, dbNotes.notesAt(4)),
        'גוף<sup class="footnote-marker">א</sup>'
        '<i class="footnote">ראשונה</i> המשך'
        '<sup class="footnote-marker">ב</sup>'
        '<i class="footnote">שנייה</i> סוף'
        '<i class="footnote">נספחת</i>',
      );
      expect(rehydrateInlineNotes(stripped, const []), stripped);
      expect(
        rehydrateInlineNotesInText(
          'א\n\n\n\n$stripped',
          dbNotes,
        ).split('\n')[4],
        rehydrateInlineNotes(stripped, dbNotes.notesAt(4)),
      );
    });

    test('rehydrate ואחריו notesForLines — כמו הערה inline מקורית', () {
      final line = rehydrateInlineNotes(stripped, dbNotes.notesAt(4));
      expect(notesForLines([line], [0]), [
        '<sup class="footnote-marker">א</sup> ראשונה',
        '<sup class="footnote-marker">ב</sup> שנייה',
        'נספחת',
      ]);
    });
  });

  group('line_note עם charPos ושמות קודש בגוף', () {
    // "גוף" + sup "א" — 4 תווים גלויים; "המשך" אחריהם.
    const stored = 'גוף<sup class="footnote-marker">א</sup> <b>המשך</b> סוף';

    test('כל גוף חוזר באופסט שלו — גם הערה בלי marker באמצע השורה', () {
      final notes =
          (BookNotesBuilder()
                ..add(0, 0, 'א', 'ראשונה', charPos: 4)
                ..add(0, 1, null, 'באמצע', charPos: 9))
              .build();
      expect(
        rehydrateInlineNotes(stored, notes.notesAt(0)),
        'גוף<sup class="footnote-marker">א</sup>'
        '<i class="footnote">ראשונה</i> <b>המשך</b>'
        '<i class="footnote">באמצע</i> סוף',
      );
    });

    test('ישות נספרת כתו אחד, ושתי הערות באותו מקום נשמרות בסדרן', () {
      final notes =
          (BookNotesBuilder()
                ..add(0, 0, null, 'א', charPos: 2)
                ..add(0, 1, null, 'ב', charPos: 2))
              .build();
      expect(
        rehydrateInlineNotes('x&amp;y', notes.notesAt(0)),
        'x&amp;<i class="footnote">א</i><i class="footnote">ב</i>y',
      );
    });

    test('אופסט מעבר לסוף השורה — בסוף', () {
      final notes = (BookNotesBuilder()..add(0, 0, null, 'ז', charPos: 99))
          .build();
      expect(
        rehydrateInlineNotes('קצר', notes.notesAt(0)),
        'קצר<i class="footnote">ז</i>',
      );
    });

    test('שמות הקודש בגוף ההערה מסומנים לחלונית ולריחוף', () {
      final notes =
          (BookNotesBuilder()
                ..add(0, 0, 'א', 'אמר אלהים', charPos: 4)
                ..addDivineName(0, 0, 4, 9, DivineNameKind.elohim))
              .build();
      final html = notesForLines(const [stored], [0], dbNotes: notes).single;
      expect(html, contains('data-k="${DivineNameKind.elohim}">אלהים</span>'));
      expect(
        resolveDivineNameMarkers(html, substituteOtherNames: true),
        '<sup class="footnote-marker">א</sup> אמר אלקים',
      );
    });

    test('applyStoredLineData — שמות השורה וההערה, וההערה במקומה', () {
      const line = 'ברא אלהים<sup class="footnote-marker">א</sup> סוף';
      final names =
          (DivineNameSpansBuilder()..add(0, 4, 9, DivineNameKind.elohim))
              .build();
      final notes =
          (BookNotesBuilder()
                ..add(0, 0, 'א', 'אמר אלהים', charPos: 10)
                ..addDivineName(0, 0, 4, 9, DivineNameKind.elohim))
              .build();
      expect(
        applyStoredLineData(
          line,
          0,
          names: names,
          notes: notes,
          substituteOtherNames: true,
        ),
        'ברא אלקים<sup class="footnote-marker">א</sup>'
        '<i class="footnote">אמר אלקים</i> סוף',
      );
      expect(
        applyStoredLineData(
          line,
          0,
          names: names,
          notes: notes,
          substituteOtherNames: false,
        ),
        'ברא אלהים<sup class="footnote-marker">א</sup>'
        '<i class="footnote">אמר אלהים</i> סוף',
      );
    });
  });
}

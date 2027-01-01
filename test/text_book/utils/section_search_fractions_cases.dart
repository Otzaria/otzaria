part of 'section_search_utils_test.dart';

void _fractionTests(bool engineReady) {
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

    test('אות אחת בחלק ממילה — גלילה למילה השלמה, כמו החיפוש', () {
      expect(matchFractionInLine('הארץ ה', 'ה', wholeWord: false), 5 / 6);
      expect(matchFractionInLine('הארץ ה', 'הא', wholeWord: false), 0);
    }, skip: engineReady ? false : searchEngineSkipReason);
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

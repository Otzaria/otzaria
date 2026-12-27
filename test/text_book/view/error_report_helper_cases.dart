part of 'error_report_dialog_test.dart';

void _helperTests() {
  group('ErrorReportHelper.resolveReportTargetText', () {
    test('uses override content when provided', () {
      final result = ErrorReportHelper.resolveReportContent(
        state: _loadedState(),
        reportContent: const ['פסקת מפרש ראשונה', 'פסקת מפרש שניה'],
      );

      expect(result, equals(const ['פסקת מפרש ראשונה', 'פסקת מפרש שניה']));
    });

    test('uses override book when provided', () {
      final result = ErrorReportHelper.resolveReportBook(
        state: _loadedState(),
        reportBook: TextBook(title: 'מפרש בדיקה'),
      );

      expect(result!.title, equals('מפרש בדיקה'));
    });

    // חלונית ה-PDF מדווחת בלי TextBookBloc: ה-override הוא מקור האמת היחיד.
    test('ללא state — התוכן וספר היעד נלקחים מה-override', () {
      expect(
        ErrorReportHelper.resolveReportContent(
          state: null,
          reportContent: const ['פסקת מפרש'],
        ),
        equals(const ['פסקת מפרש']),
      );
      expect(
        ErrorReportHelper.resolveReportBook(
          state: null,
          reportBook: TextBook(title: 'רש"י על שבת'),
        )!.title,
        equals('רש"י על שבת'),
      );
    });

    test('ללא state וללא override — תוכן ריק וספר null, בלי לזרוק', () {
      expect(ErrorReportHelper.resolveReportContent(state: null), isEmpty);
      expect(ErrorReportHelper.resolveReportBook(state: null), isNull);
    });

    test('עם state וללא override — נלקחים מה-state', () {
      final state = _loadedState();
      expect(
        ErrorReportHelper.resolveReportContent(state: state),
        equals(state.content),
      );
      expect(
        ErrorReportHelper.resolveReportBook(state: state)!.title,
        equals(state.book.title),
      );
    });

    test('returns selected text when selection exists', () {
      final result = ErrorReportHelper.resolveReportTargetText(
        content: const ['פסקה ראשונה', 'פסקה שניה'],
        selectedText: 'טקסט מסומן',
        preferredLineNumber: 1,
      );

      expect(result, equals('טקסט מסומן'));
    });

    test('footnote visible literal markup is never parsed as HTML again', () {
      expect(
        ErrorReportHelper.resolveReportTargetText(
          content: ['parent'],
          selectedText: '<b> &amp; literal',
          reportNote: 'note <b> &amp; literal',
        ),
        '<b> &amp; literal',
      );
      expect(
        ErrorReportHelper.resolveReportTargetText(
          content: ['parent'],
          selectedText: '',
          reportNote: 'note <b> &amp; literal',
        ),
        'note <b> &amp; literal',
      );
    });

    test('falls back to current paragraph when selection is empty', () {
      final result = ErrorReportHelper.resolveReportTargetText(
        content: const ['פסקה ראשונה', '  פסקה שניה  '],
        selectedText: '',
        preferredLineNumber: 1,
      );

      expect(result, equals('פסקה שניה'));
    });

    test('strips html tags when fallback paragraph contains html', () {
      final result = ErrorReportHelper.resolveReportTargetText(
        content: const ['<span>פסקה <b>ראשונה</b></span>'],
        selectedText: '',
        preferredLineNumber: 0,
      );

      expect(result, equals('פסקה ראשונה'));
    });

    test('keeps empty text when current paragraph is unavailable', () {
      final result = ErrorReportHelper.resolveReportTargetText(
        content: const ['פסקה ראשונה'],
        selectedText: '',
        preferredLineNumber: 5,
      );

      expect(result, isEmpty);
    });

    test('decodes html entities including hexadecimal entities', () {
      final result = ErrorReportHelper.sanitizeReportText(
        'שלום &#x27;עולם&#x27; &amp; בדיקה',
      );

      expect(result, equals("שלום 'עולם' & בדיקה"));
    });

    test('resolves direct report target as sefaria for sefaria source', () {
      final result = ErrorReportHelper.resolveDirectReportTargetLabel(
        'sefariaToOtzaria',
      );

      expect(result, equals('ספריא'));
    });

    test('resolves direct report target as otzaria for non-sefaria source', () {
      final result = ErrorReportHelper.resolveDirectReportTargetLabel('local');

      expect(result, equals('אוצריא'));
    });

    test('identifies dicta source folder', () {
      expect(ErrorReportHelper.isDictaSourceFolder('DictaToOtzaria'), isTrue);
      expect(ErrorReportHelper.isDictaSourceFolder('dicta'), isTrue);
      expect(ErrorReportHelper.isDictaSourceFolder('sefaria'), isFalse);
      expect(ErrorReportHelper.isDictaSourceFolder(null), isFalse);
    });

    test('builds dicta edit deep link with title parameter', () {
      final url = ErrorReportHelper.dictaEditUrlFor('ספר הזוהר');

      final uri = Uri.parse(url);
      expect(uri.path, equals('/library/dicta-edit/goto'));
      expect(uri.queryParameters['title'], equals('ספר הזוהר'));
      expect(uri.queryParameters.containsKey('text'), isFalse);
    });

    test('includes selected text in the deep link', () {
      final url = ErrorReportHelper.dictaEditUrlFor(
        'ספר הזוהר',
        selectedText: 'קטע עם טעות',
      );

      final uri = Uri.parse(url);
      expect(uri.queryParameters['title'], equals('ספר הזוהר'));
      expect(uri.queryParameters['text'], equals('קטע עם טעות'));
    });

    test('truncates long selected text at a word boundary', () {
      final longText = List.generate(100, (i) => 'מילה$i').join(' ');
      final url = ErrorReportHelper.dictaEditUrlFor(
        'ספר הזוהר',
        selectedText: longText,
      );

      final text = Uri.parse(url).queryParameters['text']!;
      expect(text.length, lessThanOrEqualTo(300));
      // נחתך בגבול מילה — הקטע החלקי הוא תחילת המקור, בלי מילה קטועה בסוף
      expect(longText.startsWith('$text '), isTrue);
    });

    test('builds plain dicta edit url for empty title', () {
      expect(
        ErrorReportHelper.dictaEditUrlFor('   '),
        equals(ErrorReportHelper.dictaEditUrl),
      );
    });
  });

  group('ErrorReportHelper.buildContextAroundSelection', () {
    test(
      'should build context around selection with 4 words before and after',
      () {
        const fullText = 'אחת שתיים שלוש ארבע חמש שש שבע שמונה תשע עשר';
        const selectedText = 'חמש שש שבע';
        final selectionStart = fullText.indexOf(selectedText);
        final selectionEnd = selectionStart + selectedText.length;

        final context = ErrorReportHelper.buildContextAroundSelection(
          fullText,
          selectionStart,
          selectionEnd,
          wordsBefore: 4,
          wordsAfter: 4,
        );

        // צריך לכלול 4 מילים לפני (אחת שתיים שלוש ארבע) + הבחירה (חמש שש שבע) + 4 מילים אחרי (שמונה תשע עשר)
        // אבל יש רק 3 מילים אחרי, אז נקבל את כולן
        expect(context, equals('אחת שתיים שלוש ארבע חמש שש שבע שמונה תשע עשר'));
      },
    );

    test('should handle selection at the beginning of text', () {
      const fullText = 'אחת שתיים שלוש ארבע חמש שש שבע שמונה';
      const selectedText = 'אחת שתיים';
      final selectionStart = fullText.indexOf(selectedText);
      final selectionEnd = selectionStart + selectedText.length;

      final context = ErrorReportHelper.buildContextAroundSelection(
        fullText,
        selectionStart,
        selectionEnd,
        wordsBefore: 4,
        wordsAfter: 4,
      );

      // אין מילים לפני, אז נקבל רק את הבחירה + 4 מילים אחרי
      expect(context, equals('אחת שתיים שלוש ארבע חמש שש'));
    });

    test('should handle selection at the end of text', () {
      const fullText = 'אחת שתיים שלוש ארבע חמש שש שבע שמונה';
      const selectedText = 'שבע שמונה';
      final selectionStart = fullText.indexOf(selectedText);
      final selectionEnd = selectionStart + selectedText.length;

      final context = ErrorReportHelper.buildContextAroundSelection(
        fullText,
        selectionStart,
        selectionEnd,
        wordsBefore: 4,
        wordsAfter: 4,
      );

      // אין מילים אחרי, אז נקבל 4 מילים לפני + הבחירה
      expect(context, equals('שלוש ארבע חמש שש שבע שמונה'));
    });

    test('should handle duplicate words - first occurrence', () {
      const fullText = 'אחת שתיים שלוש ארבע חמש שש שלוש שמונה תשע עשר';
      const selectedText = 'שלוש';
      // מופע ראשון
      final selectionStart = fullText.indexOf(selectedText);
      final selectionEnd = selectionStart + selectedText.length;

      final context = ErrorReportHelper.buildContextAroundSelection(
        fullText,
        selectionStart,
        selectionEnd,
        wordsBefore: 2,
        wordsAfter: 2,
      );

      // צריך לכלול 2 מילים לפני + הבחירה + 2 מילים אחרי
      expect(context, equals('אחת שתיים שלוש ארבע חמש'));
    });

    test('should handle duplicate words - second occurrence', () {
      const fullText = 'אחת שתיים שלוש ארבע חמש שש שלוש שמונה תשע עשר';
      const selectedText = 'שלוש';
      // מופע שני - נחפש החל מאחרי המופע הראשון
      final firstOccurrence = fullText.indexOf(selectedText);
      final selectionStart = fullText.indexOf(
        selectedText,
        firstOccurrence + 1,
      );
      final selectionEnd = selectionStart + selectedText.length;

      final context = ErrorReportHelper.buildContextAroundSelection(
        fullText,
        selectionStart,
        selectionEnd,
        wordsBefore: 2,
        wordsAfter: 2,
      );

      // צריך לכלול 2 מילים לפני + הבחירה + 2 מילים אחרי
      expect(context, equals('חמש שש שלוש שמונה תשע'));
    });

    test('should handle invalid selection range', () {
      const fullText = 'אחת שתיים שלוש ארבע חמש';
      const selectionStart = -1;
      const selectionEnd = -1;

      final context = ErrorReportHelper.buildContextAroundSelection(
        fullText,
        selectionStart,
        selectionEnd,
        wordsBefore: 4,
        wordsAfter: 4,
      );

      // במקרה של טווח לא תקין, צריך להחזיר את כל הטקסט
      expect(context, equals(fullText));
    });

    test('should handle empty text', () {
      const fullText = '';
      const selectionStart = 0;
      const selectionEnd = 0;

      final context = ErrorReportHelper.buildContextAroundSelection(
        fullText,
        selectionStart,
        selectionEnd,
        wordsBefore: 4,
        wordsAfter: 4,
      );

      expect(context, equals(''));
    });

    test('should handle text with multiple spaces', () {
      const fullText = 'אחת  שתיים   שלוש    ארבע חמש';
      const selectedText = 'שלוש';
      final selectionStart = fullText.indexOf(selectedText);
      final selectionEnd = selectionStart + selectedText.length;

      final context = ErrorReportHelper.buildContextAroundSelection(
        fullText,
        selectionStart,
        selectionEnd,
        wordsBefore: 2,
        wordsAfter: 2,
      );

      // צריך לטפל נכון ברווחים מרובים
      expect(context, contains('שלוש'));
      expect(context, contains('שתיים'));
      expect(context, contains('ארבע'));
    });

    test('should handle text with newlines', () {
      const fullText = 'אחת\nשתיים\nשלוש\nארבע\nחמש\nשש\nשבע';
      const selectedText = 'ארבע';
      final selectionStart = fullText.indexOf(selectedText);
      final selectionEnd = selectionStart + selectedText.length;

      final context = ErrorReportHelper.buildContextAroundSelection(
        fullText,
        selectionStart,
        selectionEnd,
        wordsBefore: 2,
        wordsAfter: 2,
      );

      // צריך לכלול 2 מילים לפני + הבחירה + 2 מילים אחרי
      expect(context, contains('ארבע'));
      expect(context, contains('שלוש'));
      expect(context, contains('חמש'));
    });

    group('ספר גדול (#3727)', () {
      late String bigText;

      setUpAll(() {
        final buffer = StringBuffer();
        for (var i = 0; i < 1500000; i++) {
          if (i > 0) buffer.write(i % 50 == 0 ? '\n' : ' ');
          buffer.write('מילה$i');
        }
        bigText = buffer.toString();
      });

      void expectSameAsFullScan(int start, int end) {
        expect(
          ErrorReportHelper.buildContextAroundSelection(bigText, start, end),
          equals(_fullScanContext(bigText, start, end)),
        );
      }

      test('בחירה באמצע הספר זהה לסריקה המלאה', () {
        final start = bigText.indexOf('מילה750000 ');
        expectSameAsFullScan(start, start + 'מילה750000 מילה750001'.length);
        expect(
          ErrorReportHelper.buildContextAroundSelection(
            bigText,
            start,
            start + 'מילה750000'.length,
          ),
          equals(
            'מילה749996 מילה749997 מילה749998 מילה749999\nמילה750000 '
            'מילה750001 מילה750002 מילה750003 מילה750004',
          ),
        );
      });

      test('בחירה בתחילת הספר ובסופו זהה לסריקה המלאה', () {
        expectSameAsFullScan(0, 'מילה0'.length);
        expectSameAsFullScan(2, 9);
        final last = bigText.lastIndexOf('מילה1499999');
        expectSameAsFullScan(last, bigText.length);
        expectSameAsFullScan(last - 3, last + 4);
        expectSameAsFullScan(bigText.length - 1, bigText.length);
      });

      test('לא סורק את כל הספר', () {
        final start = bigText.indexOf('מילה750000 ');
        final end = start + 'מילה750000'.length;
        final fullScan = Stopwatch()..start();
        _fullScanContext(bigText, start, end);
        fullScan.stop();
        final windowed = Stopwatch()..start();
        for (var i = 0; i < 10; i++) {
          ErrorReportHelper.buildContextAroundSelection(bigText, start, end);
        }
        windowed.stop();
        // עשר קריאות צריכות לעלות פחות מסריקה מלאה אחת.
        expect(
          windowed.elapsedMicroseconds,
          lessThan(fullScan.elapsedMicroseconds),
        );
      });
    });

    test('בחירת רווח אחרי מילה, כשהמילה הקודמת מחוץ לחלון', () {
      final text = 'x${' ' * 2000}ab cd ef gh ij';
      final start = text.indexOf('ab') + 2;
      for (var wordsAfter = 0; wordsAfter <= 4; wordsAfter++) {
        expect(
          ErrorReportHelper.buildContextAroundSelection(
            text,
            start,
            start + 1,
            wordsBefore: 0,
            wordsAfter: wordsAfter,
          ),
          equals(
            _fullScanContext(
              text,
              start,
              start + 1,
              wordsBefore: 0,
              wordsAfter: wordsAfter,
            ),
          ),
          reason: 'wordsAfter=$wordsAfter',
        );
      }
    });

    test('זהה לסריקה המלאה גם כשמילים ארוכות חוצות את קצה החלון', () {
      var seed = 3727;
      int next(int max) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        return seed % max;
      }

      final separators = [' ', '  ', '\n', '\t', ' ', ' \n ', ' ' * 2500];
      for (var round = 0; round < 300; round++) {
        final buffer = StringBuffer();
        if (next(3) == 0) buffer.write(separators[next(separators.length)]);
        final wordCount = 1 + next(30);
        for (var w = 0; w < wordCount; w++) {
          if (w > 0) buffer.write(separators[next(separators.length)]);
          // מילים של עד אלפי תווים, כדי שקצה החלון ייפול באמצע מילה.
          buffer.write('א' * (1 + next(next(2) == 0 ? 8 : 3000)));
        }
        if (next(3) == 0) buffer.write(separators[next(separators.length)]);
        final text = buffer.toString();
        final start = next(text.length + 1);
        final end = start + next(text.length - start + 2);
        final wordsBefore = next(6);
        final wordsAfter = next(6);
        expect(
          ErrorReportHelper.buildContextAroundSelection(
            text,
            start,
            end,
            wordsBefore: wordsBefore,
            wordsAfter: wordsAfter,
          ),
          equals(
            _fullScanContext(
              text,
              start,
              end,
              wordsBefore: wordsBefore,
              wordsAfter: wordsAfter,
            ),
          ),
          reason: 'round $round: start=$start end=$end len=${text.length}',
        );
      }
    });
  });

  group('ErrorReportHelper.resolveSelectionContext', () {
    test('should resolve to preferred line occurrence when unique in line', () {
      final content = [
        'שורה ראשונה עם המילה טעות כאן',
        'שורה שנייה ללא הבעיה',
        'שורה שלישית עם המילה טעות שוב',
      ];

      final result = ErrorReportHelper.resolveSelectionContext(
        content: content,
        selectedText: 'טעות',
        preferredLineNumber: 2,
      );

      final linesBefore = '\n'
          .allMatches(content.join('\n').substring(0, result.selectionStart))
          .length;

      expect(linesBefore, equals(2));
      expect(result.usedLineFallback, isFalse);
      expect(result.contextText, contains('שלישית עם המילה טעות שוב'));
    });

    test(
      'should use line fallback when selection is ambiguous in same line',
      () {
        final content = ['אחת טעות שתיים טעות שלוש', 'שורה נוספת לבדיקה'];

        final result = ErrorReportHelper.resolveSelectionContext(
          content: content,
          selectedText: 'טעות',
          preferredLineNumber: 0,
        );

        // בלי טווח מאומת, ההקשר כולל את שני המופעים בשורה.
        expect(result.usedLineFallback, isTrue);
        expect(result.selectionStart, equals(0)); // תחילת השורה
        expect(result.selectionEnd, equals(content.first.length)); // סוף השורה
        expect(result.contextText, contains('אחת טעות שתיים טעות שלוש'));
      },
    );

    test(
      'should include full line context with both occurrences when ambiguous',
      () {
        final content = [
          'מילה ראשונה',
          'הפתיחה עם שלום ואז עוד שלום בסוף',
          'מילה אחרונה',
        ];

        final result = ErrorReportHelper.resolveSelectionContext(
          content: content,
          selectedText: 'שלום',
          preferredLineNumber: 1,
        );

        // ההקשר חייב לכלול את שני המופעים של "שלום" כך שמי שקורא
        // את הדיווח יוכל להבין איזה מופע מדובר
        expect(result.usedLineFallback, isTrue);
        expect(result.contextText, contains('שלום ואז עוד שלום'));
      },
    );

    test('should fallback to global search when preferred line is invalid', () {
      final content = ['שורה עם טקסט', 'שורה עם טקסט'];

      final result = ErrorReportHelper.resolveSelectionContext(
        content: content,
        selectedText: 'טקסט',
        preferredLineNumber: 99,
      );

      expect(result.selectionStart, greaterThan(-1));
      expect(result.usedLineFallback, isFalse);
    });

    test('should find unique word in correct paragraph across duplicates', () {
      // מילה מופיעה בפסקה 0 ובפסקה 2, המשתמש בחר בפסקה 2
      final content = [
        'שורה עם טעות כאן',
        'שורה נקייה בלי בעיות',
        'שורה אחרת עם טעות שונה',
      ];

      final result = ErrorReportHelper.resolveSelectionContext(
        content: content,
        selectedText: 'טעות',
        preferredLineNumber: 2,
      );

      // חייב למצוא את המופע בשורה 2, לא בשורה 0
      final allText = content.join('\n');
      final textAtResult = allText.substring(
        result.selectionStart,
        result.selectionEnd,
      );
      expect(textAtResult, equals('טעות'));

      final linesBefore = '\n'
          .allMatches(allText.substring(0, result.selectionStart))
          .length;
      expect(linesBefore, equals(2)); // שורה 2 (0-based)
      expect(result.usedLineFallback, isFalse);
    });

    test('should handle three occurrences in same line by returning full line context', () {
      final content = ['אמר שלום ואז שלום ושוב שלום'];

      final result = ErrorReportHelper.resolveSelectionContext(
        content: content,
        selectedText: 'שלום',
        preferredLineNumber: 0,
      );

      expect(result.usedLineFallback, isTrue);
      expect(result.contextText, contains('שלום ואז שלום ושוב שלום'));
    });

    test('should handle empty selected text gracefully', () {
      final content = ['שורה ראשונה', 'שורה שנייה'];

      final result = ErrorReportHelper.resolveSelectionContext(
        content: content,
        selectedText: '',
        preferredLineNumber: 0,
      );

      // טקסט ריק — fallback לכל הטקסט
      expect(result.selectionStart, equals(0));
    });

    test('should handle text not found in expected line', () {
      // המילה לא נמצאת בשורה 0 אבל כן נמצאת בשורה 1
      final content = ['שורה ללא התאמה', 'שורה עם מילה מיוחדת'];

      final result = ErrorReportHelper.resolveSelectionContext(
        content: content,
        selectedText: 'מיוחדת',
        preferredLineNumber: 0,
      );

      // אמור לחפש מהשורה ואילך (indexOf עם startIndex)
      // ולמצוא את המילה בשורה 1
      expect(result.selectionStart, greaterThan(-1));
      expect(result.contextText, contains('מיוחדת'));
      expect(result.usedLineFallback, isFalse);
    });
  });
}

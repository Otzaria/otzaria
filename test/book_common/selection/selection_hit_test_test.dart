import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selection_hit_test.dart';

void main() {
  test('לחיצה כפולה מאתרת מילה לפי שורת ה-pointer ולא לפי המופע הראשון', () {
    final result = locateSingleLineSelectionAtPointer(
      renderedLines: const ['מילה בשורה הראשונה', 'כאן מילה מסומנת'],
      sourceIndices: const [10, 11],
      selectedText: 'מילה',
      pointerLineIndex: 11,
      pointerColumn: 5,
    );

    expect(result, (lineIndex: 11, column: 4));
  });

  test('לחיצה כפולה מבדילה בין שני מופעים באותה שורה לפי העמודה', () {
    final result = locateSingleLineSelectionAtPointer(
      renderedLines: const ['מילה ועוד מילה'],
      sourceIndices: const [7],
      selectedText: 'מילה',
      pointerLineIndex: 7,
      pointerColumn: 12,
    );

    expect(result, (lineIndex: 7, column: 10));
  });

  // RichText רחב בשורה אחת: "AAAA BBBB" — "AAAA" בחצי השמאלי, "BBBB" בימני.
  Future<RenderParagraph> pumpRichText(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            // ללא רוחב קבוע — הפסקה מתכווצת לרוחב הטקסט, כך שהמרכז על הזכוכיות.
            child: Text(
              'AAAA BBBB',
              textDirection: TextDirection.ltr,
              style: TextStyle(fontSize: 20),
            ),
          ),
        ),
      ),
    );
    return tester.renderObject<RenderParagraph>(find.byType(RichText));
  }

  // "AAAA BBBB" שבור לשתי שורות-תצוגה: "AAAA" למעלה ו-"BBBB" למטה. בגופן
  // הבדיקות כל תו ברוחב 20, כך ששתי המילים אינן נכנסות ברוחב 100.
  Future<({RenderParagraph paragraph, Offset aaaa, Offset bbbb})>
  pumpWrappedRichText(WidgetTester tester, {String text = 'AAAA BBBB'}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 100,
              child: Text(
                text,
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontSize: 20),
              ),
            ),
          ),
        ),
      ),
    );
    final topLeft = tester.getTopLeft(find.byType(RichText));
    final size = tester.getSize(find.byType(RichText));
    return (
      paragraph: tester.renderObject<RenderParagraph>(find.byType(RichText)),
      aaaa: Offset(topLeft.dx + 40, topLeft.dy + size.height * 0.25),
      bbbb: Offset(topLeft.dx + 40, topLeft.dy + size.height * 0.75),
    );
  }

  testWidgets('edge.full: לחיצה במרכז הטקסט נחשבת על הבחירה', (tester) async {
    final paragraph = await pumpRichText(tester);

    final result = clickIsOnRenderedSelection(
      root: paragraph,
      globalPosition: tester.getCenter(find.byType(RichText)),
      selectedSegment: 'AAAA BBBB',
      edge: SelectionSegmentEdge.full,
    );

    expect(result, isTrue);
  });

  testWidgets('edge.substring: לחיצה על הקטע המסומן בלבד', (tester) async {
    final (:paragraph, :aaaa, :bbbb) = await pumpWrappedRichText(tester);

    // "AAAA" בשורת-התצוגה העליונה — לחיצה שם על הבחירה.
    final onSelection = clickIsOnRenderedSelection(
      root: paragraph,
      globalPosition: aaaa,
      selectedSegment: 'AAAA',
      edge: SelectionSegmentEdge.substring,
    );
    expect(
      onSelection,
      isTrue,
      reason: 'לחיצה על "AAAA" המסומן צריכה להיחשב על הבחירה',
    );

    // "BBBB" בשורת-התצוגה התחתונה — מחוץ לבחירה ("AAAA" בלבד מסומן).
    final offSelection = clickIsOnRenderedSelection(
      root: paragraph,
      globalPosition: bbbb,
      selectedSegment: 'AAAA',
      edge: SelectionSegmentEdge.substring,
    );
    expect(
      offSelection,
      isFalse,
      reason: 'לחיצה על "BBBB" הלא-מסומן צריכה להיחשב מחוץ לבחירה',
    );
  });

  testWidgets('לחיצה מחוץ לכל פסקה מחזירה null (לא הוכרע)', (tester) async {
    final paragraph = await pumpRichText(tester);

    final result = clickIsOnRenderedSelection(
      root: paragraph,
      globalPosition: const Offset(5, 5), // הפינה — מחוץ לפסקה הממורכזת
      selectedSegment: 'AAAA BBBB',
      edge: SelectionSegmentEdge.full,
    );

    expect(result, isNull);
  });

  testWidgets('edge.substring: קטע שמופיע פעמיים מחזיר null (אי-בהירות)', (
    tester,
  ) async {
    // "BB" מופיע גם ב-"ABBA" וגם ב-"BB" — לא ניתן לדעת על איזה מופע מדובר,
    // ולכן הבדיקה נסוגה לסלחני (null) במקום לבדוק מול המופע השגוי.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'ABBA xx BB',
              textDirection: TextDirection.ltr,
              style: TextStyle(fontSize: 20),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );

    final result = clickIsOnRenderedSelection(
      root: paragraph,
      globalPosition: tester.getCenter(find.byType(RichText)),
      selectedSegment: 'BB',
      edge: SelectionSegmentEdge.substring,
    );

    expect(
      result,
      isNull,
      reason: 'מופע כפול ללא רמז — לא ניתן להכריע, חוזרים לסלחני',
    );
  });

  testWidgets('right-click position resolves the second repeated occurrence', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'word xx word',
              textDirection: TextDirection.ltr,
              style: TextStyle(fontSize: 20),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    final secondBox = paragraph
        .getBoxesForSelection(
          const TextSelection(baseOffset: 8, extentOffset: 12),
        )
        .single
        .toRect();

    final start = renderedSelectionStartAtPosition(
      root: paragraph,
      globalPosition: paragraph.localToGlobal(secondBox.center),
      selectedSegment: 'word',
    );

    expect(start, 8);
  });

  testWidgets('edge.substring: רמז מיקום בוחר את המופע הנכון בטקסט חוזר', (
    tester,
  ) async {
    // "BB BB" — שני מופעים, כל אחד בשורת-תצוגה משלו. הרמז מצביע על המופע
    // השני (אינדקס 3), והלחיצה עליו נחשבת על הבחירה; על הראשון — מחוצה לה.
    final (:paragraph, aaaa: first, bbbb: second) = await pumpWrappedRichText(
      tester,
      text: 'BBBB BBBB',
    );

    // לחיצה על המופע השני (התחתון) — תואם לרמז 5 → על הבחירה.
    final onSecond = clickIsOnRenderedSelection(
      root: paragraph,
      globalPosition: second,
      selectedSegment: 'BBBB',
      edge: SelectionSegmentEdge.substring,
      segmentStartHint: 5,
    );
    expect(
      onSecond,
      isTrue,
      reason: 'הרמז מצביע על המופע השני — לחיצה עליו על הבחירה',
    );

    // לחיצה על המופע הראשון (העליון) — מחוץ למופע הנבחר (השני) → מבטל.
    final onFirst = clickIsOnRenderedSelection(
      root: paragraph,
      globalPosition: first,
      selectedSegment: 'BBBB',
      edge: SelectionSegmentEdge.substring,
      segmentStartHint: 5,
    );
    expect(
      onFirst,
      isFalse,
      reason: 'לחיצה על המופע הלא-נבחר (הראשון) צריכה להיחשב מחוץ לבחירה',
    );
  });

  // issue #8269: כל שטח שורת-התצוגה של הבחירה נחשב עליה, לא רק התיבות של
  // הטקסט המסומן — גם מילה לא-מסומנת לצדה והרווח הריק עד קצה הפסקה.
  testWidgets('לחיצה בשורת-התצוגה של הבחירה מחוץ לטקסט המסומן נחשבת עליה '
      '(issue #8269)', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: Text(
                'AAAA BBBB',
                textDirection: TextDirection.ltr,
                style: TextStyle(fontSize: 20),
              ),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    final topLeft = tester.getTopLeft(find.byType(RichText));
    final centerY = tester.getCenter(find.byType(RichText)).dy;
    // "BBBB" (x 100..180) ואחריו רווח ריק עד x 400.
    for (final dx in [140.0, 350.0]) {
      final position = Offset(topLeft.dx + dx, centerY);
      expect(
        clickIsOnRenderedSelection(
          root: paragraph,
          globalPosition: position,
          selectedSegment: 'AAAA',
          edge: SelectionSegmentEdge.substring,
        ),
        isTrue,
        reason: 'x=$dx בשורת הבחירה',
      );
    }
  });

  testWidgets('edge.substring: קטע שלא קיים בטקסט מחזיר null', (tester) async {
    final paragraph = await pumpRichText(tester);

    final result = clickIsOnRenderedSelection(
      root: paragraph,
      globalPosition: tester.getCenter(find.byType(RichText)),
      selectedSegment: 'ZZZZ',
      edge: SelectionSegmentEdge.substring,
    );

    expect(
      result,
      isNull,
      reason: 'כשהקטע לא נמצא בפסקה — לא ניתן להכריע, והמתקשר יחזור לסלחני',
    );
  });

  // ───────────────────────────────────────────────────────────────────────
  // clickIsOnSelectionWithinArea — וריאנט פאנל/כרטסיית מפרשים (SelectionArea
  // יחיד, ללא מעקב פר-שורה): מחשב את קטע הבחירה ישירות מתוך הטקסט הנבחר השטוח.
  // ───────────────────────────────────────────────────────────────────────

  testWidgets('within-area without a registrar keeps the original box hit', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: Text('AAAA BBBB', textDirection: TextDirection.ltr),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    final point = paragraph.localToGlobal(Offset(paragraph.size.width - 2, 5));
    expect(
      clickIsOnSelectionWithinArea(
        root: paragraph,
        globalPosition: point,
        selectedText: 'AAAA',
      ),
      isFalse,
    );
  });

  testWidgets('within-area: פסקה שכולה בתוך הבחירה — לחיצה במרכז על הבחירה', (
    tester,
  ) async {
    final paragraph = await pumpRichText(tester);

    // הטקסט הנבחר מכיל את כל הפסקה (פסקת ביניים בבחירה רב-פסקתית).
    final result = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: tester.getCenter(find.byType(RichText)),
      selectedText: 'xx AAAA BBBB yy',
    );

    expect(result, isTrue);
  });

  testWidgets('within-area: בחירת קטע בודד — על הקטע true, מחוצה לו false', (
    tester,
  ) async {
    final (:paragraph, :aaaa, :bbbb) = await pumpWrappedRichText(tester);

    final onSelection = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: aaaa,
      selectedText: 'AAAA',
    );
    expect(onSelection, isTrue, reason: 'לחיצה על "AAAA" המסומן');

    final offSelection = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: bbbb,
      selectedText: 'AAAA',
    );
    expect(offSelection, isFalse, reason: 'לחיצה על "BBBB" הלא-מסומן');
  });

  testWidgets('within-area: הבחירה מתחילה בפסקה (סיומת) — סיומת מסומנת', (
    tester,
  ) async {
    final (:paragraph, :aaaa, :bbbb) = await pumpWrappedRichText(tester);

    // הבחירה מתחילה ב-"BBBB" בפסקה זו וממשיכה לפסקה הבאה ("CCCC").
    final onSuffix = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: bbbb,
      selectedText: 'BBBB CCCC',
    );
    expect(onSuffix, isTrue, reason: 'הסיומת "BBBB" מסומנת');

    final offPrefix = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: aaaa,
      selectedText: 'BBBB CCCC',
    );
    expect(offPrefix, isFalse, reason: '"AAAA" שלפני תחילת הבחירה לא מסומן');
  });

  testWidgets('within-area: הבחירה מסתיימת בפסקה (תחילית) — תחילית מסומנת', (
    tester,
  ) async {
    final (:paragraph, :aaaa, :bbbb) = await pumpWrappedRichText(tester);

    // הבחירה מסתיימת ב-"AAAA" בפסקה זו (התחילה בפסקה קודמת — "ZZZZ").
    final onPrefix = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: aaaa,
      selectedText: 'ZZZZ AAAA',
    );
    expect(onPrefix, isTrue, reason: 'התחילית "AAAA" מסומנת');

    final offSuffix = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: bbbb,
      selectedText: 'ZZZZ AAAA',
    );
    expect(offSuffix, isFalse, reason: '"BBBB" שאחרי סוף הבחירה לא מסומן');
  });

  testWidgets('within-area: לחיצה מחוץ לכל פסקה מחזירה null', (tester) async {
    final paragraph = await pumpRichText(tester);

    final result = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: const Offset(5, 5),
      selectedText: 'AAAA BBBB',
    );

    expect(result, isNull);
  });

  testWidgets('within-area: טקסט נבחר ריק מחזיר false', (tester) async {
    final paragraph = await pumpRichText(tester);

    final result = clickIsOnSelectionWithinArea(
      root: paragraph,
      globalPosition: tester.getCenter(find.byType(RichText)),
      selectedText: '',
    );

    expect(result, isFalse);
  });

  // clickIsOnTextOccurrence — זיהוי לחיצה על טקסט מודגש ללא בחירה פעילה.

  testWidgets('occurrence: לחיצה על מופע של הטקסט מחזירה true', (tester) async {
    final paragraph = await pumpRichText(tester);
    final topLeft = tester.getTopLeft(find.byType(RichText));
    final size = tester.getSize(find.byType(RichText));
    final centerY = topLeft.dy + size.height / 2;

    final onText = clickIsOnTextOccurrence(
      root: paragraph,
      globalPosition: Offset(topLeft.dx + size.width * 0.1, centerY),
      text: 'AAAA',
    );
    expect(onText, isTrue);

    final offText = clickIsOnTextOccurrence(
      root: paragraph,
      globalPosition: Offset(topLeft.dx + size.width * 0.9, centerY),
      text: 'AAAA',
    );
    expect(offText, isFalse);
  });

  testWidgets('occurrence: הדגשה שחוצה שבירת שורה ורווחים כפולים נמצאת', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'AAAA\nBBBB  CCCC',
              textDirection: TextDirection.ltr,
              style: TextStyle(fontSize: 20),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    final topLeft = tester.getTopLeft(find.byType(RichText));
    final size = tester.getSize(find.byType(RichText));

    // השורה הראשונה מכילה את AAAA; ההדגשה היא "AAAA BBBB" אחרי כיווץ.
    final onFirstLine = clickIsOnTextOccurrence(
      root: paragraph,
      globalPosition: Offset(topLeft.dx + 5, topLeft.dy + size.height * 0.25),
      text: 'AAAA BBBB',
    );
    expect(onFirstLine, isTrue);

    final acrossSpaces = clickIsOnTextOccurrence(
      root: paragraph,
      globalPosition: Offset(
        topLeft.dx + size.width - 5,
        topLeft.dy + size.height * 0.75,
      ),
      text: 'BBBB CCCC',
    );
    expect(acrossSpaces, isTrue);
  });

  testWidgets('occurrence: טקסט שאינו בפסקה מחזיר null', (tester) async {
    final paragraph = await pumpRichText(tester);

    final result = clickIsOnTextOccurrence(
      root: paragraph,
      globalPosition: tester.getCenter(find.byType(RichText)),
      text: 'CCCC',
    );

    expect(result, isNull);
  });

  testWidgets('occurrence: מופע ידוע — לחיצה על מופע זהה אחר מחזירה false', (
    tester,
  ) async {
    // "AAAA BBBB AAAA": רק המופע הראשון (השמאלי) מודגש. לחיצה על המופע
    // הזהה הימני אסור שתיחשב לחיצה על ההדגשה.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'AAAA BBBB AAAA',
              textDirection: TextDirection.ltr,
              style: TextStyle(fontSize: 20),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    final topLeft = tester.getTopLeft(find.byType(RichText));
    final size = tester.getSize(find.byType(RichText));
    final centerY = topLeft.dy + size.height / 2;

    final onHighlighted = clickIsOnTextOccurrence(
      root: paragraph,
      globalPosition: Offset(topLeft.dx + size.width * 0.1, centerY),
      text: 'AAAA',
      occurrenceIndex: 0,
      occurrenceCount: 2,
    );
    expect(onHighlighted, isTrue);

    final onIdenticalUnhighlighted = clickIsOnTextOccurrence(
      root: paragraph,
      globalPosition: Offset(topLeft.dx + size.width * 0.9, centerY),
      text: 'AAAA',
      occurrenceIndex: 0,
      occurrenceCount: 2,
    );
    expect(onIdenticalUnhighlighted, isFalse);

    // מספר מופעים לא תואם — המיפוי דו-משמעי, חוזרים לבדיקת כל המופעים.
    final ambiguousFallback = clickIsOnTextOccurrence(
      root: paragraph,
      globalPosition: Offset(topLeft.dx + size.width * 0.9, centerY),
      text: 'AAAA',
      occurrenceIndex: 0,
      occurrenceCount: 3,
    );
    expect(ambiguousFallback, isTrue);
  });
}

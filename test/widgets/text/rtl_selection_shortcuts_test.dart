import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';
import 'package:otzaria/widgets/selection/item_selection_container.dart';
import 'package:otzaria/widgets/selection/paragraph_selection_container.dart';

/// בודק את [RtlSelectionShortcuts]: Shift+חץ פועל תמיד על קצה ה-focus (לעולם
/// לא משחית את ה-anchor/תחילת המחרוזת), ובכיוון הנכון — בשורה אחת (דרך
/// priming) וברב-שורתי (דרך היפוך). שקוף ב-LTR.
void main() {
  late GlobalKey<SelectableRegionState> regionKey;
  late String? sel;

  // איפוס המצב הגלובלי בין בדיקות (באפליקציה הוא מתאפס כשעוברים אזור בחירה).
  setUp(() {
    rtlSelectionPriming = false;
    trackRtlSelection('');
  });

  Future<void> pumpRegion(
    WidgetTester tester, {
    required String text,
    required double width,
  }) async {
    regionKey = GlobalKey<SelectableRegionState>();
    sel = null;
    final focusNode = FocusNode();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: SizedBox(
                width: width,
                child: RtlSelectionShortcuts(
                  child: SelectableRegion(
                    key: regionKey,
                    focusNode: focusNode,
                    selectionControls: emptyTextSelectionControls,
                    // מתעלמים משינויי priming זמניים — מתעדים רק בחירה אמיתית.
                    onSelectionChanged: (v) {
                      if (!rtlSelectionPriming) sel = v?.plainText;
                    },
                    child: Text(
                      text,
                      textDirection: TextDirection.rtl,
                      style: const TextStyle(fontSize: 24),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    focusNode.requestFocus();
    await tester.pump();
    regionKey.currentState!.selectAll();
    await tester.pump();
  }

  Future<void> shiftPress(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(k);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'שורה אחת: Shift+ימין מקצר מה-focus, Shift+שמאל מאריך (priming)',
    (tester) async {
      await pumpRegion(tester, text: 'אבגדהוז', width: 600);
      expect(sel, equals('אבגדהוז'));

      // Shift+ימין → מקצר מהקצה השמאלי (focus); ההתחלה (anchor) נשמרת.
      await shiftPress(tester, LogicalKeyboardKey.arrowRight);
      expect(
        sel,
        equals('אבגדהו'),
        reason: 'מקצר מה-focus, לא משחית מההתחלה — לא "$sel"',
      );

      // Shift+שמאל → מאריך בחזרה בקצה השמאלי (focus).
      await shiftPress(tester, LogicalKeyboardKey.arrowLeft);
      expect(sel, equals('אבגדהוז'), reason: 'Shift+שמאל מאריך ב-focus');
    },
  );

  testWidgets('שורה אחת מתעלמת מ-tracker גלובלי תקוע (אנטי-זיהום בין-אזורי)', (
    tester,
  ) async {
    // מדמים מצב גלובלי "תקוע" מאזור אחר: reversed=false.
    rtlSelectionPriming = false;
    trackRtlSelection('');
    trackRtlSelection('בג');
    trackRtlSelection('אבג'); // גדילה בהתחלה → reversed=false
    expect(rtlInferredReversed, isFalse);

    await pumpRegion(tester, text: 'אבגדה', width: 600);
    // לפי הגאומטריה המקומית (focus בצד שמאל), Shift+ימין מקצר מהסוף → "אבגד".
    // אילו היה משתמש ב-tracker הגלובלי התקוע, היה נועל את ה-anchor והתוצאה
    // הייתה שונה.
    await shiftPress(tester, LogicalKeyboardKey.arrowRight);
    expect(
      sel,
      equals('אבגד'),
      reason: 'שורה-אחת חייבת להשתמש בגאומטריה מקומית, לא ב-tracker הגלובלי',
    );
  });

  testWidgets('רב-שורתי: Shift+חץ אינו משחית את ההתחלה (anchor)', (
    tester,
  ) async {
    const text = 'אבגדה והוזח טיכלמ נסעפצ קרשת אבגדה והוזח טיכלמ נסעפצ קרשת';
    await pumpRegion(tester, text: text, width: 120);
    // ברב-שורתי ההיפוך פועל על ה-focus; הדרישה הקריטית: תחילת המחרוזת
    // (anchor) לעולם לא נחתכת (selectAll ממצה את שני הקצוות, ולכן בודקים רק
    // שאין השחתה מההתחלה).
    await shiftPress(tester, LogicalKeyboardKey.arrowLeft);
    expect(sel, isNotNull);
    expect(
      text.startsWith(sel!),
      isTrue,
      reason: 'תחילת הבחירה (anchor) חייבת להישמר — לא "$sel"',
    );
  });

  testWidgets('רב-שורתי מאפס כיוון גרירה מאזור קודם (אנטי-זיהום בין-אזורי)', (
    tester,
  ) async {
    // מצב גלובלי "תקוע" מאזור אחר: reversed=false.
    trackRtlSelection('');
    trackRtlSelection('בג');
    trackRtlSelection('אבג'); // גדל בהתחלה → reversed=false
    expect(rtlInferredReversed, isFalse);

    // אזור בחירה חדש (SelectableRegionState אחר). הבחירה הרב-שורתית הראשונה
    // בו אסור שתשתמש ב-reversed=false שנשאר מהאזור הקודם.
    const text = 'אבגדה והוזח טיכלמ נסעפצ קרשת אבגדה והוזח טיכלמ נסעפצ';
    await pumpRegion(tester, text: text, width: 120);
    await shiftPress(tester, LogicalKeyboardKey.arrowLeft);

    // ה-Action זיהה אזור חדש ואיפס את ה-tracker (ה-onSelectionChanged של
    // ה-harness אינו קורא ל-trackRtlSelection, ולכן הערך נשאר מאופס).
    expect(
      rtlInferredReversed,
      isNull,
      reason: 'מעבר אזור חייב לאפס כיוון גרירה ישן, לא לזהם בחירה רב-שורתית',
    );
  });

  testWidgets('אין יעד בחירה → לא בולע את המקש (משוחרר במעלה העץ)', (
    tester,
  ) async {
    var outerFired = false;
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.arrowLeft,
                  shift: true,
                ): () =>
                    outerFired = true,
              },
              child: RtlSelectionShortcuts(
                child: Focus(
                  focusNode: focusNode,
                  autofocus: true,
                  child: const SizedBox(width: 50, height: 50),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    focusNode.requestFocus();
    await tester.pump();

    await shiftPress(tester, LogicalKeyboardKey.arrowLeft);
    expect(
      outerFired,
      isTrue,
      reason: 'בלי EditableText/SelectableRegion אסור לבלוע את Shift+חץ',
    );
  });

  testWidgets('יעד LTR מקונן ב-wrapper RTL → לא מוחל היפוך RTL', (
    tester,
  ) async {
    var outerFired = false;
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.arrowLeft,
                  shift: true,
                ): () =>
                    outerFired = true,
              },
              child: RtlSelectionShortcuts(
                // אזור LTR מקונן בתוך wrapper RTL.
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: SelectableRegion(
                    focusNode: focusNode,
                    selectionControls: emptyTextSelectionControls,
                    child: const Text(
                      'hello world',
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    focusNode.requestFocus();
    await tester.pump();

    await shiftPress(tester, LogicalKeyboardKey.arrowLeft);
    // ההכרעה לפי כיווניות היעד (LTR) → לא מוחלת לוגיקת RTL, והמקש משוחרר.
    expect(outerFired, isTrue, reason: 'יעד LTR אינו אמור לקבל לוגיקת RTL');
  });

  group('Ctrl/Alt+חץ בלי Shift — הזזת סמן מילה', () {
    Future<TextEditingController> pumpField(
      WidgetTester tester, {
      required String text,
      required int cursorAt,
    }) async {
      final controller = TextEditingController(text: text);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Directionality(
              textDirection: TextDirection.rtl,
              // TextField גולמי בכוונה: RtlTextField בולע Ctrl+חץ בעצמו,
              // וכאן נבדק מסלול ה-fallback של RtlSelectionShortcuts ליעד קלט.
              child: RtlSelectionShortcuts(
                child: TextField(controller: controller, autofocus: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      controller.selection = TextSelection.collapsed(offset: cursorAt);
      await tester.pump();
      return controller;
    }

    Future<void> wordPress(WidgetTester tester, LogicalKeyboardKey k) async {
      final modifier = usesAltForWordNavigation()
          ? LogicalKeyboardKey.altLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(k);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
    }

    testWidgets('קיצור מילה+שמאל מזיז את הסמן קדימה ב-RTL', (
      tester,
    ) async {
      final controller = await pumpField(
        tester,
        text: 'אבג דהו זחט',
        cursorAt: 0,
      );
      await wordPress(tester, LogicalKeyboardKey.arrowLeft);
      expect(controller.selection.isCollapsed, isTrue);
      expect(
        controller.selection.baseOffset,
        3,
        reason: 'קיצור מילה+שמאל מתקדם מילה שלמה (סוף "אבג"), לא תו אחד',
      );
    });

    testWidgets('קיצור מילה+ימין מזיז את הסמן אחורה ב-RTL', (
      tester,
    ) async {
      const text = 'אבג דהו זחט';
      final controller = await pumpField(
        tester,
        text: text,
        cursorAt: text.length,
      );
      await wordPress(tester, LogicalKeyboardKey.arrowRight);
      expect(controller.selection.isCollapsed, isTrue);
      expect(
        controller.selection.baseOffset,
        8,
        reason: 'קיצור מילה+ימין חוזר מילה שלמה (תחילת "זחט"), לא תו אחד',
      );
    });

    testWidgets('SelectableRegion: קיצור מילה מקצר מה-focus ושומר anchor', (
      tester,
    ) async {
      const text = 'אבג דהו זחט';
      await pumpRegion(tester, text: text, width: 600);
      await wordPress(tester, LogicalKeyboardKey.arrowRight);
      expect(sel, isNotNull);
      expect(
        sel,
        isNot(equals(text)),
        reason: 'קיצור מילה אמור לקצר את הבחירה ברמת מילה',
      );
      expect(
        text.startsWith(sel!),
        isTrue,
        reason: 'הקיצור חייב להיות מקצה ה-focus (הסוף), לא מה-anchor',
      );
    });
  });

  test('בחירת מקש הקיצור למילה תואמת את מוסכמות הפלטפורמה', () {
    expect(usesAltForWordNavigation(TargetPlatform.macOS), isTrue);
    expect(usesAltForWordNavigation(TargetPlatform.iOS), isTrue);
    expect(usesAltForWordNavigation(TargetPlatform.windows), isFalse);
    expect(usesAltForWordNavigation(TargetPlatform.linux), isFalse);
    expect(usesAltForWordNavigation(TargetPlatform.android), isFalse);
    expect(usesAltForWordNavigation(TargetPlatform.fuchsia), isFalse);
  });

  group('trackRtlSelection — הסקת כיוון הגרירה', () {
    setUp(() {
      // איפוס המצב הגלובלי בין בדיקות.
      rtlSelectionPriming = false;
      trackRtlSelection('');
    });

    test('גדילה בסוף המחרוזת → reversed=true (focus בסוף)', () {
      trackRtlSelection('אב');
      trackRtlSelection('אבג');
      trackRtlSelection('אבגד');
      expect(rtlInferredReversed, isTrue);
    });

    test('גדילה בתחילת המחרוזת → reversed=false (focus בהתחלה)', () {
      trackRtlSelection('גד');
      trackRtlSelection('בגד');
      trackRtlSelection('אבגד');
      expect(rtlInferredReversed, isFalse);
    });

    test('התכווצות מהסוף → reversed=true', () {
      trackRtlSelection('אבגד');
      trackRtlSelection('אבג');
      expect(rtlInferredReversed, isTrue);
    });

    test('התכווצות מההתחלה → reversed=false', () {
      trackRtlSelection('אבגד');
      trackRtlSelection('בגד');
      expect(rtlInferredReversed, isFalse);
    });

    test('בזמן priming המעקב מתעלם (שינוי זמני)', () {
      trackRtlSelection('אבג'); // last="אבג"
      trackRtlSelection('אבגד'); // reversed=true
      rtlSelectionPriming = true;
      trackRtlSelection('בגד'); // אמור להתעלם
      rtlSelectionPriming = false;
      expect(rtlInferredReversed, isTrue, reason: 'priming לא משנה את ההסקה');
    });
  });

  group('Shift+למטה/למעלה אחרי בחירה בעכבר בשורה אחת (#6048)', () {
    const line1 = 'אבגדה והוזח טיכלמ';
    const line2 = 'נסעפצ קרשתא בגדהו';
    const line3 = 'שלישית שלישית';

    // שלוש שורות, כל אחת Text נפרד — כמו שורות הספר בתוך SelectionArea.
    Future<void> pumpLines(WidgetTester tester) async {
      regionKey = GlobalKey<SelectableRegionState>();
      sel = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Directionality(
              textDirection: TextDirection.rtl,
              child: Center(
                child: SizedBox(
                  width: 600,
                  child: RtlSelectionShortcuts(
                    child: SelectableRegion(
                      key: regionKey,
                      selectionControls: emptyTextSelectionControls,
                      onSelectionChanged: (v) {
                        if (!rtlSelectionPriming) sel = v?.plainText;
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final line in const [line1, line2, line3])
                            Text(line, style: const TextStyle(fontSize: 24)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// גרירת עכבר בתוך השורה הראשונה מ-[fromRight] אל [toRight] (מרחק מהקצה
    /// הימני של השורה).
    Future<void> mouseDragInFirstLine(
      WidgetTester tester, {
      required double fromRight,
      required double toRight,
    }) async {
      final rect = tester.getRect(find.text(line1));
      final y = rect.center.dy;
      final gesture = await tester.startGesture(
        Offset(rect.right - fromRight, y),
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(gesture.removePointer);
      await tester.pump();
      await gesture.moveTo(Offset(rect.right - toRight, y));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('גרירה מימין לשמאל ואז Shift+למטה מרחיבה, לא מאבדת', (
      tester,
    ) async {
      await pumpLines(tester);
      await mouseDragInFirstLine(tester, fromRight: 2, toRight: 90);
      final dragged = sel;
      expect(dragged, isNotNull);
      expect(dragged, isNotEmpty);
      expect(line1.startsWith(dragged!), isTrue);

      await shiftPress(tester, LogicalKeyboardKey.arrowDown);
      expect(sel, isNotNull);
      expect(
        sel!.startsWith(line1),
        isTrue,
        reason: 'הבחירה מהעכבר חייבת להישמר ולגדול לשורה הבאה — לא "$sel"',
      );
      expect(sel, contains(line2.substring(0, 2)));
      expect(sel, isNot(contains('שליש')));

      // Shift+למעלה מחזיר בדיוק לבחירה שנעשתה בעכבר.
      await shiftPress(tester, LogicalKeyboardKey.arrowUp);
      expect(sel, equals(dragged));
    });

    testWidgets(
      'Shift+End ו-Ctrl+Shift+End מרחיבים את הבחירה מהעכבר, לא מאבדים',
      (tester) async {
        await pumpLines(tester);
        await mouseDragInFirstLine(tester, fromRight: 2, toRight: 90);
        final dragged = sel;
        expect(dragged, isNotEmpty);

        await shiftPress(tester, LogicalKeyboardKey.end);
        expect(sel, equals(line1), reason: 'עד סוף השורה — לא "$sel"');

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await shiftPress(tester, LogicalKeyboardKey.end);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        expect(sel, isNotNull);
        expect(sel!.startsWith(line1), isTrue, reason: 'לא "$sel"');
        expect(sel, endsWith(line3));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('Shift+למעלה מבחירה של שורה אחת בשורה השנייה מרחיבה למעלה', (
      tester,
    ) async {
      await pumpLines(tester);
      final rect = tester.getRect(find.text(line2));
      final gesture = await tester.startGesture(
        Offset(rect.right - 2, rect.center.dy),
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(gesture.removePointer);
      await tester.pump();
      await gesture.moveTo(Offset(rect.right - 90, rect.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      final dragged = sel;
      expect(dragged, isNotEmpty);
      expect(line2.startsWith(dragged!), isTrue);

      await shiftPress(tester, LogicalKeyboardKey.arrowUp);
      expect(sel, isNotNull);
      expect(
        sel!.endsWith(dragged),
        isTrue,
        reason: 'הבחירה חייבת לגדול למעלה ולשמור את סופה — לא "$sel"',
      );
      expect(sel, contains(line1.substring(line1.length - 2)));
    });
  });

  group('כיוון הטקסט בשורה אחת בתוך אזור RTL', () {
    for (final selection in const [
      ('אנגלית', 'abcde fghij klmno', 0, 4),
      ('אנגלית בגרירה הפוכה', 'abcde fghij klmno', 4, 0),
      ('אנגלית בגבולות הפסקה', 'abcde fghij klmno', 0, 17),
      ('אנגלית בתוך עברית', 'אבגדה abcde fghij וזחטי', 6, 10),
      ('אנגלית בתוך עברית בגרירה הפוכה', 'אבגדה abcde fghij וזחטי', 10, 6),
      ('קצוות בכיוונים שונים', 'אבגדה abcde fghij וזחטי', 2, 10),
      ('קצוות בכיוונים שונים בגרירה הפוכה', 'אבגדה abcde fghij וזחטי', 10, 2),
      ('עברית סביב אנגלית', 'אבגדה abcde fghij וזחטי', 2, 20),
      ('עברית סביב אנגלית בגרירה הפוכה', 'אבגדה abcde fghij וזחטי', 20, 2),
      ('עברית', 'אבגדה והוזח טיכלמ', 0, 4),
      ('עברית בגרירה הפוכה', 'אבגדה והוזח טיכלמ', 4, 0),
    ]) {
      testWidgets(selection.$1, (tester) async {
        Future<({String before, String after})> extend({
          required bool corrected,
        }) async {
          String? selected;
          final region = SelectableRegion(
            selectionControls: emptyTextSelectionControls,
            onSelectionChanged: (value) {
              if (!rtlSelectionPriming) selected = value?.plainText;
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  selection.$2,
                  textDirection: selection.$2.startsWith('abcde')
                      ? TextDirection.ltr
                      : null,
                  style: const TextStyle(fontSize: 24),
                ),
                const Text(
                  'שורה שניה abcde fghij',
                  style: TextStyle(fontSize: 24),
                ),
              ],
            ),
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Center(
                    child: SizedBox(
                      width: 600,
                      child: corrected
                          ? RtlSelectionShortcuts(child: region)
                          : region,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(selection.$2),
              matching: find.byType(RichText),
            ),
          );
          Offset caret(int offset) {
            final atEnd = offset == selection.$2.length;
            final box = paragraph
                .getBoxesForSelection(
                  TextSelection(
                    baseOffset: atEnd ? offset - 1 : offset,
                    extentOffset: atEnd ? offset : offset + 1,
                  ),
                )
                .first;
            return paragraph.localToGlobal(
              Offset(
                (atEnd ? box.end : box.start) +
                    (atEnd ? -1 : 1) *
                        (box.direction == TextDirection.ltr ? 1 : -1),
                (box.top + box.bottom) / 2,
              ),
            );
          }

          final gesture = await tester.startGesture(
            caret(selection.$3),
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(gesture.removePointer);
          await tester.pump();
          await gesture.moveTo(caret(selection.$4));
          await tester.pump();
          await gesture.up();
          await tester.pumpAndSettle();
          final before = selected;
          expect(before, isNotEmpty);
          await shiftPress(tester, LogicalKeyboardKey.arrowDown);
          expect(selected, isNotNull);
          final result = (before: before!, after: selected!);
          await tester.pumpWidget(const SizedBox.shrink());
          return result;
        }

        if (selection.$1.startsWith('עברית')) {
          final result = await extend(corrected: true);
          expect(result.after, contains(result.before));
        } else {
          final baseline = await extend(corrected: false);
          final corrected = await extend(corrected: true);
          expect(corrected.before, baseline.before);
          expect(corrected.after, baseline.after);
        }
      });
    }
  });

  for (final reversed in [false, true]) {
    testWidgets('אותה שורה בין containers נשארת כפי שהייתה, הפוכה=$reversed', (
      tester,
    ) async {
      String? baselineBefore;
      String? baselineAfter;
      for (final corrected in [false, true]) {
        String? selected;
        final region = SelectableRegion(
          selectionControls: emptyTextSelectionControls,
          onSelectionChanged: (value) {
            if (!rtlSelectionPriming) selected = value?.plainText;
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ItemSelectionContainer(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    ParagraphSelectionContainer(
                      child: Text('אבגדה', style: TextStyle(fontSize: 24)),
                    ),
                    ParagraphSelectionContainer(
                      child: Text('וזחטי', style: TextStyle(fontSize: 24)),
                    ),
                  ],
                ),
              ),
              const Text('קלמנס עפרשת', style: TextStyle(fontSize: 24)),
            ],
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Directionality(
                textDirection: TextDirection.rtl,
                child: Center(
                  child: corrected
                      ? RtlSelectionShortcuts(child: region)
                      : region,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final first = tester.getRect(find.text('אבגדה'));
        final last = tester.getRect(find.text('וזחטי'));
        final from = Offset(first.right - 24, first.center.dy);
        final to = Offset(last.left + 24, last.center.dy);
        final gesture = await tester.startGesture(
          reversed ? to : from,
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(gesture.removePointer);
        await tester.pump();
        await gesture.moveTo(reversed ? from : to);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        final before = selected;
        expect(before, isNotEmpty);
        await shiftPress(tester, LogicalKeyboardKey.arrowDown);
        if (corrected) {
          expect(before, baselineBefore);
          expect(selected, baselineAfter);
        } else {
          baselineBefore = before;
          baselineAfter = selected;
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  }

  // קצה בחירה שנגלל אל מחוץ לתצוגה: Flutter מחזיר לו SelectionPoint ריק, ו-
  // selectionEndpoints משכפל את הקצה השני. גובה הקצה הריק זורק Null check.
  group('קצה בחירה מחוץ לתצוגה', () {
    Future<void> pumpScrolledSelection(WidgetTester tester) async {
      regionKey = GlobalKey<SelectableRegionState>();
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: SizedBox(
                width: 400,
                height: 300,
                child: RtlSelectionShortcuts(
                  child: SelectableRegion(
                    key: regionKey,
                    focusNode: focusNode,
                    selectionControls: emptyTextSelectionControls,
                    child: ListView(
                      controller: scroll,
                      children: [
                        for (var i = 0; i < 40; i++)
                          Text(
                            'שורה מספר $i בספר',
                            style: const TextStyle(fontSize: 24),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      focusNode.requestFocus();
      await tester.pump();
      regionKey.currentState!.selectAll();
      await tester.pump();
      scroll.jumpTo(400);
      await tester.pump();
      final points = regionKey.currentState!.selectionEndpoints;
      expect(points.first.point, points.last.point);
    }

    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
    ]) {
      testWidgets('Shift+${key.keyLabel} לא זורק', (tester) async {
        await pumpScrolledSelection(tester);
        final before = regionKey.currentState!.selectionEndpoints.first.point;
        await shiftPress(tester, key);
        expect(tester.takeException(), isNull);
        // אין לאן להרחיב: הבחירה נשארת כפי שהייתה.
        expect(regionKey.currentState!.selectionEndpoints.first.point, before);
      });
    }
  });

  testWidgets('LTR: ה-widget שקוף ואינו מוסיף Shortcuts', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: RtlSelectionShortcuts(child: SizedBox(width: 10, height: 10)),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(RtlSelectionShortcuts),
        matching: find.byType(Shortcuts),
      ),
      findsNothing,
    );
  });
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

/// לחיצה בסוף שורה בשדה רב-שורתי RTL צריכה להשאיר את הסמן באותה שורה
/// (otzaria issue #5747), גם עם עוקף ה-\r של #1716.
void main() {
  Widget host(Widget child, {String? fontFamily}) => MaterialApp(
    theme: ThemeData(fontFamily: fontFamily),
    home: Scaffold(
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: SizedBox(width: 400, child: child),
      ),
    ),
  );

  RenderEditable renderEditable(WidgetTester tester) =>
      tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;

  TextEditingController rawController(WidgetTester tester) =>
      tester.widget<EditableText>(find.byType(EditableText)).controller;

  /// לחיצת עכבר [distance] פיקסלים משמאל לקצה החזותי של [0, lineEnd)
  /// (שורה ראשונה).
  Future<double> clickLeftOfFirstLine(
    WidgetTester tester,
    int lineEnd, {
    double distance = 20,
  }) async {
    final editable = renderEditable(tester);
    final boxes = editable.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: lineEnd),
    );
    final left = boxes.map((box) => box.left).reduce((a, b) => a < b ? a : b);
    final lineY = (boxes.first.top + boxes.first.bottom) / 2;
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.down(
      editable.localToGlobal(
        Offset((left - distance).clamp(1, double.infinity), lineY),
      ),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));
    return lineY;
  }

  double caretY(WidgetTester tester) => renderEditable(
    tester,
  ).getLocalRectForCaret(rawController(tester).selection.extent).center.dy;

  /// הקלדת תו במיקום הסמן, כפי שהמקלדת של המערכת שולחת אותו.
  Future<void> typeAtCaret(WidgetTester tester, String char) async {
    final raw = rawController(tester).value;
    final offset = raw.selection.start;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: raw.text.replaceRange(offset, raw.selection.end, char),
        selection: TextSelection.collapsed(offset: offset + char.length),
      ),
    );
    await tester.pump();
  }

  group('לחיצה בסוף שורה משאירה את הסמן בשורה (issue #5747)', () {
    testWidgets('שבירת שורה קשה: הסמן נשאר בסוף השורה הראשונה', (tester) async {
      final controller = TextEditingController(text: 'שורה ראשונה\nשורה שניה');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        host(RtlTextField(controller: controller, maxLines: null)),
      );

      final lineY = await clickLeftOfFirstLine(tester, 11);

      expect(controller.selection, const TextSelection.collapsed(offset: 11));
      expect(caretY(tester), moreOrLessEquals(lineY, epsilon: 6));
    });

    testWidgets('הקלדה אחרי הלחיצה ממשיכה את השורה ולא יוצרת שורה חדשה', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'שורה ראשונה\nשורה שניה');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        host(RtlTextField(controller: controller, maxLines: null)),
      );

      await clickLeftOfFirstLine(tester, 11);
      await typeAtCaret(tester, 'X');

      expect(controller.text, 'שורה ראשונהX\nשורה שניה');
      expect(controller.selection, const TextSelection.collapsed(offset: 12));
    });

    testWidgets('שורה מעורבת שמסתיימת באנגלית: הסמן נשאר בשורה', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'שורה abc\nשורה שניה');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        host(RtlTextField(controller: controller, maxLines: null)),
      );

      final lineY = await clickLeftOfFirstLine(tester, 8);
      await typeAtCaret(tester, 'X');

      expect(caretY(tester), moreOrLessEquals(lineY, epsilon: 6));
      expect(controller.text.split('\n'), hasLength(2));
      expect(controller.text, isNot(contains('\r')));
    });

    testWidgets('גלישה רכה: הסמן מצויר בשורה החזותית הראשונה', (tester) async {
      const text = 'אבגדה וזחטי כלמנס עפצקר שתאבג דהוזח טיכלמ';
      final controller = TextEditingController(text: text);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        host(RtlTextField(controller: controller, maxLines: null)),
      );
      final editable = renderEditable(tester);
      final firstY = editable
          .getLocalRectForCaret(const TextPosition(offset: 0))
          .center
          .dy;
      var wrap = 1;
      while (editable
              .getLocalRectForCaret(TextPosition(offset: wrap))
              .center
              .dy <
          firstY + 2) {
        wrap++;
      }

      final lineY = await clickLeftOfFirstLine(tester, wrap);

      expect(controller.selection.baseOffset, wrap);
      expect(caretY(tester), moreOrLessEquals(lineY, epsilon: 6));
    });
  });

  // גופן עברי אמיתי (גופן הממשק של התוכנה): עם גופן הבדיקות של Flutter הלחיצה
  // נוחתת לפני השבר, ועם גופן אמיתי המנוע מחזיר את המיקום שאחרי השבר עם
  // affinity upstream — ושם הסמן מצויר ומקליד בתחילת השורה הבאה (issue #7734).
  group('לחיצה בסוף שורה עם גופן עברי אמיתי (issue #7734)', () {
    setUpAll(() async {
      await (FontLoader(
        'Rubik',
      )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
    });

    for (final distance in [20.0, 60.0, 150.0]) {
      testWidgets('לחיצה $distance פיקסלים אחרי סוף השורה: הסמן בסוף השורה', (
        tester,
      ) async {
        final controller = TextEditingController(
          text: 'שורה ראשונה\nשורה שניה',
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          host(
            RtlTextField(controller: controller, minLines: 3, maxLines: null),
            fontFamily: 'Rubik',
          ),
        );

        final lineY = await clickLeftOfFirstLine(
          tester,
          11,
          distance: distance,
        );

        expect(controller.selection.baseOffset, 11);
        expect(controller.selection.isCollapsed, isTrue);
        expect(caretY(tester), moreOrLessEquals(lineY, epsilon: 6));
      });
    }

    testWidgets('הקלדה אחרי לחיצה רחוקה ממשיכה את השורה הראשונה', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'שורה ראשונה\nשורה שניה');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        host(
          RtlTextField(controller: controller, minLines: 3, maxLines: null),
          fontFamily: 'Rubik',
        ),
      );

      await clickLeftOfFirstLine(tester, 11, distance: 60);
      await typeAtCaret(tester, 'X');

      expect(controller.text, 'שורה ראשונהX\nשורה שניה');
      expect(controller.selection, const TextSelection.collapsed(offset: 12));
    });

    testWidgets('שורה ריקה באמצע: לחיצה בה משאירה את הסמן בשורה הריקה', (
      tester,
    ) async {
      final controller = TextEditingController(
        text: 'שורה ראשונה\n\nשורה שלישית',
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        host(
          RtlTextField(controller: controller, minLines: 3, maxLines: null),
          fontFamily: 'Rubik',
        ),
      );
      final editable = renderEditable(tester);
      final first = editable.getLocalRectForCaret(
        const TextPosition(offset: 0),
      );
      final third = editable.getLocalRectForCaret(
        TextPosition(offset: rawController(tester).text.length),
      );
      final emptyLineY = (first.center.dy + third.center.dy) / 2;
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.down(editable.localToGlobal(Offset(100, emptyLineY)));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 500));

      expect(controller.selection, const TextSelection.collapsed(offset: 12));
      expect(caretY(tester), moreOrLessEquals(emptyLineY, epsilon: 6));
    });

    testWidgets('חץ למעלה משורה ארוכה לשורה קצרה מגיע לסוף השורה הקצרה', (
      tester,
    ) async {
      final controller = TextEditingController(
        text: 'שורה ראשונה\nשורה שניה ארוכה יותר הרבה',
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        host(
          RtlTextField(controller: controller, maxLines: null, autofocus: true),
          fontFamily: 'Rubik',
        ),
      );
      await tester.pump();
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length - 3,
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();

      expect(controller.selection, const TextSelection.collapsed(offset: 11));
    });

    for (final text in ['שורה ראשונה\n\nשורה שלישית', 'שורה ראשונה\n']) {
      testWidgets('End בשורה ריקה משאיר את הסמן בה (${text.length})', (
        tester,
      ) async {
        final controller = TextEditingController(text: text);
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          host(
            RtlTextField(
              controller: controller,
              maxLines: null,
              autofocus: true,
            ),
            fontFamily: 'Rubik',
          ),
        );
        await tester.pump();
        controller.selection = const TextSelection.collapsed(offset: 12);
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pump();
        await typeAtCaret(tester, 'X');

        expect(controller.text, text.replaceRange(12, 12, 'X'));
      });
    }

    testWidgets('לחיצה בתחילת השורה השנייה עדיין שמה את הסמן שם', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'שורה ראשונה\nשורה שניה');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        host(
          RtlTextField(controller: controller, minLines: 3, maxLines: null),
          fontFamily: 'Rubik',
        ),
      );
      final editable = renderEditable(tester);
      final boxes = editable.getBoxesForSelection(
        TextSelection(
          baseOffset: 13,
          extentOffset: rawController(tester).text.length,
        ),
      );
      final right = boxes
          .map((box) => box.right)
          .reduce((a, b) => a > b ? a : b);
      final lineY = (boxes.first.top + boxes.first.bottom) / 2;
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.down(editable.localToGlobal(Offset(right - 1, lineY)));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 500));

      expect(controller.selection.baseOffset, 12);
      expect(caretY(tester), moreOrLessEquals(lineY, epsilon: 6));
    });
  });
}

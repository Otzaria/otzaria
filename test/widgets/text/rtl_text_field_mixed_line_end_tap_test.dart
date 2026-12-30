import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

/// לחיצה מעבר לסוף החזותי של שורה עברית שמסתיימת במילה באנגלית צריכה להציב
/// את הסמן בסוף השורה, ולא לפני המילה האנגלית (otzaria issue #7733).
/// המנוע מחזיר בקצה החזותי של השורה את תחילת קטע ה-LTR האחרון
/// (flutter/flutter#196327). הבדיקות בגופן אמיתי: גופן הבדיקות מסתיר הבדלים.
void main() {
  setUpAll(() async {
    await (FontLoader(
      'Rubik',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });

  Widget host(Widget child) => MaterialApp(
    theme: ThemeData(fontFamily: 'Rubik'),
    home: Scaffold(
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: SizedBox(width: 400, child: child),
      ),
    ),
  );

  RenderEditable renderEditable(WidgetTester tester) =>
      tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;

  /// נקודה [distance] פיקסלים משמאל לשורה [start, end), או מימין כשהמרחק
  /// שלילי. [atX] מאפשר לכוון לנקודה בתוך השורה.
  Offset linePoint(
    WidgetTester tester,
    int start,
    int end, {
    double distance = 0,
    double? atX,
  }) {
    final editable = renderEditable(tester);
    final boxes = editable.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: end),
    );
    final left = boxes.map((b) => b.left).reduce((a, b) => a < b ? a : b);
    final right = boxes.map((b) => b.right).reduce((a, b) => a > b ? a : b);
    final y = (boxes.first.top + boxes.first.bottom) / 2;
    final x =
        atX ??
        (distance > 0 ? left - distance : right - distance).clamp(1.0, 399.0);
    return editable.localToGlobal(Offset(x, y));
  }

  Future<void> click(
    WidgetTester tester,
    int start,
    int end, {
    double distance = 0,
    double? atX,
  }) async {
    final point = linePoint(tester, start, end, distance: distance, atX: atX);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.down(point);
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// הקלדת תו במיקום הסמן, כפי שהמקלדת של המערכת שולחת אותו.
  Future<void> typeAtCaret(WidgetTester tester, String char) async {
    final raw = tester
        .widget<EditableText>(find.byType(EditableText))
        .controller
        .value;
    final offset = raw.selection.start;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: raw.text.replaceRange(offset, raw.selection.end, char),
        selection: TextSelection.collapsed(offset: offset + char.length),
      ),
    );
    await tester.pump();
  }

  Future<TextEditingController> pumpField(
    WidgetTester tester,
    String text, {
    int? maxLines = 1,
  }) async {
    final controller = TextEditingController(text: text);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      host(RtlTextField(controller: controller, maxLines: maxLines)),
    );
    return controller;
  }

  group('לחיצה מעבר לקצה שורה עם מילה באנגלית (issue #7733)', () {
    for (final distance in [3.0, 20.0, 150.0]) {
      testWidgets('שורה יחידה שמסתיימת באנגלית, $distance פיקסלים משמאל', (
        tester,
      ) async {
        final controller = await pumpField(tester, 'שלום world');

        await click(tester, 0, 10, distance: distance);

        expect(controller.selection.baseOffset, 10);
        expect(controller.selection.isCollapsed, isTrue);
      });
    }

    testWidgets(
      'שורה יחידה שמסתיימת באנגלית, בפלטפורמות שולחן העבודה',
      (tester) async {
        final controller = await pumpField(tester, 'שלום world');

        await click(tester, 0, 10, distance: 60);

        expect(controller.selection.baseOffset, 10);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      }),
    );

    testWidgets('גם במגע', (tester) async {
      final controller = await pumpField(tester, 'שלום world');
      final editable = renderEditable(tester);
      final boxes = editable.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 10),
      );
      final y = (boxes.first.top + boxes.first.bottom) / 2;
      final left = boxes.map((b) => b.left).reduce((a, b) => a < b ? a : b);

      await tester.tapAt(editable.localToGlobal(Offset(left - 60, y)));
      await tester.pump(const Duration(milliseconds: 500));

      expect(controller.selection.baseOffset, 10);
    });

    testWidgets('הקלדה אחרי הלחיצה ממשיכה אחרי המילה האנגלית', (tester) async {
      final controller = await pumpField(tester, 'שלום world');

      await click(tester, 0, 10, distance: 60);
      await typeAtCaret(tester, 'א');

      expect(controller.text, 'שלום worldא');
    });

    testWidgets('השורה האחרונה בשדה רב-שורתי', (tester) async {
      final controller = await pumpField(
        tester,
        'שורה ראשונה\nשלום world',
        maxLines: null,
      );

      await click(tester, 12, 22, distance: 60);

      expect(controller.selection.baseOffset, 22);
    });

    testWidgets('לחיצה לפני Enter מאפשרת להמשיך להקליד בשורה (issue #7734)', (
      tester,
    ) async {
      final controller = await pumpField(
        tester,
        'שורה ראשונה\nשורה שניה',
        maxLines: null,
      );

      await click(tester, 0, 11, distance: 60);

      expect(controller.selection, const TextSelection.collapsed(offset: 11));
      await typeAtCaret(tester, 'X');
      expect(controller.text, 'שורה ראשונהX\nשורה שניה');
    });

    testWidgets('מימין לשורה שמתחילה באנגלית: הסמן בתחילת השורה', (
      tester,
    ) async {
      final controller = await pumpField(tester, 'world שלום');

      await click(tester, 0, 10, distance: -60);

      expect(controller.selection.baseOffset, 0);
    });

    testWidgets('שורה שמסתיימת בעברית לא משתנה', (tester) async {
      final controller = await pumpField(tester, 'שלום world שלום');

      await click(tester, 0, 15, distance: 60);

      expect(controller.selection.baseOffset, 15);
    });

    testWidgets('שורה כולה באנגלית לא משתנה', (tester) async {
      final controller = await pumpField(tester, 'hello world');

      await click(tester, 0, 11, distance: 60);

      expect(controller.selection.baseOffset, 0);
    });

    testWidgets('פיסוק בשורה אנגלית שומר את מיקום הלחיצה של Flutter', (
      tester,
    ) async {
      final controller = await pumpField(tester, 'hello world:');

      await click(tester, 0, 12, distance: -60);

      expect(controller.selection.baseOffset, 11);
    });

    testWidgets(
      'גרירת עכבר של חמישה פיקסלים בשוליים אינה מזיזה את הסמן לסוף השורה',
      (tester) async {
        final controller = await pumpField(tester, 'שלום world');
        final gesture = await tester.startGesture(
          linePoint(tester, 0, 10, distance: 60),
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(gesture.removePointer);
        await tester.pump();
        await gesture.moveBy(const Offset(5, 0));
        await gesture.up();
        await tester.pump();

        expect(controller.selection.baseOffset, 5);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );

    testWidgets('Shift ולחיצה בנקודת העוגן משאירים את הבחירה מכווצת בעוגן', (
      tester,
    ) async {
      final controller = await pumpField(tester, 'שלום world');
      await tester.showKeyboard(find.byType(EditableText));
      controller.selection = const TextSelection.collapsed(offset: 5);
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await click(tester, 0, 10, distance: 60);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

      expect(controller.selection.isCollapsed, isTrue);
      expect(controller.selection.baseOffset, 5);
    }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

    testWidgets('בחירה חיצונית בתחילת שורה שומרת את המיקום והאפיניות', (
      tester,
    ) async {
      final controller = await pumpField(tester, 'אבג\nדהו', maxLines: null);
      const selection = TextSelection.collapsed(
        offset: 4,
        affinity: TextAffinity.upstream,
      );

      controller.selection = selection;
      await tester.pump();

      expect(controller.selection, selection);
    });

    testWidgets('הרכבת IME בתחילת שורה שומרת את הטווח ואת הסמן', (
      tester,
    ) async {
      final controller = await pumpField(tester, 'אבג\nדהו', maxLines: null);
      await tester.showKeyboard(find.byType(EditableText));
      const value = TextEditingValue(
        text: 'אבג\nדהוז',
        selection: TextSelection.collapsed(
          offset: 4,
          affinity: TextAffinity.upstream,
        ),
        composing: TextRange(start: 4, end: 8),
      );

      tester.testTextInput.updateEditingValue(value);
      await tester.pump();

      expect(controller.value, value);
    });

    testWidgets('לחיצה בתוך המילה האנגלית נשארת במקום שנלחץ', (tester) async {
      final controller = await pumpField(tester, 'שלום world');
      final editable = renderEditable(tester);
      final world = editable.getBoxesForSelection(
        const TextSelection(baseOffset: 5, extentOffset: 10),
      );
      final middle = (world.first.left + world.first.right) / 2;

      await click(tester, 0, 10, atX: middle);

      expect(controller.selection.baseOffset, inExclusiveRange(5, 10));
    });
  });
}

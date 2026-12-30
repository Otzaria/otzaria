import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';

/// גוף הערה אישית מוצג ב-Quill, שמנהל את הבחירה בעצמו; גרירת הטקסט הנבחר
/// החוצה חסרה בו, בניגוד לקורא ולמפרשים (issue #7659).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // גרירה החוצה קיימת במחשב בלבד (supportsSelectedTextDrag).
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  Widget app(Widget child) => MaterialApp(
    home: Scaffold(
      body: Directionality(textDirection: TextDirection.rtl, child: child),
    ),
  );

  SelectedTextDragRegion regionIn(WidgetTester tester, Finder area) {
    final finder = find.descendant(
      of: area,
      matching: find.byType(SelectedTextDragRegion),
    );
    expect(
      finder,
      findsOneWidget,
      reason: 'טקסט שנבחר בחלון צריך להיגרר החוצה כמו בקורא',
    );
    return tester.widget<SelectedTextDragRegion>(finder);
  }

  testWidgets('טקסט נבחר בגוף הערה אישית (Quill) נגרר החוצה', (tester) async {
    final note = PersonalNote(
      id: 'n1',
      bookId: 'ספר',
      lineNumber: 1,
      lastKnownLineNumber: 1,
      status: PersonalNoteStatus.located,
      content: jsonEncode([
        {'insert': 'אבג דהו זחט\n'},
      ]),
      contentPlain: 'אבג דהו זחט',
      contentFormat: PersonalNoteContentFormat.quillDelta,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(app(PersonalNoteContentView(note: note)));
    await tester.pumpAndSettle();

    final region = regionIn(tester, find.byType(PersonalNoteContentView));
    final capture = region.captureAtPointerDown;
    expect(capture, isNotNull, reason: 'Quill מנהל את הבחירה בעצמו');
    final controller = tester
        .widget<quill.QuillEditor>(find.byType(quill.QuillEditor))
        .controller;
    final editor = tester
        .state<quill.QuillEditorState>(find.byType(quill.QuillEditor))
        .editableTextKey
        .currentState!
        .renderEditor;
    final line = editor.firstChild!;
    PointerDownEvent downAt(Offset position) => PointerDownEvent(
      position: position,
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    final firstWord = line
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 3),
        )
        .single;
    final middle = line.localToGlobal(firstWord.toRect().center);
    final margin = editor.localToGlobal(editor.size.center(Offset.zero));

    // בלי בחירה אין מה לגרור.
    expect(capture!(downAt(middle)), isNull);

    controller.updateSelection(
      const TextSelection(baseOffset: 0, extentOffset: 11),
      quill.ChangeSource.local,
    );
    await tester.pump();
    final content = await capture(downAt(middle))!();
    expect(content, isNotNull);
    expect(content!.plainText, 'אבג דהו זחט');
    expect(content.htmlText, 'אבג דהו זחט');

    expect(capture(downAt(margin)), isNull, reason: 'השוליים אינם מסומנים');

    controller.updateSelection(
      const TextSelection(baseOffset: 3, extentOffset: 0),
      quill.ChangeSource.local,
    );
    await tester.pump();
    expect((await capture(downAt(middle))!())!.plainText, 'אבג');
    final secondWord = line
        .getBoxesForSelection(
          const TextSelection(baseOffset: 4, extentOffset: 7),
        )
        .single;
    expect(
      capture(downAt(line.localToGlobal(secondWord.toRect().center))),
      isNull,
    );

    // לחיצה מחוץ לגוף ההערה אינה מתחילה גרירה.
    expect(capture(downAt(editor.localToGlobal(const Offset(0, -20)))), isNull);
  }, variant: windows);
}

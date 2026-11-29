import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';

void main() {
  testWidgets('קיצורי עיצוב אינם משנים הערה במצב תצוגה', (tester) async {
    final note = PersonalNote(
      id: 'read-only-note',
      bookId: 'Test',
      lineNumber: 1,
      displayTitle: 'כותרת',
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      content: jsonEncode([
        {'insert': 'טקסט ההערה\n'},
      ]),
      contentPlain: 'טקסט ההערה',
      contentFormat: PersonalNoteContentFormat.quillDelta,
      createdAt: DateTime(2025),
      updatedAt: DateTime(2025),
    );

    Widget noteView() => MaterialApp(
      home: Scaffold(body: PersonalNoteContentView(note: note)),
    );

    await tester.pumpWidget(noteView());
    final editor = tester.widget<quill.QuillEditor>(
      find.byType(quill.QuillEditor),
    );
    expect(editor.controller.readOnly, isTrue);
    editor.focusNode.requestFocus();
    editor.controller.updateSelection(
      const TextSelection(baseOffset: 0, extentOffset: 4),
      quill.ChangeSource.local,
    );
    await tester.pump();
    final initialDelta = editor.controller.document.toDelta();

    for (final (key, shift) in [
      (LogicalKeyboardKey.keyB, true),
      (LogicalKeyboardKey.keyB, false),
      (LogicalKeyboardKey.keyL, true),
      (LogicalKeyboardKey.keyC, true),
      (LogicalKeyboardKey.keyM, false),
      (LogicalKeyboardKey.digit1, false),
      (LogicalKeyboardKey.keyK, false),
    ]) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(editor.controller.document.toDelta(), initialDelta);
      expect(find.byType(Dialog), findsNothing);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(noteView());
    final reopened = tester.widget<quill.QuillEditor>(
      find.byType(quill.QuillEditor),
    );
    expect(reopened.controller.document.toDelta(), initialDelta);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

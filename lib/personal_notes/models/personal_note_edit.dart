import 'dart:async';

import 'package:otzaria/personal_notes/models/personal_note.dart';

class PersonalNoteEditorResult {
  final String content;
  final String contentPlain;
  final PersonalNoteContentFormat contentFormat;
  final List<String> tags;

  const PersonalNoteEditorResult({
    required this.content,
    required this.contentPlain,
    required this.contentFormat,
    this.tags = const [],
  });
}

/// ההשלמה מציינת שהכתיבה הצליחה; כשל משאיר את העורך פתוח עם הטיוטה.
typedef PersonalNoteSaveCallback = FutureOr<void> Function(
  PersonalNoteEditorResult result,
);

/// המשתמש ויתר על השמירה: זה אינו כשל, והעורך נשאר פתוח עם מה שנכתב.
class NoteSaveCancelled implements Exception {
  const NoteSaveCancelled();
}

/// בקשת מעבר חד-פעמית. רק העורך שנבנה לבקשה הזו יכול לאשר אותה.
class PersonalNoteEditTransfer {
  final PersonalNoteEditorResult edit;
  final int? categoryId;
  final PersonalNoteSaveCallback onSave;
  final _receipt = Completer<bool>();

  PersonalNoteEditTransfer(this.edit, this.categoryId, this.onSave);

  bool get isPending => !_receipt.isCompleted;
  Future<bool> get receipt => _receipt.future;

  void complete(bool accepted) {
    if (isPending) _receipt.complete(accepted);
  }
}

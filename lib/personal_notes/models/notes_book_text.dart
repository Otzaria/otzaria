import 'package:otzaria/personal_notes/models/personal_note.dart';

/// טקסט הספר שההערות מעוגנות אליו, או הסיבה שאין טקסט. [content] ריק בלי
/// [missing] — ספר בלי טקסט (PDF), שבו מספר השורה הוא מספר עמוד.
class NotesBookText {
  const NotesBookText(this.content, {this.source = '', this.isCurrent})
    : missing = null;

  /// הספר לא נקרא: אין ראיה למיקום של אף הערה, ואין מה לשמור עליהן.
  const NotesBookText.missing(NoteWithheld this.missing)
    : content = '',
      source = '',
      isCurrent = null;

  final String content;

  /// הספר עצמו, כשכמה ספרים יכולים לחלוק את מפתח ההערות; ריק כשהמפתח ייחודי.
  final String source;
  final NoteWithheld? missing;

  /// האם זה עדיין הטקסט של הספר. מה שחושב מול טקסט שהוחלף אינו נכתב.
  final Future<bool> Function()? isCurrent;
}

import 'dart:io';

import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

/// מחיל פרופיל תצוגה (ערוץ ייצוא) על שורת ספר, ומנקה HTML לפי [stripHtml].
/// תג שבירה בקצה השורה (כותרת) הופך לרווח שאינו מפריד דבר, ולכן נחתך.
String applyTextBookExportProfile(
  String input, {
  required TextDisplayProfile profile,
  required bool stripHtml,
}) {
  final text = applyTextDisplayProfile(input, profile);
  return stripHtml ? stripHtmlIfNeeded(text).trim() : text;
}

/// בקשת ייצוא של ספר שלם. עוברת ל-isolate, ולכן מופעי השמות והערות השוליים
/// מגיעים כנתונים ([divineNames], [bookNotes]) ולא נשלפים מהמסד שם.
class TextBookExportRequest {
  final String rawContent;
  final TextDisplayProfile profile;
  final DivineNameSpans divineNames;
  final BookNotes bookNotes;

  TextBookExportRequest({
    required this.rawContent,
    required this.profile,
    DivineNameSpans? divineNames,
    BookNotes? bookNotes,
  }) : divineNames = divineNames ?? DivineNameSpans.empty,
       bookNotes = bookNotes ?? BookNotes.empty;
}

/// שורות הספר לייצוא: מופעי השמות לפי `lineIndex` על השורה הגולמית, הערות
/// המסד בחזרה בשורה, ואחריהם פרופיל הייצוא (כולל ה-regex של שם הוי"ה).
List<String> textBookExportLines(
  TextBookExportRequest request, {
  required bool stripHtml,
}) {
  final profile = request.profile;
  final lines = request.rawContent.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final stored = applyStoredLineData(
      lines[i],
      i,
      names: request.divineNames,
      notes: request.bookNotes,
      substituteOtherNames: profile.substituteDivineNames,
      holyNameStyle: profile.replaceHolyNames ? profile.holyNameStyle : null,
    );
    lines[i] = applyTextBookExportProfile(
      stored,
      profile: profile,
      stripHtml: stripHtml,
    );
  }
  return lines;
}

/// ייצוא ספר שלם לטקסט. כל הערה יוצאת אחרי השורה שלה עם סימן המקור.
String createTextBookTextExport(TextBookExportRequest request) {
  if (request.rawContent.isEmpty && request.bookNotes.isEmpty) return '';
  final text = StringBuffer();
  final lines = textBookExportLines(request, stripHtml: false);
  for (final (index, html) in lines.indexed) {
    if (index != 0) text.writeln();
    final notes = bookNotesForExport(html);
    text.write(stripHtmlIfNeeded(stripBookNotesForExport(html, notes)).trim());
    for (final note in notes) {
      text
        ..writeln()
        ..write(bookNotePlainText(html, note));
    }
  }
  return withoutDivineNameJoiners(text.toString());
}

/// מנקה שם ספר כך שיהיה תקין כשם קובץ במערכות הקבצים הנתמכות.
String sanitizeTextBookExportFileName(String value) {
  final sanitized = value.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
  return sanitized.isEmpty ? 'ספר' : sanitized;
}

/// מזהה שגיאות Windows נפוצות של קובץ יעד פתוח או נעול.
bool isLockedTextBookExportFileException(FileSystemException e) {
  final code = e.osError?.errorCode;
  return code == 32 || code == 33;
}

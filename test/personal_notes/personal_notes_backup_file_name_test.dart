import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/services/personal_notes_import_export_service.dart';

// #7253: שם קובץ הגיבוי המוצע בעברית, עם התאריך העברי.
void main() {
  test('שם קובץ הגיבוי בעברית עם התאריך העברי', () {
    expect(
      personalNotesBackupFileName(DateTime(2026, 12, 13)),
      'גיבוי הערות אוצריא ג׳ טבת תשפ״ז.json',
    );
  });

  test('אין בשם תווים שאסורים בשם קובץ ב-Windows', () {
    for (var day = 0; day < 400; day += 7) {
      final name = personalNotesBackupFileName(
        DateTime(2026).add(Duration(days: day)),
      );
      expect(name, isNot(matches(RegExp(r'[<>:"/\\|?*]'))));
    }
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/services/personal_notes_import_export_service.dart';
import 'package:otzaria/utils/file/hebrew_dated_file_name.dart';

// #7667: שם קובץ עברי עם התאריך העברי בכל ייצוא, בתבנית של #7253.
void main() {
  test('שם בסיס, תאריך עברי וסיומת', () {
    expect(
      hebrewDatedFileName('ייצוא הערות אוצריא', 'txt', DateTime(2026, 12, 13)),
      'ייצוא הערות אוצריא ג׳ טבת תשפ״ז.txt',
    );
  });

  test('גיבוי ההערות (#7253) עובר דרך אותו עוזר ושמו לא השתנה', () {
    final date = DateTime(2026, 12, 13);
    expect(
      personalNotesBackupFileName(date),
      hebrewDatedFileName('גיבוי הערות אוצריא', 'json', date),
    );
  });

  test('אין בשם תווים שאסורים בשם קובץ ב-Windows לאורך שנה', () {
    for (var day = 0; day < 400; day++) {
      final name = hebrewDatedFileName(
        'רשימת ספרי אוצריא',
        'csv',
        DateTime(2026).add(Duration(days: day)),
      );
      expect(name, isNot(matches(RegExp(r'[<>:"/\\|?*\x00-\x1F]'))));
      expect(name, isNot(endsWith(' ')));
    }
  });
}

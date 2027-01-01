import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/search/settings_search_index.g.dart';
import 'package:otzaria/settings/view/settings_screen.dart';

void main() {
  test('חיפוש כרטיס SD מפנה לכרטיס מיקום אחסון הספרייה', () {
    final entry = kGeneratedSettingsSearchEntries.singleWhere(
      (entry) => entry.id == 'library.android_storage',
    );

    expect(entry.tab, SettingsTab.library);
    expect(entry.cardId, 'library.android_storage');
    expect(entry.matchScore('כרטיס זיכרון'), greaterThan(0));
  });

  for (final (id, oldName, screenName) in const [
    ('library.custom_folders', 'תיקיות מותאמות אישית', 'ספרים אישיים'),
    ('design.theme.follow_system', 'מעקב אחר צבע המערכת', 'מצב ערכת נושא'),
  ]) {
    test('$id נקרא בשמו שבמסך, ונמצא גם בשמו הקודם', () {
      final entry = kGeneratedSettingsSearchEntries.singleWhere(
        (entry) => entry.id == id,
      );
      expect(entry.title, screenName);
      expect(entry.matchScore(oldName), greaterThan(0));
    });
  }
}

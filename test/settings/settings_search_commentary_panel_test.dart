import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_search_index.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/view/settings_screen.dart';

// #7968: המתג "פתיחת פאנל המפרשים בפתיחת ספר" (מראה › חלוניות עזר) לא נמצא
// בחיפוש בהגדרות, בעוד המתג הסמוך של חלונית הניווט כן נמצא.
void main() {
  const title = 'פתיחת פאנל המפרשים בפתיחת ספר';

  bool found(List<SettingsSearchEntry> results) => results.any(
    (e) =>
        e.title == title &&
        e.tab == SettingsTab.design &&
        e.cardId == 'design.layout',
  );

  for (final query in ['מפרשים', 'פאנל', 'פתיחת מפרשים', 'פאנל המפרשים']) {
    test('חיפוש "$query" מוצא את מתג פתיחת פאנל המפרשים', () {
      expect(found(SettingsSearchIndex.search(query)), isTrue);
    });
  }

  test('בממשק אנגלי הכותרת המתורגמת מוצאת את המתג', () {
    final query = resolveSettingsText(
      title,
      language: SettingsLanguage.english,
    );
    expect(query, isNot(title));
    expect(
      found(
        SettingsSearchIndex.search(query, language: SettingsLanguage.english),
      ),
      isTrue,
    );
  });
}

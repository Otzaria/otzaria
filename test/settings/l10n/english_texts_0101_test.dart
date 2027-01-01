// טקסטים עבריים שנכנסו ב-PRs שלנו בלי settingsText, במסכים שסביבם כבר
// מתורגמים (en0101): בממשק באנגלית הם נשארו בעברית. בעברית הטקסט נשאר זהה.

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/view/advanced_search_controls.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';

const _texts = <String, String>{
  'הוסף סימניה לספר (פתיחה במקום האחרון)':
      'Add a book bookmark (opens at the last place)',
  kMultiWordAlternativeMessage: 'An alternative word can be one word only',
  'טען תוצאות קודמות ({count})': 'Load earlier results ({count})',
  'טען תוצאות נוספות ({count})': 'Load more results ({count})',
  'ייתכן שהתוצאות חלקיות: החיפוש הגיע למגבלת העיבוד. '
          'נסו לכבות הרחבות מילים או לפשט את החיפוש.':
      'The results may be incomplete: the search reached its processing '
      'limit. Try turning off word expansions or simplifying the search.',
  'אין {commentator} בקטע זה': 'No {commentator} in this section',
  'המפרשים והטורים המוסתרים יחולו על כל ספרי "{category}"':
      'The hidden commentaries and columns will apply to every sefer in '
      '"{category}"',
  'החל את רוחב העמוד': 'Apply the page width',
  'הגבלת רוחב העמוד שבהגדרות תחול גם על הדף כולו':
      'The page width limit from the settings will also apply to the whole '
      'page',
  'השינויים חלים על כרטיסייה זו בלבד; ציוני המפרשים נשמרים לספר':
      'Changes apply to this tab only; commentary markers are saved for the '
      'sefer',
  'אין מפרשים לשורה זו': 'No commentaries for this line',
};

void main() {
  final english = kSettingsCatalogs['en']!;

  test('באנגלית יש תרגום, ובעברית הטקסט זהה למקור', () {
    for (final MapEntry(key: hebrew, value: expected) in _texts.entries) {
      expect(english[hebrew], expected, reason: hebrew);
      expect(
        resolveSettingsText(hebrew, language: SettingsLanguage.hebrew),
        hebrew,
        reason: hebrew,
      );
    }
  });

  test('ערך דינמי נכנס למקומו בשתי השפות', () {
    expect(
      resolveSettingsText(
        'טען תוצאות קודמות ({count})',
        language: SettingsLanguage.hebrew,
        args: {'count': 40},
      ),
      'טען תוצאות קודמות (40)',
    );
    expect(
      resolveSettingsText(
        'טען תוצאות נוספות ({count})',
        language: SettingsLanguage.english,
        args: {'count': 12},
      ),
      'Load more results (12)',
    );
  });
}

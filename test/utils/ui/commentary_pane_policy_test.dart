import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/ui/commentary_pane_policy.dart';

bool _autoOpen({
  bool settingEnabled = true,
  bool isSupportedMode = true,
  List<String> selected = const ['רש"י'],
  bool alreadyAutoOpened = false,
  bool paneAlreadyOpen = false,
}) => shouldAutoOpenCommentaryPane(
  settingEnabled: settingEnabled,
  isSupportedMode: isSupportedMode,
  selectedCommentators: selected,
  availableCommentators: const ['רש"י'],
  alreadyAutoOpened: alreadyAutoOpened,
  paneAlreadyOpen: paneAlreadyOpen,
);

void main() {
  group('shouldAutoOpenCommentaryPane', () {
    test('נפתח כשההגדרה דולקת, המצב נתמך, יש מפרשים והפאנל סגור', () {
      expect(
        shouldAutoOpenCommentaryPane(
          settingEnabled: true,
          isSupportedMode: true,
          selectedCommentators: const ['רש"י'],
          availableCommentators: const ['רש"י'],
          alreadyAutoOpened: false,
          paneAlreadyOpen: false,
        ),
        isTrue,
      );
    });

    // כל מקרה הופך תנאי אחד בלבד מהמקרה החיובי שלמעלה.
    for (final (name, open) in <(String, bool Function())>[
      (
        'ההגדרה כבויה → לא נפתח',
        () => _autoOpen(settingEnabled: false),
      ),
      (
        'אין מפרשים נבחרים → לא נפתח',
        () => _autoOpen(selected: const []),
      ),
      (
        'מצב לא נתמך (מפרשים מתחת/צורת הדף) → לא נפתח',
        () => _autoOpen(isSupportedMode: false),
      ),
      (
        'כבר נפתח אוטומטית (כולל אחרי סגירה ידנית) → לא נפתח שוב',
        () => _autoOpen(alreadyAutoOpened: true),
      ),
      (
        'הפאנל כבר פתוח (קישורים/הערות) → לא דורסים אוטומטית',
        () => _autoOpen(paneAlreadyOpen: true),
      ),
    ]) {
      test(name, () => expect(open(), isFalse));
    }

    // #6650: גם ב-PDF וגם בטקסט — רק כשלספר יש מפרש מהנבחרים.
    for (final (name, available) in [
      ('ספר בלי מפרשים', const <String>[]),
      ('אף נבחר אינו זמין בספר', const ['תוספות']),
      ('רשימת מפרשי הספר עוד לא נטענה', null),
    ]) {
      test('$name → לא נפתח (issue #6650)', () {
        expect(
          shouldAutoOpenCommentaryPane(
            settingEnabled: true,
            isSupportedMode: true,
            selectedCommentators: const ['רש"י'],
            availableCommentators: available,
            alreadyAutoOpened: false,
            paneAlreadyOpen: false,
          ),
          isFalse,
        );
      });
    }
  });
}

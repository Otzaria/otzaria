import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/ui/commentary_pane_policy.dart';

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

    test('ההגדרה כבויה → לא נפתח', () {
      expect(
        shouldAutoOpenCommentaryPane(
          settingEnabled: false,
          isSupportedMode: true,
          selectedCommentators: const ['רש"י'],
          availableCommentators: const ['רש"י'],
          alreadyAutoOpened: false,
          paneAlreadyOpen: false,
        ),
        isFalse,
      );
    });

    test('אין מפרשים נבחרים → לא נפתח', () {
      expect(
        shouldAutoOpenCommentaryPane(
          settingEnabled: true,
          isSupportedMode: true,
          selectedCommentators: const [],
          availableCommentators: const ['רש"י'],
          alreadyAutoOpened: false,
          paneAlreadyOpen: false,
        ),
        isFalse,
      );
    });

    test('מצב לא נתמך (מפרשים מתחת/צורת הדף) → לא נפתח', () {
      expect(
        shouldAutoOpenCommentaryPane(
          settingEnabled: true,
          isSupportedMode: false,
          selectedCommentators: const ['רש"י'],
          availableCommentators: const ['רש"י'],
          alreadyAutoOpened: false,
          paneAlreadyOpen: false,
        ),
        isFalse,
      );
    });

    test('כבר נפתח אוטומטית (כולל אחרי סגירה ידנית) → לא נפתח שוב', () {
      expect(
        shouldAutoOpenCommentaryPane(
          settingEnabled: true,
          isSupportedMode: true,
          selectedCommentators: const ['רש"י'],
          availableCommentators: const ['רש"י'],
          alreadyAutoOpened: true,
          paneAlreadyOpen: false,
        ),
        isFalse,
      );
    });

    test('הפאנל כבר פתוח (קישורים/הערות) → לא דורסים אוטומטית', () {
      expect(
        shouldAutoOpenCommentaryPane(
          settingEnabled: true,
          isSupportedMode: true,
          selectedCommentators: const ['רש"י'],
          availableCommentators: const ['רש"י'],
          alreadyAutoOpened: false,
          paneAlreadyOpen: true,
        ),
        isFalse,
      );
    });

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

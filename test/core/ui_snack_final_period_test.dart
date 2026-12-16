import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/declarative/services/declarative_host_action_executor.dart';

/// נקודה בסוף הודעה קופצת רק כשיש בה פסיק או נקודה בין משפטים (#7148,
/// החלטת Nathaniel-260 15.12; DESIGN_SYSTEM.md §3.5).
void main() {
  tearDown(UiSnack.hide);

  Future<void> pumpHost(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ),
    );
  }

  Future<void> showAndSettle(WidgetTester tester, VoidCallback show) async {
    show();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  String normalize(String message) => UiSnack.normalizeFinalPeriod(message);

  group('UiSnack.normalizeFinalPeriod', () {
    test('הודעה פשוטה, עברית ואנגלית — בלי נקודה', () {
      for (final message in [
        'הטקסט המעוצב הועתק',
        'Text copied',
        'שורה ראשונה\nשורה שנייה',
        'הפעולה הושלמה · מאת תוסף',
      ]) {
        expect(normalize(message), message, reason: message);
      }
    });

    test('נקודה בסוף הודעה פשוטה מוסרת', () {
      expect(normalize('הטיוטה נשמרה.'), 'הטיוטה נשמרה');
      expect(normalize('Done.'), 'Done');
      expect(normalize('הועתק.  \n'), 'הועתק  \n');
    });

    test('פסיק בהודעה — נקודה בסוף', () {
      expect(
        normalize('הקובץ נשמר, אפשר לסגור את החלון'),
        'הקובץ נשמר, אפשר לסגור את החלון.',
      );
      expect(normalize('Saved, you can close'), 'Saved, you can close.');
      expect(
        normalize('הקובץ נשמר, אפשר לסגור את החלון.'),
        'הקובץ נשמר, אפשר לסגור את החלון.',
      );
    });

    test('נקודה בין משפטים — נקודה גם בסוף', () {
      expect(normalize('הספר נמחק. אפשר לשחזר'), 'הספר נמחק. אפשר לשחזר.');
      expect(
        normalize('שורה ראשונה.\nשורה שנייה'),
        'שורה ראשונה.\nשורה שנייה.',
      );
      expect(normalize('לא ניתן לעדכן. נסו שוב.'), 'לא ניתן לעדכן. נסו שוב.');
    });

    test('מספר, גרסה, שם קובץ, קישור ושלוש נקודות אינם נחשבים', () {
      for (final message in [
        'הגופן הוגדל ל-3.5',
        'עודכן לגרסה 0.9.99',
        'נמצאו 1,000 תוצאות',
        'הקובץ book.txt נשמר',
        'הקישור https://example.com/a.b נפתח',
        'טוען... אנא המתן',
      ]) {
        expect(normalize(message), message, reason: message);
        expect(normalize('$message.'), message, reason: '$message.');
      }
    });

    test('סימן שאלה, קריאה, שלוש נקודות ונקודתיים אינם משתנים', () {
      for (final message in [
        'האם להמשיך?',
        'שים לב!',
        'בודק עדכונים...',
        'בודק עדכונים…',
        'הקבצים הבאים:',
        'לא נשמר, האם להמשיך?',
        'נכשל, שים לב!',
      ]) {
        expect(normalize(message), message, reason: message);
      }
    });

    test('מירכאה או סוגר בסוף נשארים במקומם', () {
      expect(normalize('נאמר "שלום."'), 'נאמר "שלום"');
      expect(normalize('(הסבר מלא.)'), '(הסבר מלא)');
      expect(normalize('הספר "בראשית" נפתח'), 'הספר "בראשית" נפתח');
      expect(
        normalize('הספר "בראשית" נפתח, בחר פרק'),
        'הספר "בראשית" נפתח, בחר פרק.',
      );
      expect(normalize('נוסף, לספר "בראשית"'), 'נוסף, לספר "בראשית".');
      expect(normalize('נוסף, לספר "בראשית."'), 'נוסף, לספר "בראשית."');
      expect(normalize('חיפוש, חכם (ניסיוני)'), 'חיפוש, חכם (ניסיוני).');
    });

    test('הודעה ריקה או רווחים בלבד אינה משתנה', () {
      for (final message in ['', '   ', '\t \r\n', '.']) {
        expect(normalize(message), message == '.' ? '' : message);
      }
    });

    test('קישור או נתיב בסוף הודעה עם פסיק — בלי נקודה שתיראה כחלק ממנו', () {
      for (final message in [
        'נפתח, קישור חיצוני: https://example.com/page',
        'נפתח, קישור חיצוני: example.com',
        'נפתח, קישור חיצוני: mailto:user@example.com',
        'יוצא, אל /home/user/export.json',
        'יוצא, אל output/export.json',
        r'יוצא, אל C:\Users\a\export.json',
        r'יוצא, אל "C:\Users\a\export.json"',
      ]) {
        expect(normalize(message), message, reason: message);
      }
    });

    test('תווים בכתובת או בנתיב נשמרים בשלמותם', () {
      for (final message in [
        'נפתח https://example.com/?tags=א,ב בדפדפן',
        'נפתח example.com/?tags=א,ב בדפדפן',
        "פתח https://example.com/a'b?x=a,b שוב",
        "פתח 'https://example.com/a'b?x=a,b' שוב",
        'נפתח https://example.com/folder.',
        'הקובץ יוצא אל /tmp/output.',
        'הקובץ יוצא אל output/book.txt.',
        'יוצא, אל my folder/export file.json',
        'יוצא, אל \u2066/tmp/output.json\u2069',
      ]) {
        expect(normalize(message), message, reason: message);
      }
    });

    test('פסיק אחרי כתובת במירכאות או בסוגריים שייך להודעה', () {
      for (final message in [
        "פתח 'https://example.com/a', שוב",
        'פתח "https://example.com/a", שוב',
        "פתח (https://example.com/a'b?x=a,b), שוב",
      ]) {
        expect(normalize(message), '$message.', reason: message);
      }
    });

    test('קיצורים, ספרות וכיווניות אינם משנים את זיהוי הפיסוק', () {
      expect(normalize('Search e.g. for a book.'), 'Search e.g. for a book');
      expect(normalize('נמצאו ١,٠٠٠ תוצאות.'), 'נמצאו ١,٠٠٠ תוצאות');
      expect(normalize('قال نعم، ثم خرج'), 'قال نعم، ثم خرج.');
      expect(normalize('נאמר \u2066Done.\u2069'), 'נאמר \u2066Done\u2069');
      expect(
        normalize('\u2068נבחר \u2066F9\u2069, אפשר לסגור\u2069'),
        '\u2068נבחר \u2066F9\u2069, אפשר לסגור.\u2069',
      );
      expect(
        normalize('נבחר \u2066F9\u2069, אפשר לסגור  \n'),
        'נבחר \u2066F9\u2069, אפשר לסגור.  \n',
      );
      expect(
        normalize('נבחר \u2066F9\u2069, אפשר לסגור'),
        'נבחר \u2066F9\u2069, אפשר לסגור.',
      );
    });

    test('לוכסן בשבר או בתאריך אינו מונע נקודה כשיש פסיק', () {
      for (final message in [
        'בוצעו, 3/4',
        'מועד, 14/12/2026',
        'Choose, yes/no',
      ]) {
        expect(normalize(message), '$message.', reason: message);
      }
    });
  });

  testWidgets('כל נתיבי UiSnack מחילים את הכלל', (tester) async {
    await pumpHost(tester);
    final paths = <String, void Function(String)>{
      'show': UiSnack.show,
      'showError': UiSnack.showError,
      'showSuccess': UiSnack.showSuccess,
      'showWarning': UiSnack.showWarning,
      'showQuick': UiSnack.showQuick,
      'showChecking': UiSnack.showChecking,
      'showWithAction': (m) => UiSnack.showWithAction(
        message: m,
        actionLabel: 'בטל',
        onAction: () {},
      ),
    };
    for (final MapEntry(key: name, value: show) in paths.entries) {
      await showAndSettle(tester, () => show('הודעת $name.'));
      expect(find.text('הודעת $name'), findsOneWidget, reason: name);
      UiSnack.hide();
      await tester.pumpAndSettle();
      await showAndSettle(tester, () => show('הודעת $name, עם פסיק'));
      expect(find.text('הודעת $name, עם פסיק.'), findsOneWidget, reason: name);
      UiSnack.hide();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('הודעת תוסף (UiSnackPresenter) מקבלת אותו כלל', (tester) async {
    await pumpHost(tester);
    await showAndSettle(
      tester,
      () => const UiSnackPresenter().show(
        'הפעולה הושלמה, אפשר לסגור',
        'success',
        pluginName: 'תוסף',
      ),
    );
    expect(find.text('הפעולה הושלמה, אפשר לסגור · מאת תוסף.'), findsOneWidget);
    UiSnack.hide();
    await tester.pumpAndSettle();
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/declarative/services/declarative_host_action_executor.dart';

/// כל הודעה קופצת מסתיימת בנקודה (#7148, החלטת Bshlomecha 14.12).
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

  group('UiSnack.withFinalPeriod', () {
    test('מוסיף נקודה למשפט עברי ואנגלי בלי סימן סיום', () {
      expect(
        UiSnack.withFinalPeriod('הטקסט המעוצב הועתק'),
        'הטקסט המעוצב הועתק.',
      );
      expect(UiSnack.withFinalPeriod('Text copied'), 'Text copied.');
    });

    test('אינו משנה הודעה שכבר מסתיימת בסימן פיסוק', () {
      for (final message in [
        'הטיוטה נשמרה.',
        'האם להמשיך?',
        'שים לב!',
        'בודק עדכונים...',
        'בודק עדכונים…',
        'הקבצים הבאים:',
        'Done.',
      ]) {
        expect(UiSnack.withFinalPeriod(message), message, reason: message);
      }
    });

    test('מירכאה או סוגר אחרי נקודה נחשבים כסיום', () {
      expect(
        UiSnack.withFinalPeriod('נאמר "שלום."'),
        'נאמר "שלום."',
      );
      expect(UiSnack.withFinalPeriod('(הסבר מלא.)'), '(הסבר מלא.)');
    });

    test('מירכאה או סוגר בלי סימן סיום לפניהם — הנקודה נוספת אחריהם', () {
      expect(
        UiSnack.withFinalPeriod('הספר "בראשית" נפתח'),
        'הספר "בראשית" נפתח.',
      );
      expect(
        UiSnack.withFinalPeriod('נוסף לספר "בראשית"'),
        'נוסף לספר "בראשית".',
      );
      expect(
        UiSnack.withFinalPeriod('חיפוש חכם (ניסיוני)'),
        'חיפוש חכם (ניסיוני).',
      );
    });

    test('רווח בסוף אינו נשאר לפני הנקודה; הודעה ריקה אינה משתנה', () {
      expect(UiSnack.withFinalPeriod('הועתק  \n'), 'הועתק.');
      expect(UiSnack.withFinalPeriod(''), '');
      expect(UiSnack.withFinalPeriod('   '), '   ');
      expect(UiSnack.withFinalPeriod('\t \r\n'), '\t \r\n');
    });

    test('קישור או נתיב בסוף ההודעה — בלי נקודה שתיראה כחלק ממנו', () {
      for (final message in [
        'קישור חיצוני: https://example.com/page',
        'קישור חיצוני: https://example.com/a.b?q=1/2!',
        'קישור חיצוני: https://example.com/a.b?q=1/2',
        'קישור חיצוני: (https://example.com/page)',
        'קישור חיצוני: "https://example.com/page"',
        'קישור חיצוני: https://example.com/wiki/Page_(name)',
        'קישור חיצוני: otzaria://book/123',
        'קישור חיצוני: www.example.com/page',
        'קישור חיצוני: example.com/page',
        'קישור חיצוני: example.com',
        'קישור חיצוני: example.com:8443',
        'קישור חיצוני: mailto:user@example.com',
        'קישור חיצוני: mailto:user+tag@example.com?subject=hello',
        'הקובץ יוצא אל /home/user/export.json',
        'הקובץ יוצא אל /home/user/Documents',
        'הקובץ יוצא אל my folder/export file.json',
        'הקובץ יוצא אל (/home/user/export.json)',
        'הקובץ יוצא אל /home/user/my file.json',
        'הקובץ יוצא אל ./export.json',
        'הקובץ יוצא אל ../output/export.json',
        'הקובץ יוצא אל ~/Documents',
        'הקובץ יוצא אל output/export.json',
        r'הקובץ יוצא אל C:\Users\a\export.json',
        r'הקובץ יוצא אל "C:\Users\a\export.json"',
        r'הקובץ יוצא אל C:\Program Files\export.json',
        r'הקובץ יוצא אל C:\Users\a\my file.json',
        r'הקובץ יוצא אל \\server\share\export.json',
      ]) {
        expect(UiSnack.withFinalPeriod(message), message, reason: message);
      }
    });

    test('לוכסן בשבר, בתאריך או בקיצור אינו מונע נקודה', () {
      for (final message in [
        'בוצעו 3/4',
        'מועד 14/12/2026',
        'מועד ב/ג',
        'מועד (ב/ג)',
        'מועד "ב/ג"',
        r'אפשרות א\ב',
        'Choose yes/no',
        'Version 1.2/3.4',
        'גרסה 1.2.3',
      ]) {
        expect(UiSnack.withFinalPeriod(message), '$message.', reason: message);
      }
    });

    test('קישור או נתיב באמצע ההודעה אינם מונעים נקודה בסופה', () {
      for (final message in [
        'הקישור https://example.com/a?x=1/2! נפתח',
        'הקישור (https://example.com/page) נפתח',
        'הקובץ /home/user/export.json נשמר',
        r'הקובץ C:\Users\a\export.json נשמר',
        'קישור: https://example.com/page\nהפעולה הושלמה',
      ]) {
        expect(UiSnack.withFinalPeriod(message), '$message.', reason: message);
      }
    });

    test('הודעה מרובת שורות — הנקודה בסוף השורה האחרונה', () {
      expect(
        UiSnack.withFinalPeriod('שורה ראשונה.\nשורה שנייה'),
        'שורה ראשונה.\nשורה שנייה.',
      );
      expect(
        UiSnack.withFinalPeriod('שורה ראשונה.\nקישור: https://example.com/a'),
        'שורה ראשונה.\nקישור: https://example.com/a',
      );
    });
  });

  testWidgets('כל נתיבי UiSnack מציגים את ההודעה עם נקודה', (tester) async {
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
      await showAndSettle(tester, () => show('הודעת $name'));
      expect(find.text('הודעת $name.'), findsOneWidget, reason: name);
      expect(find.text('הודעת $name'), findsNothing, reason: name);
      UiSnack.hide();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('הודעת תוסף (UiSnackPresenter) מקבלת אותו כלל', (tester) async {
    await pumpHost(tester);
    await showAndSettle(
      tester,
      () => const UiSnackPresenter().show(
        'הפעולה הושלמה',
        'success',
        pluginName: 'תוסף',
      ),
    );
    expect(find.text('הפעולה הושלמה · מאת תוסף.'), findsOneWidget);
    UiSnack.hide();
    await tester.pumpAndSettle();
  });
}

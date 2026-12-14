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
    });

    test('קישור או נתיב בסוף ההודעה — בלי נקודה שתיראה כחלק ממנו', () {
      for (final message in [
        'קישור חיצוני: https://example.com/page',
        'הקובץ יוצא אל /home/user/export.json',
        r'הקובץ יוצא אל C:\Users\a\export.json',
      ]) {
        expect(UiSnack.withFinalPeriod(message), message, reason: message);
      }
    });

    test('הודעה מרובת שורות — הנקודה בסוף השורה האחרונה', () {
      expect(
        UiSnack.withFinalPeriod('שורה ראשונה.\nשורה שנייה'),
        'שורה ראשונה.\nשורה שנייה.',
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

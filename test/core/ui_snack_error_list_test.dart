import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';

/// issue #7923: רשימת שגיאות (סריקת תיקיות, ייבוא) נעלמה אחרי 3 שניות, לפני
/// שאפשר היה לקרוא אותה, ולא הייתה דרך לחזור אליה.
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

  testWidgets('רשימת שגיאות נשארת עד שסוגרים אותה בכפתור', (tester) async {
    await pumpHost(tester);
    final message = SettingsMessages.customFolderScanErrors([
      SettingsMessages.headingsBookNotFound('כותרות.csv', 'נתיבות שלום', 90),
      'ספר.txt: לא ניתן לקלוט את הקובץ',
    ]);
    UiSnack.showError(message);
    await tester.pump();
    await tester.pump(const Duration(minutes: 5));
    expect(find.textContaining('90 כותרות לא נקלטו'), findsOneWidget);

    await tester.tap(find.byTooltip('סגור'));
    await tester.pumpAndSettle();
    expect(find.textContaining('90 כותרות לא נקלטו'), findsNothing);
  });

  testWidgets('שגיאה של שורה אחת עדיין נסגרת לבד', (tester) async {
    await pumpHost(tester);
    UiSnack.showError('הסנכרון נכשל');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('הסנכרון נכשל'), findsOneWidget);
    expect(find.byTooltip('סגור'), findsNothing);

    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('הסנכרון נכשל'), findsNothing);
  });
}

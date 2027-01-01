import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/theme/system_motion.dart';

/// winmotion30: "סגור הודעות לאחר" של Windows מגיע להודעה עצמה, דרך
/// UiSnack ולא רק דרך SystemMotion.messageDuration. הודעה בלי סגירה
/// אוטומטית (רשימת שגיאות, "בודק...") לא משתנה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('otzaria/system_motion');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> windowsMessageSeconds(WidgetTester tester, int seconds) async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {'animations': true, 'messageDurationMs': seconds * 1000},
    );
    await tester.runAsync(() => SystemMotion.init(isWindows: true));
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ),
    );
  }

  tearDown(() {
    UiSnack.hide();
    messenger.setMockMethodCallHandler(channel, null);
    SystemMotion.debugReset();
  });

  testWidgets('הודעה קצרה נשארת כמשך ההודעות של Windows', (tester) async {
    await windowsMessageSeconds(tester, 15);
    UiSnack.showSuccess('הועתק');
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('הועתק'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('הועתק'), findsNothing);
  });

  testWidgets('במשך ברירת המחדל של Windows ההודעה נסגרת כמו קודם', (
    tester,
  ) async {
    await windowsMessageSeconds(tester, 5);
    UiSnack.showSuccess('הועתק');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('הועתק'), findsNothing);
  });

  testWidgets('הודעה בלי סגירה אוטומטית לא מקבלת משך', (tester) async {
    await windowsMessageSeconds(tester, 15);
    UiSnack.showChecking('בודק עדכונים');
    UiSnack.showError('שורה א\nשורה ב', window: null);
    await tester.pump();
    await tester.pump(const Duration(minutes: 2));
    expect(find.textContaining('שורה א'), findsOneWidget);
  });
}

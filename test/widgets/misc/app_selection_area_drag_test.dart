import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';

/// גרירת טקסט נבחר החוצה קיימת בקורא, במפרשים ובקישורים (#3921, #6780),
/// וחסרה בשאר החלונות שמציגים טקסט שניתן לבחור — הערות אישיות,
/// תצוגות מקדימות של קישורים, חלונות מידע וכרטיסי כלים (issue #7659).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // גרירה החוצה קיימת במחשב בלבד (supportsSelectedTextDrag).
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  Widget app(Widget child) => MaterialApp(
    home: Scaffold(
      body: Directionality(textDirection: TextDirection.rtl, child: child),
    ),
  );

  SelectedTextDragRegion regionIn(WidgetTester tester, Finder area) {
    final finder = find.descendant(
      of: area,
      matching: find.byType(SelectedTextDragRegion),
    );
    expect(
      finder,
      findsOneWidget,
      reason: 'טקסט שנבחר בחלון צריך להיגרר החוצה כמו בקורא',
    );
    return tester.widget<SelectedTextDragRegion>(finder);
  }

  testWidgets('טקסט נבחר ב-AppSelectionArea נגרר החוצה', (tester) async {
    await tester.pumpWidget(
      app(const AppSelectionArea(child: Text('הערה אישית <לבדיקה>'))),
    );
    tester
        .state<SelectableRegionState>(
          find.byWidgetPredicate((widget) => widget is SelectableRegion),
        )
        .selectAll();
    await tester.pumpAndSettle();

    final region = regionIn(tester, find.byType(AppSelectionArea));
    final selected = region.selectedText();
    expect(selected, 'הערה אישית <לבדיקה>');
    final content = await region.captureContent(selected!)!();
    expect(content, isNotNull);
    expect(content!.plainText, 'הערה אישית <לבדיקה>');
    // טקסט פשוט: התווים המיוחדים נשמרים כטקסט ב-HTML ולא כתגיות.
    expect(content.htmlText, 'הערה אישית &lt;לבדיקה&gt;');
  }, variant: windows);

  testWidgets('גרירה ב-Windows שומרת את הבחירה לאחר לחיצה וביטול', (
    tester,
  ) async {
    const text = 'הערה אישית לגרירה';
    await tester.pumpWidget(app(const AppSelectionArea(child: Text(text))));
    tester
        .state<SelectableRegionState>(find.bySubtype<SelectableRegion>())
        .selectAll();
    await tester.pump();
    final region = regionIn(tester, find.byType(AppSelectionArea));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text(text)),
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(gesture.removePointer);
    await tester.pump(kPressTimeout + const Duration(milliseconds: 10));
    expect(region.selectedText(), text);
    await gesture.moveBy(const Offset(-2 * kTouchSlop, 0));
    await tester.pump();
    expect(region.selectedText(), text);
    await gesture.cancel();
    await tester.pump();
    expect(region.selectedText(), text);
  }, variant: windows);

  testWidgets('גרירה מ-AppSelectionArea כפופה למגבלת ההעתקה של המו"ל', (
    tester,
  ) async {
    final lines = [for (var i = 0; i < 41; i++) 'שורה $i'].join('\n');
    await tester.pumpWidget(
      app(
        AppSelectionArea(
          protection: () async => const BookProtection(level: 1),
          child: Text(lines),
        ),
      ),
    );
    tester
        .state<SelectableRegionState>(
          find.byWidgetPredicate((widget) => widget is SelectableRegion),
        )
        .selectAll();
    await tester.pumpAndSettle();

    final region = regionIn(tester, find.byType(AppSelectionArea));
    final selected = region.selectedText()!;
    expect(await region.captureContent(selected)!(), isNull);
    final allowed = selected.split('\n').take(40).join('\n');
    expect(await region.captureContent(allowed)!(), isNotNull);
  }, variant: windows);
}

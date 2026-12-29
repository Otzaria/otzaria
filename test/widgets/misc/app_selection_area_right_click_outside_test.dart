import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';

/// issue #7928: לחיצה ימנית מחוץ לטקסט המסומן מבטלת את הבחירה, אבל התפריט
/// שנפתח באותה לחיצה הציע עדיין חיפוש/העתקה על הטקסט שכבר אינו מסומן.
/// לחיצה ימנית על הבחירה עצמה ממשיכה לשמור אותה ולפעול עליה (b3cf323a0).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  late List<String?> menuTexts;

  Future<void> pumpArea(WidgetTester tester) async {
    menuTexts = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: AppSelectionArea(
                additionalActionsBuilder: (_, text) {
                  menuTexts.add(text);
                  return [(label: 'חיפוש', icon: null, onPressed: () {})];
                },
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // שתי שורות-תצוגה: "פסקה" ומתחתיה "ראשונה".
                    Text('פסקה\nראשונה'),
                    SizedBox(height: 60),
                    Text('פסקה שנייה'),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? selectedText(WidgetTester tester) => tester
      .widget<SelectedTextDragRegion>(find.byType(SelectedTextDragRegion))
      .selectedText();

  /// מרכז המילה [word] בפסקה המצוירת שמכילה אותה.
  Offset wordCenter(WidgetTester tester, String word) {
    final paragraph = tester.allRenderObjects
        .whereType<RenderParagraph>()
        .firstWhere((p) => p.text.toPlainText().contains(word));
    final start = paragraph.text.toPlainText().indexOf(word);
    final box = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: start + word.length),
        )
        .first;
    return paragraph.localToGlobal(box.toRect().center);
  }

  /// לחיצה כפולה בעכבר בוחרת את המילה "ראשונה".
  Future<void> selectWordInFirstParagraph(WidgetTester tester) async {
    final at = wordCenter(tester, 'ראשונה');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at);
    await mouse.down(at);
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 50));
    await mouse.down(at);
    await mouse.up();
    await tester.pumpAndSettle();
    await mouse.removePointer();
  }

  Future<void> rightClick(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await mouse.addPointer(location: at);
    await mouse.down(at);
    await tester.pump(const Duration(milliseconds: 200));
    await mouse.up();
    await tester.pumpAndSettle();
    await mouse.removePointer();
  }

  testWidgets(
    'לחיצה ימנית מחוץ לבחירה: התפריט אינו פועל על הטקסט שבוטל (#7928)',
    (tester) async {
      await pumpArea(tester);
      await selectWordInFirstParagraph(tester);
      final selected = selectedText(tester);
      expect(selected, isNotNull);
      expect(selected!.trim(), 'ראשונה');

      // באותה פסקה, על המילה שלא נבחרה בשורת-התצוגה האחרת: SelectableRegion
      // מבטל את הבחירה. באותה שורת-תצוגה הלחיצה נחשבת עליה (issue #8269).
      await rightClick(tester, wordCenter(tester, 'פסקה'));

      expect(find.text('חיפוש'), findsOneWidget, reason: 'התפריט נפתח');
      expect(
        selectedText(tester)?.trim() ?? '',
        isEmpty,
        reason: 'לחיצה מחוץ לבחירה מבטלת אותה (ההתנהגות הקיימת)',
      );
      expect(
        menuTexts.last,
        isNull,
        reason:
            'הבחירה בוטלה באותה לחיצה, ולכן התפריט נבנה כמו בלי בחירה — '
            'לא חיפוש/העתקה של "$selected"',
      );
    },
    variant: windows,
  );

  testWidgets(
    'לחיצה ימנית על הבחירה: הבחירה נשמרת והתפריט פועל עליה (#7928)',
    (tester) async {
      await pumpArea(tester);
      await selectWordInFirstParagraph(tester);
      final selected = selectedText(tester);
      expect(selected, isNotNull);

      await rightClick(tester, wordCenter(tester, 'ראשונה'));

      expect(find.text('חיפוש'), findsOneWidget);
      expect(selectedText(tester), selected);
      expect(menuTexts.last, selected);
    },
    variant: windows,
  );

  testWidgets('בלי בחירה: התפריט נבנה כמו היום (#7928)', (tester) async {
    await pumpArea(tester);

    await rightClick(tester, tester.getCenter(find.text('פסקה שנייה')));

    expect(find.text('חיפוש'), findsOneWidget);
    expect(menuTexts.last, isNull);
  }, variant: windows);
}

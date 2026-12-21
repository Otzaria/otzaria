import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/text_book/view/selection/drag_preserving_selection.dart';
import 'package:otzaria/widgets/selection/item_selection_container.dart';

const _verse = 'ויגש אליו יהודה ויאמר בי אדני';

/// issue #7959: בחירה פתוחה אחרי קליק ימני, מעבר להגדרות, שינוי שבונה מחדש את
/// האפליקציה, וחזרה לעיון — כל פריים זרק "Matrix4 entries must be finite".
void main() {
  testWidgets(
    'חזרה לעיון עם בחירה אחרי בנייה מחדש מחוץ למסך לא זורקת (issue #7959)',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final controller = PageController();
      addTearDown(controller.dispose);
      final seed = ValueNotifier<Color>(Colors.blue);
      addTearDown(seed.dispose);
      String? selected;
      var currentIndex = 0;
      late StateSetter setPage;

      await tester.pumpWidget(
        ValueListenableBuilder<Color>(
          valueListenable: seed,
          builder: (context, color, _) => MaterialApp(
            theme: ThemeData(colorSchemeSeed: color),
            home: StatefulBuilder(
              builder: (context, setState) {
                setPage = setState;
                return PageView(
                  controller: controller,
                  physics: const NeverScrollableScrollPhysics(),
                  children: MainWindowScreenState.excludeOffscreenPagesFromFocus(
                    [
                      KeepAlivePage(
                        key: const ValueKey('reading'),
                        child: Material(
                          // כמו בתצוגה המשולבת: התפריט של Flutter ריק בדסקטופ.
                          child: DragPreservingSelectionArea(
                            contextMenuBuilder: (context, _) =>
                                const SizedBox.shrink(),
                            onSelectionChanged: (content) =>
                                selected = content?.plainText,
                            child: const Center(
                              child: ItemSelectionContainer(
                                child: Text(
                                  _verse,
                                  textDirection: TextDirection.rtl,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const KeepAlivePage(
                        key: ValueKey('settings'),
                        child: Center(child: Text('הגדרות')),
                      ),
                    ],
                    currentIndex,
                  ),
                );
              },
            ),
          ),
        ),
      );

      // בחירת הפסוק בגרירת עכבר, ואז קליק ימני על הבחירה.
      final rect = tester.getRect(find.text(_verse));
      final drag = await tester.startGesture(
        rect.centerRight - const Offset(2, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await drag.moveTo(rect.centerLeft + const Offset(2, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      await tester.tapAt(rect.center, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(selected, _verse);

      // מעבר להגדרות ושינוי הגדרה שבונה מחדש את האפליקציה.
      setPage(() => currentIndex = 1);
      controller.jumpToPage(1);
      await tester.pumpAndSettle();
      seed.value = Colors.red;
      await tester.pumpAndSettle();

      // חזרה לעיון.
      setPage(() => currentIndex = 0);
      controller.jumpToPage(0);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      for (final follower in tester.widgetList<CompositedTransformFollower>(
        find.byType(CompositedTransformFollower),
      )) {
        expect(follower.offset.isFinite, isTrue);
      }
      // הבחירה נשמרת; רק הסרגל (הריק בדסקטופ) הוסר.
      expect(selected, _verse);
    },
  );
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/text_book/view/selection/drag_preserving_selection.dart';
import 'package:otzaria/widgets/selection/item_selection_container.dart';

import '../../test_helpers/second_test_view.dart';

const _verse = 'ויגש אליו יהודה ויאמר בי אדני';

/// issue #7959: בחירה פתוחה אחרי קליק ימני, מעבר להגדרות, שינוי שבונה מחדש את
/// האפליקציה, וחזרה לעיון — כל פריים זרק "Matrix4 entries must be finite".
void main() {
  for (final axis in Axis.values) {
    final legacy = axis == Axis.vertical;
    testWidgets(
      'חזרה לעיון עם בחירה אחרי בנייה מחדש מחוץ למסך לא זורקת (${axis.name})',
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
                    scrollDirection: axis,
                    physics: const NeverScrollableScrollPhysics(),
                    children:
                        MainWindowScreenState.excludeOffscreenPagesFromFocus(
                          [
                            KeepAlivePage(
                              key: const ValueKey('reading'),
                              child: Material(
                                // כמו בתצוגה המשולבת: התפריט של Flutter ריק בדסקטופ.
                                child: DragPreservingSelectionArea(
                                  selectionControls: legacy
                                      ? emptyTextSelectionControls
                                      : null,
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
        // הידיות עצמן עטופות ב־FadeTransition ונשארות עם הבחירה.
        final toolbar = find.byWidgetPredicate(
          (widget) =>
              widget is CompositedTransformFollower &&
              widget.child is! FadeTransition,
        );
        expect(toolbar, findsOneWidget);

        // מעבר להגדרות ושינוי הגדרה שבונה מחדש את האפליקציה.
        setPage(() => currentIndex = 1);
        controller.jumpToPage(1);
        await tester.pumpAndSettle();
        expect(toolbar, findsNothing);
        seed.value = Colors.red;
        await tester.pumpAndSettle();

        // חזרה לעיון.
        setPage(() => currentIndex = 0);
        controller.jumpToPage(0);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(toolbar, findsNothing);
        // הבחירה נשמרת; רק הסרגל (הריק בדסקטופ) הוסר.
        expect(selected, _verse);
        await tester.tapAt(rect.center, buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(toolbar, findsOneWidget);
        expect(
          tester.widget<CompositedTransformFollower>(toolbar).offset.isFinite,
          isTrue,
        );
      },
    );
  }

  for (final otherWindow in [false, true]) {
    final owner = otherWindow ? 'חלון אחר' : 'דיאלוג';
    testWidgets('הסתרת עמוד משאירה את הסרגל של $owner', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final pageController = PageController();
      addTearDown(pageController.dispose);
      late StateSetter setPage;
      var currentIndex = 0;
      final field = find.byType(TextField);
      final marker = find.text('סרגל של $owner');
      final editor = Material(
        child: Center(
          child: TextField(
            contextMenuBuilder: (_, _) => Center(child: Text('סרגל של $owner')),
          ),
        ),
      );
      final reader = MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setPage = setState;
            return PageView(
              controller: pageController,
              children: MainWindowScreenState.excludeOffscreenPagesFromFocus(
                const [
                  KeepAlivePage(child: SizedBox.expand()),
                  KeepAlivePage(child: SizedBox.expand()),
                ],
                currentIndex,
              ),
            );
          },
        ),
      );
      if (otherWindow) {
        await tester.pumpWidget(
          ViewCollection(
            views: [
              View(view: tester.view, child: reader),
              View(
                view: SecondTestView(tester.view),
                child: MaterialApp(home: editor),
              ),
            ],
          ),
          wrapWithView: false,
        );
      } else {
        await tester.pumpWidget(reader);
        final host = tester.element(find.byType(PageView));
        unawaited(showDialog<void>(context: host, builder: (_) => editor));
        await tester.pumpAndSettle();
      }

      await tester.tap(
        field,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(marker, findsOneWidget);

      setPage(() => currentIndex = 1);
      pageController.jumpToPage(1);
      await tester.pumpAndSettle();
      expect(marker, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

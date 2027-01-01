import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';

/// המעבר בין שני עמודי החלון הראשי: עיון (0) והגדרות (1).
void main() {
  group('shouldResyncMainPage', () {
    test('PageView שהתאפס לעיון בעוד המצב "הגדרות" — מסונכרן מחדש', () {
      expect(
        shouldResyncMainPage(targetPage: 1, cachedPage: 1, shownPage: 0),
        isTrue,
      );
    });

    test('מוצג ומסומן על היעד — אין מה לעשות', () {
      expect(
        shouldResyncMainPage(targetPage: 1, cachedPage: 1, shownPage: 1),
        isFalse,
      );
      expect(
        shouldResyncMainPage(targetPage: 1, cachedPage: 1, shownPage: null),
        isFalse,
      );
    });

    test('המצב הלוגי פיגר אחרי ה-controller — מסונכרן', () {
      expect(
        shouldResyncMainPage(targetPage: 1, cachedPage: 0, shownPage: 1),
        isTrue,
      );
    });
  });

  group('excludeOffscreenPagesFromFocus', () {
    Future<PageController> pumpPages(
      WidgetTester tester, {
      required bool exclude,
    }) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      Widget page(String name) => KeepAlivePage(
        key: ValueKey(name),
        child: Column(
          children: [
            for (var i = 0; i < 3; i++)
              TextButton(onPressed: () {}, child: Text('$name $i')),
          ],
        ),
      );
      final pages = [page('reading'), page('settings')];
      await tester.pumpWidget(
        MaterialApp(
          home: PageView(
            controller: controller,
            physics: const NeverScrollableScrollPhysics(),
            children: exclude
                ? MainWindowScreenState.excludeOffscreenPagesFromFocus(pages, 0)
                : pages,
          ),
        ),
      );
      // בונים את ההגדרות פעם אחת, כמו אחרי ביקור בהן.
      controller.jumpToPage(1);
      await tester.pump();
      controller.jumpToPage(0);
      await tester.pumpAndSettle();
      return controller;
    }

    Future<void> pressTabs(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
    }

    testWidgets('בלי ההחרגה Tab גולל לעמוד חי שמחוץ למסך (בקרה)', (
      tester,
    ) async {
      final controller = await pumpPages(tester, exclude: false);
      await pressTabs(tester);
      expect(controller.page, isNot(0));
    });

    testWidgets('Tab נשאר בעמוד המוצג (issue #1349)', (tester) async {
      final controller = await pumpPages(tester, exclude: true);
      await pressTabs(tester);
      expect(controller.page, 0);
    });
  });

  group('פוקוס לשדה בעמוד היעד של המעבר (issue #1723)', () {
    late FocusNode searchNode;
    late StateSetter setHostState;
    var currentIndex = 0;

    Future<void> pumpHost(WidgetTester tester) async {
      currentIndex = 0;
      searchNode = FocusNode();
      addTearDown(searchNode.dispose);
      final controller = PageController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return PageView(
                controller: controller,
                physics: const NeverScrollableScrollPhysics(),
                children: MainWindowScreenState.excludeOffscreenPagesFromFocus(
                  [
                    const KeepAlivePage(
                      key: ValueKey('reading'),
                      child: SizedBox.expand(),
                    ),
                    KeepAlivePage(
                      key: const ValueKey('settings'),
                      child: Material(child: TextField(focusNode: searchNode)),
                    ),
                  ],
                  currentIndex,
                ),
              );
            },
          ),
        ),
      );
      controller.jumpToPage(1);
      await tester.pump();
      controller.jumpToPage(0);
      await tester.pumpAndSettle();
    }

    void showSettings() => setHostState(() => currentIndex = 1);

    testWidgets('בקשה באותו אירוע שבו העמוד מתחלף נדחית (בקרה)', (
      tester,
    ) async {
      await pumpHost(tester);
      showSettings();
      searchNode.requestFocus();
      await tester.pump();
      expect(searchNode.hasFocus, isFalse);
    });

    testWidgets('אחרי החלפת העמוד השדה מקבל פוקוס', (tester) async {
      await pumpHost(tester);
      showSettings();
      unawaited(
        MainWindowScreenState.afterPageBecomesCurrent(
          Future<void>.value(),
        ).then((_) => searchNode.requestFocus()),
      );
      await tester.pump();
      await tester.pump();
      expect(searchNode.hasFocus, isTrue);
    });

    testWidgets('במעבר עם החלקה — רק אחרי שהיא מסתיימת', (tester) async {
      await pumpHost(tester);
      final slide = Completer<void>();
      unawaited(
        MainWindowScreenState.afterPageBecomesCurrent(
          slide.future,
        ).then((_) => searchNode.requestFocus()),
      );
      await tester.pump();
      expect(searchNode.hasFocus, isFalse);
      // סוף ההחלקה: העמוד הופך לנוכחי רק עכשיו.
      showSettings();
      slide.complete();
      await tester.pump();
      await tester.pump();
      expect(searchNode.hasFocus, isTrue);
    });
  });
}

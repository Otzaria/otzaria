import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/view/plugin_tab_page.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/view/tab_swipe_detector.dart';

import '../../test_helpers/stub_tabs_bloc.dart';

/// issue #3640: ב-Windows וב-Linux ה-WebView של תוסף מקבל את הקלט דרך
/// [Listener] ואינו משתתף בזירת המחוות, ולכן גלילה אופקית של תפריט בתוסף
/// העבירה גם כרטיסייה. ה-[Listener] כאן מחליף את ה-WebView: בחצי השמאלי
/// תפריט שנגלל לרוחב, בימני תוכן סטטי. הדף עונה באיחור, כמו ה-bridge.
void main() {
  const menu = Offset(300, 400);
  const staticText = Offset(900, 400);
  late PageController controller;
  late int webViewEvents;

  bool scrollsAt(Offset position) => position.dx < 600;

  Future<void> pumpPluginTabs(
    WidgetTester tester, {
    required Duration answerDelay,
  }) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    webViewEvents = 0;
    controller = PageController(initialPage: 1);
    addTearDown(controller.dispose);
    final tabs = [
      for (final id in ['a', 'b', 'c']) ToolTab(toolId: id, title: id),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<TabsBloc>.value(
          value: StubTabsBloc(TabsState(tabs: tabs, currentTabIndex: 1)),
          child: TabSwipeDetector(
            controller: controller,
            onActiveChanged: (_) {},
            child: PageView(
              controller: controller,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (var i = 0; i < 3; i++)
                  buildPluginTabBody(
                    webView: Listener(
                      onPointerPanZoomUpdate: (_) => webViewEvents++,
                      onPointerMove: (_) => webViewEvents++,
                      child: const ColoredBox(color: Colors.white),
                    ),
                    loading: false,
                    scrollsHorizontallyAt: (position) =>
                        Future.delayed(answerDelay, () => scrollsAt(position)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// [steps] עדכונים של 30px כל [step]; הזמן עובר באמת, כדי שתשובה מושהית
  /// תגיע באמצע המחווה או אחריה.
  Future<void> swipe(
    WidgetTester tester,
    PointerDeviceKind kind,
    Offset at, {
    int steps = 8,
    Duration step = const Duration(milliseconds: 20),
  }) async {
    if (kind == PointerDeviceKind.trackpad) {
      final gesture = await tester.createGesture(kind: kind);
      await gesture.panZoomStart(at, timeStamp: Duration.zero);
      for (var i = 1; i <= steps; i++) {
        await tester.pump(step);
        await gesture.panZoomUpdate(
          at,
          pan: Offset(-30.0 * i, 0),
          timeStamp: step * i,
        );
      }
      await gesture.panZoomEnd(timeStamp: step * steps);
    } else {
      final gesture = await tester.startGesture(at, kind: kind);
      for (var i = 1; i <= steps; i++) {
        await tester.pump(step);
        await gesture.moveBy(const Offset(-30, 0), timeStamp: step * i);
      }
      await gesture.up(timeStamp: step * steps);
    }
    await tester.pumpAndSettle();
  }

  final desktop = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.linux,
  });

  for (final kind in [PointerDeviceKind.trackpad, PointerDeviceKind.touch]) {
    // 10ms — התשובה לפני שההחלקה זכתה; 60ms — אחרי שהיא כבר הזיזה את הכרטיסייה.
    for (final delay in [10, 60]) {
      testWidgets(
        'גלילת תפריט אופקי בתוסף אינה מעבירה כרטיסייה (${kind.name}, ${delay}ms)',
        (tester) async {
          await pumpPluginTabs(
            tester,
            answerDelay: Duration(milliseconds: delay),
          );
          await swipe(tester, kind, menu);
          expect(controller.page, 1);
          expect(webViewEvents, greaterThan(0));
        },
        variant: desktop,
      );
    }

    // הסקירה של PR #6685: החלקה קצרה מעל תוכן סטטי נבלעה כשתשובת `false`
    // הגיעה אחרי סוף המחווה (90px, תשובה אחרי 60ms).
    testWidgets(
      'החלקה קצרה מעל תוכן סטטי עוברת כרטיסייה גם כשהתשובה מאחרת (${kind.name})',
      (tester) async {
        await pumpPluginTabs(
          tester,
          answerDelay: const Duration(milliseconds: 60),
        );
        await swipe(
          tester,
          kind,
          staticText,
          steps: 3,
          step: const Duration(milliseconds: 10),
        );
        expect(controller.page, 2);
      },
      variant: desktop,
    );

    testWidgets(
      'תשובה ישנה על תפריט אינה מכריעה את המחווה הבאה (${kind.name})',
      (tester) async {
        await pumpPluginTabs(
          tester,
          answerDelay: const Duration(milliseconds: 60),
        );
        // תשובת ה"כן" של המחווה הזו מגיעה רק אחרי שהיא הסתיימה.
        await swipe(
          tester,
          kind,
          menu,
          steps: 3,
          step: const Duration(milliseconds: 10),
        );
        // ה-bloc בבדיקה אינו מחליף כרטיסייה; חוזרים לכרטיסייה האמצעית.
        controller.jumpToPage(1);
        await tester.pumpAndSettle();
        await swipe(tester, kind, staticText);
        expect(controller.page, 2);
      },
      variant: desktop,
    );
  }
}

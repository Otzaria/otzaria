import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';

// גובה לפי התוכן: הפאנל נגמר עם התוכן ולא עובר את הגובה המלא, הידית נצמדת
// לגובה שלו, ומה שמתחתיו נשאר לחיץ לסגירה.

const _window = Size(800, 600);
const _fullHeight = 600.0 - 10 - 12;

void main() {
  late int closed;

  Future<void> pump(
    WidgetTester tester, {
    bool fit = false,
    double contentHeight = 200,
    bool isOpen = true,
    bool defer = false,
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = _window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: ContextOverlayPanel(
            isOpen: isOpen,
            onClose: () => closed++,
            alignment: AlignmentDirectional.centerStart,
            contentPadding: EdgeInsets.zero,
            deferChildBuildOnOpen: defer,
            fitContentHeight: fit,
            child: SizedBox(height: contentHeight),
          ),
        ),
      ),
    );
  }

  setUp(() => closed = 0);

  Rect panelRect(WidgetTester tester) =>
      tester.getRect(find.byType(FloatingPanel));

  testWidgets('ברירת המחדל ממלאת את האזור', (tester) async {
    await pump(tester);
    expect(panelRect(tester).top, 10);
    expect(panelRect(tester).height, _fullHeight);
  });

  testWidgets('בגובה מלא הפאנל עוקב מיד אחרי שינוי גודל החלון', (tester) async {
    await pump(tester, fit: true);
    await pump(tester);
    await tester.pumpAndSettle();
    for (final height in [900.0, 400.0]) {
      tester.view.physicalSize = Size(_window.width, height);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(panelRect(tester).height, height - 10 - 12);
    }
  });

  testWidgets('הפאנל והידית בגובה התוכן, ולא יותר מהגובה המלא', (tester) async {
    await pump(tester, fit: true);
    expect(panelRect(tester).top, 10);
    expect(panelRect(tester).height, 200);
    final handle = tester.getRect(find.byType(ResizableDragHandle));
    expect(handle.top, 10);
    expect(handle.height, 200);

    await pump(tester, fit: true, contentHeight: 5000);
    await tester.pumpAndSettle();
    expect(panelRect(tester).height, _fullHeight);
  });

  testWidgets('לחיצה בשטח שמתחת לפאנל סוגרת', (tester) async {
    await pump(tester, fit: true);
    final panel = panelRect(tester);
    await tester.tapAt(panel.center);
    expect(closed, 0);
    await tester.tapAt(Offset(panel.center.dx, panel.bottom + 60));
    expect(closed, 1);
  });

  testWidgets('בפתיחה הפאנל מופיע מיד בגובה הנכון', (tester) async {
    for (final defer in [false, true]) {
      await pump(tester, fit: true, isOpen: false, defer: defer);
      await tester.pumpAndSettle();
      await pump(tester, fit: true, defer: defer);
      await tester.pump();
      expect(panelRect(tester).height, 200, reason: 'defer: $defer');
      await tester.pump(const Duration(milliseconds: 50));
      expect(panelRect(tester).height, 200, reason: 'defer: $defer');
    }
  });

  testWidgets('מעבר בין גובה תוכן לגובה מלא מונפש לשני הכיוונים', (
    tester,
  ) async {
    final between = allOf(greaterThan(200.0), lessThan(_fullHeight));
    await pump(tester, fit: true);
    await pump(tester, fit: false);
    await tester.pump(const Duration(milliseconds: 60));
    expect(panelRect(tester).height, between);
    await tester.pumpAndSettle();
    expect(panelRect(tester).height, _fullHeight);

    await pump(tester, fit: true);
    await tester.pump(const Duration(milliseconds: 60));
    expect(panelRect(tester).height, between);
    await tester.pumpAndSettle();
    expect(panelRect(tester).height, 200);
  });

  testWidgets('בהפחתת אנימציות הגובה מתחלף מיד', (tester) async {
    await pump(tester, fit: true, reduceMotion: true);
    await pump(tester, fit: false, reduceMotion: true);
    await tester.pump(const Duration(milliseconds: 16));
    expect(panelRect(tester).height, _fullHeight);
  });
}

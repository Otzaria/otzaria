// רוחב חלוניות הצד והתפריטים במצומצם לפי רוחב החלון: מה מצטמצם, מה לא, ומה
// נשמר כשהמשתמש גורר.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

const _pane = Key('pane');
const _main = Key('main');

Widget _app(bool compact, Widget child, {double textScale = 1}) => MaterialApp(
  theme: AppThemeData.light(
    ColorScheme.fromSeed(seedColor: Colors.brown),
    compactMenuMode: compact,
  ),
  themeAnimationDuration: Duration.zero,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: child),
  ),
);

void _window(WidgetTester tester, double width) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(width, 700);
  addTearDown(tester.view.reset);
}

Widget _sidePane({
  double width = 300,
  bool followsDensity = true,
  ValueChanged<double>? onWidth,
}) => AdaptiveSidePane(
  isOpen: true,
  followsDensity: followsDensity,
  paneWidth: width,
  minPaneWidth: 200,
  maxPaneWidth: 600,
  minMainContentWidth: 200,
  attachToTopEdge: true,
  isResizable: onWidth != null,
  onPaneWidthChanged: onWidth,
  onClose: () {},
  mainContent: const SizedBox.expand(key: _main),
  paneContent: const SizedBox.expand(key: _pane),
);

double _width(WidgetTester tester, Key key) =>
    tester.getSize(find.byKey(key)).width;

void main() {
  group('AdaptiveSidePane', () {
    for (final (window, compact, scale, expected) in [
      (800.0, true, 1.0, 225.0),
      (839.0, true, 1.0, 225.0),
      (840.0, true, 1.0, 225.0),
      // באמצע הדרך מ-840 ל-1200, באמצע הדרך מ-225 ל-300.
      (1020.0, true, 1.0, 262.5),
      (1280.0, true, 1.0, 300.0),
      (800.0, false, 1.0, 300.0),
      (800.0, true, 1.2, 270.0),
      (800.0, true, 2.0, 300.0),
    ]) {
      testWidgets('חלון $window, מצומצם=$compact, טקסט $scale: $expected', (
        tester,
      ) async {
        _window(tester, window);
        await tester.pumpWidget(_app(compact, _sidePane(), textScale: scale));
        await tester.pumpAndSettle();
        expect(_width(tester, _pane), closeTo(expected, .5));
        // הרוחב שקורא ה-PDF מעגן לפיו את ראש העמוד בזמן הפתיחה.
        expect(
          AdaptiveSidePane.displayedWidth(
            tester.element(find.byKey(_main)),
            300,
          ),
          closeTo(window - _width(tester, _main), .1),
        );
      });
    }

    testWidgets('הגדלת החלון לא מצמצמת את התוכן ולא מעבירה חלונית אל מעליו', (
      tester,
    ) async {
      // רק המקום שליד החלונית: כל עוד היא לצידו, הוא לא קטן בשום צעד.
      var previous = 0.0;
      for (var window = 820.0; window <= 1220; window += 4) {
        _window(tester, window);
        await tester.pumpWidget(_app(true, _sidePane(width: 400)));
        await tester.pumpAndSettle();
        final main = _width(tester, _main);
        expect(main, greaterThanOrEqualTo(previous), reason: 'חלון $window');
        expect(
          main + _width(tester, _pane),
          closeTo(window, 1.5),
          reason: 'לצד התוכן בחלון $window',
        );
        previous = main;
      }
    });

    testWidgets('חלונית של תוכן ספר לא מצטמצמת', (tester) async {
      _window(tester, 800);
      await tester.pumpWidget(_app(true, _sidePane(followsDensity: false)));
      await tester.pumpAndSettle();
      expect(_width(tester, _pane), 300);
    });

    testWidgets('גרירה: המסך מקבל את הרוחב הרגיל, והוא נשמר במעבר צפיפות', (
      tester,
    ) async {
      _window(tester, 800);
      var stored = 300.0;
      Widget build(bool compact) => _app(
        compact,
        StatefulBuilder(
          builder: (context, setState) => _sidePane(
            width: stored,
            onWidth: (w) => setState(() => stored = w),
          ),
        ),
      );
      await tester.pumpWidget(build(true));
      await tester.pumpAndSettle();
      final before = _width(tester, _pane);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ResizableDragHandle)),
      );
      // החלונית מימין: גרירה שמאלה מרחיבה.
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(-35, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      final after = _width(tester, _pane);
      expect(after, greaterThan(before + 30));
      expect(stored, closeTo(after / 0.75, .5));

      await tester.pumpWidget(build(false));
      await tester.pumpAndSettle();
      expect(_width(tester, _pane), closeTo(stored, .5));
    });

    testWidgets('מעבר הסף בזמן שהחלונית פתוחה משנה את הרוחב מיד', (
      tester,
    ) async {
      _window(tester, 1300);
      await tester.pumpWidget(_app(true, _sidePane()));
      await tester.pumpAndSettle();
      expect(_width(tester, _pane), 300);
      tester.view.physicalSize = const Size(820, 700);
      await tester.pumpAndSettle();
      expect(_width(tester, _pane), 225);
    });
  });

  testWidgets('ContextOverlayPanel צר יותר במצומצם בחלון צר', (tester) async {
    for (final (window, expected) in [(800.0, 263.0), (1280.0, 350.0)]) {
      _window(tester, window);
      await tester.pumpWidget(
        _app(
          true,
          ContextOverlayPanel(
            isOpen: true,
            onClose: () {},
            contentPadding: EdgeInsets.zero,
            child: const SizedBox.expand(key: _pane),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_width(tester, _pane), closeTo(expected, 1));
    }
  });

  testWidgets('תפריט קופץ במצומצם צמוד לתוכן, והתווית לא נחתכת', (
    tester,
  ) async {
    Future<double> menuWidth({required bool compact}) async {
      _window(tester, 800);
      await tester.pumpWidget(
        _app(
          compact,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showAnchoredAppMenu<int>(
                context: context,
                anchorContext: context,
                itemsBuilder: (_) => const [
                  PopupMenuItem(
                    value: 1,
                    child: Text(
                      'העתק את הקטע עם כותרת',
                      key: Key('label'),
                      softWrap: false,
                    ),
                  ),
                ],
              ),
              child: const Text('פתח'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
      final width = tester
          .getSize(
            find
                .ancestor(
                  of: find.byKey(const Key('label')),
                  matching: find.byType(IntrinsicWidth),
                )
                .last,
          )
          .width;
      Navigator.of(tester.element(find.byKey(const Key('label')))).pop();
      await tester.pumpAndSettle();
      return width;
    }

    final regular = await menuWidth(compact: false);
    final compact = await menuWidth(compact: true);
    expect(regular % 56, 0);
    expect(compact, lessThan(regular));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

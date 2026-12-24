import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/view/pane_drop_geometry.dart';
import 'package:otzaria/tabs/view/pane_drop_target.dart';

class _LeafTab extends OpenedTab {
  _LeafTab(super.title);

  /// stub חסר state — אין מה לשכפל.
  @override
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'type': '_LeafTab', 'title': title};
}

/// תופס את הקריאות ל-onDrop של המטרה הנבדקת.
class _DropLog {
  OpenedTab? dropped;
  PaneDropSide? side;
  int count = 0;

  void record(OpenedTab tab, PaneDropSide droppedSide) {
    dropped = tab;
    side = droppedSide;
    count++;
  }
}

/// יעד ההפלה של אזור הקריאה: מתי הוא מקבל גרירה, לאיזה צד, ומה הוא מציג
/// תוך כדי.
void main() {
  const paneKey = Key('pane');
  const handleKey = Key('handle');

  Widget host({
    required _DropLog log,
    required OpenedTab dragged,
    OpenedTab? tab,
    TextDirection textDirection = TextDirection.rtl,
    double paneWidth = 800,
    TargetPlatform platform = TargetPlatform.windows,
    bool Function(OpenedTab dragged)? canDropToNewWindow,
    void Function(OpenedTab dragged)? onDropToNewWindow,
  }) {
    return MaterialApp(
      theme: ThemeData(platform: platform),
      home: Directionality(
        textDirection: textDirection,
        child: Scaffold(
          body: Column(
            children: [
              Draggable<OpenedTab>(
                data: dragged,
                feedback: const SizedBox(
                  width: 40,
                  height: 20,
                  child: ColoredBox(color: Color(0xFF000000)),
                ),
                child: const SizedBox(
                  key: handleKey,
                  width: 40,
                  height: 20,
                  child: ColoredBox(color: Color(0xFF888888)),
                ),
              ),
              Expanded(
                child: Center(
                  child: SizedBox(
                    width: paneWidth,
                    child: PaneDropTarget(
                      key: paneKey,
                      tab: tab ?? _LeafTab('יעד'),
                      onDrop: log.record,
                      canDropToNewWindow: canDropToNewWindow,
                      onDropToNewWindow: onDropToNewWindow,
                      child: const ColoredBox(
                        color: Color(0xFFEEEEEE),
                        child: SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// גוררת מהידית אל [target] ומשחררת שם.
  Future<void> dragTo(WidgetTester tester, Offset target) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(handleKey)),
    );
    await tester.pump();
    await gesture.moveTo(target);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  /// גוררת מעל היעד בלי לשחרר, כדי לבדוק את החיווי.
  Future<TestGesture> hoverOver(WidgetTester tester, Offset target) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(handleKey)),
    );
    await tester.pump();
    await gesture.moveTo(target);
    await tester.pump();
    return gesture;
  }

  Rect paneRect(WidgetTester tester) => tester.getRect(find.byKey(paneKey));

  group('בחירת הצד', () {
    testWidgets('שחרור בחצי הימני ב-RTL נותן את החלונית הראשונה', (
      tester,
    ) async {
      final log = _DropLog();
      final dragged = _LeafTab('נגרר');
      await tester.pumpWidget(host(log: log, dragged: dragged));

      final rect = paneRect(tester);
      await dragTo(tester, Offset(rect.right - 20, rect.center.dy));

      expect(log.count, 1);
      expect(log.dropped, same(dragged));
      expect(log.side, PaneDropSide.start);
    });

    testWidgets('שחרור בחצי השמאלי ב-RTL נותן את החלונית השנייה', (
      tester,
    ) async {
      final log = _DropLog();
      await tester.pumpWidget(host(log: log, dragged: _LeafTab('נגרר')));

      final rect = paneRect(tester);
      await dragTo(tester, Offset(rect.left + 20, rect.center.dy));

      expect(log.count, 1);
      expect(log.side, PaneDropSide.end);
    });

    testWidgets('גובה השחרור אינו משנה — אין יותר פיצול אנכי', (tester) async {
      final log = _DropLog();
      await tester.pumpWidget(host(log: log, dragged: _LeafTab('נגרר')));

      final rect = paneRect(tester);
      await dragTo(tester, Offset(rect.right - 20, rect.top + 8));

      expect(log.side, PaneDropSide.start);
    });

    testWidgets('ב-LTR הצדדים מתהפכים', (tester) async {
      final log = _DropLog();
      await tester.pumpWidget(
        host(
          log: log,
          dragged: _LeafTab('נגרר'),
          textDirection: TextDirection.ltr,
        ),
      );

      final rect = paneRect(tester);
      await dragTo(tester, Offset(rect.left + 20, rect.center.dy));

      expect(log.side, PaneDropSide.start);
    });
  });

  group('מתי ההפלה נדחית', () {
    testWidgets('טאב שכבר מפוצל אינו מקבל הפלות', (tester) async {
      final log = _DropLog();
      await tester.pumpWidget(
        host(
          log: log,
          dragged: _LeafTab('נגרר'),
          tab: CombinedTab(rightTab: _LeafTab('א'), leftTab: _LeafTab('ב')),
        ),
      );

      final rect = paneRect(tester);
      await dragTo(tester, rect.center);

      expect(log.count, 0);
    });

    testWidgets('גרירת טאב מפוצל אל טאב אחר נדחית', (tester) async {
      final log = _DropLog();
      await tester.pumpWidget(
        host(
          log: log,
          dragged: CombinedTab(
            rightTab: _LeafTab('א'),
            leftTab: _LeafTab('ב'),
          ),
        ),
      );

      final rect = paneRect(tester);
      await dragTo(tester, rect.center);

      expect(log.count, 0);
    });

    testWidgets('גרירת הטאב המוצג על עצמו נדחית', (tester) async {
      final log = _DropLog();
      final shown = _LeafTab('מוצג');
      await tester.pumpWidget(host(log: log, dragged: shown, tab: shown));

      final rect = paneRect(tester);
      await dragTo(tester, rect.center);

      expect(log.count, 0);
    });

    testWidgets('מסך צר מדי לשתי חלוניות קריאות אינו מתפצל', (tester) async {
      final log = _DropLog();
      await tester.pumpWidget(
        host(
          log: log,
          dragged: _LeafTab('נגרר'),
          paneWidth: minimumSplitPaneWidthFor(TargetPlatform.windows) - 1,
        ),
      );

      final rect = paneRect(tester);
      await dragTo(tester, rect.center);

      expect(log.count, 0);
    });

    testWidgets('רוחב הסף בעכבר מאפשר פיצול', (tester) async {
      final log = _DropLog();
      await tester.pumpWidget(
        host(
          log: log,
          dragged: _LeafTab('נגרר'),
          paneWidth: minimumSplitPaneWidthFor(TargetPlatform.windows),
        ),
      );

      await dragTo(tester, paneRect(tester).center);

      expect(log.count, 1);
    });

    testWidgets('רוחב הסף במגע מאפשר פיצול', (tester) async {
      final log = _DropLog();
      await tester.pumpWidget(
        host(
          log: log,
          dragged: _LeafTab('נגרר'),
          platform: TargetPlatform.android,
          paneWidth: minimumSplitPaneWidthFor(TargetPlatform.android),
        ),
      );

      await dragTo(tester, paneRect(tester).center);

      expect(log.count, 1);
    });
  });

  group('חיווי', () {
    Finder preview() => find.descendant(
      of: find.byKey(paneKey),
      matching: find.byType(AnimatedPositioned),
    );

    testWidgets('אין חיווי לפני שגוררים', (tester) async {
      await tester.pumpWidget(
        host(log: _DropLog(), dragged: _LeafTab('נגרר')),
      );

      expect(preview(), findsNothing);
    });

    testWidgets('החיווי מופיע בגרירה ונעלם בשחרור', (tester) async {
      await tester.pumpWidget(
        host(log: _DropLog(), dragged: _LeafTab('נגרר')),
      );

      final rect = paneRect(tester);
      final gesture = await hoverOver(
        tester,
        Offset(rect.right - 20, rect.center.dy),
      );
      expect(preview(), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(preview(), findsNothing);
    });

    testWidgets('החיווי תופס את החצי שאליו הספר ייכנס', (tester) async {
      await tester.pumpWidget(
        host(log: _DropLog(), dragged: _LeafTab('נגרר')),
      );

      final rect = paneRect(tester);
      final gesture = await hoverOver(
        tester,
        Offset(rect.right - 20, rect.center.dy),
      );
      await tester.pumpAndSettle();

      final previewRect = tester.getRect(preview());
      expect(previewRect.center.dx, greaterThan(rect.center.dx));
      expect(previewRect.width, closeTo(rect.width / 2, 1));

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('החיווי עובר לצד השני בתנועת המצביע', (tester) async {
      await tester.pumpWidget(
        host(log: _DropLog(), dragged: _LeafTab('נגרר')),
      );

      final rect = paneRect(tester);
      final gesture = await hoverOver(
        tester,
        Offset(rect.right - 20, rect.center.dy),
      );
      await tester.pumpAndSettle();
      final rightSide = tester.getRect(preview()).center.dx;

      await gesture.moveTo(Offset(rect.left + 20, rect.center.dy));
      await tester.pumpAndSettle();

      expect(tester.getRect(preview()).center.dx, lessThan(rightSide));

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('טאב מפוצל אינו מציג חיווי כלל', (tester) async {
      await tester.pumpWidget(
        host(
          log: _DropLog(),
          dragged: _LeafTab('נגרר'),
          tab: CombinedTab(rightTab: _LeafTab('א'), leftTab: _LeafTab('ב')),
        ),
      );

      final rect = paneRect(tester);
      final gesture = await hoverOver(tester, rect.center);
      await tester.pumpAndSettle();

      expect(preview(), findsNothing);

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('יציאה מהיעד מנקה את החיווי', (tester) async {
      await tester.pumpWidget(
        host(log: _DropLog(), dragged: _LeafTab('נגרר')),
      );

      final rect = paneRect(tester);
      final gesture = await hoverOver(tester, rect.center);
      expect(preview(), findsOneWidget);

      await gesture.moveTo(tester.getCenter(find.byKey(handleKey)));
      await tester.pump();
      expect(preview(), findsNothing);

      await gesture.up();
      await tester.pumpAndSettle();
    });
  });

  testWidgets('תוכן החלונית ממשיך להיות מוצג מתחת ליעד', (tester) async {
    await tester.pumpWidget(
      host(log: _DropLog(), dragged: _LeafTab('נגרר')),
    );

    expect(
      find.descendant(
        of: find.byKey(paneKey),
        matching: find.byType(ColoredBox),
      ),
      findsOneWidget,
    );
  });

  // #7119: כשאפשר לפתוח חלון חדש, רק החמישית החיצונית מכל צד מפצלת, ושחרור
  // בשאר אזור הקריאה פותח את הכרטיסייה בחלון חדש.
  group('שחרור באמצע פותח חלון חדש (issue #7119)', () {
    Finder preview() => find.descendant(
      of: find.byKey(paneKey),
      matching: find.byType(AnimatedPositioned),
    );

    Widget newWindowHost({
      required _DropLog log,
      required List<OpenedTab> opened,
      required OpenedTab dragged,
      OpenedTab? tab,
      TextDirection textDirection = TextDirection.rtl,
      double paneWidth = 800,
      bool allowed = true,
    }) => host(
      log: log,
      dragged: dragged,
      tab: tab,
      textDirection: textDirection,
      paneWidth: paneWidth,
      canDropToNewWindow: (_) => allowed,
      onDropToNewWindow: opened.add,
    );

    testWidgets('שחרור באמצע אזור הקריאה פותח חלון חדש ואינו מפצל', (
      tester,
    ) async {
      final log = _DropLog();
      final opened = <OpenedTab>[];
      final dragged = _LeafTab('נגרר');
      await tester.pumpWidget(
        newWindowHost(log: log, opened: opened, dragged: dragged),
      );

      final rect = paneRect(tester);
      // לפני כן: חצי ימין = פיצול. עכשיו גם 30% מהקצה הם "אמצע".
      for (final x in [
        rect.center.dx,
        rect.right - rect.width * 0.3,
        rect.left + rect.width * 0.3,
      ]) {
        await dragTo(tester, Offset(x, rect.center.dy));
      }

      expect(log.count, 0);
      expect(opened, [same(dragged), same(dragged), same(dragged)]);
    });

    testWidgets('שחרור בחמישית החיצונית מפצל לפי הצד, RTL ו-LTR', (
      tester,
    ) async {
      for (final direction in TextDirection.values) {
        final log = _DropLog();
        final opened = <OpenedTab>[];
        await tester.pumpWidget(
          newWindowHost(
            log: log,
            opened: opened,
            dragged: _LeafTab('נגרר'),
            textDirection: direction,
          ),
        );
        final rect = paneRect(tester);
        final edge = rect.width * kSplitDropEdgeFraction;
        // ה-Draggable של הבדיקה מדווח את פינת ה-feedback, 20 פיקסלים לפני
        // המצביע; הרצועה האמיתית מדווחת את המצביע עצמו.
        await dragTo(tester, Offset(rect.right - edge + 24, rect.center.dy));
        expect(
          log.side,
          direction == TextDirection.rtl
              ? PaneDropSide.start
              : PaneDropSide.end,
        );
        await dragTo(tester, Offset(rect.left + edge - 4, rect.center.dy));
        expect(
          log.side,
          direction == TextDirection.rtl
              ? PaneDropSide.end
              : PaneDropSide.start,
        );
        expect(log.count, 2, reason: '$direction');
        expect(opened, isEmpty, reason: '$direction');
      }
    });

    testWidgets('החיווי מוצג רק בקצה, ותופס את אותו חצי כמו קודם', (
      tester,
    ) async {
      await tester.pumpWidget(
        newWindowHost(
          log: _DropLog(),
          opened: [],
          dragged: _LeafTab('נגרר'),
        ),
      );
      final rect = paneRect(tester);

      final gesture = await hoverOver(tester, rect.center);
      await tester.pumpAndSettle();
      expect(preview(), findsNothing);

      await gesture.moveTo(Offset(rect.right - 10, rect.center.dy));
      await tester.pumpAndSettle();
      final previewRect = tester.getRect(preview());
      expect(previewRect.center.dx, greaterThan(rect.center.dx));
      expect(previewRect.width, closeTo(rect.width / 2, 1));

      await gesture.moveTo(rect.center);
      await tester.pumpAndSettle();
      expect(preview(), findsNothing);

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('בלי מקום לפיצול, הכרטיסייה המוצגת או טאב מפוצל: חלון חדש '
        'בכל השטח', (tester) async {
      final shown = _LeafTab('מוצג');
      for (final (name, dragged, tab, width) in [
        ('חלון צר', _LeafTab('נגרר'), null, 200.0),
        ('הכרטיסייה המוצגת עצמה', shown, shown, 800.0),
        (
          'טאב מפוצל',
          _LeafTab('נגרר'),
          CombinedTab(rightTab: _LeafTab('א'), leftTab: _LeafTab('ב')),
          800.0,
        ),
      ]) {
        final log = _DropLog();
        final opened = <OpenedTab>[];
        await tester.pumpWidget(
          newWindowHost(
            log: log,
            opened: opened,
            dragged: dragged,
            tab: tab,
            paneWidth: width,
          ),
        );
        final rect = paneRect(tester);
        await dragTo(tester, Offset(rect.right - 4, rect.center.dy));
        expect(log.count, 0, reason: name);
        expect(opened, [same(dragged)], reason: name);
      }
    });

    testWidgets('כשחלון חדש אינו מותר — פיצול לפי חצאים כמו קודם', (
      tester,
    ) async {
      final log = _DropLog();
      final opened = <OpenedTab>[];
      await tester.pumpWidget(
        newWindowHost(
          log: log,
          opened: opened,
          dragged: _LeafTab('נגרר'),
          allowed: false,
        ),
      );
      final rect = paneRect(tester);

      await dragTo(tester, Offset(rect.right - rect.width * 0.3, 300));
      expect(log.side, PaneDropSide.start);
      expect(opened, isEmpty);
    });

    testWidgets('כשחלון חדש אינו מותר והכרטיסייה היא המוצגת — כלום', (
      tester,
    ) async {
      final log = _DropLog();
      final opened = <OpenedTab>[];
      final shown = _LeafTab('מוצג');
      await tester.pumpWidget(
        newWindowHost(
          log: log,
          opened: opened,
          dragged: shown,
          tab: shown,
          allowed: false,
        ),
      );
      await dragTo(tester, paneRect(tester).center);
      expect(log.count, 0);
      expect(opened, isEmpty);
    });

    testWidgets('דיאלוג שנפתח מתחת לסמן לפני השחרור מבטל את ההפלה', (
      tester,
    ) async {
      final log = _DropLog();
      final opened = <OpenedTab>[];
      await tester.pumpWidget(
        newWindowHost(log: log, opened: opened, dragged: _LeafTab('נגרר')),
      );
      final gesture = await hoverOver(tester, paneRect(tester).center);
      showDialog<void>(
        context: tester.element(find.byKey(paneKey)),
        barrierDismissible: false,
        builder: (_) => const SizedBox(width: 10, height: 10),
      );
      await tester.pumpAndSettle();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(log.count, 0);
      expect(opened, isEmpty);
    });

    testWidgets('שחרור מעל דיאלוג אינו פותח חלון ואינו מפצל', (tester) async {
      final log = _DropLog();
      final opened = <OpenedTab>[];
      await tester.pumpWidget(
        newWindowHost(log: log, opened: opened, dragged: _LeafTab('נגרר')),
      );
      final rect = paneRect(tester);
      // הגרירה מתחילה, ואז נפתח דיאלוג (מחסום מודאלי) מעל אזור הקריאה.
      final gesture = await hoverOver(
        tester,
        tester.getCenter(find.byKey(handleKey)) + const Offset(0, 30),
      );
      showDialog<void>(
        context: tester.element(find.byKey(paneKey)),
        barrierDismissible: false,
        builder: (_) => const SizedBox(width: 10, height: 10),
      );
      await tester.pumpAndSettle();
      await gesture.moveTo(rect.center);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(log.count, 0);
      expect(opened, isEmpty);
    });
  });

  group('tabDropOpensNewWindow (issue #7119)', () {
    final a = _LeafTab('א');
    final b = _LeafTab('ב');
    tearDown(() {
      RunnerWindowChannel.debugSupportedOverride = null;
      TabDragPointer.kinds[a] = null;
    });

    test('כרטיסייה מהרצועה בגרירת עכבר, כשיש עוד כרטיסיות', () {
      RunnerWindowChannel.debugSupportedOverride = true;
      TabDragPointer.kinds[a] = PointerDeviceKind.mouse;
      expect(tabDropOpensNewWindow([a, b], a), isTrue);
    });

    test('הכרטיסייה היחידה של החלון — לא (#7715)', () {
      RunnerWindowChannel.debugSupportedOverride = true;
      TabDragPointer.kinds[a] = PointerDeviceKind.mouse;
      expect(tabDropOpensNewWindow([a], a), isFalse);
    });

    test('חלונית של טאב מפוצל, שאינה כרטיסייה ברצועה — לא', () {
      RunnerWindowChannel.debugSupportedOverride = true;
      TabDragPointer.kinds[a] = PointerDeviceKind.mouse;
      final pane = _LeafTab('חלונית');
      final combined = CombinedTab(rightTab: pane, leftTab: _LeafTab('ג'));
      expect(tabDropOpensNewWindow([combined, a], pane), isFalse);
      TabDragPointer.kinds[combined] = PointerDeviceKind.mouse;
      expect(tabDropOpensNewWindow([combined, a], combined), isTrue);
    });

    test('בלי ריבוי חלונות (טלפון, טאבלט, חלון יחיד) — לא', () {
      RunnerWindowChannel.debugSupportedOverride = false;
      TabDragPointer.kinds[a] = PointerDeviceKind.mouse;
      expect(tabDropOpensNewWindow([a, b], a), isFalse);
    });

    test('גרירה במגע או בעט — לא', () {
      RunnerWindowChannel.debugSupportedOverride = true;
      for (final kind in [
        PointerDeviceKind.touch,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      ]) {
        TabDragPointer.kinds[a] = kind;
        expect(tabDropOpensNewWindow([a, b], a), isFalse, reason: '$kind');
      }
    });
  });
}

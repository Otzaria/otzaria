import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/view/pane_drop_geometry.dart';
import 'package:otzaria/tabs/view/pane_drop_target.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/escape_layers.dart';

class _StubTab extends OpenedTab {
  _StubTab(super.title);

  /// stub חסר state — אין מה לשכפל.
  @override
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'type': '_StubTab', 'title': title};
}

/// תופס את פעולות הרצועה.
class _StripLog {
  OpenedTab? movedTab;
  int? newIndex;
  int moves = 0;
  int dragStarts = 0;
  int menusOpened = 0;
  int droppedOutside = 0;
  int tabBuilds = 0;

  void reorder(OpenedTab tab, int index) {
    movedTab = tab;
    newIndex = index;
    moves++;
  }
}

void main() {
  const stripKey = Key('strip');
  const paneKey = Key('pane');
  const tabWidth = 100.0;

  /// רצועה עם שלוש כרטיסיות, ולצדה חלונית קריאה שמקבלת גרירות.
  Widget host({
    required _StripLog log,
    required List<OpenedTab> tabs,
    void Function(OpenedTab, PaneDropSide)? onPaneDrop,
    ValueChanged<OpenedTab>? onShortDropInPlace,
    FocusOnKeyEventCallback? onPaneKeyEvent,
    TextDirection textDirection = TextDirection.rtl,
    bool requireLongPress = false,
    bool withContextMenu = false,
    bool scrollable = false,
    // רוחב הרצועה. ברירת המחדל צמודה לכרטיסיות, אך במסך אמיתי היא רחבה
    // מהן — ואז מדידה מול גבולותיה במקום מול השורה מטה את מיקום ההכנסה.
    double? stripWidth,
    List<double>? tabWidths,
  }) {
    final widths = tabWidths ?? [for (final _ in tabs) tabWidth];
    return MaterialApp(
      home: Directionality(
        textDirection: textDirection,
        child: Scaffold(
          body: Column(
            children: [
              SizedBox(
                key: stripKey,
                height: 40,
                width:
                    stripWidth ??
                    widths.fold<double>(0, (sum, width) => sum + width),
                child: ReadingTabStrip(
                  stripColor: const Color(0xFFF2EBE0),
                  tabs: tabs,
                  widths: widths,
                  requireLongPressToDrag: requireLongPress,
                  scrollable: scrollable,
                  onReorder: log.reorder,
                  allowsShortDropSelection: (_) => true,
                  onShortDropInPlace: onShortDropInPlace,
                  onDragStarted: (_, _, _) => log.dragStarts++,
                  onDroppedOutside: (_, _) => log.droppedOutside++,
                  tabBuilder: (tab, index, width) {
                    log.tabBuilds++;
                    final content = SizedBox(
                      width: width,
                      child: ColoredBox(
                        color: const Color(0xFFDDDDDD),
                        child: Center(child: Text(tab.title)),
                      ),
                    );
                    if (!withContextMenu) return content;
                    return AppContextMenuRegion(
                      menuBuilder: (_, _) {
                        log.menusOpened++;
                        return const [];
                      },
                      child: content,
                    );
                  },
                ),
              ),
              Expanded(
                child: PaneDropTarget(
                  key: paneKey,
                  tab: _StubTab('מוצג'),
                  onDrop: onPaneDrop ?? (_, _) {},
                  child: Focus(
                    autofocus: onPaneKeyEvent != null,
                    onKeyEvent: onPaneKeyEvent,
                    child: const ColoredBox(
                      color: Color(0xFFEEEEEE),
                      child: SizedBox.expand(),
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

  /// גוררת מכרטיסיה [from] אל [target] ומשחררת.
  Future<void> dragFrom(WidgetTester tester, String from, Offset target) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.text(from)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveTo(target);
    // יעד מחוץ לרצועה מקבל את הגרירה רק אחרי סף המשיכה (#7121).
    await tester.pump(kTabTearOutDelay);
    await gesture.up();
    await tester.pumpAndSettle();
  }

  group('סידור מחדש', () {
    testWidgets('גרירה שמאלה ב-RTL מזיזה את הכרטיסיה קדימה ברשימה', (
      tester,
    ) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(host(log: log, tabs: tabs));

      // ב-RTL הכרטיסיה הראשונה בימין; גרירת 'א' שמאלה מעבירה אותה אחרי 'ב'.
      await dragFrom(tester, 'א', tester.getCenter(find.text('ג')));

      expect(log.moves, 1);
      expect(log.movedTab, same(tabs[0]));
      expect(log.newIndex, greaterThan(0));
    });

    testWidgets('גרירה למקום שלא זז אינה שולחת סידור מחדש', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(host(log: log, tabs: tabs));

      await dragFrom(tester, 'ב', tester.getCenter(find.text('ב')));

      expect(log.moves, 0);
    });

    testWidgets('גרירה מגבול ב-RTL פועלת לפי תא ההכנסה', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      final selected = <OpenedTab>[];
      await tester.pumpWidget(
        host(
          log: log,
          tabs: tabs,
          tabWidths: const [10, 10, 10],
          onShortDropInPlace: selected.add,
        ),
      );

      final start = tester.getRect(find.byKey(ObjectKey(tabs[1]))).centerLeft;

      Future<void> dropAt(Offset delta) async {
        final mouse = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await mouse.moveBy(delta);
        await tester.pump();
        await mouse.up();
        await tester.pumpAndSettle();
      }

      await dropAt(const Offset(4, 0));
      expect(selected, [same(tabs[1])]);
      expect(log.moves, 0);

      await dropAt(const Offset(-11, 0));
      expect(log.moves, 1);
      expect(log.movedTab, same(tabs[1]));
      expect(log.newIndex, 2);
      expect(selected, [same(tabs[1])]);
    });

    testWidgets('היעד מדווח בקונבנציית הסרה-ואז-הכנסה', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(host(log: log, tabs: tabs));

      // גרירת הכרטיסיה האחרונה אל תחילת הרצועה (הקצה הימני ב-RTL).
      final strip = tester.getRect(find.byKey(stripKey));
      await dragFrom(tester, 'ג', Offset(strip.right - 4, strip.center.dy));

      expect(log.moves, 1);
      expect(log.movedTab, same(tabs[2]));
      expect(log.newIndex, 0, reason: 'הכרטיסיה עוברת לראש הרשימה');
    });

    testWidgets('רצועה רחבה מהכרטיסיות: הגרירה מסדרת לפי מקום המצביע', (
      tester,
    ) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      // המצב הרגיל במסך רחב: 3 כרטיסיות של 100 בתוך רצועה של 700. ב-RTL הן
      // צמודות לימין, וכל השטח הריק שמשמאלן נכנס לחישוב אם מודדים אותו.
      await tester.pumpWidget(host(log: log, tabs: tabs, stripWidth: 700));

      await dragFrom(tester, 'א', tester.getCenter(find.text('ג')));

      expect(log.moves, 1, reason: 'גרירה על כרטיסיה אחרת מסדרת מחדש');
      expect(log.movedTab, same(tabs[0]));
      expect(log.newIndex, 2, reason: "'א' עוברת אל מקומה של 'ג'");
    });

    testWidgets('רצועה רחבה: גרירה על עצמה אינה מזיזה', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(host(log: log, tabs: tabs, stripWidth: 700));

      await dragFrom(tester, 'ב', tester.getCenter(find.text('ב')));

      expect(log.moves, 0);
    });

    testWidgets('רצועה רחבה ב-LTR מסדרת לכיוון הנגדי', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(
        host(
          log: log,
          tabs: tabs,
          stripWidth: 700,
          textDirection: TextDirection.ltr,
        ),
      );

      // תחילת הרשימה ב-LTR היא הקצה השמאלי; מרכז הכרטיסיה הראשונה הוא
      // בדיוק הגבול שבו מיקום ההכנסה מתחלף.
      final strip = tester.getRect(find.byKey(stripKey));
      await dragFrom(tester, 'ג', Offset(strip.left + 4, strip.center.dy));

      expect(log.moves, 1);
      expect(log.newIndex, 0);
    });

    testWidgets('ב-LTR הכיוון מתהפך', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(
        host(log: log, tabs: tabs, textDirection: TextDirection.ltr),
      );

      final strip = tester.getRect(find.byKey(stripKey));
      await dragFrom(tester, 'ג', Offset(strip.left + 4, strip.center.dy));

      expect(log.moves, 1);
      expect(log.newIndex, 0);
    });

    testWidgets('רוחבים לא אחידים שומרים על יעד הגרירה ב-RTL', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(
        host(log: log, tabs: tabs, tabWidths: const [60, 140, 80]),
      );

      await dragFrom(tester, 'א', tester.getCenter(find.text('ג')));

      expect(log.moves, 1);
      expect(log.movedTab, same(tabs[0]));
      expect(log.newIndex, 2);
    });

    testWidgets('רוחבים לא אחידים שומרים על יעד הגרירה ב-LTR', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(
        host(
          log: log,
          tabs: tabs,
          tabWidths: const [60, 140, 80],
          textDirection: TextDirection.ltr,
        ),
      );

      final strip = tester.getRect(find.byKey(stripKey));
      await dragFrom(tester, 'ג', Offset(strip.left + 4, strip.center.dy));

      expect(log.moves, 1);
      expect(log.movedTab, same(tabs[2]));
      expect(log.newIndex, 0);
    });
  });

  group('חיווי מיקום ההכנסה', () {
    testWidgets('מעבר בין יעדי הכנסה אינו בונה מחדש את הכרטיסיות', (
      tester,
    ) async {
      const width = 28.0;
      final log = _StripLog();
      final tabs = List.generate(24, (i) => _StubTab('$i'));
      await tester.pumpWidget(
        host(
          log: log,
          tabs: tabs,
          textDirection: TextDirection.ltr,
          tabWidths: List.filled(tabs.length, width),
        ),
      );

      final strip = tester.getRect(find.byKey(stripKey));
      final initialBuilds = log.tabBuilds;
      expect(initialBuilds, greaterThanOrEqualTo(tabs.length));

      final lines = find.descendant(
        of: find.byType(ReadingTabStrip),
        matching: find.byType(DecoratedBox),
      );
      final before = lines.evaluate().length;
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('0')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 20));

      // בגרירה בתוך הרצועה הכרטיסיה עצמה עוקבת אחרי הסמן (#7121), בלי קו.
      for (final index in [4, 8, 12, 20]) {
        final x = strip.left + (index + 0.75) * width;
        await gesture.moveTo(Offset(x, strip.center.dy));
        await tester.pump();
        expect(lines, findsNWidgets(before));
        expect(tester.getCenter(find.text('0')).dx, moreOrLessEquals(x));
      }
      expect(log.tabBuilds, initialBuilds);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(log.movedTab, same(tabs[0]));
      expect(log.newIndex, 20);
      expect(lines, findsNWidgets(before));
      expect(log.tabBuilds, initialBuilds);
    });

    testWidgets('בגרירה בתוך הרצועה אין קו חיווי, והשכנה מפנה מקום', (
      tester,
    ) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב')];
      await tester.pumpWidget(host(log: log, tabs: tabs));

      Finder line() => find.descendant(
        of: find.byType(ReadingTabStrip),
        matching: find.byType(DecoratedBox),
      );
      final before = line().evaluate().length;
      final first = tester.getCenter(find.text('א'));
      final second = tester.getCenter(find.text('ב'));

      final gesture = await tester.startGesture(
        first,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveTo(second);
      await tester.pump();

      expect(line().evaluate().length, before);
      expect(tester.getCenter(find.text('ב')).dx, moreOrLessEquals(first.dx));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(line().evaluate().length, before);
    });
  });

  group('גרירה אל חלונית קריאה', () {
    testWidgets('שחרור מעל אזור הקריאה מפצל ואינו מסדר מחדש', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב')];
      OpenedTab? dropped;
      PaneDropSide? side;

      await tester.pumpWidget(
        host(
          log: log,
          tabs: tabs,
          onPaneDrop: (tab, droppedSide) {
            dropped = tab;
            side = droppedSide;
          },
        ),
      );

      // ב-RTL החצי השמאלי הוא החלונית השנייה.
      final pane = tester.getRect(find.byKey(paneKey));
      await dragFrom(tester, 'א', Offset(pane.left + 8, pane.center.dy));

      expect(dropped, same(tabs[0]), reason: 'ההפלה הגיעה אל אזור הקריאה');
      expect(side, PaneDropSide.end);
      expect(log.moves, 0, reason: 'שחרור מחוץ לרצועה אינו מסדר מחדש');
    });

    testWidgets('תחילת גרירה מדווחת פעם אחת', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב')];
      await tester.pumpWidget(host(log: log, tabs: tabs));

      final pane = tester.getRect(find.byKey(paneKey));
      await dragFrom(tester, 'א', pane.center);

      expect(log.dragStarts, 1);
    });
  });

  group('פלטפורמה', () {
    testWidgets('בדסקטופ הגרירה מיידית', (tester) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(log: log, tabs: [_StubTab('א'), _StubTab('ב')]),
      );

      expect(
        find.byWidgetPredicate((w) => w is Draggable<OpenedTab>),
        findsNWidgets(2),
      );
      expect(find.bySubtype<LongPressDraggable<OpenedTab>>(), findsNothing);
    });

    testWidgets('במגע נדרשת לחיצה ארוכה', (tester) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(
          log: log,
          tabs: [_StubTab('א'), _StubTab('ב')],
          requireLongPress: true,
        ),
      );

      expect(find.bySubtype<LongPressDraggable<OpenedTab>>(), findsNWidgets(2));
    });

    Future<void> touchLongPress(
      WidgetTester tester,
      String from, {
      Offset moveBy = Offset.zero,
    }) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(from)),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      if (moveBy != Offset.zero) {
        await gesture.moveBy(moveBy / 2);
        await tester.pump();
        await gesture.moveBy(moveBy / 2);
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('במגע: לחיצה ארוכה וגרירה מזיזות כרטיסיה שיש לה תפריט הקשר', (
      tester,
    ) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(
          log: log,
          tabs: [_StubTab('א'), _StubTab('ב'), _StubTab('ג')],
          requireLongPress: true,
          withContextMenu: true,
        ),
      );

      await touchLongPress(tester, 'א', moveBy: const Offset(-250, 0));

      expect(log.dragStarts, 1);
      expect(log.moves, 1);
      expect(log.menusOpened, 0);
    });

    testWidgets('במגע: לחיצה ארוכה ושחרור במקום פותחים את תפריט הכרטיסיה', (
      tester,
    ) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(
          log: log,
          tabs: [_StubTab('א'), _StubTab('ב'), _StubTab('ג')],
          requireLongPress: true,
          withContextMenu: true,
        ),
      );

      await touchLongPress(tester, 'ב');

      expect(log.menusOpened, 1);
      expect(log.moves, 0);
      expect(log.droppedOutside, 0);
    });

    testWidgets('החזקה ללא תזוזה בשפת רצועה נגללת אינה מזיזה כרטיסייה', (
      tester,
    ) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(
          log: log,
          tabs: List.generate(10, (index) => _StubTab('כרטיסייה ${index + 1}')),
          stripWidth: 200,
          requireLongPress: true,
          withContextMenu: true,
          scrollable: true,
        ),
      );
      final strip = tester.getRect(find.byKey(stripKey));
      final gesture = await tester.startGesture(
        Offset(strip.left + 3, strip.center.dy),
      );
      await tester.pump(kLongPressTimeout + const Duration(seconds: 1));

      final scrollableWidget = find.descendant(
        of: find.byKey(stripKey),
        matching: find.byType(Scrollable),
      );
      expect(
        tester.state<ScrollableState>(scrollableWidget).position.pixels,
        0,
      );
      expect(log.dragStarts, 0);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(log.menusOpened, 1);
      expect(log.moves, 0);
    });

    testWidgets('אצבע שנייה לפני תום ההשהיה אינה נגררת', (tester) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(
          log: log,
          tabs: [_StubTab('א'), _StubTab('ב')],
          requireLongPress: true,
          withContextMenu: true,
        ),
      );
      final center = tester.getCenter(find.text('א'));
      final first = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 100));
      final second = await tester.startGesture(center + const Offset(10, 0));
      await tester.pump(kLongPressTimeout);
      await second.moveBy(const Offset(0, 40));
      await tester.pump();
      expect(log.dragStarts, 0);
      await first.moveBy(const Offset(0, 40));
      await tester.pump();
      expect(log.dragStarts, 1);
      await second.up();
      await first.up();
      await tester.pumpAndSettle();
      expect(log.menusOpened, 0);
    });

    for (final moveBeforeCancel in [false, true]) {
      testWidgets('ביטול לחיצה ארוכה (תזוזה: $moveBeforeCancel) אינו הפלה', (
        tester,
      ) async {
        final log = _StripLog();
        await tester.pumpWidget(
          host(
            log: log,
            tabs: [_StubTab('א'), _StubTab('ב')],
            requireLongPress: true,
            withContextMenu: true,
          ),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('א')),
        );
        await tester.pump(kLongPressTimeout);
        if (moveBeforeCancel) {
          await gesture.moveBy(const Offset(0, 40));
          await tester.pump();
        }
        await gesture.cancel();
        await tester.pumpAndSettle();
        expect(log.dragStarts, moveBeforeCancel ? 1 : 0);
        expect(log.menusOpened, 0);
        expect(log.droppedOutside, 0);
      });
    }

    testWidgets('במגע: גרירה שחזרה לנקודת ההתחלה אינה פותחת תפריט', (
      tester,
    ) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(
          log: log,
          tabs: [_StubTab('א'), _StubTab('ב'), _StubTab('ג')],
          requireLongPress: true,
          withContextMenu: true,
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('ב')),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture.moveBy(const Offset(-80, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(log.menusOpened, 0);
    });

    testWidgets('במגע: אצבע שנייה באמצע גרירה אינה פותחת תפריט', (
      tester,
    ) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(
          log: log,
          tabs: [_StubTab('א'), _StubTab('ב'), _StubTab('ג')],
          requireLongPress: true,
          withContextMenu: true,
        ),
      );

      final start = tester.getCenter(find.text('א'));
      final first = await tester.startGesture(
        start,
        kind: PointerDeviceKind.touch,
        pointer: 7,
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      final second = await tester.startGesture(
        start,
        kind: PointerDeviceKind.touch,
        pointer: 8,
      );
      await tester.pump();
      await second.up();
      await tester.pump();
      await first.moveBy(const Offset(-125, 0));
      await tester.pump();
      await first.moveBy(const Offset(-125, 0));
      await tester.pump();
      await first.up();
      await tester.pumpAndSettle();

      expect(log.moves, 1);
      expect(log.menusOpened, 0);
    });
  });

  group('ציר אנכי', () {
    /// רצועה אנכית של שלוש כרטיסיות בגובה קבוע.
    Widget verticalHost({
      required _StripLog log,
      required List<OpenedTab> tabs,
      TextDirection textDirection = TextDirection.rtl,
      // גובה הרצועה. ברירת המחדל מכילה את כל הכרטיסיות; גובה קטן ממנה הופך
      // אותה לנגללת.
      double? stripHeight,
      void Function(OpenedTab, PaneDropSide)? onPaneDrop,
      void Function(OpenedTab, VoidCallback)? onDragStarted,
      VoidCallback? onDragFinished,
    }) {
      const itemHeight = 40.0;
      return MaterialApp(
        home: Directionality(
          textDirection: textDirection,
          child: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  key: stripKey,
                  width: 200,
                  height: stripHeight ?? tabs.length * itemHeight,
                  child: ReadingTabStrip(
                    stripColor: const Color(0xFFF2EBE0),
                    axis: Axis.vertical,
                    scrollable: true,
                    crossExtent: 200,
                    tabs: tabs,
                    widths: [for (final _ in tabs) itemHeight],
                    onReorder: log.reorder,
                    onDragStarted: (tab, cancel, _) {
                      log.dragStarts++;
                      onDragStarted?.call(tab, cancel);
                    },
                    onDragFinishedAnywhere: onDragFinished == null
                        ? null
                        : (_) => onDragFinished(),
                    tabBuilder: (tab, index, extent) => SizedBox(
                      height: extent,
                      child: ColoredBox(
                        color: const Color(0xFFDDDDDD),
                        child: Center(child: Text(tab.title)),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: PaneDropTarget(
                    key: paneKey,
                    tab: _StubTab('מוצג'),
                    onDrop: onPaneDrop ?? (_, _) {},
                    child: const ColoredBox(
                      color: Color(0xFFEEEEEE),
                      child: SizedBox.expand(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('גרירה מטה מעבירה את הכרטיסיה אחורה ברשימה', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(verticalHost(log: log, tabs: tabs));

      await dragFrom(tester, 'א', tester.getCenter(find.text('ג')));

      expect(log.moves, 1);
      expect(log.movedTab, same(tabs[0]));
      expect(log.newIndex, 2);
    });

    testWidgets('גרירה מעלה מעבירה את הכרטיסיה לראש הרשימה', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(verticalHost(log: log, tabs: tabs));

      final strip = tester.getRect(find.byKey(stripKey));
      await dragFrom(tester, 'ג', Offset(strip.center.dx, strip.top + 4));

      expect(log.moves, 1);
      expect(log.newIndex, 0);
    });

    testWidgets('הכיוון האנכי זהה ב-RTL וב-LTR — אין היפוך', (tester) async {
      final results = <TextDirection, int?>{};
      for (final direction in TextDirection.values) {
        final log = _StripLog();
        final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
        await tester.pumpWidget(
          verticalHost(log: log, tabs: tabs, textDirection: direction),
        );
        await dragFrom(tester, 'א', tester.getCenter(find.text('ג')));
        results[direction] = log.newIndex;
      }

      expect(results[TextDirection.rtl], 2);
      expect(
        results[TextDirection.ltr],
        results[TextDirection.rtl],
        reason: 'בציר אנכי הכיווניות אינה מהפכת את סדר הכרטיסיות',
      );
    });

    testWidgets('שחרור מעל אזור הקריאה מפצל ואינו מסדר מחדש', (tester) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב')];
      await tester.pumpWidget(verticalHost(log: log, tabs: tabs));

      await dragFrom(tester, 'א', tester.getCenter(find.byKey(paneKey)));

      expect(log.moves, 0);
      expect(log.dragStarts, 1);
    });

    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.stylus]) {
      testWidgets('משיכה לרוחב ברצועה האנכית מאפשרת פיצול ב־$kind', (
        tester,
      ) async {
        final log = _StripLog();
        final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
        OpenedTab? dropped;
        PaneDropSide? side;
        await tester.pumpWidget(
          verticalHost(
            log: log,
            tabs: tabs,
            onPaneDrop: (tab, droppedSide) {
              dropped = tab;
              side = droppedSide;
            },
          ),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('א')),
          kind: kind,
        );
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();
        final pane = tester.getRect(find.byKey(paneKey));
        // מעבר לסף המשיכה: 20 פיקסלים מהרצועה עדיין נשארים בה (#7121).
        await gesture.moveTo(
          Offset(pane.right - 20 - kTabTearOutDistance, pane.center.dy),
        );
        await tester.pump(kTabTearOutDelay);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(log.dragStarts, 1);
        expect(dropped, same(tabs[0]));
        expect(side, PaneDropSide.start);
        expect(log.moves, 0);
      });

      testWidgets('ביטול חיצוני מסיים גרירה במגע מהעמודה ב־$kind', (
        tester,
      ) async {
        final log = _StripLog();
        final tabs = [_StubTab('א'), _StubTab('ב')];
        VoidCallback? cancel;
        var finished = 0;
        await tester.pumpWidget(
          verticalHost(
            log: log,
            tabs: tabs,
            onDragStarted: (_, callback) => cancel = callback,
            onDragFinished: () => finished++,
          ),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('א')),
          kind: kind,
        );
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();
        expect(cancel, isNotNull);
        cancel!();
        await tester.pumpAndSettle();
        expect(finished, greaterThan(0));
        expect(find.text('א'), findsOneWidget);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(log.moves, 0);
      });
    }

    group('גלילה אוטומטית בגרירה', () {
      /// 12 כרטיסיות בגובה 40 בתוך רצועה של 200 — רק חמש נראות.
      List<OpenedTab> manyTabs() => [
        for (var i = 0; i < 12; i++) _StubTab('כרטיסיה $i'),
      ];

      Future<void> pumpAutoScroll(WidgetTester tester) async {
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      ScrollPosition stripPosition(WidgetTester tester) => tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(ReadingTabStrip),
              matching: find.byType(Scrollable),
            ),
          )
          .position;

      testWidgets('גרירה אל הקצה התחתון גוללת את הרשימה', (tester) async {
        final log = _StripLog();
        await tester.pumpWidget(
          verticalHost(log: log, tabs: manyTabs(), stripHeight: 200),
        );

        final strip = tester.getRect(find.byKey(stripKey));
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('כרטיסיה 0')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 20));
        await gesture.moveTo(Offset(strip.center.dx, strip.bottom - 8));
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          stripPosition(tester).pixels,
          greaterThan(0),
          reason: 'הרשימה נגללת כשהסמן נכנס לאזור הקצה',
        );

        await gesture.up();
        await tester.pumpAndSettle();
      });

      testWidgets('הגלילה נעצרת בסוף הרשימה ואינה משאירה שעון פעיל', (
        tester,
      ) async {
        final log = _StripLog();
        await tester.pumpWidget(
          verticalHost(log: log, tabs: manyTabs(), stripHeight: 200),
        );

        final strip = tester.getRect(find.byKey(stripKey));
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('כרטיסיה 0')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 20));
        await gesture.moveTo(Offset(strip.center.dx, strip.bottom - 8));
        // מספיק זמן כדי להגיע לקצה — משם הגלילה חייבת לעצור מעצמה. שעון
        // הגלילה אינו מתזמן פריימים, ולכן הזמן מקודם במפורש.
        await pumpAutoScroll(tester);

        final position = stripPosition(tester);
        expect(position.pixels, position.maxScrollExtent);

        await gesture.up();
        await tester.pumpAndSettle();
      });

      testWidgets('חזרה למרכז הרצועה עוצרת את הגלילה', (tester) async {
        final log = _StripLog();
        await tester.pumpWidget(
          verticalHost(log: log, tabs: manyTabs(), stripHeight: 200),
        );

        final strip = tester.getRect(find.byKey(stripKey));
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('כרטיסיה 0')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 20));
        await gesture.moveTo(Offset(strip.center.dx, strip.bottom - 8));
        await tester.pump(const Duration(milliseconds: 100));
        await gesture.moveTo(strip.center);
        await tester.pump();

        final afterStop = stripPosition(tester).pixels;
        expect(afterStop, greaterThan(0));

        await tester.pump(const Duration(milliseconds: 300));
        expect(stripPosition(tester).pixels, afterStop);

        await gesture.up();
        await tester.pumpAndSettle();
      });

      testWidgets('גלילת הקצה מאפשרת להעביר כרטיסיה אל סוף רשימה ארוכה', (
        tester,
      ) async {
        final log = _StripLog();
        final tabs = manyTabs();
        await tester.pumpWidget(
          verticalHost(log: log, tabs: tabs, stripHeight: 200),
        );

        final strip = tester.getRect(find.byKey(stripKey));
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('כרטיסיה 0')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 20));
        await gesture.moveTo(Offset(strip.center.dx, strip.bottom - 8));
        await pumpAutoScroll(tester);
        await gesture.up();
        await tester.pumpAndSettle();

        expect(log.moves, 1);
        expect(log.movedTab, same(tabs[0]));
        expect(
          log.newIndex,
          tabs.length - 1,
          reason: 'בלי גלילה היעד היה נעצר על הכרטיסיה האחרונה שנראתה',
        );
      });

      testWidgets('החלקה אלכסונית שרובה אנכית גוללת במגע', (tester) async {
        final log = _StripLog();
        await tester.pumpWidget(
          verticalHost(log: log, tabs: manyTabs(), stripHeight: 200),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('כרטיסיה 3')),
        );
        await gesture.moveBy(const Offset(25, -60));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(log.dragStarts, 0);
        expect(stripPosition(tester).pixels, greaterThan(0));
      });

      testWidgets(
        'בדסקטופ גרירת מגע גוללת את הרשימה ואינה גוררת כרטיסיה (issue #2307)',
        (tester) async {
          final log = _StripLog();
          await tester.pumpWidget(
            verticalHost(log: log, tabs: manyTabs(), stripHeight: 200),
          );

          await tester.timedDragFrom(
            tester.getCenter(find.text('כרטיסיה 3')),
            const Offset(0, -120),
            const Duration(milliseconds: 300),
          );
          await tester.pumpAndSettle();

          expect(log.dragStarts, 0);
          expect(stripPosition(tester).pixels, greaterThan(0));

          // משיכה לרוחב מתחילה גרירה, שאחריה אפשר לסדר מחדש בציר האנכי.
          final gesture = await tester.startGesture(
            tester.getCenter(find.text('כרטיסיה 5')),
          );
          await gesture.moveBy(const Offset(40, 0));
          await tester.pump();
          await gesture.moveBy(const Offset(0, 40));
          await tester.pump();
          expect(log.dragStarts, 1);
          await gesture.up();
          await tester.pumpAndSettle();
        },
      );
    });
  });

  group('מקרי קצה', () {
    testWidgets('כרטיסיה יחידה אינה ניתנת לגרירה', (tester) async {
      final log = _StripLog();
      await tester.pumpWidget(host(log: log, tabs: [_StubTab('יחיד')]));

      expect(find.bySubtype<Draggable<OpenedTab>>(), findsNothing);

      final strip = tester.getRect(find.byKey(stripKey));
      final pane = tester.getCenter(find.byKey(paneKey));
      await dragFrom(tester, 'יחיד', Offset(strip.left + 4, strip.center.dy));
      await dragFrom(tester, 'יחיד', pane);

      expect(log.dragStarts, 0);
      expect(log.moves, 0);
      expect(log.droppedOutside, 0);
    });

    testWidgets('במגע: כרטיסיה יחידה אינה נגררת ותפריט ההקשר שלה נפתח', (
      tester,
    ) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(
          log: log,
          tabs: [_StubTab('יחיד')],
          requireLongPress: true,
          withContextMenu: true,
        ),
      );

      expect(find.bySubtype<Draggable<OpenedTab>>(), findsNothing);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('יחיד')),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(log.dragStarts, 0);
      expect(log.menusOpened, 1);
    });

    testWidgets('כשנשארת כרטיסיה אחת היא חדלה להיות נגררת', (tester) async {
      final log = _StripLog();
      final first = _StubTab('א');
      await tester.pumpWidget(host(log: log, tabs: [first, _StubTab('ב')]));
      expect(find.bySubtype<Draggable<OpenedTab>>(), findsNWidgets(2));

      await tester.pumpWidget(host(log: log, tabs: [first]));

      expect(find.bySubtype<Draggable<OpenedTab>>(), findsNothing);
    });

    testWidgets('רצועה ריקה נבנית בלי שגיאה', (tester) async {
      final log = _StripLog();
      await tester.pumpWidget(host(log: log, tabs: const []));

      expect(find.byType(ReadingTabStrip), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('גרירה בעכבר כמו בכרום (issue #7690)', () {
    testWidgets('גרירה מתחילה רק אחרי 10 פיקסלים (issue #7690)', (
      tester,
    ) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(log: log, tabs: [_StubTab('א'), _StubTab('ב')]),
      );
      final mouse = await tester.startGesture(
        tester.getCenter(find.text('א')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveBy(const Offset(-6, 0));
      await tester.pump();
      expect(log.dragStarts, 0, reason: 'רעד של יד אינו גרירה');

      await mouse.moveBy(const Offset(-6, 0));
      await tester.pump();
      expect(log.dragStarts, 1);
      await mouse.up();
      await tester.pumpAndSettle();
    });

    testWidgets('שחרור אחרי 8 פיקסלים בוחר בלי להזיז כרטיסיה צרה', (
      tester,
    ) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      final selected = <OpenedTab>[];
      await tester.pumpWidget(
        host(
          log: log,
          tabs: tabs,
          tabWidths: const [10, 10, 10],
          onShortDropInPlace: selected.add,
        ),
      );
      final mouse = await tester.startGesture(
        tester.getRect(find.byKey(ObjectKey(tabs[1]))).centerLeft,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(-8, 0));
      await mouse.up();
      await tester.pumpAndSettle();

      expect(log.moves, 0);
      expect(log.dragStarts, 0);
      expect(selected, [same(tabs[1])]);
    });

    testWidgets('Esc מבטל את הגרירה גם כשאצבע שנייה נוגעת בכרטיסיה', (
      tester,
    ) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(host(log: log, tabs: tabs));
      final origin = tester.getCenter(find.text('א'));
      final mouse = await tester.startGesture(
        origin,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveTo(tester.getCenter(find.text('ג')));
      // לפני הפריים הבא הכרטיסיה עדיין מצוירת במקום הלחיצה המקורי.
      final touch = await tester.startGesture(origin);
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.escape), isTrue);
      await tester.pumpAndSettle();
      await touch.up();
      await mouse.up();
      await tester.pumpAndSettle();

      expect(log.dragStarts, 1);
      expect(log.moves, 0);
      expect(log.droppedOutside, 0);
    });

    testWidgets('גרירת חלון שעוטפת את הרצועה אינה גונבת את הגרירה '
        '(issue #7690)', (tester) async {
      final log = _StripLog();
      var windowDrags = 0;
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(
        GestureDetector(
          onPanStart: (_) => windowDrags++,
          child: host(log: log, tabs: tabs),
        ),
      );
      final strip = tester.getRect(find.byKey(stripKey));
      await dragFrom(tester, 'ג', Offset(strip.right - 4, strip.center.dy));

      expect(windowDrags, 0);
      expect(log.moves, 1);
      expect(log.newIndex, 0);
    });

    testWidgets('ביטול המצביע מחוץ לרצועה אינו שחרור בחוץ (issue #7690)', (
      tester,
    ) async {
      final log = _StripLog();
      OpenedTab? dropped;
      await tester.pumpWidget(
        host(
          log: log,
          tabs: [_StubTab('א'), _StubTab('ב')],
          onPaneDrop: (tab, _) => dropped = tab,
        ),
      );
      final mouse = await tester.startGesture(
        tester.getCenter(find.text('א')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(tester.getCenter(find.byKey(paneKey)));
      await tester.pump(kTabTearOutDelay);
      await mouse.cancel();
      await tester.pumpAndSettle();

      expect(log.dragStarts, 1);
      expect(log.droppedOutside, 0);
      expect(dropped, isNull);
      expect(log.moves, 0);
    });

    for (final overPane in [false, true]) {
      testWidgets('Esc בזמן גרירה מבטל ומחזיר '
          '(${overPane ? 'מעל אזור הקריאה' : 'ברצועה'}, issue #7690)', (
        tester,
      ) async {
        final log = _StripLog();
        OpenedTab? dropped;
        var paneEscapes = 0;
        var overlayEscapes = 0;
        if (overPane) {
          KeyEventResult onOverlayKey(KeyEvent event) {
            if (event is! KeyDownEvent ||
                event.logicalKey != LogicalKeyboardKey.escape) {
              return KeyEventResult.ignored;
            }
            overlayEscapes++;
            return KeyEventResult.handled;
          }

          EscapeLayers.add(onOverlayKey, below: true);
          addTearDown(() => EscapeLayers.remove(onOverlayKey));
        }
        final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
        await tester.pumpWidget(
          host(
            log: log,
            tabs: tabs,
            onPaneDrop: (tab, _) => dropped = tab,
            onPaneKeyEvent: (_, event) {
              if (event is! KeyDownEvent ||
                  event.logicalKey != LogicalKeyboardKey.escape) {
                return KeyEventResult.ignored;
              }
              paneEscapes++;
              return KeyEventResult.handled;
            },
          ),
        );
        await tester.pumpAndSettle();
        final strip = tester.getRect(find.byKey(stripKey));
        final mouse = await tester.startGesture(
          tester.getCenter(find.text('ג')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await mouse.moveTo(
          overPane
              ? tester.getCenter(find.byKey(paneKey))
              : Offset(strip.right - 4, strip.center.dy),
        );
        await tester.pump(kTabTearOutDelay);

        expect(await tester.sendKeyEvent(LogicalKeyboardKey.escape), isTrue);
        await tester.pumpAndSettle();
        await mouse.up();
        await tester.pumpAndSettle();

        expect(log.dragStarts, 1);
        expect(log.moves, 0);
        expect(log.droppedOutside, 0);
        expect(dropped, isNull);
        expect(paneEscapes, 0);
        expect(overlayEscapes, 0);
        expect(tabs.map((t) => t.title), ['א', 'ב', 'ג']);
      });
    }

    testWidgets('Esc בלי גרירה אינו נבלע (issue #7690)', (tester) async {
      final log = _StripLog();
      await tester.pumpWidget(
        host(log: log, tabs: [_StubTab('א'), _StubTab('ב')]),
      );
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.escape), isFalse);
    });

    testWidgets('רעד סביב אמצע השכנה אינו מקפיץ אותה (issue #7690)', (
      tester,
    ) async {
      final log = _StripLog();
      final tabs = [_StubTab('א'), _StubTab('ב'), _StubTab('ג')];
      await tester.pumpWidget(
        host(log: log, tabs: tabs, textDirection: TextDirection.ltr),
      );
      final strip = tester.getRect(find.byKey(stripKey));
      final home = tester.getCenter(find.text('ב')).dx;
      Offset at(double flow) => Offset(strip.left + flow, strip.center.dy);

      final mouse = await tester.startGesture(
        tester.getCenter(find.text('א')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      // אמצע ב' ב-150: חציה שלו מחליפה מקום מיד.
      await mouse.moveTo(at(155));
      await tester.pump();
      final shifted = tester.getCenter(find.text('ב')).dx;
      expect(shifted, moreOrLessEquals(home - tabWidth));

      // רעד של 10 פיקסלים בחזרה אל מעבר לאמצע אינו מחזיר אותה.
      await mouse.moveTo(at(145));
      await tester.pump();
      expect(tester.getCenter(find.text('ב')).dx, moreOrLessEquals(shifted));

      await mouse.moveTo(at(130));
      await tester.pump();
      expect(tester.getCenter(find.text('ב')).dx, moreOrLessEquals(home));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(log.moves, 0);
    });

    testWidgets('ברצועה צפופה כל מקום נגיש בגרירה רציפה (issue #7690)', (
      tester,
    ) async {
      // הכרטיסיות שאינן נבחרות מתכווצות בלי רוחב מזערי. הסף אינו גדול
      // ממחצית הכרטיסיה הצרה, אחרת המקום שאחרי השכנה הבאה אינו נגיש.
      final log = _StripLog();
      final tabs = [for (var i = 0; i < 10; i++) _StubTab('$i')];
      await tester.pumpWidget(
        host(
          log: log,
          tabs: tabs,
          textDirection: TextDirection.ltr,
          tabWidths: [60, for (var i = 1; i < 10; i++) 7],
        ),
      );
      final strip = tester.getRect(find.byKey(stripKey));
      Offset at(double flow) => Offset(strip.left + flow, strip.center.dy);

      final mouse = await tester.startGesture(
        at(20),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      // אמצעי השכנות: 63.5, 70.5, 77.5. ב-74 המקום הוא אחרי השנייה.
      for (var flow = 21.0; flow <= 74; flow++) {
        await mouse.moveTo(at(flow));
        await tester.pump();
      }
      await mouse.up();
      await tester.pumpAndSettle();

      expect(log.moves, 1);
      expect(log.newIndex, 2);
    });
  });
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/view/pane_drop_target.dart';

class _StubTab extends OpenedTab {
  _StubTab(super.title);

  @override
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'type': '_StubTab', 'title': title};
}

/// גרירת כרטיסיה בתוך הרצועה כמו בכרום (#7121): רק ראשי הכרטיסיות זזים.
void main() {
  const stripKey = Key('strip');
  const paneKey = Key('pane');
  const tabWidth = 100.0;

  late List<OpenedTab> tabs;
  late int tabBuilds;
  late int paneBuilds;
  OpenedTab? movedTab;
  int? newIndex;

  setUp(() {
    tabs = [for (var i = 0; i < 4; i++) _StubTab('$i')];
    tabBuilds = 0;
    paneBuilds = 0;
    movedTab = null;
    newIndex = null;
  });

  Widget host(TextDirection direction) => MaterialApp(
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Column(
          children: [
            SizedBox(
              key: stripKey,
              height: 40,
              width: tabs.length * tabWidth,
              child: ReadingTabStrip(
                stripColor: const Color(0xFFF2EBE0),
                tabs: tabs,
                widths: [for (final _ in tabs) tabWidth],
                onReorder: (tab, index) {
                  movedTab = tab;
                  newIndex = index;
                },
                tabBuilder: (tab, index, width) {
                  tabBuilds++;
                  return SizedBox(
                    width: width,
                    child: ColoredBox(
                      color: const Color(0xFFDDDDDD),
                      child: Center(child: Text(tab.title)),
                    ),
                  );
                },
              ),
            ),
            Expanded(
              child: PaneDropTarget(
                key: paneKey,
                tab: _StubTab('מוצג'),
                onDrop: (_, _) {},
                child: Builder(
                  builder: (_) {
                    paneBuilds++;
                    return const ColoredBox(
                      color: Color(0xFFEEEEEE),
                      child: SizedBox.expand(),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  double centerX(WidgetTester tester, String title) =>
      tester.getCenter(find.text(title)).dx;

  for (final direction in TextDirection.values) {
    testWidgets('בתוך הרצועה רק ראש הכרטיסיה זז והשכנות מפנות מקום '
        '(${direction.name})', (tester) async {
      await tester.pumpWidget(host(direction));
      final strip = tester.getRect(find.byKey(stripKey));
      final before = {for (final t in tabs) t.title: centerX(tester, t.title)};
      final builds = tabBuilds;
      final panes = paneBuilds;

      // מעבר אמצע הכרטיסיה השלישית: "0" נכנסת אחרי "2".
      final target = Offset(
        before['2']! + (before['3']! - before['2']!) * 0.1,
        strip.center.dy,
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('0')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveTo(target);
      await tester.pump();

      expect(
        find.text('0'),
        findsOneWidget,
        reason: 'אין תצוגה צפה של הכרטיסיה מעל הרצועה',
      );
      expect(
        centerX(tester, '0'),
        moreOrLessEquals(target.dx),
        reason: 'ראש הכרטיסיה עוקב אחרי הסמן',
      );
      expect(
        centerX(tester, '1'),
        moreOrLessEquals(before['0']!),
        reason: 'השכנה תופסת את המקום שהתפנה',
      );
      expect(centerX(tester, '2'), moreOrLessEquals(before['1']!));
      expect(centerX(tester, '3'), moreOrLessEquals(before['3']!));
      expect(tabBuilds, builds, reason: 'הכרטיסיות אינן נבנות מחדש');
      expect(paneBuilds, panes, reason: 'אזור הקריאה אינו נבנה מחדש');

      await gesture.up();
      await tester.pumpAndSettle();
      expect(movedTab, same(tabs[0]));
      expect(newIndex, 2);
    });
  }

  testWidgets('סגירת כרטיסיה סמוכה בזמן גרירה משמרת את יעד ההפלה', (
    tester,
  ) async {
    await tester.pumpWidget(host(TextDirection.ltr));
    final source = tabs.last;
    final start = tester.getCenter(find.text(source.title));
    final gesture = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(Offset(start.dx - 275, start.dy));
    await tester.pump();

    tabs = tabs.skip(1).toList();
    await tester.pumpWidget(host(TextDirection.ltr));
    expect(tester.takeException(), isNull);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(movedTab, same(source));
    expect(newIndex, 0);
  });

  testWidgets('רשימה זהה שנבנתה מחדש משאירה את ראש הכרטיסיה תחת הסמן', (
    tester,
  ) async {
    await tester.pumpWidget(host(TextDirection.ltr));
    final start = tester.getCenter(find.text('0'));
    final gesture = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    final target = start + const Offset(215, 0);
    await gesture.moveTo(target);
    await tester.pump();

    tabs = tabs.toList();
    await tester.pumpWidget(host(TextDirection.ltr));
    expect(centerX(tester, '0'), moreOrLessEquals(target.dx));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(movedTab, same(tabs.first));
    expect(newIndex, 2);
  });

  testWidgets('יציאה מהרצועה מחזירה את התצוגה הצפה ואת מקום הכרטיסיות', (
    tester,
  ) async {
    await tester.pumpWidget(host(TextDirection.rtl));
    final before = {for (final t in tabs) t.title: centerX(tester, t.title)};
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('0')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveTo(tester.getCenter(find.text('2')));
    await tester.pump();

    final pane = tester.getRect(find.byKey(paneKey));
    await gesture.moveTo(pane.center);
    await tester.pump(kTabTearOutDelay);

    expect(
      find.text('0'),
      findsNWidgets(2),
      reason: 'מחוץ לרצועה התצוגה הצפה משמשת לפיצול ולחלון חדש',
    );
    for (final t in tabs) {
      expect(
        centerX(tester, t.title == '0' ? '1' : t.title),
        moreOrLessEquals(before[t.title == '0' ? '1' : t.title]!),
      );
    }

    await gesture.up();
    await tester.pumpAndSettle();
    expect(movedTab, isNull);
  });

  group('סף משיכה מהרצועה כמו בכרום (#7121)', () {
    Future<TestGesture> dragFirstTabTo(WidgetTester tester) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('0')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveTo(tester.getCenter(find.text('1')));
      await tester.pump();
      return gesture;
    }

    testWidgets('נדנוד קטן מחוץ לקו נשאר סידור מחדש בתוך הרצועה', (
      tester,
    ) async {
      await tester.pumpWidget(host(TextDirection.rtl));
      final strip = tester.getRect(find.byKey(stripKey));
      final before = {for (final t in tabs) t.title: centerX(tester, t.title)};
      final gesture = await dragFirstTabTo(tester);

      // מעט מתחת לרצועה, מעל אזור הקריאה, ומחזיקים שם הרבה זמן.
      final wobble = Offset(
        before['2']! + (before['3']! - before['2']!) * 0.1,
        strip.bottom + kTabTearOutDistance - 6,
      );
      await gesture.moveTo(wobble);
      await tester.pump();
      await tester.pump(kTabTearOutDelay * 3);

      expect(
        find.text('0'),
        findsOneWidget,
        reason: 'אין תצוגה צפה: הגרירה לא יצאה מהרצועה',
      );
      expect(
        centerX(tester, '0'),
        moreOrLessEquals(wobble.dx),
        reason: 'ראש הכרטיסיה ממשיך לעקוב אחרי הסמן לאורך הרצועה',
      );

      await gesture.up();
      await tester.pumpAndSettle();
      expect(movedTab, same(tabs[0]));
      expect(newIndex, 2);
    });

    testWidgets('משיכה רחוקה קצרה מ-X מילישניות אינה יוצאת מהרצועה', (
      tester,
    ) async {
      await tester.pumpWidget(host(TextDirection.rtl));
      final before = {for (final t in tabs) t.title: centerX(tester, t.title)};
      final gesture = await dragFirstTabTo(tester);

      final pane = tester.getRect(find.byKey(paneKey));
      await gesture.moveTo(pane.center);
      await tester.pump(kTabTearOutDelay - const Duration(milliseconds: 50));
      expect(find.text('0'), findsOneWidget, reason: 'עדיין לפני הסף');

      // חזרה לרצועה לפני הסף מבטלת את המשיכה, בלי הבהוב מאוחר.
      await gesture.moveTo(Offset(before['2']!, pane.top - 20));
      await tester.pump();
      await tester.pump(kTabTearOutDelay * 2);
      expect(find.text('0'), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(movedTab, same(tabs[0]));
      expect(newIndex, 2);
    });

    testWidgets('משיכה רחוקה שנמשכת X מילישניות יוצאת מהרצועה', (
      tester,
    ) async {
      await tester.pumpWidget(host(TextDirection.rtl));
      final gesture = await dragFirstTabTo(tester);

      final pane = tester.getRect(find.byKey(paneKey));
      await gesture.moveTo(pane.center);
      await tester.pump(kTabTearOutDelay);

      expect(
        find.text('0'),
        findsNWidgets(2),
        reason: 'אחרי הסף מופיעה התצוגה הצפה, גם בלי תזוזה נוספת',
      );

      await gesture.up();
      await tester.pumpAndSettle();
      expect(movedTab, isNull);
    });
  });
}

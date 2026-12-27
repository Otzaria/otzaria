part of 'cross_window_tab_drag_test.dart';

void _releaseTests() {
  testWidgets('יציאה קצרה מחלון Windows נשארת סידור מקומי', (tester) async {
    int? movedTo;
    final gesture = await startStripDrag(tester, (_, index) => movedTo = index);

    // הכותרת צמודה לקצה העליון של החלון. חריגה של פיקסל אחד יוצאת מה-HWND.
    runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
    await gesture.moveTo(const Offset(175, -1));
    await tester.pump(const Duration(milliseconds: 60));

    expect(runner.systemDragCalls, 0);
    await gesture.up();
    await tester.pump();
    expect(movedTo, 1);
    expect(runner.outsideStripChanges, isEmpty);
    expect(runner.freezeCalls, 0);
    expect(runner.openWindowCalls, 0);
  });

  testWidgets('חזרה לרצועה מאפסת את האישור וביטול מסתיר את המוק', (
    tester,
  ) async {
    final gesture = await startStripDrag(tester, (_, _) {});
    await gesture.moveTo(const Offset(175, 80));
    await tester.pump(kTabTearOutDelay);
    expect(runner.outsideStripChanges, [true]);

    await gesture.moveTo(const Offset(175, 20));
    await tester.pump();
    expect(runner.outsideStripChanges, [true, false]);

    await gesture.moveTo(const Offset(175, 80));
    const remaining = Duration(milliseconds: 40);
    await tester.pump(kTabTearOutDelay - remaining);
    expect(runner.outsideStripChanges, [true, false]);
    await tester.pump(remaining);
    expect(runner.outsideStripChanges, [true, false, true]);

    runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
    await gesture.cancel();
    await tester.pump();
    expect(runner.outsideStripChanges, [true, false, true, false]);
    expect(runner.systemDragCalls, 0);
    expect(runner.freezeCalls, 0);
    expect(runner.openWindowCalls, 0);
  });

  test('שחרור מעל החלון עצמו אינו עושה דבר', () async {
    // ⚠️ שחרור בתוך החלון שלא פגע ביעד הפלה. בלי התנאי הזה כל גרירה
    // שהתפספסה הייתה פותחת חלון.
    final source = _FakePeer(1, accept: true)..register();
    addTearDown(source.dispose);
    runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);

    await drag.handleDroppedOutside(firstTab(), tabsBloc);

    expect(tabsBloc.events, isEmpty);
    expect(runner.openWindowCalls, 0);
    expect(source.receivedTabs, 0);
  });

  test('שחרור מעל שורת המשימות מבוטל ואינו פותח חלון', () async {
    // ⚠️ שורת המשימות נגישה גם בחלון ממוקסם, ולכן שחרור עליה הוא כמעט
    // תמיד החטאה. קודם לכן הוא פתח חלון שני והכרטיסיה עזבה — שינוי
    // בהתנהגות שמשתמש בחלון יחיד נתקל בו בטעות.
    runner.cursorTarget = (slot: null, isSelf: false, isShellTray: true);

    await drag.handleDroppedOutside(firstTab(), tabsBloc);

    expect(tabsBloc.events, isEmpty);
    expect(runner.openWindowCalls, 0);
  });

  test('שחרור מעל שולחן העבודה פותח חלון והכרטיסיה עוברת', () async {
    runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);

    await drag.handleDroppedOutside(firstTab(), tabsBloc);

    expect(runner.openWindowCalls, 1);
    expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
  });

  test('החלון נפתח בנקודת השחרור ולא בהיסט מהפינה', () async {
    // ⚠️ עד כה החלון נפתח בהיסט מדורג מהפינה, בלי קשר למקום שאליו גררו —
    // גררת לפינה התחתונה-ימנית והחלון קפץ למעלה-שמאלה. רשימת ה-QA של
    // הענף כן דרשה "חלון חדש במיקום הסמן".
    runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);

    await drag.handleDroppedOutside(firstTab(), tabsBloc);

    expect(runner.lastOpenArgs?['originX'], 100);
    expect(runner.lastOpenArgs?['originY'], 200);
  });

  group('הרוח שהוקפאה במקום השחרור', () {
    test('סיום גרירה מקפיא ואינו מסתיר', () async {
      // ⚠️ `onDragFinishedAnywhere` נורה **לפני** השחרור, ולכן בשלב הזה
      // עוד לא ידוע אם ייפתח חלון. הסתרה מיידית השאירה את המסך ריק בדיוק
      // בפרק הזמן שבו המשתמש מחכה לראות תוצאה.
      session = drag.begin(
        firstTab(),
        const DragPreviewColors(
          tab: Color(0xFF202020),
          border: Color(0xFF404040),
          text: Color(0xFFF0F0F0),
        ),
      );
      drag.setPointerLeftStrip(true, session);
      drag.end();
      await Future<void>.delayed(Duration.zero);

      expect(runner.freezeCalls, 1);
      expect(runner.endCalls, 0);
    });

    test('פתיחת חלון Dart מסתירה אותה — ה-runner אינו מכיר אותו', () async {
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);

      await drag.handleDroppedOutside(firstTab(), tabsBloc);

      expect(runner.openWindowCalls, 1);
      expect(runner.endCalls, 1);
    });

    test('שחרור לחלון קיים מסתיר מיד — אין מה להחליף', () async {
      final peer = _FakePeer(2, accept: true)..register();
      addTearDown(peer.dispose);
      runner.cursorTarget = (slot: 2, isSelf: false, isShellTray: false);

      await drag.handleDroppedOutside(firstTab(), tabsBloc);

      expect(runner.endCalls, 1);
    });

    test('כל מסלול שאינו פותח חלון מסתיר', () async {
      // ⚠️ ההפך היה משאיר רוח מרחפת על המסך אחרי גרירה שהתבטלה.
      runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);
      await drag.handleDroppedOutside(firstTab(), tabsBloc);
      expect(runner.endCalls, 1);

      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: true);
      await drag.handleDroppedOutside(firstTab(), tabsBloc);
      expect(runner.endCalls, 2);
    });
  });

  test('כשל פתיחה משאיר את הכרטיסיה במקומה', () async {
    // ⚠️ זו כל הנקודה בכך ש-`openWindow` ממתין ליצירה בפועל: מחיקה על סמך
    // "הצלחה" שלא נבדקה הייתה מאבדת את הכרטיסיה.
    runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
    runner.openWindowResult = false;

    await drag.handleDroppedOutside(firstTab(), tabsBloc);

    expect(tabsBloc.events.whereType<RemoveTab>(), isEmpty);
  });

  test(
    'גם הכרטיסיה האחרונה יוצאת לחלון חדש — חלון המקור נשאר על הספרייה',
    () async {
      tabsBloc.emitState(TabsState(tabs: [firstTab()], currentTabIndex: 0));
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);

      await drag.handleDroppedOutside(firstTab(), tabsBloc);

      expect(runner.openWindowCalls, 1);
      expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
    },
  );

  test('שחרור מעל חלון אחר שולח אליו, והכרטיסיה מוסרת רק אחרי אישור', () async {
    final peer = _FakePeer(2, accept: true)..register();
    addTearDown(peer.dispose);
    runner.cursorTarget = (slot: 2, isSelf: false, isShellTray: false);

    await drag.handleDroppedOutside(firstTab(), tabsBloc);

    expect(peer.receivedTabs, 1);
    expect(runner.openWindowCalls, 0);
    expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
  });

  test('חלון יעד שלא אישר — הכרטיסיה נשארת ואינה נעלמת משני הצדדים', () async {
    final peer = _FakePeer(2, accept: false)..register();
    addTearDown(peer.dispose);
    runner.cursorTarget = (slot: 2, isSelf: false, isShellTray: false);

    await drag.handleDroppedOutside(firstTab(), tabsBloc);

    expect(peer.receivedTabs, 1);
    expect(tabsBloc.events.whereType<RemoveTab>(), isEmpty);
  });
}

part of 'cross_window_tab_drag_test.dart';

void _nativeHandoffTests() {
  group('מסירת הגרירה ל-Windows (Snap Layouts)', () {
    // ⚠️ המתנה **אמיתית**, ולא `FakeAsync`. המסירה נתלית על טיימר תקופתי
    // שכל פעימה שלו היא קריאת ערוץ, והתשובה חוזרת דרך ה-messenger
    // האסינכרוני — כלומר זמן מדומה לא היה מקדם את המסלול שנבדק.
    //
    // ⚠️ ארוכה מ-`_snapshotGracePolls`: הבדיקות אינן שולחות מוק, ובלי זה היו
    // מודדות את ההמתנה לו במקום את המסירה.
    const settle = Duration(milliseconds: 620);

    Future<void> settleUntil(bool Function() done) =>
        _waitAtLeastUntil(settle, done);

    const colors = DragPreviewColors(
      tab: Color(0xFF202020),
      border: Color(0xFF404040),
      text: Color(0xFFF0F0F0),
    );

    /// מתחיל גרירה כמו שהרצועה עושה, ומחזיר האם הגרירה בוטלה.
    bool Function() startDrag(OpenedTab tab) {
      var cancelled = false;
      session = drag.begin(
        tab,
        colors,
        tabsBloc: tabsBloc,
        cancelDrag: () => cancelled = true,
      );
      drag.setPointerLeftStrip(true, session);
      return () => cancelled;
    }

    test('יציאה מחלון המקור מוסרת את הגרירה ומבטלת את זו של Flutter', () async {
      // ⚠️ בלי הביטול, לולאת ההזזה של Windows לוכדת את העכבר ו-Flutter
      // לא יראה את השחרור — ה-`Draggable` נתקע לנצח, עם הכרטיסיה
      // מעומעמת במקומה.
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);

      final cancelled = startDrag(firstTab());
      await settleUntil(() => runner.systemDragCalls == 1 && cancelled());

      expect(runner.systemDragCalls, 1);
      expect(cancelled(), isTrue);
    });

    test('⚠️ אינה פותחת חלון בזמן הגרירה', () async {
      // זו נקודת התיקון מול הגרסה הקודמת, שפתחה מנוע Flutter מלא באמצע
      // הגרירה. מה שנמסר למערכת הוא חלון Win32 ריק שכבר קיים; החלון
      // האמיתי נפתח רק בשחרור.
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      final gate = Completer<void>();
      runner.systemDragGate = gate;

      startDrag(firstTab());
      await settleUntil(() => runner.systemDragCalls == 1);

      expect(runner.systemDragCalls, 1, reason: 'הגרירה נמסרה');
      expect(
        runner.openWindowCalls,
        0,
        reason: 'החלון נפתח בשחרור, לא בתחילת הגרירה',
      );
      expect(tabsBloc.events, isEmpty, reason: 'הכרטיסיה עוד בחלון המקור');

      // המשתמש שחרר.
      gate.complete();
      await settleUntil(
        () =>
            runner.openWindowCalls == 1 &&
            tabsBloc.events.whereType<RemoveTab>().length == 1,
      );

      expect(runner.openWindowCalls, 1);
      expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
    });

    test('שחרור מוצמד פותח את החלון **במסגרת** שההצמדה נתנה', () async {
      // ⚠️ בלי זה ההצמדה שהמשתמש ראה נעלמת ברגע שהחלון האמיתי מופיע.
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragResult = (
        ran: true,
        snapped: true,
        left: 960,
        top: 0,
        width: 960,
        height: 1040,
      );

      startDrag(firstTab());
      await settleUntil(() => runner.openWindowCalls == 1);

      expect(runner.openWindowCalls, 1);
      final bounds = runner.lastOpenArgs?['bounds'] as Map<Object?, Object?>?;
      expect(bounds?['left'], 960);
      expect(bounds?['width'], 960);
      expect(bounds?['height'], 1040);
      expect(
        runner.lastOpenArgs?['originX'],
        isNull,
        reason: 'מסגרת מדויקת דוחה את נקודת השחרור',
      );
      expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
    });

    test('שחרור בלי הצמדה: החלון נפתח בפינה שבה התצוגה נעצרה', () async {
      // ⚠️ שתי הצהרות בבדיקה אחת, ובמכוון — שתיהן היו באגים שהמשתמש ראה.
      //
      // 1. **לא** המסגרת: התצוגה היא בגודל כרטיסיה, ושימוש עיוור בה היה
      //    יוצר חלון אוצריא של 176×40.
      // 2. **לא** מיקום הסמן: ה-runner הזיז את החלון `-width + 100`
      //    מהנקודה שקיבל, ואחרי ההידוק לקצה המסך התוצאה הייתה קבועה —
      //    "גררתי ימינה והחלון נפתח בשמאל, טיפה מתחת למקור".
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragResult = (
        ran: true,
        snapped: false,
        left: 500,
        top: 300,
        width: 176,
        height: 40,
      );

      startDrag(firstTab());
      await settleUntil(() => runner.lastOpenArgs != null);

      expect(runner.lastOpenArgs?['bounds'], isNull);
      expect(
        runner.lastOpenArgs?['originX'],
        500,
        reason: 'הפינה של התצוגה, ולא הסמן (100)',
      );
      expect(runner.lastOpenArgs?['originY'], 300);
    });

    test('שחרור מעל חלון אוצריא אחר מעביר אליו ואינו פותח חלון', () async {
      // ⚠️ זה מה שהיה נשבר בגרסה שפתחה חלון תוך כדי הגרירה: הדרך לחלון
      // ב' עוברת מעל שולחן העבודה. עכשיו ההחלטה נופלת בשחרור, ולכן
      // המסלול הזה שרד בלי השהיות.
      final peer = _FakePeer(2, accept: true)..register();
      addTearDown(peer.dispose);
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragTarget = (slot: 2, isSelf: false, isShellTray: false);

      startDrag(firstTab());
      await settleUntil(
        () =>
            peer.receivedTabs == 1 &&
            tabsBloc.events.whereType<RemoveTab>().length == 1,
      );

      expect(peer.receivedTabs, 1);
      expect(runner.openWindowCalls, 0);
      expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
    });

    test('⚠️ הצמדה פותחת חלון גם כשחלון המקור תחת הסמן', () async {
      // זה היה באג נראה לעין: המשתמש ראה את מסדר החלונות נפתח, בחר אזור,
      // **ושום חלון לא נפתח**. האזור המוצמד מכסה בדרך כלל את חלון המקור
      // עצמו, ולכן `isSelf` יצא true והקוד ביטל בשקט.
      //
      // הצמדה היא החלטה מפורשת של המשתמש "החלון יהיה כאן", ולכן מה
      // שנמצא תחת הסמן באותו רגע חסר משמעות.
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragTarget = (slot: 1, isSelf: true, isShellTray: false);
      runner.systemDragResult = (
        ran: true,
        snapped: true,
        left: 0,
        top: 0,
        width: 960,
        height: 1040,
      );

      startDrag(firstTab());
      await settleUntil(
        () =>
            runner.openWindowCalls == 1 &&
            tabsBloc.events.whereType<RemoveTab>().length == 1,
      );

      expect(runner.openWindowCalls, 1);
      expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
    });

    test('הצמדה גוברת גם על חלון אוצריא אחר שתחת הסמן', () async {
      // אותו היגיון: הצמדה אינה "העבר לחלון הזה" אלא "פתח חלון כאן".
      final peer = _FakePeer(2, accept: true)..register();
      addTearDown(peer.dispose);
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragTarget = (slot: 2, isSelf: false, isShellTray: false);
      runner.systemDragResult = (
        ran: true,
        snapped: true,
        left: 960,
        top: 0,
        width: 960,
        height: 1040,
      );

      startDrag(firstTab());
      await settleUntil(() => runner.openWindowCalls == 1);

      expect(peer.receivedTabs, 0);
      expect(runner.openWindowCalls, 1);
    });

    test('שחרור חזרה מעל חלון המקור מבוטל', () async {
      // חלון המקור הוא עצמו חלון חי בתהליך: בלי הביטול הכרטיסיה הייתה
      // נשלחת אליו ומוסרת.
      final source = _FakePeer(1, accept: true)..register();
      addTearDown(source.dispose);
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragTarget = (slot: 1, isSelf: true, isShellTray: false);

      startDrag(firstTab());
      await settleUntil(() => runner.endCalls == 1);

      expect(runner.openWindowCalls, 0);
      expect(source.receivedTabs, 0);
      expect(tabsBloc.events, isEmpty);
      expect(runner.endCalls, 1);
    });

    test('שחרור מעל שורת המשימות מבוטל', () async {
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragTarget = (slot: null, isSelf: false, isShellTray: true);

      startDrag(firstTab());
      await Future<void>.delayed(settle);

      expect(runner.openWindowCalls, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test(
      '⚠️ יציאה מהחלון מבקשת גרירת OLE — שורת המשימות נגישה (#6844)',
      () async {
        runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);

        startDrag(firstTab());
        await settleUntil(() => runner.systemDragCalls == 1);

        final args = runner.systemDragArgs.single as Map;
        expect(args['ole'], isTrue);
        expect(args['withHwnd'], isTrue);
      },
    );

    test('⚠️ שחרור OLE בקצה אזור העבודה אינו כליאה ופותח חלון', () async {
      // `atTaskbarEdge` נכון רק בלולאת ההזזה, שכולאת את הסמן; ב-OLE לא.
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragExtra = const {'moveLoop': false, 'atTaskbarEdge': true};

      startDrag(firstTab());
      await settleUntil(() => runner.openWindowCalls == 1);

      expect(runner.openWindowCalls, 1);
    });

    test('כליאה בקצה בלולאת ההזזה עדיין מבטלת', () async {
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragExtra = const {'moveLoop': true, 'atTaskbarEdge': true};

      startDrag(firstTab());
      await settleUntil(() => runner.endCalls == 1);

      expect(runner.openWindowCalls, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test('שחרור OLE מעל חלון המקור מבוטל', () async {
      final source = _FakePeer(1, accept: true)..register();
      addTearDown(source.dispose);
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragTarget = (slot: 1, isSelf: true, isShellTray: false);
      runner.systemDragExtra = const {'moveLoop': false};

      startDrag(firstTab());
      await settleUntil(() => runner.endCalls == 1);

      expect(runner.openWindowCalls, 0);
      expect(source.receivedTabs, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test('ESC בגרירת OLE אינו פותח ואינו מעביר', () async {
      final peer = _FakePeer(2, accept: true)..register();
      addTearDown(peer.dispose);
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragExtra = const {'ran': false, 'moveLoop': false};

      startDrag(firstTab());
      await settleUntil(() => runner.endCalls == 1);

      expect(runner.openWindowCalls, 0);
      expect(peer.receivedTabs, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test('גם הכרטיסיה האחרונה יוצאת לחלון חדש', () async {
      tabsBloc.emitState(TabsState(tabs: [firstTab()], currentTabIndex: 0));
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);

      startDrag(firstTab());
      await settleUntil(() => runner.openWindowCalls == 1);

      expect(runner.openWindowCalls, 1);
    });

    test('שחרור אחרי המסירה אינו מטפל בכרטיסיה פעמיים', () async {
      // ⚠️ הביטול ששלחנו ל-Flutter מגיע ל-`onDraggableCanceled`, ומשם
      // ל-`handleDroppedOutside`.
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      final tab = firstTab();

      startDrag(tab);
      await Future<void>.delayed(settle);
      drag.end();
      await drag.handleDroppedOutside(tab, tabsBloc);

      expect(runner.openWindowCalls, 1);
      expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
    });

    test('הסמן בתוך החלון אינו מוסר דבר', () async {
      runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);

      startDrag(firstTab());
      await Future<void>.delayed(settle);

      expect(runner.systemDragCalls, 0);
    });

    test('בלי bloc אין מסירה — הגרירה נשארת כשהייתה', () async {
      // הרצועות מעבירות את שניהם; מי שלא, מקבל את ההתנהגות הקודמת ולא
      // מסירה חלקית שמאבדת כרטיסיה.
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);

      drag.begin(firstTab(), colors);
      await Future<void>.delayed(settle);

      expect(runner.systemDragCalls, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test('תשובת מיקום מגרירה קודמת אינה מוסרת את הגרירה הבאה', () async {
      final gate = Completer<void>();
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.cursorGate = gate;

      session = drag.begin(firstTab(), colors, tabsBloc: tabsBloc);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(runner.cursorQueries, greaterThan(0));

      drag.end();
      runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);
      session = drag.begin(firstTab(), colors, tabsBloc: tabsBloc);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(runner.systemDragCalls, 0);
    });
  });

  group('צילום הכרטיסיה', () {
    const colors = DragPreviewColors(
      tab: Color(0xFF202020),
      border: Color(0xFF404040),
      text: Color(0xFFF0F0F0),
    );

    /// תמונה אטומה קטנה — `_hasVisiblePixels` דורש פיקסל שאינו שקוף.
    test('⚠️ נשלח מיד ולא נדחה ליציאה מהחלון', () async {
      // ⚠️ זו הגנה על שלושה באגים שדחיית השליחה יצרה בבת אחת:
      //
      // 1. `SetImage` שמגיע אחרי שהלולאה המודאלית התחילה מדלג על
      //    `Compose`, ולכן נגררה רק **כותרת** הכרטיסיה ולא המוק שלה.
      // 2. `PreviewSize` מחזיר את גודל היעד שנקבע ב-`SetImage`, ולכן
      //    ההשוואה בסוף הגרירה החזירה `snapped=true` כוזב.
      // 3. `snapped` גובר על היעד שתחת הסמן — כלומר שחרור מעל חלון
      //    אוצריא אחר פתח חלון **חדש** במקום להעביר אליו.
      runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);
      session = drag.begin(firstTab(), colors, tabsBloc: tabsBloc);

      drag.applySnapshot(
        TabWindowPreview(
          image: await opaqueImage(),
          targetWidth: 1100,
          targetHeight: 760,
        ),
        session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(runner.setImageCalls, 1, reason: 'הצילום נשלח בלי להמתין ליציאה');
      expect(runner.systemDragCalls, 0, reason: 'הסמן עוד בתוך החלון');
    });

    test('הצילום מקדים את המסירה למערכת', () async {
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      final gate = Completer<void>();
      runner.systemDragGate = gate;

      session = drag.begin(
        firstTab(),
        colors,
        tabsBloc: tabsBloc,
        cancelDrag: () {},
      );
      drag.setPointerLeftStrip(true, session);
      drag.applySnapshot(
        TabWindowPreview(
          image: await opaqueImage(),
          targetWidth: 1100,
          targetHeight: 760,
        ),
        session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 260));
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(runner.setImageCalls, 1);
      expect(
        runner.imageArrivedAfterHandOff,
        isFalse,
        reason:
            'צילום שמגיע אחרי `dragOutToSystem` אינו מורכב, ומזייף '
            'את חישוב ה-snapped',
      );
    });

    // ⚠️ מרגע שהלולאה המודאלית רצה `SetImage` מדלג על `Compose`, ולכן מסירה
    // לפני שהמוק נשלח משאירה את השרטוט (רק ראש הכרטיסיה).
    test('יציאה מהירה אינה מוסרת למערכת לפני שהמוק נשלח', () async {
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      final gate = Completer<void>();
      runner.systemDragGate = gate;

      session = drag.begin(
        firstTab(),
        colors,
        tabsBloc: tabsBloc,
        cancelDrag: () {},
      );
      drag.setPointerLeftStrip(true, session);
      // שתי פעימות בחוץ, בלי מוק: המסירה ממתינה.
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(
        runner.systemDragCalls,
        0,
        reason: 'הגרירה נמסרה למערכת לפני שהיה מה להציג',
      );

      drag.applySnapshot(
        TabWindowPreview(
          image: await opaqueImage(),
          targetWidth: 1100,
          targetHeight: 760,
        ),
        session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 160));

      expect(runner.setImageCalls, 1);
      expect(
        runner.systemDragCalls,
        1,
        reason: 'המסירה לא יצאה לדרך אחרי המוק',
      );
      expect(runner.imageArrivedAfterHandOff, isFalse);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });

    test(
      'מוק שלא מגיע אינו תוקע את הגרירה — המסירה יוצאת אחרי חלון החסד',
      () async {
        // צילום שנכשל (תת-עץ בלי שכבת ציור) לא יגיע לעולם. תצוגה בגודל
        // השרטוט היא פשרה סבירה; גרירה שאינה נמסרת אינה.
        runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
        final gate = Completer<void>();
        runner.systemDragGate = gate;

        session = drag.begin(
          firstTab(),
          colors,
          tabsBloc: tabsBloc,
          cancelDrag: () {},
        );
        drag.setPointerLeftStrip(true, session);
        await _waitAtLeastUntil(
          const Duration(milliseconds: 620),
          () => runner.systemDragCalls == 1,
        );

        expect(runner.setImageCalls, 0);
        expect(runner.systemDragCalls, 1);
        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 60));
      },
    );

    test('כשל בשליחת מוק ממתין לחלון החסד ואז מוסר למערכת', () async {
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.imageError = services.PlatformException(code: 'set-image-failed');
      final gate = Completer<void>();
      runner.systemDragGate = gate;

      session = drag.begin(
        firstTab(),
        colors,
        tabsBloc: tabsBloc,
        cancelDrag: () {},
      );
      drag.setPointerLeftStrip(true, session);
      drag.applySnapshot(
        TabWindowPreview(
          image: await opaqueImage(),
          targetWidth: 1100,
          targetHeight: 760,
        ),
        session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(runner.setImageCalls, 1);
      expect(runner.systemDragCalls, 0);

      await _waitAtLeastUntil(
        const Duration(milliseconds: 470),
        () => runner.systemDragCalls == 1,
      );
      expect(runner.systemDragCalls, 1);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });

    test('עדכונים מגרירה קודמת נדחים כשהמקור התחלף', () async {
      runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);
      final previous = drag.begin(firstTab(), colors, tabsBloc: tabsBloc);
      drag.end(previous);
      session = drag.begin(
        tabsBloc.state.tabs.last,
        colors,
        tabsBloc: tabsBloc,
      );

      drag.setPointerLeftStrip(true, previous);
      drag.end(previous);
      drag.applySnapshot(
        TabWindowPreview(
          image: await opaqueImage(),
          targetWidth: 1100,
          targetHeight: 760,
        ),
        previous,
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(runner.setImageCalls, 0);
      expect(runner.outsideStripChanges, isEmpty);
      await applyMock(drag);
      drag.setPointerLeftStrip(true, session);
      await Future<void>.delayed(Duration.zero);
      expect(runner.setImageCalls, 1);
      expect(runner.outsideStripChanges, [true]);

      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      final staleDrop = drag.handleDroppedOutside(
        firstTab(),
        tabsBloc,
        previous,
      );
      runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);
      await staleDrop;
      expect(runner.openWindowCalls, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test('שליחת מוק ישן אינה מאשרת מסירה של גרירה חדשה', () async {
      final gate = Completer<void>();
      runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);
      runner.cursorY = 200;
      runner.imageGate = gate;

      session = drag.begin(firstTab(), colors, tabsBloc: tabsBloc);
      drag.applySnapshot(
        TabWindowPreview(
          image: await opaqueImage(),
          targetWidth: 1100,
          targetHeight: 760,
        ),
        session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(runner.setImageCalls, 1);

      drag.end();
      session = drag.begin(firstTab(), colors, tabsBloc: tabsBloc);
      drag.setPointerLeftStrip(true, session);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      runner.cursorY = 0;
      runner.approachingTop = true;
      await Future<void>.delayed(const Duration(milliseconds: 160));

      expect(runner.systemDragCalls, 0);
    });
  });
}

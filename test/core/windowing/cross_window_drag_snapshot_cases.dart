part of 'cross_window_tab_drag_test.dart';

void _snapshotAndTransferTests() {
  group('מסירה מוקדמת בדרך מעלה, בעוד הסמן בתוך החלון', () {
    // ⚠️ שני דברים שהלוג לימד, ושניהם נגד האינטואיציה הראשונה:
    //
    // 1. הסמן **כן** יוצא מחלון המקור בחלון שצמוד לראש המסך — הוא נקרא
    //    כמי שיצא בדיוק ב-`y == 0`, ולכן המסירה למערכת כן קורית.
    // 2. ובכל זאת מסדר החלונות לא נפתח: ה-shell פותח אותו כשהחלון הנגרר
    //    **נכנס** לאזור העליון בזמן לולאת ההזזה, ומסירה בפיקסל האחרון
    //    אינה משאירה שום נסיעה שתיראה כמו כניסה. יציאה בצד
    //    (`cursor=(890,134)`) כן קיבלה מסדר חלונות; `(582,0)` לא.
    //
    // ⚠️ ומה שמפריד את המסירה מסידור כרטיסיות הוא **יציאה מהרצועה**,
    // ולא גאומטריית המסך. גרסה ראשונה של התיקון גידרה לפי אזור
    // ההתקרבות ולפי נסיעה מעלה, בהנחה שהאזור נשאר מעל הרצועה — והנחה
    // זו שגויה: הרצועה **היא** הסרגל העליון (0..40 יחידות לוגיות),
    // והאזור (28) יושב בתוכה. סקירה מצאה את זה, והבדיקות כאן שחזרו:
    // סידור אופקי עם סחיפה מעלה נמסר למערכת והמחווה אבדה.

    /// די לכמה פעימות של 60ms, בזמן אמת.
    const settle = Duration(milliseconds: 200);

    Future<void> settleUntil(bool Function() done) =>
        _waitAtLeastUntil(settle, done);

    const colors = DragPreviewColors(
      tab: Color(0xFF202020),
      border: Color(0xFF404040),
      text: Color(0xFFF0F0F0),
    );

    /// הסמן מעל חלון המקור עצמו — המצב שבו הבאג התקיים.
    void overSelf() {
      runner.cursorTarget = (slot: 1, isSelf: true, isShellTray: false);
    }

    /// מתחיל גרירה מגובה [fromY], ומחזיר האם היא בוטלה.
    ///
    /// ⚠️ הגובה נקבע **לפני** ההתחלה: נקודת המוצא נדגמת ב-`begin` עצמו,
    /// כי הפעימה הראשונה מגיעה 60ms מאוחר מדי — ראו `_captureDragOrigin`.
    ///
    /// [withMock] הוא ברירת המחדל כי זה המצב האמיתי: הרצועה מרכיבה את מוק
    /// החלון ושולחת אותו בתחילת כל גרירה. המסירה המוקדמת ממתינה לו.
    ///
    /// [leftStrip] מדמה את מה שהרצועה מדווחת ב-`onLeave` — הסמן משך את
    /// הכרטיסיה מחוץ לרצועה. ברירת המחדל היא **סידור**, כלומר בלי יציאה,
    /// כדי שבדיקה שלא הצהירה על יציאה לא תיהנה מהמסירה בשקט.
    Future<bool Function()> startDragAt(
      OpenedTab tab,
      int fromY, {
      bool withMock = true,
      bool leftStrip = false,
    }) async {
      overSelf();
      runner.cursorY = fromY;
      runner.approachingTop = false;
      var cancelled = false;
      session = drag.begin(
        tab,
        colors,
        tabsBloc: tabsBloc,
        cancelDrag: () => cancelled = true,
      );
      if (leftStrip) drag.setPointerLeftStrip(true, session);
      if (withMock) await applyMock(drag);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return () => cancelled;
    }

    /// מזיז את הסמן לגובה [toY] ומדווח שהוא מתקרב לראש הצג.
    void moveToTop(int toY) {
      runner.cursorY = toY;
      runner.approachingTop = true;
    }

    test('נסיעה מעלה אל אזור ההתקרבות מוסרת את הגרירה למערכת', () async {
      final cancelled = await startDragAt(firstTab(), 200, leftStrip: true);
      expect(runner.systemDragCalls, 0, reason: 'ברצועה — אין מסירה');

      moveToTop(20);
      await settleUntil(() => runner.systemDragCalls > 0 && cancelled());

      expect(
        runner.systemDragCalls,
        1,
        reason: 'בלי המסירה מסדר החלונות אינו נפתח כלל',
      );
      expect(cancelled(), isTrue, reason: 'גרירת Flutter מבוטלת במסירה');
    });

    test('⚠️ המסירה בתוך החלון נשארת בלולאת ההזזה, בלי OLE', () async {
      await startDragAt(firstTab(), 200, leftStrip: true);
      moveToTop(20);
      await settleUntil(() => runner.systemDragCalls > 0);

      final args = runner.systemDragArgs.single;
      expect(args is Map ? args['ole'] : null, isNull);
    });

    test('⚠️ המסירה מקדימה את הקצה ומשאירה נסיעה ללולאת ההזזה', () async {
      // ⚠️ זו כל נקודת התיקון. `y=20` הוא **לא** הקצה: מכאן והלאה
      // המשתמש ממשיך לנסוע מעלה בתוך לולאת ההזזה של Windows, וזו
      // הנסיעה שה-shell רואה כ"החלון נכנס לאזור העליון". מסירה
      // ב-`y=0` — מה שהיה קורה קודם — אינה משאירה כלום.
      await startDragAt(firstTab(), 200, leftStrip: true);
      moveToTop(20);
      await settleUntil(() => runner.systemDragCalls > 0);

      expect(runner.systemDragCalls, 1);
      expect(
        runner.cursorY,
        greaterThan(0),
        reason: 'מסירה בקצה עצמו היא הבאג, לא התיקון',
      );
    });

    test('ההצמדה שנבחרה פותחת חלון במסגרת שלה', () async {
      // המסלול המלא: נסיעה מעלה → מסירה → מסדר החלונות → בחירת אזור.
      runner.systemDragTarget = (slot: 1, isSelf: true, isShellTray: false);
      runner.systemDragResult = (
        ran: true,
        snapped: true,
        left: 960,
        top: 0,
        width: 960,
        height: 1040,
      );

      await startDragAt(firstTab(), 200, leftStrip: true);
      moveToTop(20);
      await settleUntil(
        () =>
            runner.openWindowCalls > 0 &&
            tabsBloc.events.whereType<RemoveTab>().isNotEmpty,
      );

      expect(runner.openWindowCalls, 1);
      final bounds = runner.lastOpenArgs?['bounds'] as Map<Object?, Object?>?;
      expect(bounds?['left'], 960);
      expect(bounds?['width'], 960);
      expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
    });

    test('שחרור בלי הצמדה מעל חלון המקור — הכרטיסיה נשארת במקומה', () async {
      // ⚠️ זו רשת הביטחון של המסירה המוקדמת: מהרגע שהיא קורית גרירת
      // Flutter מבוטלת, ולכן חייבת להיות דרך לומר "התחרטתי". שחרור מעל
      // החלון עצמו הוא היא, וההתנהגות הזו קיימת ממילא בכל מסלול מסירה.
      final source = _FakePeer(1, accept: true)..register();
      addTearDown(source.dispose);
      runner.systemDragTarget = (slot: 1, isSelf: true, isShellTray: false);
      runner.systemDragResult = (
        ran: true,
        snapped: false,
        left: 0,
        top: 0,
        width: 623,
        height: 678,
      );

      await startDragAt(firstTab(), 200, leftStrip: true);
      moveToTop(20);
      await settleUntil(() => runner.systemDragCalls > 0);

      expect(runner.systemDragCalls, 1, reason: 'המסירה כן קרתה');
      expect(runner.openWindowCalls, 0);
      expect(source.receivedTabs, 0);
      expect(tabsBloc.events, isEmpty, reason: 'הכרטיסיה לא זזה');
    });

    test('⚠️ סידור אופקי עם סחיפה מעלה בתוך הרצועה אינו נמסר', () async {
      // ⚠️ הרגרסיה שהסקירה מצאה, ושהבדיקה הזו שחזרה לפני התיקון.
      //
      // הרצועה **היא** הסרגל העליון (0..40 יחידות לוגיות), ואזור
      // ההתקרבות (28) יושב בתוכה — כלומר תפיסה בשליש התחתון של כרטיסיה
      // וסחיפה מעלה בזמן סידור נמסרה למערכת, גרירת Flutter בוטלה,
      // ו-`MoveTab` לא נורה מעולם. הסידור פשוט אבד.
      //
      // `leftStrip: false` — סידור אינו יוצא מהרצועה, וזה כל ההבדל.
      final cancelled = await startDragAt(firstTab(), 35);
      moveToTop(8);
      await Future<void>.delayed(settle);

      expect(runner.systemDragCalls, 0, reason: 'הסידור נחטף למסירה');
      expect(cancelled(), isFalse, reason: 'גרירת Flutter בוטלה באמצע סידור');
      expect(tabsBloc.events, isEmpty);
    });

    test('⚠️ סידור ברצועה האנכית — שעולה מעצמו — אינו נמסר', () async {
      // ⚠️ ברצועה האנכית זה גרוע יותר: שם סידור **הוא** מחווה שעולה,
      // ומעבר של משבצת אחת (`kVerticalTabHeight` = 38) עובר את סף
      // הנסיעה בעצמו. גרירה של הכרטיסיה השלישית למקום הראשון בחלון
      // שצמוד לראש המסך נמסרה למערכת.
      final cancelled = await startDragAt(firstTab(), 78);
      moveToTop(20);
      await Future<void>.delayed(settle);

      expect(runner.systemDragCalls, 0);
      expect(cancelled(), isFalse);
      expect(tabsBloc.events, isEmpty);
    });

    test('⚠️ סידור של כרטיסיה שאינה ניתנת להעברה אינו מציג שגיאה', () async {
      // ⚠️ `_rejectTransfer` במסלול שבתוך החלון הפך סידור מקומי של
      // כרטיסיה כזו להודעת שגיאה "אי אפשר להעביר לחלון אחר" — משפט
      // שאינו נכון על מה שהמשתמש עשה — וגם ביטל את הגרירה. ההודעה
      // נשארת רק במסלול היציאה מהחלון, שם היא מתארת את הכוונה.
      tabsBloc.emitState(
        TabsState(tabs: [_UnserializableTab(), firstTab()], currentTabIndex: 0),
      );

      final cancelled = await startDragAt(tabsBloc.state.tabs.first, 35);
      moveToTop(8);
      await Future<void>.delayed(settle);

      expect(cancelled(), isFalse, reason: 'הסידור בוטל בגלל הודעת שגיאה');
      expect(runner.systemDragCalls, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test('⚠️ כרטיסיה שאינה ניתנת להעברה אינה נמסרת גם אחרי יציאה', () async {
      tabsBloc.emitState(
        TabsState(tabs: [_UnserializableTab(), firstTab()], currentTabIndex: 0),
      );

      await startDragAt(tabsBloc.state.tabs.first, 200, leftStrip: true);
      moveToTop(20);
      await Future<void>.delayed(settle);

      expect(runner.systemDragCalls, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test('⚠️ סידור כרטיסיות ברצועה אינו נחטף', () async {
      // ⚠️ הבדיקה שמגנה על המחווה הנפוצה. אזור ההתקרבות חייב להישאר
      // **מעל** רצועת הכרטיסיות: מסירה שהייתה נוגעת בה מבטלת את גרירת
      // Flutter באמצע סידור, כלומר הסידור אובד.
      final cancelled = await startDragAt(firstTab(), 200, leftStrip: true);
      final moving = Timer.periodic(
        const Duration(milliseconds: 30),
        (_) => runner.cursorX += 40,
      );
      addTearDown(moving.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      moving.cancel();

      expect(runner.systemDragCalls, 0);
      expect(cancelled(), isFalse, reason: 'הסידור נשאר בידי Flutter');
      expect(tabsBloc.events, isEmpty);
    });

    test('⚠️ תפיסה שכבר ליד ראש המסך, בלי נסיעה, אינה נמסרת', () async {
      // ⚠️ בלי תנאי הנסיעה כל גרירה שהתחילה ליד ראש המסך הייתה נמסרת
      // בפעימה הראשונה — כלומר סידור כרטיסיות בחלון שצמוד לראש המסך
      // היה נעלם מהתוכנה כליל.
      final cancelled = await startDragAt(firstTab(), 12);
      runner.approachingTop = true;
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(runner.systemDragCalls, 0);
      expect(cancelled(), isFalse);
    });

    test('⚠️ ממתינה למוק החלון, ואינה מוסרת עם שרטוט', () async {
      // ⚠️ זו הרגרסיה שדווחה: "כשקופץ מסדר החלונות יופיע בעכבר החלון
      // הממוזער — כרגע מופיע רק סימול של כרטיסייה".
      //
      // `SetImage` מדלג על `Compose` בזמן לולאת ההזזה, ולכן מוק שמגיע
      // אחרי המסירה אינו מוצג לעולם והמשתמש גורר את שרטוט ה-GDI. בגרירה
      // החוצה זה לא נראה — הצילום מזמן הגיע — אבל המסירה המוקדמת יורה
      // תוך פעימות בודדות ומקדימה אותו.
      final cancelled = await startDragAt(
        firstTab(),
        200,
        withMock: false,
        leftStrip: true,
      );
      moveToTop(20);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(
        runner.systemDragCalls,
        0,
        reason: 'בלי מוק המסירה הייתה גוררת ראש כרטיסיה ב-176×40',
      );
      expect(cancelled(), isFalse);

      // ברגע שהמוק בידי הנייטיב, הפעימה הבאה מוסרת.
      await applyMock(drag);
      await settleUntil(() => runner.systemDragCalls > 0);

      expect(runner.systemDragCalls, 1);
      expect(
        runner.imageArrivedAfterHandOff,
        isFalse,
        reason: 'המוק הקדים את לולאת ההזזה — זו כל הנקודה',
      );
    });

    test('ירידה לאזור הקריאה וחזרה מעלה נחשבת נסיעה מעלה', () async {
      // ⚠️ הנסיעה נמדדת מהנקודה **הנמוכה** ביותר ולא מנקודת ההתחלה:
      // גרירה שירדה לאזור הקריאה וחזרה מעלה היא יציאה מעלה לכל דבר.
      await startDragAt(firstTab(), 100, leftStrip: true);
      runner.cursorY = 400;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(runner.systemDragCalls, 0, reason: 'למטה — אין מסירה');

      moveToTop(20);
      await settleUntil(() => runner.systemDragCalls > 0);

      expect(runner.systemDragCalls, 1);
    });
  });

  group('כרטיסיה שאינה שורדת סריאליזציה', () {
    const colors = DragPreviewColors(
      tab: Color(0xFF202020),
      border: Color(0xFF404040),
      text: Color(0xFFF0F0F0),
    );

    setUp(() {
      tabsBloc.emitState(
        TabsState(tabs: [_UnserializableTab(), firstTab()], currentTabIndex: 0),
      );
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
    });

    test('נחסמת לפני כל ניסיון העברה', () async {
      await drag.handleDroppedOutside(tabsBloc.state.tabs.first, tabsBloc);

      expect(runner.openWindowCalls, 0);
      expect(tabsBloc.events, isEmpty);
    });

    test('⚠️ הגרירה נעצרת בפעימה הראשונה בחוץ ואינה חוזרת בלולאה', () async {
      // ⚠️ הבדיקה הזו היא ההגנה על H4: `canTransfer` בונה כרטיסיה מלאה —
      // BLoC, repository ומנויים — וקודם לכן היא נקראה מתוך לולאת הפעימות
      // של 60ms. כשהכרטיסיה נדחתה, `_handOffToSystem` חזר בלי לסמן דבר,
      // הטיימר המשיך, וכל 60ms נבנה BLoC חדש ונזרק כל עוד הסמן בחוץ.
      var cancelled = false;
      session = drag.begin(
        tabsBloc.state.tabs.first,
        colors,
        tabsBloc: tabsBloc,
        cancelDrag: () => cancelled = true,
      );
      drag.setPointerLeftStrip(true, session);
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(cancelled, isTrue, reason: 'הגרירה בוטלה עם הודעה');
      expect(runner.systemDragCalls, 0, reason: 'לא נמסרה למערכת');
      expect(runner.openWindowCalls, 0);
      expect(tabsBloc.events, isEmpty);
      // הפעימות נמשכו 400ms; בלי העצירה היו כאן שש קריאות ומעלה.
      expect(runner.cursorQueries, lessThanOrEqualTo(2));
    });
  });

  group('העברה של לשונית עם תיקוני תוסף שלא נשמרו', () {
    // הבדיקה המקורית (confirmTransfer) ולא מדומה — כולל השמירה לטיוטה והדיאלוג.
    final service = PluginCorrectionSessionService.instance;
    late Database db;
    late ControllableCorrectionDraftRepository drafts;
    late Duration savedFlushTimeout;
    late TextBookTab tab;
    late String tabId;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
    });

    setUp(() {
      savedFlushTimeout = PluginCorrectionSessionService.flushTimeout;
      PluginCorrectionSessionService.flushTimeout = const Duration(
        milliseconds: 50,
      );
      db = sqlite3.openInMemory();
      drafts = ControllableCorrectionDraftRepository(
        PluginCorrectionDraftRepository.direct(db),
      );
      service.draftRepository = drafts;
      tab = TextBookTab(book: TextBook(id: 1, title: 'ספר'), index: 0);
      tabId = PluginCorrectionSessionService.tabIdFor(tab);
      tabsBloc.emitState(
        TabsState(tabs: [tab, firstTab()], currentTabIndex: 0),
      );
    });

    tearDown(() async {
      drafts.failWrites = false;
      if (drafts.gate case final gate? when !gate.isCompleted) gate.complete();
      await service.purgeOwner('p');
      PluginCorrectionSessionService.flushTimeout = savedFlushTimeout;
      db.close();
    });

    Future<void> pumpApp(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const SizedBox()),
    );

    /// סשן עם עריכה אחת; רץ בזמן אמת כדי שטיימרי השמירה לא יהיו מדומים.
    Future<void> beginAndEdit(WidgetTester tester) => tester.runAsync(() async {
      await service.begin(
        owner: 'p',
        tabId: tabId,
        bookId: 'ספר',
        bookUid: 'id:1',
        libraryVersion: 'v1',
        loadSource: (_) async => 'מקור',
      );
      service.editParagraph(tabId, 0, 'מקור', 'תיקון');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    /// מתחיל את [action] בזמן אמת ומחזיר אותו בלי לחכות לסופו (הדיאלוג חוסם).
    Future<({Future<void> done})> start(
      WidgetTester tester,
      Future<void> Function() action,
    ) async {
      late Future<void> pending;
      await tester.runAsync(() async {
        pending = action();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      return (done: pending);
    }

    Future<void> finish(
      WidgetTester tester,
      ({Future<void> done}) pending,
    ) async {
      await tester.pumpAndSettle();
      await tester.runAsync(() => pending.done);
      UiSnack.hide();
      await tester.pumpAndSettle();
    }

    void expectTransferred() {
      expect(tabsBloc.events.whereType<RemoveTab>(), hasLength(1));
    }

    void expectStayed(_FakePeer? peer) {
      expect(tabsBloc.events.whereType<RemoveTab>(), isEmpty);
      expect(runner.openWindowCalls, 0);
      expect(peer?.receivedTabs ?? 0, 0);
      expect(service.hasSessionForTab(tabId), isTrue);
      expect(service.displayText(tabId, 0, 'מקור'), 'תיקון');
    }

    // שני היעדים של שחרור מחוץ לחלון: חלון אוצריא אחר, או שולחן העבודה.
    for (final toPeer in [true, false]) {
      final where = toPeer ? 'לחלון אחר' : 'לחלון חדש';

      _FakePeer? setTarget() {
        if (!toPeer) {
          runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
          return null;
        }
        final peer = _FakePeer(2, accept: true)..register();
        addTearDown(peer.dispose);
        runner.cursorTarget = (slot: 2, isSelf: false, isShellTray: false);
        return peer;
      }

      void expectSent(_FakePeer? peer) {
        expectTransferred();
        if (toPeer) {
          expect(peer!.receivedTabs, 1);
          expect(runner.openWindowCalls, 0);
        } else {
          expect(runner.openWindowCalls, 1);
        }
      }

      testWidgets('$where: כתיבה ממתינה שמסתיימת בזמן השמירה — בלי דיאלוג', (
        tester,
      ) async {
        PluginCorrectionSessionService.flushTimeout = const Duration(
          seconds: 5,
        );
        await pumpApp(tester);
        drafts.gate = Completer<void>();
        await beginAndEdit(tester);
        final peer = setTarget();

        var done = false;
        final pending = await start(
          tester,
          () => drag.handleDroppedOutside(tab, tabsBloc).whenComplete(() {
            done = true;
          }),
        );
        expect(done, isFalse, reason: 'ההעברה אמורה להמתין לכתיבה');
        expect(tabsBloc.events, isEmpty);

        drafts.gate!.complete();
        await finish(tester, pending);

        expect(find.text(unsavedChangesDialogTitle), findsNothing);
        expectSent(peer);
      });

      testWidgets('$where: כתיבה שנכשלת — דיאלוג, וביטול משאיר הכל', (
        tester,
      ) async {
        await pumpApp(tester);
        drafts.failWrites = true;
        await beginAndEdit(tester);
        final peer = setTarget();

        final pending = await start(
          tester,
          () => drag.handleDroppedOutside(tab, tabsBloc),
        );
        expect(find.text(unsavedChangesDialogTitle), findsOneWidget);

        await tester.tap(find.text('ביטול'));
        await finish(tester, pending);

        expectStayed(peer);
      });

      testWidgets('$where: כתיבה שנכשלת — "סגור בכל זאת" מעביר', (
        tester,
      ) async {
        await pumpApp(tester);
        drafts.failWrites = true;
        await beginAndEdit(tester);
        final peer = setTarget();

        final pending = await start(
          tester,
          () => drag.handleDroppedOutside(tab, tabsBloc),
        );
        expect(find.text(unsavedChangesDialogTitle), findsOneWidget);

        await tester.tap(find.text(unsavedChangesCloseAnyway));
        await finish(tester, pending);

        expectSent(peer);
      });

      testWidgets('$where: טיוטה שנשמרה — בלי דיאלוג', (tester) async {
        await pumpApp(tester);
        await beginAndEdit(tester);
        await tester.runAsync(() async {
          expect(await service.flushAll(), isTrue);
        });
        final peer = setTarget();

        final pending = await start(
          tester,
          () => drag.handleDroppedOutside(tab, tabsBloc),
        );
        expect(find.text(unsavedChangesDialogTitle), findsNothing);
        await finish(tester, pending);

        expectSent(peer);
      });
    }

    testWidgets('מסירה ל-Windows: כתיבה שנכשלת — ביטול בדיאלוג משאיר הכל', (
      tester,
    ) async {
      await pumpApp(tester);
      drafts.failWrites = true;
      await beginAndEdit(tester);
      final peer = _FakePeer(2, accept: true)..register();
      addTearDown(peer.dispose);
      runner.cursorTarget = (slot: null, isSelf: false, isShellTray: false);
      runner.systemDragTarget = (slot: 2, isSelf: false, isShellTray: false);

      await tester.runAsync(() async {
        session = drag.begin(
          tab,
          const DragPreviewColors(
            tab: Color(0xFF202020),
            border: Color(0xFF404040),
            text: Color(0xFFF0F0F0),
          ),
          tabsBloc: tabsBloc,
          cancelDrag: () {},
        );
        drag.setPointerLeftStrip(true, session);
        await _waitAtLeastUntil(
          const Duration(milliseconds: 900),
          () => runner.systemDragCalls == 1,
        );
      });
      await tester.pumpAndSettle();
      expect(runner.systemDragCalls, 1);
      expect(find.text(unsavedChangesDialogTitle), findsOneWidget);

      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      UiSnack.hide();
      await tester.pumpAndSettle();

      expectStayed(peer);
      expect(runner.endCalls, greaterThanOrEqualTo(1), reason: 'הרוח הוסתרה');
    });
  });
}

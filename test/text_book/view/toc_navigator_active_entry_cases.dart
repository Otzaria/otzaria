part of 'toc_navigator_screen_test.dart';

void _activeEntryTests(bool engineReady) {
  testWidgets('שינוי visibleIndices מעדכן את ה-active highlight בלי קריסה', (
    tester,
  ) async {
    // הבדיקה הזו מגנה על: activeIndex מחושב מ-visibleIndices.first
    // ומועבר לבנייה (לפני האופטימיזציה, כל ערך חישב לעצמו O(n)).
    final toc = [
      TocEntry(text: 'first', index: 0, level: 1),
      TocEntry(text: 'second', index: 5, level: 1),
      TocEntry(text: 'third', index: 10, level: 1),
    ];

    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: null),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();
    String? selectedTitle() => tester
        .widgetList<NavTreeTile>(find.byType(NavTreeTile))
        .where((tile) => tile.isSelected)
        .map((tile) => tile.title)
        .singleOrNull;
    expect(selectedTitle(), 'first');

    // שינוי ה-visibleIndices → activeIndex משתנה ל-second (אינדקס 5).
    bloc.emitState(
      (bloc.state as TextBookLoaded).copyWith(visibleIndices: [7]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(selectedTitle(), 'second');

    // שינוי ל-third
    bloc.emitState(
      (bloc.state as TextBookLoaded).copyWith(visibleIndices: [15]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(selectedTitle(), 'third');

    // הוידג'ט לא קרס — כל הערכים עדיין נראים.
    expect(find.text('first'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
    expect(find.text('third'), findsOneWidget);
  });

  testWidgets('פתיחת הפאנל (showLeftPane false→true) גוללת למיקום הפעיל', (
    tester,
  ) async {
    // TOC ארוך שגולש מהמסך, עם פריט פעיל רחוק. כשהפאנל סגור אסור לגלול
    // (גלילה ברוחב 0 הייתה משבשת את ה-guard), וברגע הפתיחה יש לגלול אליו.
    final toc = List.generate(
      50,
      (i) => TocEntry(text: 'פרק $i', index: i, level: 1),
    );

    final closed = _loadedState(
      toc: toc,
      visibleIndices: const [45],
      selectedIndex: 45,
      showLeftPane: false,
    );

    final bloc = _TestTextBookBloc(closed);
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();

    double tocOffset() => tester
        .widget<ScrollablePositionedList>(find.byType(ScrollablePositionedList))
        .itemScrollController!
        .scrollController!
        .offset;

    // פאנל סגור → אין גלילה.
    expect(tocOffset(), 0);

    // פתיחת הפאנל → גלילה למיקום הפעיל, בלי לאלץ frames.
    bloc.emitState(closed.copyWith(showLeftPane: true));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }

    expect(tocOffset(), greaterThan(0));
  });

  testWidgets(
    'גלילת הספר שנעצרה גוללת את העץ לערך הפעיל בלי frames נוספים (issue #1913)',
    (tester) async {
      final toc = List.generate(
        50,
        (i) => TocEntry(text: 'פרק $i', index: i * 10, level: 1),
      );
      final initial = _loadedState(toc: toc, visibleIndices: const [0]);
      final bloc = _TestTextBookBloc(initial);
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();

      // העדכון האחרון של השורה הגלויה מגיע אחרי שהגלילה בספר נעצרה, וכלום
      // אחר אינו מבקש frame — pump רץ רק על frames שהתבקשו בפועל.
      bloc.emitState(initial.copyWith(visibleIndices: [455]));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final offset = tester
          .widget<ScrollablePositionedList>(
            find.byType(ScrollablePositionedList),
          )
          .itemScrollController!
          .scrollController!
          .offset;
      expect(offset, greaterThan(0));
    },
  );

  testWidgets(
    'פתיחת הפאנל בערך עמוק שענפיו סגורים פותחת אותם וגוללת אליו (issue #1913)',
    (tester) async {
      // ענפי רמה 2 שאינם ראשונים סגורים כברירת מחדל, כך שהערך הפעיל נבנה
      // רק אחרי שהענף נפתח.
      final toc = List.generate(20, (c) {
        final chapter = TocEntry(text: 'פרק $c', index: c * 100, level: 1);
        for (var s = 0; s < 4; s++) {
          final section = TocEntry(
            text: 'סימן $c.$s',
            index: c * 100 + 1 + s * 10,
            level: 2,
            parent: chapter,
          );
          for (var l = 0; l < 4; l++) {
            section.children.add(
              TocEntry(
                text: 'סעיף $c.$s.$l',
                index: c * 100 + 2 + s * 10 + l,
                level: 3,
                parent: section,
              ),
            );
          }
          chapter.children.add(section);
        }
        return chapter;
      });
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: 1534),
      );
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      // הפאנל בונה את TocViewer רק כשהוא נפתח.
      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();

      final viewport = tester.getRect(find.byType(ScrollablePositionedList));
      final row = tester.getRect(find.text('סעיף 15.3.2'));
      expect(row.top, greaterThanOrEqualTo(viewport.top));
      expect(row.bottom, lessThanOrEqualTo(viewport.bottom));
    },
  );

  testWidgets('פסקה נבחרת באמצע פרק מסמנת את הפרק וגוללת אליו (issue #2228)', (
    tester,
  ) async {
    final toc = List.generate(
      50,
      (i) => TocEntry(text: 'פרק $i', index: i * 10, level: 1),
    );
    // שורה 455 היא פסקה בתוך "פרק 45", למשל תוצאת חיפוש שנפתחה.
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: 455),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();

    final selected = tester
        .widgetList<NavTreeTile>(find.byType(NavTreeTile))
        .where((tile) => tile.isSelected)
        .map((tile) => tile.title);
    expect(selected, ['פרק 45']);
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    final row = tester.getRect(find.text('פרק 45'));
    expect(row.top, greaterThanOrEqualTo(viewport.top));
    expect(row.bottom, lessThanOrEqualTo(viewport.bottom));
  });

  testWidgets(
    'ניקוי חיפוש בין תזמון הגלילה לביצועה אינו זורק או מאבד את היעד',
    (tester) async {
      final toc = List.generate(
        600,
        (i) => TocEntry(
          text: i == 5 ? 'unique-target' : 'item $i',
          index: i,
          level: 1,
        ),
      );
      final initial = _loadedState(toc: toc, visibleIndices: const [0]);
      final bloc = _TestTextBookBloc(initial);
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();

      await _typeInSearch(tester, 'unique');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ScrollablePositionedList), findsOneWidget);

      // השינוי מתזמן גלילה לפי הרשימה המסוננת; הניקוי משנה את המספור.
      bloc.emitState(initial.copyWith(selectedIndex: 5));

      // ניקוי מיידי — לפני ה-frame שבו הגלילה רצה.
      // הקלט הגולמי — WidgetTester.enterText מריץ frame ביניים משלו,
      // והגלילה הייתה רצה בו לפני שהניקוי מוחל.
      tester.testTextInput.enterText('');
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(ScrollablePositionedList), findsOneWidget);
      expect(find.text('unique-target'), findsOneWidget);
    },
    skip: !engineReady,
  );

  testWidgets('emit חוזר עם אותו state לא קורס ולא משכפל פריטים', (
    tester,
  ) async {
    // הגנה מפני באג: אם buildWhen מחזיר true בטעות לאותו state, צריך
    // שהבנייה תהיה idempotent — לא יווצרו כפילויות.
    final toc = [
      TocEntry(text: 'unique-a', index: 0, level: 1),
      TocEntry(text: 'unique-b', index: 5, level: 1),
    ];

    final state = _loadedState(
      toc: toc,
      visibleIndices: const [0],
      selectedIndex: null,
    );

    final bloc = _TestTextBookBloc(state);
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    // 5 emits של אותו state — לא יצירת כפילויות.
    for (var i = 0; i < 5; i++) {
      bloc.emitState(state.copyWith(fontSize: state.fontSize + 0.001 * i));
      await tester.pump();
    }

    expect(find.text('unique-a'), findsOneWidget);
    expect(find.text('unique-b'), findsOneWidget);
  });

  testWidgets('שורות העץ בעיצוב הספרייה: NavTreeTile בתוך כרטיס מקובץ', (
    tester,
  ) async {
    final parent = TocEntry(text: 'שער', index: 0, level: 1);
    parent.children.add(
      TocEntry(text: 'סימן א', index: 1, level: 2, parent: parent),
    );
    final bloc = _TestTextBookBloc(
      _loadedState(toc: [parent], visibleIndices: const [0]),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    // כותרת ראשית מעל הרשימה — בעיצוב הכותרת של תוצאות החיפוש.
    expect(find.byType(NavTreeHeader), findsOneWidget);
    expect(find.byType(NavTreeGroupCard), findsWidgets);
    expect(find.widgetWithText(NavTreeTile, 'שער'), findsOneWidget);
    expect(find.widgetWithText(NavTreeTile, 'סימן א'), findsOneWidget);
    // כותרות TOC אינן תיקיות
    expect(find.byIcon(FluentIcons.folder_24_regular), findsNothing);
    expect(find.byIcon(FluentIcons.folder_open_24_regular), findsNothing);
  });

  testWidgets('שורת כותרת היא טקסט בלבד, ללא אייקון (issue #1226)', (
    tester,
  ) async {
    final toc = [
      TocEntry(text: 'הקדמה', index: 0, level: 1),
      TocEntry(text: 'שער ראשון', index: 5, level: 1),
    ];
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: null),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    expect(find.byIcon(OtzariaIcons.text_bullet_list_24_regular), findsNothing);
    expect(find.byIcon(FluentIcons.text_bullet_list_24_regular), findsNothing);
  });

  // ── issue #1250: גרירה (משטח מגע / מגע) לא בונה מחדש את כל החלונית ────
  testWidgets('גרירת הרשימה אינה מפעילה rebuild של TocViewer', (tester) async {
    final toc = List.generate(
      60,
      (i) => TocEntry(text: 'item $i', index: i, level: 1),
    );
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0], selectedIndex: null),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pumpAndSettle();

    var tocViewerRebuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is TocViewer) tocViewerRebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    // גרירה עם dragDetails — הודעות ScrollStart/ScrollEnd של גרירה ידנית.
    await tester.drag(
      find.byType(ScrollablePositionedList),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ScrollablePositionedList),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.pixels, greaterThan(0), reason: 'הרשימה נגללה');
    expect(
      tocViewerRebuilds,
      0,
      reason: 'setState בתחילת/סוף גלילה גורם לפריים ארוך שקוטע את האינרציה',
    );
  });

  testWidgets(
    'קפיצה לערך רחוק בספר גדול אינה בונה שורות כפולות (מיקרופדיה תלמודית)',
    (tester) async {
      final toc = _loadMikropediaToc();
      // כמאה שורות מתחת לראש: רחוק מהתצוגה, כך שהגלילה בונה שורות חדשות.
      final target = toc.single.children[80];
      final initial = _loadedState(toc: toc, visibleIndices: const [0]);
      final bloc = _TestTextBookBloc(initial);
      addTearDown(bloc.close);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _wrap(
          TocViewer(
            lines: LineScrollController(),
            closeLeftPaneCallback: () {},
            focusNode: focusNode,
          ),
          bloc,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ScrollablePositionedList), findsOneWidget);
      expect(find.text(target.text), findsNothing);

      bloc.emitState(initial.copyWith(visibleIndices: [target.index]));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        tester.binding.scheduleFrame();
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // היעד מתחת לתצוגה - מובא לקצה התחתון (alignment 0.85), לא למרכז.
      final list = tester.getRect(find.byType(ScrollablePositionedList));
      final row = tester.getRect(find.text(target.text));
      expect(row.top, greaterThan(list.top + list.height * 0.7));
      expect(row.bottom, lessThanOrEqualTo(list.bottom));
    },
  );
}

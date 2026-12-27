part of 'toc_navigator_screen_test.dart';

void _basicTests(bool engineReady) {
  // ── הגנה על מסלול הוירטואליזציה לספרים גדולים ──────────────────────────
  testWidgets('ספר עם TOC > סף → משתמש במסלול ScrollablePositionedList', (
    tester,
  ) async {
    // 100 simanim × 60 seifim = ~6100 ערכים, הרבה מעל סף 500.
    final largeToc = _buildLargeToc(simanim: 100, seifim: 60);

    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: largeToc,
        visibleIndices: const [0],
        selectedIndex: null,
      ),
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

    // המסלול הוירטואלי משתמש ב-ScrollablePositionedList במקום SingleChildScrollView.
    expect(
      find.byType(ScrollablePositionedList),
      findsOneWidget,
      reason: 'ספר גדול חייב להשתמש בוירטואליזציה',
    );

    // וגם — לא כל 6000 הערכים מופיעים ב-DOM (וירטואליזציה אמיתית).
    // ScrollablePositionedList בונה רק את אלו שמתאימים לחלון.
    final allSimanTexts = find.byWidgetPredicate(
      (widget) => widget is Text && (widget.data?.startsWith('siman') ?? false),
    );
    // אסור שיהיו 100 (כל הסימנים) — רק חלק מהם נראים.
    expect(
      tester.widgetList(allSimanTexts).length,
      lessThan(100),
      reason: 'וירטואליזציה: לא כל הסימנים צריכים להיות ב-DOM',
    );
  });

  // DD-26: ההחלטה אם לסגור נמצאת אצל ההורה (לפי פריסת החלונית), לא לפי פלטפורמה.
  testWidgets('מעבר לערך מבקש מההורה לסגור את החלונית, בכל פלטפורמה', (
    tester,
  ) async {
    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: _buildLargeToc(simanim: 3, seifim: 0),
        visibleIndices: const [0],
      ),
    );
    addTearDown(bloc.close);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    var closeRequests = 0;

    await tester.pumpWidget(
      _wrap(
        TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () => closeRequests++,
          focusNode: focusNode,
        ),
        bloc,
      ),
    );
    await tester.pump();

    await tester.tap(find.text('siman 1'));
    await tester.pumpAndSettle();
    expect(closeRequests, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('גלילה בעץ גדול משאירה שדה חיפוש קבוע מעל הרשימה', (
    tester,
  ) async {
    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: _buildLargeToc(simanim: 100, seifim: 60),
        visibleIndices: const [0],
      ),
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
    final field = find.byType(OtzariaSearchField);
    expect(field.hitTestable(), findsOneWidget);
    final fieldRect = tester.getRect(field);

    await tester.drag(
      find.byType(ScrollablePositionedList),
      const Offset(0, -3000),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavTreeHeader), findsNothing);
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.getRect(field), fieldRect);
    expect(focusNode.hasFocus, isFalse);

    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(focusNode.hasFocus, isTrue);
    expect(find.byIcon(FluentIcons.search_24_regular), findsNothing);
  });

  testWidgets('גם עץ של 400 כותרות בונה רק את אזור התצוגה', (tester) async {
    final smallToc = List.generate(
      400,
      (i) => TocEntry(text: 'item $i', index: i, level: 1),
    );

    final bloc = _TestTextBookBloc(
      _loadedState(
        toc: smallToc,
        visibleIndices: const [0],
        selectedIndex: null,
      ),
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

    expect(find.byType(ScrollablePositionedList), findsOneWidget);
    expect(find.byType(NavTreeTile).evaluate().length, lessThan(100));
    expect(find.text('item 399'), findsNothing);
    tester
        .widget<ScrollablePositionedList>(find.byType(ScrollablePositionedList))
        .itemScrollController!
        .jumpTo(index: 400);
    await tester.pumpAndSettle();
    expect(find.text('item 399'), findsOneWidget);
    expect(find.byType(NavTreeTile).evaluate().length, lessThan(100));
  });

  testWidgets('כפתור כווץ הכל מסתיר את הפרקים ומחזיר אותם (issue #1438)', (
    tester,
  ) async {
    final toc = _buildLargeToc(simanim: 3, seifim: 2);
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0]),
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
    expect(find.text('seif 0'), findsNWidgets(3));
    // תפריט הרמות שבכותרת העץ (#3236).
    expect(find.byTooltip(_expansionMenuTooltip), findsOneWidget);

    await _chooseExpansion(tester, 'כווץ הכל');
    await tester.pumpAndSettle();
    expect(find.text('seif 0'), findsNothing);
    expect(find.text('siman 2'), findsOneWidget);

    await _chooseExpansion(tester, 'הרחב הכל');
    await tester.pumpAndSettle();
    expect(find.text('seif 0'), findsNWidgets(3));
  });

  // #3103: הכפתור הולך לפי המצב בפועל — "הרחב הכל" כשאין ענף פתוח (מעבר
  // לשורש שהמצב המכווץ משאיר פתוח), ו"כווץ הכל" כשיש.
  group('כפתור הרחב/כווץ הכל לפי מצב העץ (#3103)', () {
    /// שורש יחיד ששמו אינו שם הספר (ולכן מוצג), ותחתיו פרקים עם דפים.
    List<TocEntry> rootedToc() {
      final root = TocEntry(text: 'שורש', index: 0, level: 1);
      var line = 1;
      for (var c = 0; c < 3; c++) {
        final chapter = TocEntry(
          text: 'פרק $c',
          index: line++,
          level: 2,
          parent: root,
        );
        for (var d = 0; d < 2; d++) {
          chapter.children.add(
            TocEntry(
              text: 'דף $c-$d',
              index: line++,
              level: 3,
              parent: chapter,
            ),
          );
        }
        root.children.add(chapter);
      }
      return [root];
    }

    Future<void> pumpToc(
      WidgetTester tester,
      List<TocEntry> toc, {
      List<int> visibleIndices = const [0],
    }) async {
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: visibleIndices),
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
    }

    // האייקון של תפריט הרמות מראה את הפעולה הצפויה, כמו הכפתור שקדם לו.
    void expectButton(String tooltip) {
      expect(find.byTooltip(_expansionMenuTooltip), findsOneWidget);
      expect(
        find.byIcon(
          tooltip == 'כווץ הכל'
              ? NavTreeCollapseAllButton.collapseIcon
              : NavTreeCollapseAllButton.expandIcon,
        ),
        findsOneWidget,
      );
    }

    Future<void> tapChevron(WidgetTester tester, String title) async {
      await tester.tap(
        find.descendant(
          of: find.ancestor(
            of: find.text(title),
            matching: find.byType(NavTreeTile),
          ),
          matching: find.byType(ExpandingChevron),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('נפתח עם ענפים פתוחים: "כווץ הכל"', (tester) async {
      await pumpToc(tester, _buildLargeToc(simanim: 3, seifim: 2));
      expectButton('כווץ הכל');
    });

    testWidgets('סגירה ידנית של כל הענפים: "הרחב הכל"; פתיחת ענף: "כווץ הכל"', (
      tester,
    ) async {
      await pumpToc(tester, _buildLargeToc(simanim: 3, seifim: 2));
      for (final siman in ['siman 0', 'siman 1', 'siman 2']) {
        await tapChevron(tester, siman);
      }
      expect(find.text('seif 0'), findsNothing);
      expectButton('הרחב הכל');

      await tapChevron(tester, 'siman 1');
      expect(find.text('seif 0'), findsOneWidget);
      expectButton('כווץ הכל');
    });

    testWidgets('שורש פתוח בלבד הוא המצב המכווץ, וגם שורש שנסגר ביד', (
      tester,
    ) async {
      await pumpToc(tester, rootedToc());
      // ברירת המחדל: השורש והפרק הראשון פתוחים.
      expect(find.text('דף 0-0'), findsOneWidget);
      expectButton('כווץ הכל');

      await tapChevron(tester, 'פרק 0');
      expectButton('הרחב הכל');

      await tapChevron(tester, 'שורש');
      expect(find.text('פרק 0'), findsNothing);
      expectButton('הרחב הכל');

      await _chooseExpansion(tester, 'הרחב הכל');
      await tester.pumpAndSettle();
      expect(find.text('דף 2-1'), findsOneWidget);
      expectButton('כווץ הכל');
    });

    testWidgets('נפתח במיקום הקריאה: הענף שלו פתוח, ולכן "כווץ הכל"', (
      tester,
    ) async {
      // שורה 8 היא "דף 2-0": הפרק השלישי נפתח כדי להראות את מיקום הקריאה.
      await pumpToc(tester, rootedToc(), visibleIndices: const [8]);
      expect(find.text('דף 2-0'), findsOneWidget);
      expectButton('כווץ הכל');

      await tapChevron(tester, 'פרק 0');
      expectButton('כווץ הכל');

      await tapChevron(tester, 'פרק 2');
      expect(find.text('דף 2-0'), findsNothing);
      expectButton('הרחב הכל');
    });
  });

  testWidgets('עץ שטוח בלי ענפים - אין כפתור כווץ הכל', (tester) async {
    final toc = List.generate(
      3,
      (i) => TocEntry(text: 'leaf $i', index: i, level: 1),
    );
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0]),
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
    expect(find.byTooltip(_expansionMenuTooltip), findsNothing);
  });

  testWidgets('מטמון השיטוח מתעדכן בסגירה ובפתיחה של ענף', (tester) async {
    final parent = TocEntry(text: 'parent', index: 0, level: 1);
    parent.children = [
      TocEntry(text: 'unique-child', index: 1, level: 2, parent: parent),
    ];
    final toc = [
      parent,
      ...List.generate(
        500,
        (i) => TocEntry(text: 'leaf $i', index: i + 2, level: 1),
      ),
    ];
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [0]),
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

    expect(find.text('unique-child'), findsOneWidget);
    // הצ'ברן של שורת עץ הניווט (ExpandingChevron) — סוגר ופותח את הענף.
    await tester.tap(find.byType(ExpandingChevron).first);
    await tester.pumpAndSettle();
    expect(find.text('unique-child'), findsNothing);

    await tester.tap(find.byType(ExpandingChevron).first);
    await tester.pumpAndSettle();
    expect(find.text('unique-child'), findsOneWidget);
  });
}

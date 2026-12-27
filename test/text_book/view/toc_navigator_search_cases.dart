part of 'toc_navigator_screen_test.dart';

void _searchTests(bool engineReady) {
  testWidgets('חיפוש שמחזיר אלפי כותרות עובר למסלול הוירטואלי', (tester) async {
    // 100 סימנים × 60 סעיפים — כל 'seif' תואם לשאילתה, כך שהסינון לא
    // מצמצם כמעט כלום. זה המקרה שהקפיא את התוכנה (מיקרופדיה תלמודית).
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

    await _typeInSearch(tester, 'seif');
    await tester.pump();
    // הסינון מוחל בהשהיה כדי לא לחסום את ההקלדה.
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byType(ScrollablePositionedList),
      findsOneWidget,
      reason: 'תוצאות חיפוש רבות חייבות וירטואליזציה',
    );

    final seifTexts = find.byWidgetPredicate(
      (widget) => widget is Text && (widget.data?.contains('seif') ?? false),
    );
    expect(
      tester.widgetList(seifTexts).length,
      lessThan(100),
      reason: 'רק הפריטים שבחלון התצוגה נבנים',
    );
  }, skip: !engineReady);

  testWidgets('הקלדה רצופה מסננת פעם אחת בלבד, בסוף', (tester) async {
    final toc = [
      TocEntry(text: 'ספר', index: 0, level: 1)
        ..children.addAll([
          TocEntry(text: 'alpha', index: 1, level: 2),
          TocEntry(text: 'alef', index: 2, level: 2),
          TocEntry(text: 'beta', index: 3, level: 2),
        ]),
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

    // הקלדה תו-אחר-תו בקצב מהיר מהשהיית הסינון. השאילתה נשארת קצרה
    // מהכותרת שהיא תואמת, כך ש-find.text לא יתפוס גם את שדה החיפוש.
    for (final q in ['a', 'al', 'alp']) {
      await _typeInSearch(tester, q);
      await tester.pump(const Duration(milliseconds: 40));
    }

    // עדיין לפני תום ההשהיה — התצוגה לא סוננה.
    expect(find.text('beta'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsNothing);
    expect(find.text('alef'), findsNothing);
  }, skip: !engineReady);

  testWidgets(
    'חיפוש סימן: החלקים נשארים בסדר הספר גם כשהשאילתה מופיעה בשמם (issue #3043)',
    (tester) async {
      const sections = ['אורח חיים', 'יורה דעה', 'אבן העזר', 'חושן משפט'];
      final toc = [
        for (var i = 0; i < sections.length; i++)
          TocEntry(text: sections[i], index: i * 3, level: 1)
            ..children.addAll([
              TocEntry(text: 'סימן ז', index: i * 3 + 1, level: 2),
              TocEntry(text: 'סימן ח', index: i * 3 + 2, level: 2),
            ]),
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

      // "ח" פותחת את "חושן משפט" ומופיעה ב"אורח חיים" — אך היא חיפוש סימן ח.
      await _typeInSearch(tester, 'ח');
      await tester.pump(const Duration(milliseconds: 300));

      final titles = tester
          .widgetList<NavTreeTile>(find.byType(NavTreeTile))
          .map((tile) => tile.title)
          .toList();
      expect(titles.where(sections.contains), sections);
      expect(titles.where((title) => title == 'סימן ח'), hasLength(4));
    },
    skip: !engineReady,
  );

  testWidgets('דפדוף בחיצים בין תוצאות איתור כותרת בלי לעזוב את שדה החיפוש', (
    tester,
  ) async {
    final toc = [
      TocEntry(text: 'ספר', index: 0, level: 1)
        ..children.addAll([
          TocEntry(text: 'alpha', index: 1, level: 2),
          TocEntry(text: 'alef', index: 2, level: 2),
          TocEntry(text: 'beta', index: 3, level: 2),
        ]),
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

    await _typeInSearch(tester, 'al');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('beta'), findsNothing);

    List<String> selectedTitles() => tester
        .widgetList<NavTreeTile>(find.byType(NavTreeTile))
        .where((t) => t.isSelected)
        .map((t) => t.title)
        .toList();

    // הסדר נלקח מהתצוגה, כדי שהבדיקה לא תיקשר לדירוג התוצאות.
    final shown = tester
        .widgetList<NavTreeTile>(find.byType(NavTreeTile))
        .map((t) => t.title)
        .toList();
    expect(shown, hasLength(greaterThanOrEqualTo(2)));

    // חץ למטה מסמן את השורה הראשונה, ועוד אחד את הבאה.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(selectedTitles(), [shown[0]]);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(selectedTitles(), [shown[1]]);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(selectedTitles(), [shown[0]]);

    // הפוקוס נשאר בשדה — אפשר לעדכן את השאילתה תוך כדי דפדוף.
    expect(
      tester.binding.focusManager.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<TextField>(),
      isNotNull,
    );
    await _typeInSearch(tester, 'alp');
    await tester.pump(const Duration(milliseconds: 300));

    // שינוי שאילתה מאפס את סימון הדפדוף — חוזרת הדגשת מיקום הקריאה.
    expect(selectedTitles(), equals(['ספר']));
  }, skip: !engineReady);

  testWidgets('חץ למטה גולל לתוצאה הראשונה גם כשהיא כבר מסומנת ממיקום הקריאה', (
    tester,
  ) async {
    final toc = List.generate(
      50,
      (index) => TocEntry(text: 'alpha $index', index: index, level: 1),
    );
    final bloc = _TestTextBookBloc(
      _loadedState(toc: toc, visibleIndices: const [1]),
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
    await _typeInSearch(tester, 'alpha');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final active = tester
        .widgetList<NavTreeTile>(find.byType(NavTreeTile))
        .singleWhere((tile) => tile.isSelected);
    expect(active.title, 'alpha 1');

    final controller = tester
        .widget<ScrollablePositionedList>(find.byType(ScrollablePositionedList))
        .itemScrollController!;
    double offset() => controller.scrollController!.offset;
    controller.jumpTo(index: 30);
    await tester.pumpAndSettle();
    final scrolledOffset = offset();
    expect(scrolledOffset, greaterThan(0));
    expect(tester.binding.hasScheduledFrame, isFalse);

    tester
        .widget<NavPanelCollapsibleSearch>(
          find.byType(NavPanelCollapsibleSearch),
        )
        .delegate
        .onArrowDown!();
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpAndSettle();

    expect(offset(), lessThan(scrolledOffset));
    expect(find.text('alpha 1').hitTestable(), findsOneWidget);
  }, skip: !engineReady);

  testWidgets(
    'גלילה בתוך אותה כותרת אינה בונה מחדש את שורות העץ, ומעבר כותרת מעדכן את הסימון',
    (tester) async {
      final toc = [
        TocEntry(text: 'first', index: 0, level: 1),
        TocEntry(text: 'second', index: 5, level: 1),
        TocEntry(text: 'third', index: 10, level: 1),
      ];
      final bloc = _TestTextBookBloc(
        _loadedState(toc: toc, visibleIndices: const [5]),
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

      String? selectedTitle() => tester
          .widgetList<NavTreeTile>(find.byType(NavTreeTile))
          .where((tile) => tile.isSelected)
          .map((tile) => tile.title)
          .singleOrNull;
      expect(selectedTitle(), 'second');

      var tileRebuilds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is NavTreeTile) tileRebuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      // שורות 6-9 שייכות כולן ל-second.
      for (var line = 6; line < 10; line++) {
        bloc.emitState(
          (bloc.state as TextBookLoaded).copyWith(visibleIndices: [line]),
        );
        await tester.pumpAndSettle();
      }
      bloc.emitState((bloc.state as TextBookLoaded).copyWith(selectedIndex: 8));
      await tester.pumpAndSettle();
      expect(tileRebuilds, 0);
      expect(selectedTitle(), 'second');

      bloc.emitState(
        (bloc.state as TextBookLoaded).copyWith(selectedIndex: 12),
      );
      await tester.pumpAndSettle();
      expect(tileRebuilds, greaterThan(0));
      expect(selectedTitle(), 'third');
    },
  );
}

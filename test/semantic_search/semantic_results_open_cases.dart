part of 'semantic_results_screen_test.dart';

void _openResultTests() {
  for (final (language, likeLabel, dislikeLabel) in [
    (
      SettingsLanguage.hebrew,
      'תוצאה רלוונטית לשאלה',
      'תוצאה לא רלוונטית לשאלה.\nהעדפת תוצאה קדומה יותר אינה סיבה לסימון שלילי.',
    ),
    (
      SettingsLanguage.english,
      'Relevant to the query',
      'Not relevant to the query.\nPreferring an earlier result is not a reason for a negative vote.',
    ),
  ]) {
    testWidgets('משוב מציין רלוונטיות ולא העדפת מקור — ${language.code}', (
      tester,
    ) async {
      final harness = await _pumpScreen(tester, language: language);
      final like = find.byKey(const ValueKey('semantic-like-1'));
      final dislike = find.byKey(const ValueKey('semantic-dislike-2'));

      expect(
        find.descendant(of: like, matching: find.byTooltip(likeLabel)),
        findsOneWidget,
      );
      final dislikeTooltip = find.descendant(
        of: dislike,
        matching: find.byTooltip(dislikeLabel),
      );
      expect(dislikeTooltip, findsOneWidget);
      await tester.longPress(dislike);
      await tester.pumpAndSettle();
      expect(find.text(dislikeLabel), findsOneWidget);
      expect(harness.recorder.votes, isEmpty);
      Tooltip.dismissAllToolTips();
      await tester.pumpAndSettle();

      await tester.tap(like);
      await settle(tester);
      await tester.tap(like);
      await settle(tester);
      await tester.tap(dislike);
      await settle(tester);

      expect(harness.recorder.votes.map((vote) => vote.vote), [
        SearchFeedbackVote.like,
        SearchFeedbackVote.cleared,
        SearchFeedbackVote.dislike,
      ]);
      expect(harness.recorder.votes.last.result.rank, 2);
    });
  }

  testWidgets(
    'פתיחה: התאמה לפי עניין בלבד מחפשת את המילים בספר, במקום התוצאה (issue #2508)',
    (tester) async {
      final harness = await _pumpScreen(tester);

      await tester.tap(find.text('ספר 1, א'));
      await settle(tester);
      await tester.tap(find.text('ספר 2, א'));
      await settle(tester);

      final opened = harness.tabs.opened.map((e) => e.tab as TextBookTab);
      expect(opened.map((tab) => tab.searchText), ['כבוד אב', 'כבוד אב']);
      final semanticOnly = opened.last;
      expect(semanticOnly.index, 2);
      expect(semanticOnly.searchMode, SearchMode.fuzzy);
      expect(semanticOnly.searchDistance, kSmartSearchFuzzyMaxDistance);
      expect(semanticOnly.matchPolicy, SearchMatchPolicy.smart);
      // הקטע אינו התאמה מילולית; שורות התוצאה נקבעות בחיפוש בספר.
      expect(semanticOnly.initialSearchResultLines, isNull);
      expect(opened.first.initialSearchResultLines, {1});
      expect(harness.recorder.opens.map((open) => open.via), [
        SearchFeedbackOpenVia.click,
        SearchFeedbackOpenVia.click,
      ]);
      SemanticDwellBinding.resetForTesting();
    },
  );

  testWidgets('פתיחה: תוצאה מילולית מחפשת בספר במצב שבו נמצאה (issue #1874)', (
    tester,
  ) async {
    final harness = await _pumpScreen(tester);

    await tester.tap(find.text('ספר 3, א'));
    await settle(tester);

    final opened = harness.tabs.opened.single.tab as TextBookTab;
    expect(opened.searchMode, SearchMode.fuzzy);
    expect(opened.searchDistance, kSmartSearchFuzzyMaxDistance);
    expect(opened.matchPolicy, SearchMatchPolicy.smart);
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('פתיחה ברקע ובאחים מעבירה את כוונת הציטוט', (tester) async {
    const query = '"ברא אלהים" ארץ';
    final harness = await _pumpScreen(tester, query: query);
    final card = tester.widget<SemanticResultCard>(
      find.byKey(const ValueKey('semantic-result-2')),
    );
    card.onOpenInBackground();
    card.onOpenSiblingInBackground(
      MergedSibling(
        title: 'ספר 3',
        reference: 'ספר 3, א',
        id: BigInt.from(3),
        segment: BigInt.from(3),
        isPdf: false,
        filePath: 'id:3',
      ),
    );
    await settle(tester);
    expect(harness.tabs.opened, hasLength(2));
    for (final event in harness.tabs.opened) {
      final tab = event.tab as TextBookTab;
      expect(tab.searchText, query);
      expect(tab.matchPolicy, SearchMatchPolicy.smart);
      expect(event.inBackground, isTrue);
    }
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('התצוגה המקדימה ופתיחה ממנה שומרות כוונת ציטוט', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const query = '"ברא אלהים" ארץ';
    final harness = await _pumpScreen(tester, query: query, preview: true);
    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-2')),
        )
        .onTap();
    await settle(tester);
    final panel = tester.widget<BookPreviewPanel>(
      find.byType(BookPreviewPanel),
    );
    expect(panel.searchText, query);
    expect(panel.matchPolicy, SearchMatchPolicy.smart);
    panel.onOpenInReader!(0);
    await settle(tester);
    expect(
      (harness.tabs.opened.single.tab as TextBookTab).matchPolicy,
      SearchMatchPolicy.smart,
    );
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('תצוגה מקדימה של התאמה לפי עניין בלבד מדגישה את מילות החיפוש', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final harness = await _pumpScreen(tester, preview: true);
    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-1')),
        )
        .onTap();
    await settle(tester);
    final panel = tester.widget<BookPreviewPanel>(
      find.byType(BookPreviewPanel),
    );
    expect(panel.searchText, 'כבוד אב');
    expect(panel.initialTextIndex, 2);
    expect(panel.initialTextIsSearchResult, isFalse);
    panel.onOpenInReader!(0);
    await settle(tester);
    final opened = harness.tabs.opened.single.tab as TextBookTab;
    expect(opened.searchText, 'כבוד אב');
    expect(opened.initialSearchResultLines, isNull);
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('גלילה לסוף טוענת עמוד ורושמת results_shown עם ההיסט', (
    tester,
  ) async {
    final harness = await _pumpScreen(tester);

    // גלילה לסוף הרשימה טוענת את העמוד הבא, כמו "טען תוצאות נוספות".
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(SuperListView), const Offset(0, -3000));
      await settle(tester);
    }

    expect(harness.recorder.shown.map((page) => page.offset), [0, 30]);
    expect(harness.recorder.searches, hasLength(1));
  });

  testWidgets('כרטיסייה משוחזרת אינה מחפשת ואינה רושמת עד לחיצה', (
    tester,
  ) async {
    final harness = await _pumpScreen(tester, runOnFirstShow: false);

    expect(harness.recorder.total, 0);
    expect(find.text('ספר 1, א'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('semantic-results-rerun')));
    await settle(tester);

    expect(find.text('ספר 1, א'), findsOneWidget);
    expect(harness.recorder.searches, hasLength(1));
  });
}

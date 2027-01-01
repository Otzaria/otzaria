part of 'semantic_results_screen_test.dart';

void _scopeFilterTests() {
  testWidgets('חלונית desktop ברוחב 300 מציגה את הכרטיסים ללא גלישה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final loader = FontLoader('Roboto')
      ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
    await loader.load();
    await _pumpScreen(tester, paneWidth: 300);
    expect(find.byType(SemanticResultCard), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('הסרגל מציג את מספר התוצאות שמוצגות כעת', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _pumpScreen(tester);
    expect(find.text('מוצגות כעת 30 תוצאות'), findsOneWidget);
    expect(
      tester.widget<SearchTermsDisplay>(find.byType(SearchTermsDisplay)).query,
      'כבוד אב',
    );
    expect(find.textContaining('כבוד', findRichText: true), findsWidgets);
    expect(find.byKey(const ValueKey('semantic-results-query')), findsNothing);
  });

  testWidgets('צמצום מהעץ מחפש בקטגוריה בלי לשנות את ההיקף השמור', (
    tester,
  ) async {
    final harness = await _pumpScreen(tester);
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet('/הלכה/id:1');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/הלכה/id:1']);
    expect(harness.tab.options.facets, ['/']);
    expect(tree().selectedFacets, ['/הלכה/id:1']);

    tree().onToggleDimension('/era/ראשונים');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [
      '/era/ראשונים',
      '/הלכה/id:1',
    ]);

    tree().onClearAll();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/']);
    expect(harness.recorder.searches.last.query, 'כבוד אב');
  });

  testWidgets('נקה סינון מחזיר לכל הספרייה גם כשההיקף השמור מצומצם (#7174)', (
    tester,
  ) async {
    final harness = await _pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        facets: ['/הלכה/id:1'],
      ),
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));
    expect(tree().selectedFacets, ['/הלכה/id:1']);

    tree().onClearAll();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/']);
    expect(tree().selectedFacets, ['/']);
    expect(harness.tab.options.facets, ['/הלכה/id:1']);
  });

  testWidgets('לחיצה על שורש העץ חוזרת להיקף השמור (#7174)', (tester) async {
    final harness = await _pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        facets: ['/הלכה/id:1'],
      ),
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet('/');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/הלכה/id:1']);
    expect(harness.tab.options.facets, ['/הלכה/id:1']);
  });

  testWidgets('ביטול הבחירה האחרונה חוזר להיקף השמור (#7174)', (tester) async {
    final harness = await _pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        facets: ['/הלכה'],
      ),
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet('/הלכה/id:1');
    await settle(tester);
    tree().onToggleFacet('/הלכה/id:1');
    await settle(tester);

    expect(harness.tab.resultsBloc.state.options!.facets, ['/הלכה']);
    expect(harness.tab.options.facets, ['/הלכה']);
  });

  testWidgets('צמצום לספר אישי נשמר בחיפוש משולב (issue #2538)', (
    tester,
  ) async {
    final harness = await _pumpScreen(tester);
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));
    tree().onSetFacet('/ספרים אישיים/uid:4');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [
      '/ספרים אישיים/uid:4',
    ]);
    expect(tree().selectedFacets, ['/ספרים אישיים/uid:4']);
    tree().onToggleDimension('/era/ראשונים');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [
      '/era/ראשונים',
      '/ספרים אישיים/uid:4',
    ]);
  });

  testWidgets('צמצום בחיפוש חכם בלבד ממתין לספרים המכוסים (issue #1963)', (
    tester,
  ) async {
    final personal = TextBook(id: 4, title: 'חידושים', source: BookSource.user);
    final uncovered = TextBook(id: 1, title: 'ספר 1');
    Category category(String title, Book book) => Category(
      title: title,
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: const [],
      books: [book],
      parent: null,
    );
    final library = Library(
      categories: [
        category('ספרים אישיים', personal),
        category('הלכה', uncovered),
      ],
    );
    String facetOf(Book book) =>
        FacetHelper.buildBookFacet(FacetHelper.resolveCategoryPath(book), book);
    final repository = _LateCoverageRepository({'uid:4'});
    final harness = await _pumpScreen(
      tester,
      library: library,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        includeLexical: false,
      ),
      semanticRepository: repository,
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet(facetOf(personal));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [facetOf(personal)]);

    tree().onSetFacet(facetOf(uncovered));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [facetOf(personal)]);

    final searchId = harness.tab.resultsBloc.state.searchId;
    repository.gate = Completer<void>();
    tree().onSetFacet('/הלכה');
    tree().onSetFacet('/ספרים אישיים');
    repository.gate!.complete();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/ספרים אישיים']);
    expect(harness.tab.resultsBloc.state.searchId, searchId + 1);

    repository.gate = Completer<void>();
    tree().onSetFacet(facetOf(personal));
    tree().onSetFacet('/');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/']);
    repository.gate!.complete();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/']);
  });

  testWidgets('קטגוריית אב וספר אחר אינם מרחיבים חיפוש מתוך ספר', (
    tester,
  ) async {
    const bookFacet = '/הלכה/id:1';
    final harness = await _pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        facets: [bookFacet],
      ),
      lockedBookFacet: bookFacet,
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet('/הלכה');
    tree().onToggleFacet('/הלכה/id:2');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [bookFacet]);

    tree().onToggleDimension('/era/ראשונים');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [
      '/era/ראשונים',
      bookFacet,
    ]);

    tree().onClearAll();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [bookFacet]);
  });

  testWidgets('עץ חכם מסתיר חברי היקף בלי תוצאות (issue #2702)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
    final library = Library(
      categories: [
        Category(
          title: 'קבוצה',
          description: '',
          shortDescription: '',
          order: 0,
          subCategories: const [],
          books: [
            TextBook(id: 1, title: 'ספר 1', categoryPath: '/קבוצה'),
            TextBook(id: 2, title: 'ספר 2', categoryPath: '/קבוצה'),
          ],
          parent: null,
        ),
      ],
    );
    final harness = await _pumpScreen(
      tester,
      library: library,
      injectedSource: FakeResultsSource(items: [resultItem(1)]),
      initialOptions: const SemanticQueryOptions(
        query: 'טקסט לחיפוש',
        facets: ['/קבוצה/id:1', '/קבוצה/id:2'],
      ),
    );
    harness.tab.isLeftPaneOpen.value = true;
    await settle(tester);
    final tree = find.byType(SearchNavigationTree);
    expect(
      find.descendant(of: tree, matching: find.text('ספר 1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tree, matching: find.text('ספר 2')),
      findsNothing,
    );

    final requests = harness.source.fetches.length;
    final items = harness.tab.resultsBloc.state.items;
    tester.widget<SearchNavigationTree>(tree).onToggleExpand('/קבוצה', true);
    await settle(tester);
    tester.widget<SearchNavigationTree>(tree).onToggleExpand('/קבוצה', false);
    await settle(tester);
    expect(harness.source.fetches, hasLength(requests));
    expect(harness.tab.resultsBloc.state.items, same(items));
  });

  testWidgets('כרטיסיית מחשב ששוחזרה במכשיר לא נתמך אינה מריצה חיפוש', (
    tester,
  ) async {
    final harness = await _pumpScreen(tester, platformSupported: false);
    expect(find.byKey(const ValueKey('semantic-results-query')), findsNothing);
    expect(find.text('החיפוש אינו זמין כרגע'), findsOneWidget);
    expect(harness.source.fetches, isEmpty);
    expect(harness.recorder.total, 0);
  });
}

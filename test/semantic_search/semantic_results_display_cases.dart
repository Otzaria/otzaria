part of 'semantic_results_screen_test.dart';

void _displayTests() {
  testWidgets('ספירות החיפוש מתעדכנות כשהספר עובר קטגוריה בספרייה', (
    tester,
  ) async {
    Library libraryWithBook(String categoryPath) => Library(categories: [])
      ..books.add(TextBook(id: 1, title: 'ספר 1', categoryPath: categoryPath));

    final libraryStates = StreamController<LibraryState>();
    addTearDown(libraryStates.close);
    final harness = await _pumpScreen(
      tester,
      library: libraryWithBook('/הלכה'),
      libraryStates: libraryStates.stream,
      injectedSource: FakeResultsSource(items: [resultItem(1)]),
    );
    final items = harness.tab.resultsBloc.state.items;
    Map<String, int> counts() => tester
        .widget<SemanticFacetFiltering>(
          find.byType(SemanticFacetFiltering, skipOffstage: false),
        )
        .facetCounts;

    expect(counts(), {'/': 1, '/הלכה': 1, '/הלכה/id:1': 1});

    libraryStates.add(LibraryState(library: libraryWithBook('/משנה')));
    await settle(tester);

    expect(harness.tab.resultsBloc.state.items, same(items));
    expect(counts(), {'/': 1, '/משנה': 1, '/משנה/id:1': 1});
  });

  testWidgets('תקרת המועמדים מוצגת גם במיון דורות בחלונית צרה', (tester) async {
    final source = FakeResultsSource(total: 3)..candidateWindowTruncated = true;
    final setup = await _pumpScreen(
      tester,
      paneWidth: 360,
      injectedSource: source,
      initialOptions: const SemanticQueryOptions(
        query: 'הלכות שבת',
        order: ResultsOrder.generation,
      ),
    );
    final banner = find.byKey(
      const ValueKey('semantic-candidate-limit-banner'),
    );
    expect(banner, findsOneWidget);
    expect(find.textContaining('10,000'), findsOneWidget);
    expect(tester.getSize(banner).width, lessThanOrEqualTo(360));
    expect(tester.takeException(), isNull);

    source.candidateWindowTruncated = false;
    setup.tab.submit(setup.tab.options.copyWith(query: 'היקף מצומצם'));
    await settle(tester);
    expect(banner, findsNothing);
    expect(setup.tab.options.order, ResultsOrder.generation);
  });

  testWidgets('restart replaces the list and returns its scroll to zero', (
    tester,
  ) async {
    final source = FakeResultsSource(total: 100);
    final setup = await _pumpScreen(tester, injectedSource: source);
    final list = find.byType(SuperListView);
    await tester.drag(list, const Offset(0, -2000));
    await settle(tester);
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    );
    expect(scroll.position.pixels, greaterThan(0));
    source.restartContinuation = true;
    final oldSearchId = setup.tab.resultsBloc.state.searchId;
    setup.tab.resultsBloc.add(const SemanticMoreResultsRequested());
    await settle(tester);
    expect(setup.tab.resultsBloc.state.searchId, greaterThan(oldSearchId));
    expect(setup.tab.resultsBloc.state.items, hasLength(30));
    expect(scroll.position.pixels, 0);
  });

  testWidgets('בזמן הטעינה מוצג השלב הנוכחי (issue #3825)', (tester) async {
    final source = FakeResultsSource(total: 3)
      ..prepareGate = Completer<void>()
      ..gate = Completer<void>();
    await _pumpScreen(tester, injectedSource: source);
    final stage = find.byKey(const ValueKey('semantic-results-stage'));
    expect(tester.widget<LoadingIndicator>(stage).message, 'מכין את החיפוש...');

    source.prepareGate!.complete();
    await settle(tester);
    expect(tester.widget<LoadingIndicator>(stage).message, 'מחפש בספרייה...');

    source.gate!.complete();
    await settle(tester);
    expect(stage, findsNothing);
  });

  testWidgets('הכרטיסים מציגים את תווית המקור', (tester) async {
    await _pumpScreen(tester);

    expect(find.text(kSemanticSourceBothLabel), findsWidgets);
    expect(find.text(kSemanticSourceSemanticLabel), findsOneWidget);
    expect(find.text(kSemanticSourceLexicalLabel), findsOneWidget);
  });

  testWidgets('חיפוש לפי עניין בלבד אינו מסמן כל כרטיס כהתאמה לפי עניין '
      '(issue #6608)', (tester) async {
    await _pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        includeLexical: false,
      ),
      injectedSource: FakeResultsSource(
        items: [
          for (var i = 1; i <= 3; i++)
            resultItem(i, source: SemanticResultSource.semantic),
        ],
      ),
    );

    expect(find.byType(SemanticResultCard), findsNWidgets(3));
    expect(find.text(kSemanticSourceSemanticLabel), findsNothing);
  });

  testWidgets('כותרת הכרטיס מקבלת את הרוחב שהתווית לא תופסת, לא חצי שורה', (
    tester,
  ) async {
    // חלון רחב: התווית קצרה מחצי השורה, וזה המצב שבו חלוקה 50/50 קוטעת.
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpScreen(tester);

    final firstCard = find.byType(SemanticResultCard).first;
    final card = tester.widget<SemanticResultCard>(firstCard);
    final title = find.descendant(
      of: firstCard,
      matching: find.text(card.titleText),
    );
    final label = find.descendant(
      of: firstCard,
      matching: find.byType(SemanticSourceLabel),
    );
    final row = find.ancestor(of: title, matching: find.byType(Row)).first;

    final titleWidth = tester.getSize(title).width;
    final rowWidth = tester.getSize(row).width;
    final labelWidth = tester.getSize(label).width;

    expect(
      titleWidth,
      closeTo(rowWidth - labelWidth - AppTokens.spaceSM, 0.5),
      reason: 'הכותרת ממלאת את כל מה שנשאר בשורה, גם כשהתווית קצרה',
    );
  });

  testWidgets('תוצאה חכמה עבשָה מפעילה אזהרה בלי תווית התאמה (issue #3410)', (
    tester,
  ) async {
    final warner = IndexFreshnessWarner.instance;
    final provider = _WarnerProvider();
    final checkedBooks = <String>[];
    final notifications = <String>[];
    warner
      ..resetForTesting()
      ..providerResolver = (() => provider)
      ..debugIndexHash = ((_) async => BigInt.one)
      ..debugBookVerifier = (book, _) async {
        checkedBooks.add(book.title);
        return false;
      }
      ..debugNotifier = notifications.add;
    addTearDown(() {
      warner.resetForTesting();
      provider.isIndexing.dispose();
    });
    await _pumpScreen(
      tester,
      injectedSource: FakeResultsSource(
        items: [
          _engineItem(1, TextStatus.stale),
          _engineItem(1, TextStatus.stale, snippetHtml: ''),
          _engineItem(2, TextStatus.ok),
        ],
      ),
    );
    expect(checkedBooks, ['ספר 1']);
    expect(notifications, [LibraryMessages.searchResultContentDrifted]);
    expect(find.text(kSemanticSourceLexicalLabel), findsOneWidget);
  });

  testWidgets('אימות תוצאה חכמה מוסר דריפט לאינדוקס גם מתוך בדיקה משותפת', (
    tester,
  ) async {
    final warner = IndexFreshnessWarner.instance;
    final provider = _WarnerProvider();
    final indexing = _RecordingIndexingBloc();
    final verifier = Completer<bool>();
    final checks = <String>[];
    warner
      ..resetForTesting()
      ..providerResolver = (() => provider)
      ..debugIndexHash = ((_) async => BigInt.one)
      ..debugNotifier = (_) {}
      ..debugBookVerifier = (book, _) {
        checks.add(book.title);
        return verifier.future;
      };
    addTearDown(() async {
      if (!verifier.isCompleted) verifier.complete(true);
      warner.resetForTesting();
      provider.isIndexing.dispose();
      await indexing.close();
    });
    final library = Library(categories: const [])
      ..books.add(TextBook(id: 1, title: 'ספר 1'));
    DataRepository.instance.library = Future.value(library);
    final existing = warner.warnIfContentDrifted(library.books.first);
    await _pumpScreen(
      tester,
      indexingBloc: indexing,
      injectedSource: FakeResultsSource(
        items: [_engineItem(1, TextStatus.stale)],
      ),
    );
    expect(checks, ['ספר 1']);
    expect(indexing.deferred, isEmpty);
    verifier.complete(false);
    await settle(tester);
    await existing;
    expect(indexing.deferred, hasLength(1));
    expect(indexing.deferred.single.changedBooks.single.title, 'ספר 1');
    await warner.warnIfContentDrifted(
      library.books.first,
      indexingBloc: indexing,
    );
    expect(checks, ['ספר 1']);
    expect(indexing.deferred, hasLength(1));
  });

  test('קטע שהשתנה אינו נשלח להדגשה סמנטית (issue #3410)', () {
    expect(
      _engineItem(
        1,
        TextStatus.stale,
        source: SemanticResultSource.semantic,
      ).wantsPassageHighlight,
      isFalse,
    );
    expect(
      _engineItem(
        1,
        TextStatus.ok,
        source: SemanticResultSource.semantic,
      ).wantsPassageHighlight,
      isTrue,
    );
  });

  testWidgets('בדיקת טריות בעמוד הבא מחכה לקודמת, בלי לחסום תוצאות', (
    tester,
  ) async {
    final warner = IndexFreshnessWarner.instance;
    final provider = _WarnerProvider();
    final firstCheck = Completer<bool>();
    final checkedBooks = <String>[];
    warner
      ..resetForTesting()
      ..providerResolver = (() => provider)
      ..debugIndexHash = ((_) async => BigInt.one)
      ..debugBookVerifier = (book, _) {
        checkedBooks.add(book.title);
        return checkedBooks.length == 1
            ? firstCheck.future
            : Future.value(true);
      };
    addTearDown(() {
      if (!firstCheck.isCompleted) firstCheck.complete(true);
      warner.resetForTesting();
      provider.isIndexing.dispose();
    });
    final harness = await _pumpScreen(
      tester,
      injectedSource: FakeResultsSource(
        items: [
          for (var n = 1; n <= 31; n++)
            _engineItem(
              n,
              n == 1 || n == 31 ? TextStatus.stale : TextStatus.ok,
            ),
        ],
      ),
    );
    expect(harness.tab.resultsBloc.state.items, hasLength(30));
    harness.tab.resultsBloc.add(const SemanticMoreResultsRequested());
    await settle(tester);
    expect(harness.tab.resultsBloc.state.items, hasLength(31));
    expect(checkedBooks, ['ספר 1']);
    firstCheck.complete(true);
    await settle(tester);
    expect(checkedBooks, ['ספר 1', 'ספר 31']);
  });

  testWidgets('כשל בפתרון ספר לבדיקת טריות אינו מפיל את מסך התוצאות', (
    tester,
  ) async {
    final previousLibrary = DataRepository.instance.library;
    final pendingLibrary = Completer<Library>();
    DataRepository.instance.library = pendingLibrary.future;
    addTearDown(() {
      if (!pendingLibrary.isCompleted) {
        pendingLibrary.complete(Library(categories: const []));
      }
      DataRepository.instance.library = previousLibrary;
    });
    final harness = await _pumpScreen(
      tester,
      injectedSource: FakeResultsSource(
        items: [_engineItem(1, TextStatus.stale)],
      ),
    );
    pendingLibrary.completeError(StateError('library reload failed'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(harness.tab.resultsBloc.state.status, SemanticResultsStatus.loaded);
    expect(find.byKey(const ValueKey('semantic-result-0')), findsOneWidget);
  });

  testWidgets('קטע לפי עניין מסומן ברקע בהיר, בלי הדגשה מודגשת', (
    tester,
  ) async {
    final items = [
      resultItem(1),
      resultItem(2, source: SemanticResultSource.semantic, html: 'בלי סימון'),
    ];
    final source = FakeResultsSource(items: items)
      ..highlighter = (items, _) async => markAll(items);
    await _pumpScreen(tester, injectedSource: source);

    final card = tester.widget<SemanticResultCard>(
      find.byKey(const ValueKey('semantic-result-1')),
    );
    final spans = card.snippetSpans.whereType<TextSpan>().toList();
    final mark = spans.singleWhere((s) => s.text == 'הקטע הקרוב 2');
    final plain = spans.singleWhere((s) => s.text == 'לפני ');
    final context = tester.element(find.byType(SemanticResultCard).first);
    expect(
      mark.style?.backgroundColor,
      AppSurfaces.semanticPassageHighlight(Theme.of(context).colorScheme),
    );
    expect(mark.style?.fontWeight, plain.style?.fontWeight);
    expect(mark.style?.fontSize, plain.style?.fontSize);
    expect(mark.style?.color, plain.style?.color);
    // התאמה מילולית אינה מסומנת לפי עניין.
    expect(source.highlightCalls.single.items, [items[1]]);
  });

  testWidgets('סימון והצבעה בונים רק את הכרטיסים, לא את מסגרת המסך', (
    tester,
  ) async {
    final gate = Completer<void>();
    final items = [
      resultItem(1),
      resultItem(2, source: SemanticResultSource.semantic, html: 'בלי סימון'),
    ];
    final source = FakeResultsSource(items: items)
      ..highlighter = (items, _) async {
        await gate.future;
        return markAll(items);
      };
    await _pumpScreen(tester, injectedSource: source);
    final layout = tester.widget(find.byType(SearchResultsLayout));

    gate.complete();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('semantic-like-1')));
    await settle(tester);

    expect(
      identical(tester.widget(find.byType(SearchResultsLayout)), layout),
      isTrue,
    );
    final card = tester.widget<SemanticResultCard>(
      find.byKey(const ValueKey('semantic-result-1')),
    );
    expect(
      card.snippetSpans.whereType<TextSpan>().map((s) => s.text),
      contains('הקטע הקרוב 2'),
    );
    expect(
      tester
          .widget<SemanticResultCard>(
            find.byKey(const ValueKey('semantic-result-0')),
          )
          .vote,
      SearchFeedbackVote.like,
    );
  });

  test('מסגרת המסך נבנית מחדש על כל שינוי אחר', () {
    final base = SemanticResultsState(
      status: SemanticResultsStatus.loaded,
      items: [resultItem(1)],
    );
    expect(
      semanticLayoutNeedsRebuild(
        base,
        base.copyWith(
          passageHighlights: {0: '<mark>א</mark>'},
          votes: {0: SearchFeedbackVote.like},
        ),
      ),
      isFalse,
    );
    expect(
      semanticLayoutNeedsRebuild(
        base,
        base.copyWith(items: [resultItem(1), resultItem(2)]),
      ),
      isTrue,
    );
    expect(
      semanticLayoutNeedsRebuild(base, base.copyWith(isDebugPreview: true)),
      isTrue,
    );
    expect(
      semanticLayoutNeedsRebuild(
        base,
        base.copyWith(status: SemanticResultsStatus.loading),
      ),
      isTrue,
    );
  });

  testWidgets('העתקה מעתיקה את הקטע המוצג, גם כשהוא מסומן', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final items = [
      resultItem(1),
      resultItem(2, source: SemanticResultSource.semantic, html: 'בלי סימון'),
    ];
    final source = FakeResultsSource(items: items)
      ..highlighter = (items, _) async => markAll(items);
    await _pumpScreen(tester, injectedSource: source);

    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-1')),
        )
        .onCopy();
    await settle(tester);

    expect(copied, contains('לפני הקטע הקרוב 2 אחרי'));
    expect(copied, isNot(contains('בלי סימון')));
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('כרטיס חכם מציג ומעתיק תווית הערה עם התאמה בתוכה', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final source = FakeResultsSource(
      items: [
        resultItem(
          1,
          source: SemanticResultSource.lexical,
          html:
              'גוף <otzaria-note-marker>12</otzaria-note-marker> '
              '<otzaria-note><font>מפורשת</font></otzaria-note> סוף',
        ),
      ],
    );
    await _pumpScreen(tester, injectedSource: source);
    final card = tester.widget<SemanticResultCard>(
      find.byKey(const ValueKey('semantic-result-0')),
    );
    final spans = card.snippetSpans.cast<TextSpan>();
    expect(spans.map((span) => span.text).join(), 'גוף 12 [הערה: מפורשת] סוף');
    final highlighted = spans.singleWhere(
      (span) => span.style?.fontWeight == FontWeight.bold,
    );
    expect(highlighted.text, 'מפורשת');
    expect(highlighted.style!.fontStyle, FontStyle.italic);
    card.onCopy();
    await settle(tester);
    expect(copied, 'גוף 12 [הערה: מפורשת] סוף');
    await tester.pump(const Duration(seconds: 7));
  });

  group('העתקה מחליפה שמות קודש לפי ההגדרה (issue #3954)', () {
    // השם בן ארבע האותיות נבנה מקודי תווים, כדי שלא ייכתב בקובץ.
    final name = String.fromCharCodes(const [0x05D9, 0x05D4, 0x05D5, 0x05D4]);
    final vocalized = String.fromCharCodes(const [
      0x05D9, 0x05B0, 0x05D4, 0x05D5, 0x05B8, 0x05D4, //
    ]);
    final split =
        '<font color="red">${name.substring(0, 2)}</font>${name.substring(2)}';

    for (final (style, expected) in <(utils.HolyNameStyle?, String)>[
      (null, name),
      (utils.HolyNameStyle.kufKuf, 'יקוק'),
      (utils.HolyNameStyle.hehApostrophe, "ה'"),
      (utils.HolyNameStyle.doubleYod, 'יי'),
      (utils.HolyNameStyle.daletDalet, 'ידוד'),
    ]) {
      testWidgets(style?.name ?? 'החלפה כבויה', (tester) async {
        final copied = <String?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String?);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final items = [
          resultItem(1, html: 'ברוך $name לעולם'),
          resultItem(2, html: 'ברוך $vocalized לעולם'),
          resultItem(3, html: 'ברוך $split לעולם'),
          resultItem(4, source: SemanticResultSource.semantic, html: 'בלי'),
        ];
        // הרביעי מוצג מהקטע שסומן לפי עניין, לא מהגזיר.
        final source = FakeResultsSource(items: items)
          ..highlighter = (items, _) async => markAll([
            for (final item in items)
              if (item.segment == 4) item,
          ], clause: name);
        await _pumpScreen(
          tester,
          injectedSource: source,
          replaceHolyNames: style != null,
          holyNameStyle: style,
        );

        for (var index = 0; index < items.length; index++) {
          tester
              .widget<SemanticResultCard>(
                find.byKey(ValueKey('semantic-result-$index')),
              )
              .onCopy();
          await settle(tester);
        }

        expect(copied, hasLength(items.length));
        for (final text in copied) {
          final letters = utils.removeVolwels(text!);
          expect(letters, contains(expected));
          if (style != null) expect(letters, isNot(contains(name)));
        }
        await tester.pump(const Duration(seconds: 7));
      });
    }
  });
}

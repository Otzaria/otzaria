part of 'tabs_bloc_test.dart';

void _openOrFocusTests() {
  group('TabsBloc open or focus', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('ממקד טאב טקסט קיים כשאותו ספר פתוח באותה כותרת', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final firstTab = _createTextTab('ספר א', index: 0, categoryId: 1)
        ..currentTitle.value = 'פרק א';
      final secondTab = _createTextTab('ספר ב', index: 0, categoryId: 2);

      bloc.add(AddTab(firstTab));
      bloc.add(AddTab(secondTab));
      // After both AddTabs: tabs=[first,second], currentTabIndex=1
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final targetTab = _createTextTab('ספר א', index: 12, categoryId: 1);
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר א, פרק א'));
      // Focuses firstTab at index 0 — currentTabIndex changes from 1 to 0
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פוקוס על טאב טקסט קיים מעביר אליו את החיפוש ותוספותיו', () async {
      // פתיחת תוצאה מהחיפוש הגלובלי בספר שכבר פתוח: בלי ההעברה הטאב הנכנס
      // עובר dispose והשאילתה נעלמת — החלונית מציגה "אין תוצאות".
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc(loaded: true);
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: recorder,
      )..currentTitle.value = 'פרק א';

      // טאב שני כדי שהמיקוד יזוז מ-1 ל-0 ויספק סימן סיום להמתנה.
      bloc.add(AddTab(existingTab));
      bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      const policy = SearchMatchPolicy(
        proximityScope: SearchScope.sameSection,
        wordMatchMode: WordMatchMode.atLeast,
        wordMatchCount: 3,
      );
      final targetTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 12,
        searchText: 'תדע זרעך',
        searchOrigin: InBookSearchOrigin.globalResult,
        searchOptions: const {
          'תדע_0': {'ראשי תיבות': true},
        },
        alternativeWords: const {
          0: ['ידע'],
        },
        spacingValues: const {'0-1': '2'},
        searchMode: SearchMode.advanced,
        searchDistance: 3,
        matchPolicy: policy,
      );

      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר א, פרק א'));
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      final searchEvents = recorder.received.whereType<UpdateSearchText>();
      expect(searchEvents, hasLength(1));
      final searchEvent = searchEvents.single;
      expect(searchEvent.text, 'תדע זרעך');
      expect(searchEvent.searchOrigin, InBookSearchOrigin.globalResult);
      expect(searchEvent.searchMode, SearchMode.advanced);
      expect(searchEvent.searchDistance, 3);
      expect(searchEvent.matchPolicy, policy);
      expect(searchEvent.searchOptions, targetTab.searchOptions);
      expect(searchEvent.alternativeWords, targetTab.alternativeWords);
      expect(searchEvent.spacingValues, targetTab.spacingValues);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    for (final split in [false, true]) {
      test('פתיחת כל המפרשים ממחזרת את המקור (פיצול: $split)', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final recorder = _RecordingTextBookBloc(loaded: !split);
        final book = TextBook(title: 'ספר א', categoryId: 1);
        final existing = TextBookTab(
          book: book,
          index: 0,
          blocOverride: recorder,
        );
        final other = _createTextTab('ספר ב', categoryId: 2);
        final topLevel = split
            ? CombinedTab(rightTab: other, leftTab: existing)
            : existing;
        bloc.add(AddTab(topLevel));
        bloc.add(AddTab(_createTextTab('ספר ג', categoryId: 3)));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        final selection = split ? <String>[] : ['מפרש א', 'מפרש ב'];
        final focused = bloc.stream.firstWhere(
          (s) => identical(s.currentTab, topLevel),
        );
        bloc.add(
          OpenOrFocusTab(
            TextBookTab(
              book: book,
              index: 2,
              linkSelectedLine: 2,
              commentators: selection,
              openCommentaryPane: true,
            ),
            navigateToPositionIfReused: true,
          ),
        );
        await focused;

        expect(bloc.state.tabs, hasLength(2));
        if (split) expect(bloc.state.rawActivePane, same(existing));
        expect(
          recorder.received.whereType<SelectLineWhenVisible>().single.line,
          2,
        );
        expect(
          recorder.received.whereType<UpdateCommentators>().single.commentators,
          selection,
        );
        expect(existing.openCommentaryPane, isTrue);
        existing.commentaryPaneRequest.value = false;
        recorder.received.clear();
        final leave = bloc.stream.firstWhere((s) => s.currentTabIndex == 1);
        bloc.add(const SetCurrentTab(1));
        await leave;
        final returnToSource = bloc.stream.firstWhere(
          (s) => identical(s.currentTab, topLevel),
        );
        bloc.add(
          OpenOrFocusTab(
            TextBookTab(book: book, index: 2, linkSelectedLine: 2),
            navigateToPositionIfReused: true,
          ),
        );
        await returnToSource;
        expect(recorder.received.whereType<UpdateCommentators>(), isEmpty);
        expect(existing.openCommentaryPane, isFalse);
        expect(existing.commentators, selection);
        await _closeBlocAndAllowDeferredDispose(bloc);
      });
    }

    for (final (name, line) in [('בחירה', 12), ('ביטול בחירה ממתינה', null)]) {
      test('ניווט בטאב פתוח מעביר $name', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final recorder = _RecordingTextBookBloc(loaded: true);
        final existingTab = TextBookTab(
          book: TextBook(title: 'ספר א', categoryId: 1),
          index: 0,
          blocOverride: recorder,
        );

        bloc.add(AddTab(existingTab));
        bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        bloc.add(
          OpenOrFocusTab(
            TextBookTab(
              book: TextBook(title: 'ספר א', categoryId: 1),
              index: 12,
              linkSelectedLine: line,
            ),
            navigateToPositionIfReused: true,
          ),
        );
        await bloc.stream.firstWhere(
          (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
        );

        expect(
          recorder.received.whereType<SelectLineWhenVisible>().map(
            (e) => e.line,
          ),
          [line],
        );

        await _closeBlocAndAllowDeferredDispose(bloc);
      });
    }

    test('פתיחה חוזרת של יעד בבלי בוחרת את השורה בטאב טקסט חלופי', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc(loaded: true);
      final book = TextBook(title: 'ברכות', categoryId: 1);
      const key = 'talmud-bavli-pdf:berakhot.pdf|0';
      final existing = TextBookTab(
        book: book,
        index: 40,
        dedupeKey: key,
        blocOverride: recorder,
      );
      bloc.add(AddTab(existing));
      bloc.add(AddTab(_createTextTab('ספר ב', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final fallback = TextBookTab(
        book: book,
        index: 0,
        dedupeKey: key,
        linkSelectedLine: 0,
      );
      bloc.add(
        OpenOrFocusTab(
          ResolvingTab(
            fallbackTab: fallback,
            dedupeKey: key,
            resolve: () async => throw StateError('Unexpected resolution'),
          ),
        ),
      );
      await bloc.stream.firstWhere((s) => identical(s.currentTab, existing));

      expect(existing.index, 0);
      expect(
        recorder.received.whereType<SelectLineWhenVisible>().single.line,
        0,
      );
      expect(bloc.state.tabs, hasLength(2));
      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סימניה בטאב פתוח מבקשת הדגשה רק אחרי שפורסם יעד הגלילה, '
        'וההדגשה ממתינה להופעת השורה (issue #4455)', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc(loaded: true);
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: recorder,
      );
      ReadingPosition? positionAtRequest;
      recorder.onAdd = (event) {
        if (event is HighlightLineWhenVisible) {
          positionAtRequest = existingTab.lines.position.value;
        }
      };

      bloc.add(AddTab(existingTab));
      bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(
        OpenOrFocusTab(
          TextBookTab(
            book: TextBook(title: 'ספר א', categoryId: 1),
            index: 12,
          )..highlightLineWhenVisible(12),
          navigateToPositionIfReused: true,
        ),
      );
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      expect(
        recorder.received.whereType<HighlightLineWhenVisible>().map(
          (e) => e.line,
        ),
        [12],
      );
      expect(recorder.received.whereType<HighlightLine>(), isEmpty);
      expect(
        recorder.received
            .whereType<HighlightLineWhenVisible>()
            .single
            .navigationEpoch,
        existingTab.lines.navigationEpoch.value,
      );
      expect(positionAtRequest?.isTarget, isTrue);
      expect(positionAtRequest?.topLine, 12);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('טאב טקסט שטרם נטען מקבל את החיפוש רק כשהוא מגיע ל-Loaded', () async {
      // טאב ששוחזר ולא נצפה עדיין נשאר ב-TextBookInitial, ושם UpdateSearchText
      // נזרק בשקט — כל התצורה הייתה נעלמת.
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc();
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: recorder,
      )..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final targetTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 12,
        searchText: 'תדע זרעך',
        searchDistance: 3,
      );

      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר א, פרק א'));
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      expect(
        recorder.received.whereType<UpdateSearchText>(),
        isEmpty,
        reason: 'ב-Initial העברת החיפוש חייבת להמתין, לא להישלח לריק',
      );

      recorder.emitLoadedForTesting();
      await Future<void>.delayed(Duration.zero);

      final searchEvents = recorder.received.whereType<UpdateSearchText>();
      expect(searchEvents, hasLength(1));
      expect(searchEvents.single.text, 'תדע זרעך');
      expect(searchEvents.single.searchDistance, 3);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פוקוס על טאב קיים בלי חיפוש אינו משדר UpdateSearchText', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final recorder = _RecordingTextBookBloc();
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: recorder,
      )..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      bloc.add(AddTab(_createTextTab('ספר ב', index: 0, categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(
        OpenOrFocusTab(
          _createTextTab('ספר א', index: 12, categoryId: 1),
          targetTitle: 'ספר א, פרק א',
        ),
      );
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 2 && s.currentTabIndex == 0,
      );

      expect(recorder.received.whereType<UpdateSearchText>(), isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פותח טאב חדש כשאותו ספר נפתח בכותרת אחרת', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
        ..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = _createTextTab('ספר א', index: 25, categoryId: 1);
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'פרק ב'));
      // No existing tab matches 'פרק ב' — a new tab is added
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('שליפת TOC תקועה אינה חוסמת את פתיחת הספר (issue #853)', () async {
      final previousTimeout = TabsBloc.locationTitleResolveTimeout;
      TabsBloc.locationTitleResolveTimeout = const Duration(milliseconds: 50);
      addTearDown(
        () => TabsBloc.locationTitleResolveTimeout = previousTimeout,
      );

      final bloc = _newBloc(_FakeTabsRepository());
      bloc.add(AddTab(_createTextTab('ספר תקוע', index: 9, categoryId: 1)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      final tab = TextBookTab(
        book: _HangingTocBook(title: 'ספר תקוע', categoryId: 1),
        index: 3,
      );

      // בלי targetTitle וללא currentTitle — הרזולוציה נופלת לשליפת ה-TOC,
      // שכאן לעולם אינה מסתיימת; בלי תקרת-הזמן הטאב לא היה נפתח לעולם.
      bloc.add(OpenOrFocusTab(tab));
      await bloc.stream
          .firstWhere((s) => s.tabs.length == 2)
          .timeout(const Duration(seconds: 5));

      expect(bloc.state.tabs.last, same(tab));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פתיחת ספר שאינו פתוח בטאב אינה טוענת את תוכן העניינים', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      bloc.add(AddTab(_createTextTab('ספר אחר', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final book = _CountingTocBook(title: 'ספר חדש', categoryId: 1);
      bloc.add(OpenOrFocusTab(TextBookTab(book: book, index: 0)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // הקורא טוען את תוכן העניינים בעצמו; כאן הוא נדרש רק מול אותו ספר.
      expect(book.tocLoads, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ספר שפתוח בטאב מושווה לפי הכותרת מתוכן העניינים', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final toc = [TocEntry(text: 'פרק א', index: 0, level: 1)];
      bloc.add(
        AddTab(
          TextBookTab(
            book: _CountingTocBook(title: 'ספר א', categoryId: 1, toc: toc),
            index: 0,
          ),
        ),
      );
      bloc.add(AddTab(_createTextTab('ספר ב', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      final book = _CountingTocBook(title: 'ספר א', categoryId: 1, toc: toc);
      bloc.add(OpenOrFocusTab(TextBookTab(book: book, index: 0)));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      expect(bloc.state.tabs, hasLength(2));
      expect(book.tocLoads, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'navigateToPositionIfReused ממקד טאב קיים של אותו ספר גם בכותרת אחרת',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
          ..currentTitle.value = 'פרק א';

        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        final targetTab = _createTextTab('ספר א', index: 25, categoryId: 1);
        bloc.add(
          OpenOrFocusTab(
            targetTab,
            targetTitle: 'פרק ב',
            navigateToPositionIfReused: true,
          ),
        );
        // עם הדגל, ההתאמה לפי זהות הספר בלבד — הטאב הקיים ממוקד ומנווט,
        // לא נפתח טאב חדש. הטאב כבר פעיל באינדקס 0 ולכן אין emission חדש.
        await pumpEventQueue();

        expect(bloc.state.tabs, hasLength(1));
        expect(bloc.state.currentTabIndex, 0);
        // הניווט בשורות מקור: הקורא טרם הוצג, ולכן היעד ממתין לחיבורו.
        expect(existingTab.index, 25);
        expect(existingTab.lines.hasPendingTarget, isTrue);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test(
      'איתור למקום אחר בספר פתוח פותח טאב חדש ומשאיר את הקיים במקומו (#6798)',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
          ..currentTitle.value = 'דף ג.';
        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(
          OpenOrFocusTab(
            _createTextTab('ספר א', index: 25, categoryId: 1),
            targetTitle: 'דף כח.',
            navigateToPositionIfReused: true,
            reuseOnlyAtSameLocation: true,
          ),
        );
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        expect(bloc.state.currentTabIndex, 1);
        expect(existingTab.index, 0);
        expect(existingTab.lines.hasPendingTarget, isFalse);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test(
      'איתור לאותה כותרת עובר לטאב הקיים וגולל ליעד (#2587, #6798)',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
          ..currentTitle.value = 'סימן א';
        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(
          OpenOrFocusTab(
            _createTextTab('ספר א', index: 12, categoryId: 1),
            targetTitle: 'סימן א',
            navigateToPositionIfReused: true,
            reuseOnlyAtSameLocation: true,
          ),
        );
        await pumpEventQueue();

        expect(bloc.state.tabs, hasLength(1));
        expect(existingTab.index, 12);
        expect(existingTab.lines.hasPendingTarget, isTrue);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    // #5748: כמה סעיפים בשורה אחת — הטאב הקיים מגיע לסמן שבתוך השורה.
    test('טאב קיים מנווט למקום בתוך שורת היעד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר א', categoryId: 1),
        index: 0,
        blocOverride: _RecordingTextBookBloc(
          loaded: true,
          content: const ['', '[סעיף א] אלף בית [סעיף ו] גימל'],
        ),
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(
        OpenOrFocusTab(
          TextBookTab(
            book: TextBook(title: 'ספר א', categoryId: 1),
            index: 1,
            markerReference: 'ספר א סימן שח סעיף ו',
          ),
          navigateToPositionIfReused: true,
        ),
      );
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      final anchor = existingTab.lines.captureAnchor()!;
      expect(anchor.line, 1);
      expect(anchor.intraLineFraction, greaterThan(0.4));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פתיחת תוצאת חיפוש בטאב קיים גוללת להתאמה המלאה', () async {
      if (!await tryInitSearchEngine()) {
        markTestSkipped(searchEngineSkipReason);
        return;
      }
      const query = 'אלף בית גימל';
      const line = 'פתיחה בית גימל תוכן נוסף אלף בית גימל סוף';
      final bloc = _newBloc(_FakeTabsRepository());
      addTearDown(() => _closeBlocAndAllowDeferredDispose(bloc));
      final book = TextBook(title: 'ספר א', categoryId: 1);
      final existingTab = TextBookTab(
        book: book,
        index: 0,
        blocOverride: _RecordingTextBookBloc(
          loaded: true,
          content: const ['', line],
        ),
      )..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      bloc.add(
        OpenOrFocusTab(
          TextBookTab(
            book: book,
            index: 1,
            searchText: query,
            searchOrigin: InBookSearchOrigin.globalResult,
            initialSearchResultLines: const {1},
            searchMode: SearchMode.advanced,
            matchPolicy: const SearchMatchPolicy(
              proximityScope: SearchScope.sameParagraph,
            ),
          ),
          targetTitle: 'ספר א, פרק א',
        ),
      );
      await pumpEventQueue();

      expect(bloc.state.tabs, [existingTab]);
      final anchor = existingTab.lines.captureAnchor()!;
      expect(anchor.line, 1);
      expect(anchor.intraLineFraction, line.indexOf(query) / line.length);
    });

    // #2587: סעיף בשו"ע אינו בתוכן העניינים, ולכן כותרת הטאב זהה לכותרת היעד.
    group('טאב פתוח באותה כותרת עם יעד בשורה אחרת', () {
      Future<(TabsBloc, TextBookTab)> openAndRetarget({
        required bool navigateToPositionIfReused,
      }) async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1)
          ..currentTitle.value = 'סימן א';

        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(
          OpenOrFocusTab(
            _createTextTab('ספר א', index: 12, categoryId: 1),
            targetTitle: 'סימן א',
            navigateToPositionIfReused: navigateToPositionIfReused,
          ),
        );
        await pumpEventQueue();
        return (bloc, existingTab);
      }

      test('עם navigateToPositionIfReused הטאב הקיים מנווט ליעד', () async {
        final (bloc, existingTab) = await openAndRetarget(
          navigateToPositionIfReused: true,
        );

        expect(bloc.state.tabs, hasLength(1));
        expect(bloc.state.currentTabIndex, 0);
        expect(existingTab.index, 12);
        expect(existingTab.lines.hasPendingTarget, isTrue);

        await _closeBlocAndAllowDeferredDispose(bloc);
      });

      test('עמוד צורת הדף שביעד עובר לטאב הקיים', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existingTab = _createTextTab('ספר א', index: 0, categoryId: 1);
        bloc.add(AddTab(existingTab));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        bloc.add(
          OpenOrFocusTab(
            TextBookTab(
              book: TextBook(title: 'ספר א', categoryId: 1),
              index: 12,
              initialReadingAnchor: const ReadingAnchor(
                line: 12,
                intraLineFraction: 0.7,
                alignment: 0.3,
                viewHint: 'page-3',
              ),
            ),
            navigateToPositionIfReused: true,
          ),
        );
        await pumpEventQueue();

        expect(existingTab.lines.captureAnchor()?.viewHint, 'page-3');
        expect(existingTab.lines.captureAnchor()?.intraLineFraction, 0.7);
        expect(existingTab.lines.captureAnchor()?.alignment, 0.3);
        await _closeBlocAndAllowDeferredDispose(bloc);
      });

      test('בלי הדגל הטאב הקיים רק ממוקד ונשאר במקומו', () async {
        final (bloc, existingTab) = await openAndRetarget(
          navigateToPositionIfReused: false,
        );

        expect(bloc.state.tabs, hasLength(1));
        expect(existingTab.index, 0);
        expect(existingTab.lines.hasPendingTarget, isFalse);

        await _closeBlocAndAllowDeferredDispose(bloc);
      });
    });

    for (final split in [false, true]) {
      test('פתיחת הערת טקסט מכוונת רק לקורא שנבחר (split=$split)', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final recorder = _RecordingTextBookBloc(loaded: true);
        final book = TextBook(title: 'ספר א', categoryId: 1);
        final existing = TextBookTab(
          book: book,
          index: 0,
          blocOverride: recorder,
          commentaryPaneOpen: false,
        )..currentTitle.value = 'ספר א, פרק א';
        final other = _createTextTab('ספר ב', categoryId: 2)
          ..commentaryPaneOpen = false;
        final top = split
            ? CombinedTab(rightTab: other, leftTab: existing)
            : existing;
        final previouslyActive = _createTextTab('ספר ג', categoryId: 3)
          ..commentaryPaneOpen = false;
        bloc.add(AddTab(top));
        bloc.add(AddTab(previouslyActive));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        final incoming = TextBookTab(book: book, index: 2, linkSelectedLine: 2)
          ..highlightLineWhenVisible(2)
          ..requestPersonalNotesPane();
        final focused = bloc.stream.firstWhere(
          (s) => identical(s.activePane, existing),
        );
        bloc.add(OpenOrFocusTab(incoming, targetTitle: 'ספר א, פרק א'));
        await focused;

        expect(bloc.state.tabs, hasLength(2));
        expect(existing.index, 2);
        expect(
          recorder.received.whereType<SelectLineWhenVisible>().single.line,
          2,
        );
        expect(
          recorder.received.whereType<HighlightLineWhenVisible>().single.line,
          2,
        );
        expect(existing.takePersonalNotesPaneRequest(), isTrue);
        expect(existing.takePersonalNotesPaneRequest(), isFalse);
        expect(other.personalNotesPaneRequest.value, isFalse);
        expect(other.commentaryPaneOpen, isFalse);
        expect(previouslyActive.personalNotesPaneRequest.value, isFalse);
        expect(previouslyActive.commentaryPaneOpen, isFalse);

        final newTab = _createTextTab('ספר ד', categoryId: 4)
          ..requestPersonalNotesPane();
        final added = bloc.stream.firstWhere(
          (s) => identical(s.activePane, newTab),
        );
        bloc.add(OpenOrFocusTab(newTab));
        await added;
        expect(newTab.takePersonalNotesPaneRequest(), isTrue);
        expect(existing.personalNotesPaneRequest.value, isFalse);

        if (!split) other.dispose();
        await _closeBlocAndAllowDeferredDispose(bloc);
      });

      for (final hasLayout in [false, true]) {
        test('קפיצה ל-PDF קיים (layout=$hasLayout, split=$split)', () async {
          final bloc = _newBloc(_FakeTabsRepository());
          final controller = _JumpController(hasLayout: hasLayout);
          final existing = PdfBookTab(
            book: PdfBook(id: 42, title: 'מסמך PDF', path: 'jump.pdf'),
            pageNumber: 3,
          )..pdfViewerController = controller;
          final OpenedTab top = split
              ? CombinedTab(
                  rightTab: existing,
                  leftTab: _createTextTab('ספר נוסף', categoryId: 2),
                )
              : existing;
          bloc.add(AddTab(top));
          await bloc.stream.firstWhere((s) => s.tabs.length == 1);
          final incoming = PdfBookTab(
            book: PdfBook(id: 42, title: 'מסמך PDF', path: 'jump.pdf'),
            pageNumber: 12,
          );
          bloc.add(OpenOrFocusTab(incoming, navigateToPositionIfReused: true));
          await pumpEventQueue();

          expect(existing.pageNumber, 12);
          expect(controller.jumps, hasLayout ? [12] : isEmpty);
          expect(existing.takePendingPageJump(), hasLayout ? isNull : 12);
          expect(existing.takePendingPageJump(), isNull);
          await _closeBlocAndAllowDeferredDispose(bloc);
        });
      }

      test('נקודת הערה ממתינה בקורא PDF קיים (split=$split)', () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final existing = PdfBookTab(
          book: PdfBook(id: 42, title: 'מסמך PDF', path: 'points.pdf'),
          pageNumber: 3,
        );
        final OpenedTab top = split
            ? CombinedTab(
                rightTab: existing,
                leftTab: _createTextTab('ספר נוסף', categoryId: 2),
              )
            : existing;
        bloc.add(AddTab(top));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);
        const anchor = PdfNoteAnchor(pageNumber: 12, x: .2, y: .9);
        final incoming = PdfBookTab(
          book: PdfBook(id: 42, title: 'מסמך PDF', path: 'points.pdf'),
          pageNumber: anchor.pageNumber,
        )..requestPersonalNoteNavigation(anchor);
        bloc.add(OpenOrFocusTab(incoming, navigateToPositionIfReused: true));
        await pumpEventQueue();

        expect(bloc.state.tabs, hasLength(1));
        expect(existing.takePersonalNoteNavigationRequest(), anchor);
        expect(existing.takePersonalNoteNavigationRequest(), isNull);
        await _closeBlocAndAllowDeferredDispose(bloc);
      });

      test(
        'תוצאה גלובלית מעבירה בקשת מירכוז ל-PDF קיים (split=$split)',
        () async {
          final bloc = _newBloc(_FakeTabsRepository());
          final existing = PdfBookTab(
            book: PdfBook(id: 42, title: 'ספר PDF', path: 'a.pdf'),
            pageNumber: 3,
          )..currentTitle.value = 'שער ראשון';
          final OpenedTab top = split
              ? CombinedTab(
                  rightTab: existing,
                  leftTab: _createTextTab('ספר נוסף', categoryId: 2),
                )
              : existing;
          bloc.add(AddTab(top));
          await bloc.stream.firstWhere((s) => s.tabs.length == 1);
          final incoming = PdfBookTab(
            book: PdfBook(id: 42, title: 'ספר PDF', path: 'a.pdf'),
            pageNumber: 3,
            searchText: 'ממון תובעין',
            searchOrigin: InBookSearchOrigin.globalResult,
            centerSearchMatchPage: 3,
          );
          bloc.add(OpenOrFocusTab(incoming, targetTitle: 'ספר PDF, שער ראשון'));
          await pumpEventQueue();
          expect(bloc.state.tabs, hasLength(1));
          expect(
            existing.incomingSearchConfiguration.value?.searchText,
            'ממון תובעין',
          );
          expect(existing.takeCenterSearchMatchPage(), 3);
          expect(existing.takeCenterSearchMatchPage(), isNull);
          await _closeBlocAndAllowDeferredDispose(bloc);
        },
      );
    }

    test('ממקד טאב PDF קיים לפי כותרת גם אם העמוד שונה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 10,
      )..currentTitle.value = 'שער ראשון';

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 14,
      );
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר PDF, שער ראשון'));
      // Tab is already active at index 0 — state.currentTabIndex stays 0, no new emission.
      // pumpEventQueue drains all microtasks to guarantee the handler has completed.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ממקד CombinedTab כשאחת החלוניות תואמת', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final combinedTab = CombinedTab(
        rightTab: _createTextTab('ספר ימין', index: 0, categoryId: 1)
          ..currentTitle.value = 'פרק א',
        leftTab: _createTextTab('ספר שמאל', index: 0, categoryId: 2)
          ..currentTitle.value = 'פרק ג',
      );

      bloc.add(AddTab(combinedTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = _createTextTab('ספר שמאל', index: 99, categoryId: 2);
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר שמאל, פרק ג'));
      // CombinedTab is already active at index 0 — no state change.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);
      expect(bloc.state.currentTab, same(combinedTab));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('פתיחה חוזרת של ספר טקסט בחלונית השנייה ממקדת אותה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final targetPane = _createTextTab('ספר שמאל', index: 0, categoryId: 2)
        ..currentTitle.value = 'פרק ג';
      final combinedTab = CombinedTab(
        rightTab: _createTextTab('ספר ימין', index: 0, categoryId: 1)
          ..currentTitle.value = 'פרק א',
        leftTab: targetPane,
      );

      bloc.add(AddTab(combinedTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(
        OpenOrFocusTab(
          _createTextTab('ספר שמאל', index: 99, categoryId: 2),
          targetTitle: 'ספר שמאל, פרק ג',
        ),
      );
      await bloc.stream.firstWhere(
        (state) => identical(state.activePane, targetPane),
      );

      expect(bloc.state.currentTab, same(combinedTab));
      expect(bloc.state.activePane, same(targetPane));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ניווט לספר PDF בחלונית השנייה ממקד ומעדכן אותה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final targetPane = PdfBookTab(
        book: PdfBook(title: 'ספר PDF שמאל', path: 'left.pdf'),
        pageNumber: 10,
      );
      final history = targetPane.navigationHistory;
      const before = PdfReadingLocation(
        pageNumber: 10,
        pageOffset: Offset.zero,
        zoom: 1,
      );
      const later = PdfReadingLocation(
        pageNumber: 12,
        pageOffset: Offset.zero,
        zoom: 1,
      );
      history.remember(before);
      expect(history.takePrevious(later), before);
      expect(history.next, later);
      var historyChanges = 0;
      history.addListener(() => historyChanges++);
      final combinedTab = CombinedTab(
        rightTab: PdfBookTab(
          book: PdfBook(title: 'ספר PDF ימין', path: 'right.pdf'),
          pageNumber: 1,
        ),
        leftTab: targetPane,
      );

      bloc.add(AddTab(combinedTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(
        OpenOrFocusTab(
          PdfBookTab(
            book: PdfBook(title: 'ספר PDF שמאל', path: 'left.pdf'),
            pageNumber: 25,
          ),
          navigateToPositionIfReused: true,
        ),
      );
      await bloc.stream.firstWhere(
        (state) => identical(state.activePane, targetPane),
      );

      expect(bloc.state.currentTab, same(combinedTab));
      expect(bloc.state.activePane, same(targetPane));
      expect(targetPane.pageNumber, 25);
      expect(history.canGoForward, isFalse);
      expect(historyChanges, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ממקד טאב טקסט קיים גם בלי targetTitle לפי אינדקס', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = _createTextTab('ספר א', index: 12, categoryId: 1);

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = _createTextTab('ספר א', index: 12, categoryId: 1);
      bloc.add(OpenOrFocusTab(targetTab));
      // Tab is already active at index 0 — no state change.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('לא ממקד ספר טקסט אחר כשיש רק התאמת כותרת ללא מזהה יציב', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר זהה', categoryId: 1),
        index: 12,
      )..currentTitle.value = 'פרק א';

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = TextBookTab(
        book: TextBook(title: 'ספר זהה'),
        index: 12,
      );
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר זהה, פרק א'));
      // No stable identity match — a new tab is added
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('לא ממקד ספר אחר רק כי הוא באותה קטגוריה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(
          id: 101,
          title: 'משנה ברכות',
          categoryId: 7,
        ),
        index: 0,
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = TextBookTab(
        book: TextBook(
          id: 102,
          title: 'משנה פאה',
          categoryId: 7,
        ),
        index: 0,
      );
      bloc.add(OpenOrFocusTab(targetTab));
      // Different book IDs — a new tab is added
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ספר אישי עם id של ספר רשמי נפתח בטאב נפרד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(id: 101, title: 'משנה ברכות', categoryId: 7),
        index: 0,
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = TextBookTab(
        book: TextBook(
          id: 101,
          title: 'משנה ברכות',
          categoryId: 7,
          source: BookSource.user,
        ),
        index: 0,
      );
      bloc.add(OpenOrFocusTab(targetTab, navigateToPositionIfReused: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ספר אישי שכבר פתוח ממוקד ולא נפתח שוב', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      TextBookTab userTab() => TextBookTab(
        book: TextBook(id: 101, title: 'משנה ברכות', source: BookSource.user),
        index: 0,
      );

      bloc.add(AddTab(userTab()));
      bloc.add(AddTab(_createTextTab('ספר אחר', categoryId: 2)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(OpenOrFocusTab(userTab(), navigateToPositionIfReused: true));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      expect(bloc.state.tabs, hasLength(2));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ממקד טאב PDF קיים גם כשהכותרת עוד לא נטענה לפי מספר עמוד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 10,
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 10,
      );
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר PDF, שער ראשון'));
      // Tab already active at index 0 — no state change.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ממקד טאב חיפוש קיים לפי dedupeKey גם בלי מזהה ספר יציב', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existingTab = TextBookTab(
        book: TextBook(title: 'ספר זהה'),
        index: 12,
        dedupeKey: 'search:text|ספר זהה|ספר זהה, פרק א|12',
      );

      bloc.add(AddTab(existingTab));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final targetTab = TextBookTab(
        book: TextBook(title: 'ספר זהה'),
        index: 12,
        dedupeKey: 'search:text|ספר זהה|ספר זהה, פרק א|12',
      );
      bloc.add(OpenOrFocusTab(targetTab, targetTitle: 'ספר זהה, פרק א'));
      // dedupeKey matches, tab already active at index 0 — no state change.
      await pumpEventQueue();

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });
}

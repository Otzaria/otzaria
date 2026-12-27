part of 'text_book_search_engine_route_test.dart';

void _savedDefaultsTests(bool engineReady) {
  group('ברירת המחדל השמורה חלה על חיפוש חדש בספר (issue #1937)', () {
    tearDown(() {
      SearchDefaults.saveDistanceDefault(
        0,
        mode: SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      SearchDefaults.saveExactDefaults(
        const {},
        scope: SearchDefaultsScope.inBook,
      );
    });

    testWidgets('בלי ברירת מחדל שמורה ההקלדה נשארת חיפוש מקומי', (
      tester,
    ) async {
      final repository = _RecordingSearchRepository(results: const []);
      var simpleRunnerCalls = 0;
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        simpleSearchRunner: (content, query) async {
          simpleRunnerCalls++;
          return const [];
        },
      );

      await harness.type('תדע זרעך');
      await harness.settle();

      expect(simpleRunnerCalls, greaterThan(0));
      expect(repository.requests, isEmpty);
    });

    testWidgets('מרווח שנקבע כברירת מחדל חל על הקלדה בספר', (tester) async {
      SearchDefaults.saveDistanceDefault(
        3,
        mode: SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
      );

      await harness.type('תדע זרעך');
      await harness.settle();

      expect(repository.requests, isNotEmpty);
      expect(repository.requests.last.distance, 3);
    });

    testWidgets(
      'מרווח שמור אינו חוסם חלק ממילה בשאילתה של מילה אחת (issue #3501)',
      (tester) async {
        SearchDefaults.saveDistanceDefault(
          3,
          mode: SearchMode.exact,
          scope: SearchDefaultsScope.inBook,
        );
        final repository = _RecordingSearchRepository(results: const []);
        final simpleQueries = <String>[];
        final harness = await _pumpSearchView(
          tester,
          searchRepository: repository,
          simpleSearchRunner: (content, query) async {
            simpleQueries.add(query);
            return const [];
          },
        );

        await harness.type('שמים');
        await harness.settle();

        expect(repository.requests, isEmpty);
        expect(simpleQueries, isNotEmpty);
        expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);
      },
      skip: !engineReady,
    );

    testWidgets(
      'מצב מתקדם שמור אינו חוסם חלק ממילה בשאילתה של מילה אחת (issue #4078)',
      (tester) async {
        SearchDefaults.saveModeDefault(
          SearchMode.advanced,
          scope: SearchDefaultsScope.inBook,
        );
        SearchDefaults.saveDistanceDefault(
          10,
          mode: SearchMode.advanced,
          scope: SearchDefaultsScope.inBook,
        );
        addTearDown(
          () => SearchDefaults.saveModeDefault(
            SearchMode.exact,
            scope: SearchDefaultsScope.inBook,
          ),
        );
        final repository = _RecordingSearchRepository(results: const []);
        final harness = await _pumpSearchView(
          tester,
          searchRepository: repository,
          content: const ['ההכנה לשבת'],
        );

        await harness.type('הכנ');
        await harness.settle();

        expect(repository.requests, isEmpty);
        expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
        expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);
      },
      skip: !engineReady,
    );

    testWidgets(
      '"בכל סדר" שמור נשאר אחרי הד ה-bloc של מילה אחת (issue #3690)',
      (tester) async {
        SearchDefaults.saveDistanceDefault(
          3,
          mode: SearchMode.exact,
          scope: SearchDefaultsScope.inBook,
        );
        SearchDefaults.saveAnyOrderDefault(
          true,
          scope: SearchDefaultsScope.inBook,
        );
        addTearDown(
          () => SearchDefaults.saveAnyOrderDefault(
            false,
            scope: SearchDefaultsScope.inBook,
          ),
        );
        final repository = _RecordingSearchRepository(results: const []);
        final harness = await _pumpSearchView(
          tester,
          searchRepository: repository,
          simpleSearchRunner: (content, query) async => const [],
        );

        await harness.type('שמים');
        // ה-bloc מקבל את המדיניות שחלה על מילה אחת, בלי "בכל סדר".
        await harness.rebuildFromBloc('שמים', 3, SearchMatchPolicy.standard);
        await harness.settle();
        // ההד אינו מחזיר את המילה האחת למנוע.
        expect(repository.requests, isEmpty);
        expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);

        await harness.type('שמים ארץ');
        await harness.settle();

        expect(repository.requests, isNotEmpty);
        expect(repository.requests.last.anyOrder, isTrue);
      },
      skip: !engineReady,
    );

    testWidgets('אפשרויות שנקבעו כברירת מחדל חלות על כל מילה בשאילתה שהוקלדה', (
      tester,
    ) async {
      SearchDefaults.saveExactDefaults(const {
        'קידומות דקדוקיות': true,
      }, scope: SearchDefaultsScope.inBook);
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
      );

      await harness.type('תדע זרעך');
      await harness.settle();

      expect(repository.requests, isNotEmpty);
      expect(repository.requests.last.searchOptions, {
        'תדע_0': {'קידומות דקדוקיות': true},
        'זרעך_1': {'קידומות דקדוקיות': true},
      });
    }, skip: !engineReady);
  });

  testWidgets('echo עם snapshot תבנית שווה אינו מפעיל חיפוש/אירוע נוסף', (
    tester,
  ) async {
    InBookSearchTemplate template() => InBookSearchTemplate(
      wordDefaults: const {'קידומות דקדוקיות': true},
      requestedPolicy: const SearchMatchPolicy(anyOrder: true),
    );
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'ממון',
      searchDistance: 3,
      searchTemplate: template(),
      initialSearchOptions: const {
        'ממון_0': {'קידומות דקדוקיות': true},
      },
    );
    await harness.settle();
    final requests = repository.requests.length;
    final events = harness.bloc.searchTextUpdates.length;
    await harness.rebuildFromBloc(
      'ממון',
      3,
      SearchMatchPolicy.standard,
      searchTemplate: template(),
      echo: true,
    );
    await harness.settle();
    expect(repository.requests, hasLength(requests));
    expect(harness.bloc.searchTextUpdates, hasLength(events));
    await harness.type('ממון תובעין');
    await harness.settle();
    expect(repository.requests.last.anyOrder, isTrue);
    expect(repository.requests.last.searchOptions, contains('תובעין_1'));
  });

  testWidgets('שינוי prop מתבנית ל-null מנקה כוונה לכל מילה ובכל סדר', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'ממון',
      searchDistance: 3,
      searchTemplate: InBookSearchTemplate(
        wordDefaults: const {'קידומות דקדוקיות': true},
        requestedPolicy: const SearchMatchPolicy(anyOrder: true),
      ),
      initialSearchOptions: const {
        'ממון_0': {'קידומות דקדוקיות': true},
      },
    );
    await harness.settle();
    await harness.rebuildFromBloc(
      'ממון',
      3,
      SearchMatchPolicy.standard,
      searchTemplate: null,
    );
    await harness.settle();
    expect(harness.bloc.searchTextUpdates.last.searchTemplate, isNull);
    await harness.type('ממון תובעין');
    await harness.settle();
    expect(repository.requests.last.anyOrder, isFalse);
    expect(repository.requests.last.searchOptions, isNot(contains('תובעין_1')));
  });

  testWidgets('תוצאה חדשה באותה שאילתה מחילה תצורה ומקור חדשים', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      searchDistance: 3,
    );
    await harness.settle();
    await harness.rebuildFromBloc(
      'תדע זרעך',
      4,
      SearchMatchPolicy.standard,
      searchOrigin: InBookSearchOrigin.globalResult,
    );
    await harness.settle();
    expect(repository.requests.last.distance, 4);
    expect(
      harness.bloc.searchTextUpdates.last.searchOrigin,
      InBookSearchOrigin.globalResult,
    );
    final requestsBeforeEdit = repository.requests.length;
    await harness.type('זרעך אחריך');
    await harness.settle();
    expect(repository.requests, hasLength(requestsBeforeEdit));
    expect(
      harness.bloc.searchTextUpdates.last.searchOrigin,
      InBookSearchOrigin.inBook,
    );
  });

  testWidgets('debounce ישן אינו מחזיר שאילתה אחרי תוצאה חיצונית', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      searchDistance: 3,
    );
    await harness.settle();
    await harness.type('שאילתה ישנה');
    await harness.rebuildFromBloc(
      'שאילתה חדשה',
      4,
      SearchMatchPolicy.standard,
      searchOrigin: InBookSearchOrigin.globalResult,
    );
    final updatesBeforeDebounce = harness.bloc.searchTextUpdates.length;
    await harness.settle();
    expect(
      harness.bloc.searchTextUpdates.skip(updatesBeforeDebounce),
      isNotEmpty,
    );
    expect(
      harness.bloc.searchTextUpdates
          .skip(updatesBeforeDebounce)
          .every(
            (event) =>
                event.text == 'שאילתה חדשה' &&
                event.searchOrigin == InBookSearchOrigin.globalResult,
          ),
      isTrue,
    );
    expect(repository.requests.last.query, 'שאילתה חדשה');
    expect(repository.requests.last.distance, 4);
  });

  testWidgets(
    'ניקוד ורווחים משמרים הורשה והד הבלוק אינו מחזיר אותה אחרי עריכה',
    (tester) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע זרעך',
        searchMode: SearchMode.fuzzy,
        searchDistance: kMaxFuzzyDistance,
        searchOrigin: InBookSearchOrigin.globalResult,
      );
      await harness.settle();
      await harness.type(' תֵדַע זרעך ');
      await harness.settle();
      expect(repository.requests.last.searchMode, SearchMode.fuzzy);
      expect(
        harness.bloc.searchTextUpdates.last.searchOrigin,
        InBookSearchOrigin.globalResult,
      );
      await harness.type('זרעך אחריך');
      await harness.settle();
      final updatesBeforeEcho = harness.bloc.searchTextUpdates.length;
      final requestsBeforeEcho = repository.requests.length;
      await harness.rebuildFromBloc(
        'זרעך אחריך',
        0,
        SearchMatchPolicy.standard,
        searchOrigin: InBookSearchOrigin.inBook,
        searchMode: SearchMode.exact,
        echo: true,
      );
      await harness.settle();
      expect(repository.requests, hasLength(requestsBeforeEcho));
      expect(harness.bloc.searchTextUpdates, hasLength(updatesBeforeEcho));
    },
  );

  testWidgets('עריכת חיפוש מתקדם משוחזר משמרת את ההגדרות', (tester) async {
    SearchDefaults.saveModeDefault(
      SearchMode.exact,
      scope: SearchDefaultsScope.inBook,
    );
    SearchDefaults.saveDistanceDefault(
      0,
      mode: SearchMode.exact,
      scope: SearchDefaultsScope.inBook,
    );
    final repository = _RecordingSearchRepository(results: const []);
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      searchDistance: 3,
    );
    await harness.settle();
    expect(repository.requests.single.distance, 3);

    await harness.type('זרעך אחריך');
    await harness.settle();
    expect(repository.requests, hasLength(2));
    expect(repository.requests.last.query, 'זרעך אחריך');
    expect(repository.requests.last.distance, 3);
  });

  testWidgets(
    'מצב מקורב שהגיע מהחיפוש הכללי אינו חל על שאילתה שהוקלדה (issue #3595)',
    (tester) async {
      final repository = _RecordingSearchRepository(results: const []);
      final simpleQueries = <String>[];
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'היא',
        searchMode: SearchMode.fuzzy,
        searchOrigin: InBookSearchOrigin.globalResult,
        searchDistance: kMaxFuzzyDistance,
        simpleSearchRunner: (content, query) async {
          simpleQueries.add(query);
          return const [];
        },
      );
      await harness.settle();
      final wholeWordToggle = find.byWidgetPredicate(
        (widget) =>
            widget is Icon &&
            (widget.icon == OtzariaIcons.alef_24_regular ||
                widget.icon == OtzariaIcons.alef_mix_24_regular),
      );

      expect(repository.requests.single.searchMode, SearchMode.fuzzy);
      expect(wholeWordToggle, findsNothing);

      await harness.type('שהיד');
      await harness.settle();

      expect(repository.requests, hasLength(1));
      expect(simpleQueries, contains('שהיד'));
      expect(wholeWordToggle, findsOneWidget);
    },
  );

  testWidgets('זיהוי הספר מהקורא מאפשר חיפוש כשהקטלוג עדיין נטען', (
    tester,
  ) async {
    // גישת המנוע לספר מזוהה אינה מחכה לטעינת הקטלוג לבניית facet.
    final libraryCompleter = Completer<Library>();
    DataRepository.instance.library = libraryCompleter.future;

    final repository = _RecordingSearchRepository(
      results: [_result(title: 'ספר בדיקה', reference: 'קטע ב', segment: 0)],
    );

    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      bookId: 1,
      initialQuery: 'תדע זרעך',
      searchDistance: 2,
    );

    await harness.settle();
    expect(repository.requests, hasLength(1));
    expect(repository.requests.single.facets, isEmpty);
    expect(repository.requests.single.lineRanges!.single.filePath, 'id:1');

    libraryCompleter.complete(Library(categories: const []));
    await harness.settle();

    expect(repository.requests, hasLength(1));
    expect(find.text('קטע ב'), findsOneWidget);
    expect(find.text('אין תוצאות'), findsNothing);
  }, skip: !engineReady);

  testWidgets('הקטע כולל התאמה שנמשכת לשורת הסיום ומוציא עוגן באותה שורה', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(
      results: [
        _result(
          title: 'ספר בדיקה',
          reference: 'עוגן בפנים',
          segment: 2,
          continuesToNextLine: true,
        ),
        _result(title: 'ספר בדיקה', reference: 'עוגן בחוץ', segment: 3),
      ],
    );
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      bookId: 1,
      initialQuery: 'תדע זרעך',
      searchDistance: 2,
    );
    await harness.settle();
    final loaded = harness.bloc.state as TextBookLoaded;
    harness.bloc.emitLoaded(
      loaded.copyWith(
        visibleIndices: [1],
        tableOfContents: [
          TocEntry(text: 'ראשון', index: 1, level: 2),
          TocEntry(text: 'שני', index: 3, level: 2),
        ],
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('חפש רק בקטע הנוכחי'));
    await harness.settle();
    expect(repository.requests.last.lineRanges, const [
      BookLineRange(filePath: 'id:1', start: 1, end: 4),
    ]);
    expect(find.text('עוגן בפנים'), findsOneWidget);
    expect(find.text('עוגן בחוץ'), findsNothing);
  }, skip: !engineReady);

  testWidgets('חיפוש חדש וסגירת החלונית עוצרים במנוע את החיפוש הקודם', (
    tester,
  ) async {
    final repository = _HangingSearchRepository();
    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchDistance: 2,
    );
    await harness.settle();
    expect(repository.cancelIds, hasLength(1));
    final first = repository.cancelIds.single;
    expect(first, isNotNull);

    await tester.enterText(find.byType(TextField).first, 'תדע זרעך כי');
    await harness.settle();
    expect(repository.cancelIds, hasLength(2));
    expect(repository.cancelled, [first]);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(repository.cancelled, [first, repository.cancelIds.last]);
  });

  testWidgets('טווח "באותה פסקה" והתאמה חלקית עוברים אל בקשת המנוע', (
    tester,
  ) async {
    // בלי העברת מדיניות ההתאמה, חיפוש שנמצא "באותה פסקה" היה מתורגם בספר
    // לחיפוש מרווח-מילים ומחזיר תוצאות אחרות מאלה שהמשתמש ראה.
    final repository = _RecordingSearchRepository(
      results: [_result(title: 'ספר בדיקה', reference: 'קטע א', segment: 0)],
    );

    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      matchPolicy: const SearchMatchPolicy(
        proximityScope: SearchScope.sameParagraph,
        wordMatchMode: WordMatchMode.atLeast,
        wordMatchCount: 2,
      ),
    );

    await harness.settle();

    expect(repository.requests, hasLength(1));
    final request = repository.requests.single;
    expect(request.scope, SearchScope.sameParagraph);
    expect(request.wordMatchMode, WordMatchMode.atLeast);
    expect(request.wordMatchCount, 2);
    expect(find.text('קטע א'), findsOneWidget);
  }, skip: !engineReady);

  testWidgets('תוצאת מנוע מחוץ לחלון התוכן שנטען אינה נזרקת', (tester) async {
    // `state.content` הוא חלון חלקי סביב מקום הקריאה; תוצאה בשורה מאוחרת
    // ממנו נזרקה בעבר בהמרה והחלונית הציגה "אין תוצאות".
    final repository = _RecordingSearchRepository(
      results: [
        _result(title: 'ספר בדיקה', reference: 'קטע רחוק', segment: 500),
      ],
    );

    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchDistance: 2,
      content: const ['שורה א'],
    );

    await harness.settle();

    expect(find.text('קטע רחוק'), findsOneWidget);
    expect(find.text('אין תוצאות'), findsNothing);
  }, skip: !engineReady);

  testWidgets('החלונית משדרת ל-BLoC את שורות התוצאות (בסיס ההדגשה במדיניות)', (
    tester,
  ) async {
    // ההכרעה מי שורת תוצאה נשארת אצל המנוע: החלונית מדווחת את השורות,
    // והרינדור מדגיש מילה-מילה רק בהן.
    final repository = _RecordingSearchRepository(
      results: [
        _result(title: 'ספר בדיקה', reference: 'קטע א', segment: 3),
        _result(title: 'ספר בדיקה', reference: 'קטע ב', segment: 17),
      ],
    );

    final harness = await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: 'תדע זרעך',
      searchMode: SearchMode.advanced,
      matchPolicy: const SearchMatchPolicy(
        proximityScope: SearchScope.sameSection,
      ),
    );

    await harness.settle();

    final reported = harness.bloc.reportedResultLines;
    expect(reported, isNotEmpty);
    expect(reported.last, {3, 17});
  }, skip: !engineReady);

  testWidgets(
    'חיפוש בלי תוצאות משדר קבוצה ריקה, ולא משאיר שורות מאושרות ישנות',
    (tester) async {
      final repository = _RecordingSearchRepository(results: const []);

      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע זרעך',
        searchDistance: 2,
      );

      await harness.settle();

      expect(harness.bloc.reportedResultLines.last, isEmpty);
    },
    skip: !engineReady,
  );
}

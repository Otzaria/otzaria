part of 'text_book_search_engine_route_test.dart';

void _sharedModeTests(bool engineReady) {
  for (final status in [
    TextStatus.ok,
    TextStatus.unavailable,
    TextStatus.stale,
  ]) {
    for (final initiallyHidden in [false, true]) {
      testWidgets(
        'שינוי ניקוד וטעמים מעדכן תוצאה $status בלי חיפוש נוסף (מוסתר בתחילה: $initiallyHidden)',
        (tester) async {
          const original = 'יָדֹ֨עַ תֵּדַ֜ע כִּי־גֵ֣ר';
          final repository = _RecordingSearchRepository(
            results: [
              _result(
                title: 'בראשית',
                reference: 'פרק טו',
                segment: 0,
                text: status == TextStatus.ok
                    ? 'יָדֹ֨עַ <font color=red>תֵּדַ֜ע</font> כִּי־גֵ֣ר'
                    : '',
                textStatus: status,
              ),
            ],
          );
          final harness = await _pumpSearchView(
            tester,
            searchRepository: repository,
            initialQuery: 'תדע כי',
            searchDistance: 1,
            bookTitle: 'בראשית',
            content: const [original],
            removeNikud: initiallyHidden,
          );
          await harness.settle();

          String shownText() => tester
              .widgetList<RichText>(find.byType(RichText))
              .map((widget) => widget.text.toPlainText())
              .singleWhere(
                (text) => text.contains('כִּי') || text.contains('כי'),
              );
          expect(shownText(), initiallyHidden ? 'ידע תדע כי גר' : original);

          final loaded = harness.bloc.state as TextBookLoaded;
          for (final mode in [
            (
              nikud: MarkVisibility.hide,
              teamim: TeamimVisibility.followNikud,
              text: 'ידע תדע כי גר',
            ),
            (
              nikud: MarkVisibility.show,
              teamim: TeamimVisibility.hide,
              text: 'יָדֹעַ תֵּדַע כִּי גֵר',
            ),
            (
              nikud: MarkVisibility.hide,
              teamim: TeamimVisibility.show,
              text: 'יד֨ע תד֜ע כי־ג֣ר',
            ),
            (
              nikud: MarkVisibility.show,
              teamim: TeamimVisibility.followNikud,
              text: original,
            ),
          ]) {
            harness.bloc.emitLoaded(
              loaded.copyWith(
                displayOverrides: loaded.displayOverrides.withSlot(
                  TextDisplaySlot.root,
                  TextDisplayPatch(nikud: mode.nikud, teamim: mode.teamim),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(shownText(), mode.text);
          }
          expect(repository.requests, hasLength(1));
          expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
          expect(harness.bloc.reportedResultLines, [
            {0},
          ]);
        },
        skip: !engineReady,
      );
    }
  }

  testWidgets(
    'תוצאת מנוע שנמשכת לשורה הבאה נספרת פעם אחת ומסמנת את שתי השורות',
    (tester) async {
      final repository = _RecordingSearchRepository(
        results: [
          _result(
            title: 'בראשית',
            reference: 'פרק טו',
            segment: 0,
            text: 'ידע <font color=red>תדע</font><br>כי־גר יהיה',
            continuesToNextLine: true,
          ),
        ],
      );

      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע כי',
        searchDistance: 1,
        bookTitle: 'בראשית',
        content: const ['ויאמר לאברם ידע תדע', 'כי־גר יהיה זרעך'],
      );

      await harness.settle();

      expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
      expect(harness.bloc.reportedResultLines.last, {0, 1});
    },
    skip: !engineReady,
  );

  testWidgets('חיפוש מקומי מוצא ביטוי שנמשך לשורה הבאה ומסמן את שתי השורות', (
    tester,
  ) async {
    final harness = await _pumpSearchView(
      tester,
      searchRepository: _RecordingSearchRepository(results: const []),
      initialQuery: 'ובין המים ויאמר',
      content: const [
        'ויבדל בין המים אשר מתחת לרקיע ובין המים',
        '(ג) ויאמר אלהים יקוו המים',
      ],
    );

    await harness.settle();

    expect(find.text('נמצאו 1 תוצאות'), findsOneWidget);
    expect(harness.bloc.reportedResultLines.last, {0, 1});
  }, skip: !engineReady);

  testWidgets(
    'כשל בזיהוי הספר מציג שגיאה, ואינו משאיר את החלונית במצב "מחפש"',
    (tester) async {
      // הספר עדיין נטען (ה-state אינו TextBookLoaded) ולכן אין ממה לבנות את
      // זיהוי הספר. לפני התיקון החלונית הציגה "אין תוצאות".
      final repository = _RecordingSearchRepository(
        results: [_result(title: 'ספר בדיקה', reference: 'קטע א', segment: 0)],
      );

      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע זרעך',
        searchDistance: 2,
        bookLoaded: false,
      );

      await harness.settle();

      expect(repository.requests, isEmpty);
      expect(find.text(LibraryMessages.searchError), findsWidgets);
      expect(find.text('אין תוצאות'), findsNothing);
      expect(
        find.byType(LinearProgressIndicator),
        findsNothing,
        reason: 'החלונית לא אמורה להישאר במצב "מחפש"',
      );

      // הספר נטען — חיפוש נוסף מנסה שוב ומצליח.
      harness.bloc.emitLoaded(_loadedState());
      await tester.pump();
      await harness.type('תדע זרעך ');
      await harness.settle();

      expect(repository.requests, hasLength(1));
      expect(find.text('קטע א'), findsOneWidget);
      expect(find.text(LibraryMessages.searchError), findsNothing);
    },
    skip: !engineReady,
  );

  testWidgets('`/…/` רץ במתאם של המנוע על שורות הספר, גם כשיש תוספות', (
    tester,
  ) async {
    final repository = _RecordingSearchRepository(results: const []);
    var simpleRunnerCalls = 0;

    await _pumpSearchView(
      tester,
      searchRepository: repository,
      initialQuery: '/מו?שה/',
      searchDistance: 3,
      content: const ['ויאמר משה אל מושה', 'ומשהו אחר'],
      simpleSearchRunner: (content, query) async {
        simpleRunnerCalls++;
        return const [];
      },
    ).then((harness) => harness.settle());

    expect(simpleRunnerCalls, 0);
    expect(repository.requests, isEmpty);
    // שתי ההופעות באותו קטע מוצגות בשורה אחת (issue #3083).
    expect(find.text('נמצאו 2 הופעות במקום אחד'), findsOneWidget);
  }, skip: !engineReady);

  group('מצב החיפוש המשותף לחלוניות (issue #1692)', () {
    setUp(() => InBookSearchPreferences.saveWholeWord(false));
    tearDown(() => InBookSearchPreferences.saveWholeWord(false));

    Future<List<TextSearchResult>> noResults(List<String> _, String _) async =>
        const [];

    testWidgets('מתג מילים שלמות נשמר ומבטל את ההורשה מתוצאה גלובלית', (
      tester,
    ) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'שמים',
        searchOrigin: InBookSearchOrigin.globalResult,
        simpleSearchRunner: noResults,
      );
      await harness.settle();

      await tester.tap(find.byIcon(OtzariaIcons.alef_mix_24_regular));
      await harness.settle();

      expect(find.byIcon(OtzariaIcons.alef_24_regular), findsOneWidget);
      expect(InBookSearchPreferences.loadWholeWord(), isTrue);
      final update = harness.bloc.searchTextUpdates.last;
      expect(update.searchOrigin, InBookSearchOrigin.inBook);
      expect(update.searchWholeWord, isTrue);
      expect(repository.requests, isEmpty);
    });

    testWidgets('השאילתה מתוצאה גלובלית נושאת את מקורה רק עד שנערכת', (
      tester,
    ) async {
      SearchDefaults.saveModeDefault(SearchMode.advanced);
      SearchDefaults.saveDistanceDefault(9, mode: SearchMode.advanced);
      SearchDefaults.saveModeDefault(
        SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      SearchDefaults.saveDistanceDefault(
        3,
        mode: SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      final harness = await _pumpSearchView(
        tester,
        searchRepository: _RecordingSearchRepository(results: const []),
        initialQuery: 'שמים',
        searchDistance: 5,
        searchOrigin: InBookSearchOrigin.globalResult,
        simpleSearchRunner: noResults,
      );
      await harness.settle();
      // ניקוד ורווחים בקצוות אינם עריכה של השאילתה.
      await harness.type(' שָׁמַיִם ');
      await harness.settle();
      expect(
        harness.bloc.searchTextUpdates.last.searchOrigin,
        InBookSearchOrigin.globalResult,
      );
      expect(harness.bloc.searchTextUpdates.last.searchDistance, 5);

      await harness.type('ארץ');
      await harness.settle();
      expect(
        harness.bloc.searchTextUpdates.last.searchOrigin,
        InBookSearchOrigin.inBook,
      );
      expect(harness.bloc.searchTextUpdates.last.searchMode, SearchMode.exact);
      expect(harness.bloc.searchTextUpdates.last.searchDistance, 3);
      expect(SearchDefaults.loadModeDefault(), SearchMode.advanced);
    });

    testWidgets('איפוס מבטל את ההורשה ומשאיר את מתג מילים שלמות', (
      tester,
    ) async {
      await InBookSearchPreferences.saveWholeWord(true);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: _RecordingSearchRepository(results: const []),
        initialQuery: 'שמים',
        searchOrigin: InBookSearchOrigin.globalResult,
        simpleSearchRunner: noResults,
      );
      await harness.settle();

      await tester.tap(find.byIcon(FluentIcons.dismiss_24_regular));
      await harness.settle();

      final update = harness.bloc.searchTextUpdates.last;
      expect(update.text, isEmpty);
      expect(update.searchOrigin, InBookSearchOrigin.inBook);
      expect(update.searchWholeWord, isTrue);
      expect(InBookSearchPreferences.loadWholeWord(), isTrue);
    });

    testWidgets('שאילתה חיצונית קוראת מחדש את ההעדפה שהשתנתה בטאב אחר', (
      tester,
    ) async {
      final harness = await _pumpSearchView(
        tester,
        searchRepository: _RecordingSearchRepository(results: const []),
        initialQuery: 'שמים',
        simpleSearchRunner: noResults,
      );
      await harness.settle();
      expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsOneWidget);

      await InBookSearchPreferences.saveWholeWord(true);
      await harness.rebuildFromBloc('ארץ', 0, SearchMatchPolicy.standard);
      await harness.settle();

      expect(find.byIcon(OtzariaIcons.alef_24_regular), findsOneWidget);
      expect(harness.bloc.searchTextUpdates.last.searchWholeWord, isTrue);
    });

    testWidgets('חיפוש במנוע מדגיש מילים שלמות גם כשהמתג כבוי', (tester) async {
      final repository = _RecordingSearchRepository(results: const []);
      final harness = await _pumpSearchView(
        tester,
        searchRepository: repository,
        initialQuery: 'תדע זרעך',
        searchMode: SearchMode.advanced,
        searchDistance: 3,
        simpleSearchRunner: noResults,
      );
      await harness.settle();

      expect(repository.requests, isNotEmpty);
      expect(find.byIcon(OtzariaIcons.alef_mix_24_regular), findsNothing);
      expect(harness.bloc.searchTextUpdates.last.searchWholeWord, isTrue);
      expect(InBookSearchPreferences.loadWholeWord(), isFalse);
    });
  });
}

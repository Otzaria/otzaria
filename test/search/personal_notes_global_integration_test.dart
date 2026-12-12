import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/view/personal_notes_results_section.dart';

import '../support/golden_fonts.dart';
import '../support/personal_notes_search_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PersonalNotesSearchHost host;
  late bool previousHitTestPolicy;

  setUpAll(() async {
    await loadGoldenFonts();
    previousHitTestPolicy = WidgetController.hitTestWarningShouldBeFatal;
    WidgetController.hitTestWarningShouldBeFatal = true;
  });
  tearDownAll(
    () => WidgetController.hitTestWarningShouldBeFatal = previousHitTestPolicy,
  );
  setUp(() async {
    host = PersonalNotesSearchHost();
    await host.initialize();
  });

  testWidgets(
    'restored global query shows note results independently of an empty book engine',
    (tester) async {
      try {
        await boundedPersonalNotesHostStep(
          'seed',
          () => host.database.insertNote(searchFixtureNote('one', 'תורה')),
        );
        await host.mount(tester, initialQuery: 'תורה');
        tracePersonalNotesHost('firstResults:start');
        await waitForPersonalNotesUi(
          tester,
          () => host.tab.personalNotesCount.value == 1,
        );
        tracePersonalNotesHost('firstResults:done');
        expect(host.engine.lastRequest!.query, 'תורה');
        expect(host.search.state.totalResults, 0);
        expect(
          find.byKey(const ValueKey('personal-note-result-one')),
          findsOneWidget,
        );
        final toggle = find.byKey(
          const ValueKey('personal-notes-search-toggle'),
        );
        expect(toggle.hitTestable(), findsOneWidget);
        tracePersonalNotesHost('hide:start');
        await tester.tap(toggle);
        await waitForPersonalNotesUi(
          tester,
          () => !host.settings.state.showPersonalNotesInSearch,
        );
        expect(find.byType(PersonalNotesResultsSection), findsNothing);
        expect(
          host.settingsRepository.readSettings()['showPersonalNotesInSearch'],
          isFalse,
        );
        tracePersonalNotesHost('hide:done');
        await tester.runAsync(
          () => host.database.batchInsertNotes([
            searchFixtureNote('two', 'תורה נוספת'),
            searchFixtureNote('three', 'תורה חדשה'),
          ]),
        );
        tracePersonalNotesHost('hiddenWrite:done');
        await tester.tap(toggle);
        await waitForPersonalNotesUi(
          tester,
          () => host.tab.personalNotesCount.value == 3,
        );
        tracePersonalNotesHost('reshow:done');
        expect(
          host.settingsRepository.readSettings()['showPersonalNotesInSearch'],
          isTrue,
        );
        expect(host.search.state.totalResults, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await host.dispose(tester);
      }
    },
    timeout: const Timeout(Duration(seconds: 65)),
  );

  testWidgets(
    'global scope filters note count before paging and excludes general and missing sources',
    (tester) async {
      try {
        await host.database.batchInsertNotes([
          searchFixtureNote('source', 'תורה', book: 'ספר לימוד'),
          searchFixtureNote('general', 'תורה'),
          searchFixtureNote('missing', 'תורה', book: 'מקור חסר'),
          searchFixtureNote('other', 'תורה', book: 'ספר אחר'),
        ]);
        await host.mount(tester, initialQuery: 'תורה');
        await waitForPersonalNotesUi(
          tester,
          () =>
              host.tab.personalNotesCount.value == 4 &&
              !host.search.state.isLoading &&
              host.search.facetCountsSignatureForTesting != null,
        );
        final initialBookCalls = host.bookSearchCalls;
        host.search.add(
          SetFacet(
            '/מדף',
            customSpacing: const {},
            alternativeWords: const {},
            searchOptions: const {},
          ),
        );
        await waitForPersonalNotesUi(
          tester,
          () => host.search.state.currentFacets.single == '/מדף',
        );
        expect(
          host.search.state.executedQuery!.configuration.currentFacets,
          ['/מדף'],
          reason: 'Facet narrowing must publish the executed query snapshot.',
        );
        expect(host.bookSearchCalls, initialBookCalls);
        await waitForPersonalNotesUi(
          tester,
          () =>
              find
                  .byKey(const ValueKey('personal-note-result-source'))
                  .evaluate()
                  .isNotEmpty &&
              find
                  .byKey(const ValueKey('personal-note-result-other'))
                  .evaluate()
                  .isEmpty,
        );
        expect(host.tab.personalNotesCount.value, 4);
        expect(host.engine.lastRequest!.facets, ['/']);
        expect(
          find.byKey(const ValueKey('personal-note-result-source')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('personal-note-result-general')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('personal-note-result-missing')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('personal-note-result-other')),
          findsNothing,
        );
        final applied = host.search.state.executedQuery;
        host.search.add(
          SetFacetsWithoutSearch(['/מדף אחר'], keepScope: true),
        );
        await waitForPersonalNotesUi(
          tester,
          () => host.search.state.currentFacets.single == '/מדף אחר',
        );
        expect(identical(host.search.state.executedQuery, applied), isTrue);
        expect(
          find.byKey(const ValueKey('personal-note-result-source')),
          findsOneWidget,
        );
        expect(host.bookSearchCalls, initialBookCalls);
        host.search.add(SetFacet('/'));
        await waitForPersonalNotesUi(
          tester,
          () =>
              host.tab.personalNotesCount.value == 4 &&
              !host.search.state.isLoading,
        );
        expect(host.bookSearchCalls, initialBookCalls + 1);
        expect(tester.takeException(), isNull);
      } finally {
        await host.dispose(tester);
      }
    },
    timeout: const Timeout(Duration(seconds: 65)),
  );

  testWidgets(
    'global notes use the executed distance until the changed controls are rerun',
    (tester) async {
      try {
        await host.database.batchInsertNotes([
          searchFixtureNote('phrase', 'תורה אור'),
          searchFixtureNote('gap', 'תורה דבר אור'),
        ]);
        await host.mount(tester, initialQuery: 'תורה אור');
        await waitForPersonalNotesUi(
          tester,
          () => host.tab.personalNotesCount.value == 1,
        );
        final executed = host.search.state.executedQuery;
        host.search.add(UpdateDistanceWithoutSearch(1));
        await waitForPersonalNotesUi(
          tester,
          () => host.search.state.distance == 1,
        );
        expect(identical(host.search.state.executedQuery, executed), isTrue);
        expect(host.tab.personalNotesCount.value, 1);
        expect(
          find.byKey(const ValueKey('personal-note-result-gap')),
          findsNothing,
        );
        host.search.add(RerunSearch());
        await waitForPersonalNotesUi(
          tester,
          () => host.tab.personalNotesCount.value == 2,
        );
        expect(host.engine.lastRequest!.distance, 1);
        expect(
          find.byKey(const ValueKey('personal-note-result-gap')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await host.dispose(tester);
      }
    },
    timeout: const Timeout(Duration(seconds: 65)),
  );

  testWidgets(
    'unsupported active word option is visible without being reported as zero note results',
    (tester) async {
      try {
        await host.database.insertNote(searchFixtureNote('one', 'תורה'));
        await host.mount(tester);
        await host.applyQuery(
          tester,
          UpdateSearchQuery(
            'תורה',
            searchOptions: {
              'תורה_0': {'שגיאות כתיב': true},
            },
          ),
        );
        await waitForPersonalNotesUi(
          tester,
          () => find
              .textContaining('אפשרויות אלו אינן נתמכות בחיפוש בהערות:')
              .evaluate()
              .isNotEmpty,
        );
        expect(
          find.textContaining(
            'אפשרויות אלו אינן נתמכות בחיפוש בהערות: שגיאות כתיב',
          ),
          findsOneWidget,
        );
        expect(host.tab.personalNotesCount.value, isNull);
        expect(find.text('לא נמצאו הערות מתאימות.'), findsNothing);
        expect(host.engine.lastRequest!.searchOptions['תורה_0'], {
          'שגיאות כתיב': true,
        });
        await host.applyQuery(
          tester,
          UpdateSearchQuery('תורה', searchOptions: const {}),
        );
        await waitForPersonalNotesUi(
          tester,
          () => host.tab.personalNotesCount.value == 1,
        );
        expect(
          find.textContaining('אפשרויות אלו אינן נתמכות בחיפוש בהערות:'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await host.dispose(tester);
      }
    },
    timeout: const Timeout(Duration(seconds: 65)),
  );
}

import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/utils/centered_text_search_session.dart';
import 'package:otzaria/pdf_book/view/pdf_search_screen.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:pdfrx/pdfrx.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

const _texts = ['שלום שלום', 'שלום עולם'];
const _path = '/nonexistent/submit.pdf';

PdfPageText _text(int page) => PdfPageText(
  pageNumber: page,
  fullText: _texts[page - 1],
  charRects: [
    for (var i = 0; i < _texts[page - 1].length; i++)
      PdfRect(i * 10.0, 100, i * 10.0 + 10, 90),
  ],
  fragments: const [],
);

class _Page extends Fake implements PdfPage {
  _Page(this.pageNumber);
  @override
  final int pageNumber;
  @override
  bool get isLoaded => true;
}

class _Document extends Fake implements PdfDocument {
  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();
  @override
  final List<PdfPage> pages = [_Page(1), _Page(2)];
}

/// Actual text scanning and page highlight navigation use an in-memory text
/// layer; only the viewer animation is recorded, with no pdfium dependency.
class _Controller extends PdfViewerController {
  final _document = _Document();
  final centers = <Offset>[];
  Offset? _nextCenter;
  int _page = 1;
  @override
  bool get isReady => true;
  @override
  int get pageNumber => _page;
  @override
  PdfDocument get document => _document;
  @override
  FutureOr<T?> useDocument<T>(
    FutureOr<T> Function(PdfDocument document) task, {
    bool ensureLoaded = true,
    Completer<dynamic>? cancelLoading,
  }) => task(_document);
  @override
  Rect calcRectForRectInsidePage({
    required int pageNumber,
    required PdfRect rect,
  }) => Rect.fromLTRB(
    rect.left,
    pageNumber * 100 - rect.top,
    rect.right,
    pageNumber * 100 - rect.bottom,
  );
  @override
  Matrix4 calcMatrixFor(Offset position, {double? zoom, Size? viewSize}) {
    _nextCenter = position;
    return Matrix4.identity();
  }

  @override
  Future<void> goTo(
    Matrix4? destination, {
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    centers.add(_nextCenter!);
  }

  @override
  void setCurrentPageNumber(int pageNumber) => _page = pageNumber;
  @override
  void invalidate({bool relayout = true}) {}
}

class _Session extends CenteredTextSearchSession {
  _Session(super.controller);
  Completer<PdfPageText?>? firstPage;
  Completer<PdfPageText?>? secondPage;
  final scanStarts = <int?>[];
  @override
  void startTextSearch(
    Pattern pattern, {
    bool caseInsensitive = true,
    bool goToFirstMatch = true,
    bool searchImmediately = false,
    int? startPageNumber,
    int? maxResults,
  }) {
    scanStarts.add(startPageNumber);
    super.startTextSearch(
      pattern,
      caseInsensitive: caseInsensitive,
      goToFirstMatch: goToFirstMatch,
      searchImmediately: searchImmediately,
      startPageNumber: startPageNumber,
      maxResults: maxResults,
    );
  }

  @override
  Future<PdfPageText?> loadText({required int pageNumber}) async =>
      switch (pageNumber) {
        1 when firstPage != null => firstPage!.future,
        2 when secondPage != null => secondPage!.future,
        _ => _text(pageNumber),
      };
}

class _Repository extends SearchRepository {
  final gates = <String, Completer<List<SearchResult>>>{};
  final requests = <String>[];
  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async {
    requests.add(request.query);
    return gates[request.query]?.future ?? results(request.query);
  }

  @override
  Future<void> cancelLexicalSearch(int requestId) async {}

  List<SearchResult> results(String query) => [
    for (var i = 0; i < _texts.length; i++)
      if (_texts[i].contains(query.trim()))
        SearchResult(
          id: BigInt.from(i),
          title: 'ספר בדיקה',
          reference: 'עמוד ${i + 1}',
          text: _texts[i].replaceAll(
            query.trim(),
            '<font>${query.trim()}</font>',
          ),
          segment: BigInt.from(i),
          isPdf: true,
          filePath: _path,
          mergedCount: 1,
          merged: const [],
          textStatus: TextStatus.ok,
          continuesToNextLine: false,
        ),
  ];
}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _PdfBloc extends MockBloc<PdfBookEvent, PdfBookState>
    implements PdfBookBloc {}

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(Duration.zero);
  }
}

Future<
  ({
    _Controller controller,
    _Session session,
    _Repository repository,
    _PdfBloc bloc,
    TextEditingController query,
    FocusNode focus,
  })
>
_pump(
  WidgetTester tester,
  SearchMode mode, {
  String query = 'שלום',
  _Repository? repository,
  Completer<PdfPageText?>? firstPage,
  Completer<PdfPageText?>? secondPage,
  int startPage = 1,
}) async {
  final settings = _SettingsBloc();
  final bloc = _PdfBloc();
  whenListen(
    settings,
    const Stream<SettingsState>.empty(),
    initialState: SettingsState.initial(),
  );
  whenListen(
    bloc,
    const Stream<PdfBookState>.empty(),
    initialState: PdfBookLoaded(
      book: PdfBook(title: 'ספר בדיקה', path: _path),
      currentPageNumber: 1,
      totalPages: 2,
      isLoading: false,
    ),
  );
  final text = TextEditingController(text: query);
  final focus = FocusNode();
  final controller = _Controller().._page = startPage;
  final session = _Session(controller)
    ..firstPage = firstPage
    ..secondPage = secondPage;
  final repo = repository ?? _Repository();
  addTearDown(settings.close);
  addTearDown(bloc.close);
  addTearDown(text.dispose);
  addTearDown(focus.dispose);
  addTearDown(session.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PdfBookBloc>.value(value: bloc),
        ],
        child: Scaffold(
          body: PdfBookSearchView(
            textSearcher: session,
            searchController: text,
            focusNode: focus,
            bookTitle: 'ספר בדיקה',
            bookTopics: 'תנך',
            pdfFilePath: _path,
            initialSearchMode: mode,
            initialSearchOptions: mode == SearchMode.advanced
                ? {
                    '${query}_0': {'קידומות': true},
                  }
                : const {},
            searchRepository: repo,
          ),
        ),
      ),
    ),
  );
  await _flush(tester);
  return (
    controller: controller,
    session: session,
    repository: repo,
    bloc: bloc,
    query: text,
    focus: focus,
  );
}

Future<void> _submit(WidgetTester tester) async {
  await tester.showKeyboard(find.byType(EditableText));
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await _flush(tester);
}

Future<void> _navigate(WidgetTester tester, {required bool forward}) async {
  tester
      .state<PdfBookSearchViewState>(find.byType(PdfBookSearchView))
      .navigateSearchMatch(forward: forward);
  await _flush(tester);
}

// מרכז ההתאמה הוא pageNumber * 100 - 95 (ראו _Controller.calcRectForRectInsidePage).
const _page1Dy = 5.0;
const _page2Dy = 105.0;

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engineReady = await tryInitSearchEngine();
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));
  group('Submit in PDF search', () {
    for (final mode in [SearchMode.exact, SearchMode.advanced]) {
      testWidgets(
        'Enter advances once, including matches on the same page ($mode)',
        (tester) async {
          final h = await _pump(tester, mode);
          expect(h.session.isPageHighlighting, mode == SearchMode.advanced);
          for (var count = 1; count <= 3; count++) {
            await _submit(tester);
            expect(h.controller.centers, hasLength(count));
            expect(h.focus.hasFocus, isTrue);
            expect(h.query.text, 'שלום');
          }
          expect(h.controller.centers[0].dy, h.controller.centers[1].dy);
          expect(h.controller.centers[0].dx, isNot(h.controller.centers[1].dx));
          expect(
            h.controller.centers[2].dy,
            greaterThan(h.controller.centers[1].dy),
          );
          await _submit(tester);
          expect(h.controller.centers, hasLength(3));
        },
      );

      for (final replacement in ['עולם', 'שלום ']) {
        testWidgets(
          'Enter ignores old results during debounce: "$replacement" ($mode)',
          (tester) async {
            final h = await _pump(tester, mode);
            await _submit(tester);
            expect(h.controller.centers, hasLength(1));
            await tester.enterText(find.byType(EditableText), replacement);
            await _submit(tester);
            expect(h.controller.centers, hasLength(1));
            expect(h.focus.hasFocus, isTrue);
            await tester.pump(const Duration(milliseconds: 300));
            await _flush(tester);
            await _submit(tester);
            expect(h.controller.centers, hasLength(2));
          },
        );
      }

      testWidgets(
        'Enter after clearing the field never uses old matches ($mode)',
        (tester) async {
          final h = await _pump(tester, mode);
          await _submit(tester);
          expect(h.controller.centers, hasLength(1));
          await tester.enterText(find.byType(EditableText), '   ');
          await _submit(tester);
          // The existing clear path also lets pdfrx's 500 ms reset finish.
          await tester.pump(const Duration(milliseconds: 800));
          await _submit(tester);
          expect(h.controller.centers, hasLength(1));
          expect(h.focus.hasFocus, isTrue);
        },
      );

      testWidgets('Enter without results is a no-op ($mode)', (tester) async {
        final h = await _pump(tester, mode, query: 'חסר');
        await _submit(tester);
        expect(h.controller.centers, isEmpty);
        expect(h.focus.hasFocus, isTrue);
      });
    }

    testWidgets(
      'current partial simple results remain navigable during scanning',
      (tester) async {
        final gate = Completer<PdfPageText?>();
        final h = await _pump(tester, SearchMode.exact, secondPage: gate);
        expect(h.session.isSearching, isTrue);
        expect(h.session.matches, hasLength(2));
        await _submit(tester);
        expect(h.controller.centers, hasLength(1));
        gate.complete(_text(2));
        await _flush(tester);
      },
    );

    testWidgets('old engine completion during debounce does not enable Enter', (
      tester,
    ) async {
      final repo = _Repository();
      final gate = repo.gates['שלום'] = Completer<List<SearchResult>>();
      final h = await _pump(tester, SearchMode.advanced, repository: repo);
      expect(repo.requests, ['שלום']);
      await tester.enterText(find.byType(EditableText), 'עולם');
      gate.complete(repo.results('שלום'));
      await _flush(tester);
      await _submit(tester);
      expect(h.controller.centers, isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
      await _flush(tester);
      await _submit(tester);
      expect(h.controller.centers, hasLength(1));
      expect(h.session.pageHighlightAnchor?.query, 'עולם');
    });

    testWidgets(
      'changing settings for the same query waits for the new search',
      (tester) async {
        final h = await _pump(tester, SearchMode.exact);
        final gate = h.repository.gates['שלום'] =
            Completer<List<SearchResult>>();
        tester
            .state<PdfBookSearchViewState>(find.byType(PdfBookSearchView))
            .applySearchDialogResult(
              const SearchDialogResult(
                query: 'שלום',
                searchOptions: {
                  'שלום_0': {'קידומות': true},
                },
                alternativeWords: {},
                spacingValues: {},
                searchMode: SearchMode.advanced,
                distance: 0,
              ),
              h.bloc,
            );
        await _flush(tester);
        await _submit(tester);
        expect(h.controller.centers, isEmpty);
        gate.complete(h.repository.results('שלום'));
        await _flush(tester);
        await _submit(tester);
        expect(h.controller.centers, hasLength(1));
        expect(h.session.isPageHighlighting, isTrue);
      },
    );
  }, skip: engineReady ? false : searchEngineSkipReason);

  group('Search starts from the displayed page', () {
    for (final mode in [SearchMode.exact, SearchMode.advanced]) {
      testWidgets('Enter goes to the first match from the page ($mode)', (
        tester,
      ) async {
        final h = await _pump(tester, mode, startPage: 2);
        await _submit(tester);
        expect(h.controller.centers.map((c) => c.dy), [_page2Dy]);
      });

      testWidgets('Previous goes to the last match before the page ($mode)', (
        tester,
      ) async {
        final h = await _pump(tester, mode, startPage: 2);
        await _navigate(tester, forward: false);
        expect(h.controller.centers.map((c) => c.dy), [_page1Dy]);
        expect(h.controller.centers.single.dx, greaterThan(0));
      });
    }

    testWidgets('simple scan starts at the displayed page', (tester) async {
      final h = await _pump(tester, SearchMode.exact, startPage: 2);
      expect(h.session.scanStarts, contains(2));
      expect(h.session.matches.map((m) => m.pageNumber), [1, 1, 2]);
    });

    testWidgets('no matches ahead wraps to the first match', (tester) async {
      final h = await _pump(
        tester,
        SearchMode.exact,
        query: 'שלום שלום',
        startPage: 2,
      );
      await _submit(tester);
      expect(h.controller.centers.map((c) => c.dy), [_page1Dy]);
    });

    testWidgets('no matches behind wraps to the last match', (tester) async {
      final h = await _pump(
        tester,
        SearchMode.exact,
        query: 'עולם',
        startPage: 1,
      );
      await _navigate(tester, forward: false);
      expect(h.controller.centers.map((c) => c.dy), [_page2Dy]);
    });

    testWidgets('advanced: no matches ahead wraps to the first match', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        SearchMode.advanced,
        query: 'שלום שלום',
        startPage: 2,
      );
      await _submit(tester);
      expect(h.controller.centers.map((c) => c.dy), [_page1Dy]);
    });

    testWidgets('Next waits for the displayed page before wrapping', (
      tester,
    ) async {
      final gate = Completer<PdfPageText?>();
      final h = await _pump(tester, SearchMode.exact, secondPage: gate);
      expect(h.session.matches.map((m) => m.pageNumber), [1, 1]);
      h.controller._page = 2;
      await _submit(tester);
      expect(h.controller.centers, isEmpty);
      gate.complete(_text(2));
      await _flush(tester);
      expect(h.controller.centers.map((c) => c.dy), [_page2Dy]);
    });

    testWidgets('Previous waits for the last page before wrapping', (
      tester,
    ) async {
      final gate = Completer<PdfPageText?>();
      final h = await _pump(tester, SearchMode.exact, secondPage: gate);
      expect(h.session.matches.map((m) => m.pageNumber), [1, 1]);
      await _navigate(tester, forward: false);
      expect(h.controller.centers, isEmpty);
      gate.complete(_text(2));
      await _flush(tester);
      expect(h.controller.centers.map((c) => c.dy), [_page2Dy]);
    });

    testWidgets('a new query cancels a Next request before debounce', (
      tester,
    ) async {
      final gate = Completer<PdfPageText?>();
      final h = await _pump(tester, SearchMode.exact, secondPage: gate);
      h.controller._page = 2;
      await _submit(tester);
      await tester.enterText(find.byType(EditableText), 'עולם');
      gate.complete(_text(2));
      await _flush(tester);
      expect(h.controller.centers, isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a displayed-page change cancels pending navigation', (
      tester,
    ) async {
      final gate = Completer<PdfPageText?>();
      final h = await _pump(tester, SearchMode.exact, secondPage: gate);
      h.controller._page = 2;
      await _submit(tester);
      h.session.onDisplayedPageChanged(1);
      gate.complete(_text(2));
      await _flush(tester);
      expect(h.controller.centers, isEmpty);
    });

    testWidgets('selection keeps its identity when earlier pages arrive', (
      tester,
    ) async {
      final gate = Completer<PdfPageText?>();
      final h = await _pump(
        tester,
        SearchMode.exact,
        startPage: 2,
        firstPage: gate,
      );
      await _submit(tester);
      expect(h.session.currentIndex, 0);
      final selected = h.session.matches.single;
      await _navigate(tester, forward: false);
      expect(h.controller.centers.map((c) => c.dy), [_page2Dy]);
      gate.complete(_text(1));
      await _flush(tester);
      expect(h.session.matches[2], same(selected));
      expect(h.controller.centers.map((c) => c.dy), [_page2Dy, _page1Dy]);
      expect(h.session.currentIndex, 1);
    });

    test('navigationStartIndex picks the nearest match in each direction', () {
      List<PdfTextSearchResult> at(List<int> pages) => [
        for (final page in pages) _FakeMatch(page),
      ];
      int? start(List<int> pages, int current, {required bool forward}) =>
          CenteredTextSearchSession.navigationStartIndex(
            at(pages),
            currentPage: current,
            forward: forward,
          );

      const pages = [2, 2, 5, 9];
      expect(start(pages, 5, forward: true), 2);
      expect(start(pages, 3, forward: true), 2);
      expect(start(pages, 1, forward: true), 0);
      expect(start(pages, 5, forward: false), 1);
      expect(start(pages, 6, forward: false), 2);
      expect(start(pages, 10, forward: true), 0);
      expect(start(pages, 2, forward: false), 3);
      expect(start(const [], 3, forward: true), isNull);
    });
  }, skip: engineReady ? false : searchEngineSkipReason);
}

class _FakeMatch extends Fake implements PdfTextSearchResult {
  _FakeMatch(this.pageNumber);
  @override
  final int pageNumber;
}

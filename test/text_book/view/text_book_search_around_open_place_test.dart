import 'package:flutter/material.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

/// issue #8405 — ספר עם יותר מ-1000 הופעות: הרשימה הציגה את 1000 הראשונות
/// מתחילת הספר, ולכן הופעה ליד המקום הפתוח (בסוף הספר) לא הייתה ברשימה.
/// הרשימה מציגה עכשיו את 1000 ההופעות שסביב המקום הפתוח.
Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
  });

  Future<_BookHitsRepository> pumpAt(
    WidgetTester tester, {
    required int openLine,
    int hits = 3000,
    bool simpleSearch = false,
  }) async {
    final repository = _BookHitsRepository(hits);
    final textBookBloc = StubTextBookBloc(_loadedState(openLine));
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await textBookBloc.close();
      await settingsBloc.close();
      focusNode.dispose();
      await resetSectionSearchWorkerForTesting();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              // חיפוש פשוט (בלי מרווח) סורק את שורות הספר ב-worker.
              contentLoader: () async => [
                for (var i = 0; i < hits; i++) 'שורה $i ידע תדע זרעך',
              ],
              lines: LineScrollController(),
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: 'תדע זרעך',
              initialSearchDistance: simpleSearch ? 0 : 2,
              searchRepository: repository,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < (simpleSearch ? 30 : 8); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
    return repository;
  }

  testWidgets(
    'המקום הפתוח אחרי 1000 ההופעות הראשונות — ההופעה שבו ברשימה',
    (tester) async {
      await pumpAt(tester, openLine: 2500);

      expect(find.text('קטע 2500'), findsOneWidget);
      expect(find.text('קטע 0'), findsNothing);
      expect(
        find.text('מוצגות 1000 התוצאות שסביב המקום הפתוח'),
        findsOneWidget,
      );
    },
    skip: !engineReady,
  );

  testWidgets(
    'המקום הפתוח בסוף הספר — 1000 ההופעות האחרונות, עד האחרונה',
    (tester) async {
      await pumpAt(tester, openLine: 2990);

      expect(find.text('קטע 2990'), findsOneWidget);
      expect(find.text('קטע 1999'), findsNothing);
      expect(
        find.text('מוצגות 1000 התוצאות שסביב המקום הפתוח'),
        findsOneWidget,
      );
    },
    skip: !engineReady,
  );

  testWidgets(
    'המקום הפתוח בתחילת הספר — 1000 הראשונות, בלי חיפוש נוסף',
    (tester) async {
      final repository = await pumpAt(tester, openLine: 100);

      expect(find.text('קטע 100'), findsOneWidget);
      expect(find.text('מוצגות 1000 התוצאות הראשונות'), findsOneWidget);
      expect(repository.requests, hasLength(1));
    },
    skip: !engineReady,
  );

  group('חיפוש פשוט — סריקת שורות הספר', () {
    testWidgets(
      'המקום הפתוח אחרי 1000 ההופעות הראשונות — ההופעה שבו ברשימה',
      (tester) async {
        await pumpAt(tester, openLine: 2500, simpleSearch: true);

        expect(_snippet('שורה 2500 ידע'), findsOneWidget);
        expect(_snippet('שורה 0 ידע'), findsNothing);
        expect(
          find.text('מוצגות 1000 התוצאות שסביב המקום הפתוח'),
          findsOneWidget,
        );
      },
      skip: !engineReady,
    );

    testWidgets(
      'המקום הפתוח בסוף הספר — 1000 ההופעות האחרונות, עד האחרונה',
      (tester) async {
        await pumpAt(tester, openLine: 2990, simpleSearch: true);

        expect(_snippet('שורה 2990 ידע'), findsOneWidget);
        expect(_snippet('שורה 1999 ידע'), findsNothing);
        expect(
          find.text('מוצגות 1000 התוצאות שסביב המקום הפתוח'),
          findsOneWidget,
        );
      },
      skip: !engineReady,
    );

    testWidgets(
      'המקום הפתוח בתחילת הספר — 1000 הראשונות',
      (tester) async {
        await pumpAt(tester, openLine: 100, simpleSearch: true);

        expect(_snippet('שורה 100 ידע'), findsOneWidget);
        expect(find.text('מוצגות 1000 התוצאות הראשונות'), findsOneWidget);
      },
      skip: !engineReady,
    );
  });
}

/// שורת תוצאה שה-snippet שלה (טקסט מודגש) מכיל את [text].
Finder _snippet(String text) => find.byWidgetPredicate(
  (widget) => widget is RichText && widget.text.toPlainText().contains(text),
);

/// ספר שבו הופעה אחת בכל שורה, 0 עד [hits]-1, בסדר הספר — כמו המנוע.
class _BookHitsRepository extends SearchRepository {
  _BookHitsRepository(this.hits);

  final int hits;
  final requests = <SearchEngineRequest>[];

  List<int> _lines(SearchEngineRequest request) {
    final range = request.lineRanges?.single;
    final start = range?.start ?? 0;
    final end = range?.end == null ? hits : range!.end!.clamp(0, hits);
    return [for (var i = start; i < end; i++) i];
  }

  List<SearchResult> _page(SearchEngineRequest request, List<int> lines) => [
    for (final line
        in lines
            .skip(request.offset)
            .take(
              request.limit > 0 ? request.limit : lines.length,
            ))
      _result(line),
  ];

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async {
    requests.add(request);
    return _page(request, _lines(request));
  }

  @override
  Future<SearchPageResult> searchTextsAndCount(
    SearchEngineRequest request,
  ) async {
    requests.add(request);
    final lines = _lines(request);
    return SearchPageResult(
      totalCount: lines.length,
      results: _page(request, lines),
      truncated: false,
    );
  }
}

SearchResult _result(int segment) {
  return SearchResult(
    id: BigInt.from(segment + 1),
    title: 'ספר בדיקה',
    reference: 'קטע $segment',
    text: 'ידע <font color=red>תדע</font> יהיה <font color=red>זרעך</font>',
    segment: BigInt.from(segment),
    isPdf: false,
    filePath: 'id:1',
    mergedCount: 1,
    merged: const [],
    textStatus: TextStatus.ok,
    continuesToNextLine: false,
  );
}

TextBookLoaded _loadedState(int openLine) {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: true,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: [openLine],
    selectedIndex: openLine,
    searchText: '',
  );
}

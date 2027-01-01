import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// שורות תוצאה שנשמרות בין בניות חייבות להיבנות מחדש בכל שינוי של מה שהן
/// מציגות: הגדרות, הסתרת ניקוד, גודל הטקסט ותבנית ההדגשה.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
  });

  testWidgets('שורת תוצאה שמורה מתעדכנת בכל שינוי של מה שהיא מציגה', (
    tester,
  ) async {
    await InBookSearchPreferences.saveWholeWord(false);
    addTearDown(() => InBookSearchPreferences.saveWholeWord(false));

    final textBookBloc = EmittingStubTextBookBloc(_loadedState());
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();
    final scale = ValueNotifier(1.0);
    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(scale.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    Completer<List<TextSearchResult>>? pendingSearch;
    Future<List<TextSearchResult>> runner(List<String> c, String q) async {
      if (pendingSearch case final search?) return search.future;
      return [
        for (var i = 0; i < 3; i++)
          TextSearchResult(
            snippet: 'שׁוּלְחָן $i ושולחן',
            index: i * 10,
            query: q,
            address: 'סימן $i',
            matchOffset: 0,
          ),
      ];
    }

    await tester.pumpWidget(
      ValueListenableBuilder<double>(
        valueListenable: scale,
        builder: (context, value, _) => MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(value)),
            child: child!,
          ),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: TextBookSearchView(
                contentLoader: () async => List.filled(40, 'שולחן'),
                lines: LineScrollController(),
                focusNode: focusNode,
                closeLeftPaneCallback: () {},
                initialQuery: 'שולחן',
                simpleSearchRunner: runner,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavTreeContentRow), findsNWidgets(3));

    RichText firstRow() => tester.widget<RichText>(
      find
          .descendant(
            of: find.byType(NavTreeContentRow).first,
            matching: find.byType(RichText),
          )
          .first,
    );

    var rowBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is NavTreeContentRow) rowBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    Future<void> expectRebuilt(String what) async {
      await tester.pumpAndSettle();
      expect(rowBuilds, greaterThanOrEqualTo(3), reason: what);
      rowBuilds = 0;
    }

    // הגדרה: גופן אחר.
    expect(firstRow().text.style?.fontFamily, isNot('QaFont'));
    settingsBloc.emit(SettingsState.initial().copyWith(fontFamily: 'QaFont'));
    await expectRebuilt('גופן');
    expect(firstRow().text.style?.fontFamily, contains('QaFont'));

    // הסתרת הניקוד בספר.
    expect(firstRow().text.toPlainText(), contains('ְ'));
    textBookBloc.emitState(_loadedState().copyWith(removeNikud: true));
    await expectRebuilt('ניקוד');
    expect(firstRow().text.toPlainText(), isNot(contains('ְ')));

    // גודל הטקסט.
    scale.value = 1.5;
    await expectRebuilt('גודל טקסט');
    expect(firstRow().textScaler, const TextScaler.linear(1.5));

    // תבנית הדגשה חדשה שהגיעה.
    final revision = utils.highlightPatternRevision.value;
    await tester.runAsync(
      () => utils.primeHighlightPattern(
        searchQuery: 'בדיקת-מטמון-שורות',
        searchOptions: const {},
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => const HighlightPattern(
          combinedPattern: 'x',
          wordPatterns: ['x'],
          wordBoundaryEligible: [false],
        ),
      ),
    );
    expect(utils.highlightPatternRevision.value, revision + 1);
    await expectRebuilt('תבנית הדגשה');

    // בלי שינוי: אין בנייה.
    settingsBloc.emit(SettingsState.initial().copyWith(fontFamily: 'QaFont'));
    await tester.pumpAndSettle();
    expect(rowBuilds, 0);

    // התוצאות הקודמות נשארות גלויות בזמן שחיפוש במילים שלמות ממתין.
    int highlightedMatches() => (firstRow().text as TextSpan).children!
        .whereType<TextSpan>()
        .where((span) => span.style?.fontWeight == FontWeight.bold)
        .length;
    expect(highlightedMatches(), 2);
    final heldSearch = Completer<List<TextSearchResult>>();
    pendingSearch = heldSearch;
    await tester.tap(find.byIcon(OtzariaIcons.alef_mix_24_regular));
    await tester.pump();
    expect(highlightedMatches(), 1);
    heldSearch.complete([]);
    await tester.pumpAndSettle();
  });
}

TextBookLoaded _loadedState() {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: true,
    content: List.filled(40, 'שולחן'),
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
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:provider/provider.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../support/search_engine_test_init.dart';
import '../../test_helpers/stub_settings_bloc.dart';

/// ההדגשה של החיפוש-בספר נגזרת מ-`searchText`, ולכן היא שרדה גם אחרי סגירת
/// החלונית. Esc באזור הקריאה מנקה אותה בלי לפתוח את החלונית (issue #1135).
Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  late FocusRepository focusRepository;
  late _FakeShamorZachorDataProvider shamorZachorDataProvider;
  late _FakeShamorZachorProgressProvider shamorZachorProgressProvider;
  late _TestBookmarkBloc bookmarkBloc;
  late PersonalNotesBloc personalNotesBloc;
  late TourCubit tourCubit;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    focusRepository = FocusRepository()..resetForTesting();
    shamorZachorDataProvider = _FakeShamorZachorDataProvider();
    shamorZachorProgressProvider = _FakeShamorZachorProgressProvider();
    bookmarkBloc = _TestBookmarkBloc();
    personalNotesBloc = PersonalNotesBloc();
    tourCubit = TourCubit();
  });

  tearDown(() async {
    await bookmarkBloc.close();
    await personalNotesBloc.close();
    await tourCubit.close();
    focusRepository.resetForTesting();
  });

  /// מעלה את מסך הספר במצב של "חיפוש שהסתיים": החלונית סגורה, הצביעה נשארה.
  Future<_TestTextBookBloc> pumpScreen(
    WidgetTester tester, {
    required String searchText,
    int? markLine,
    InBookSearchOrigin searchOrigin = InBookSearchOrigin.inBook,
  }) async {
    final book = TextBook(title: 'ספר בדיקה');
    final bloc = _TestTextBookBloc(
      _loadedState(
        book,
        searchText: searchText,
        markLine: markLine,
        searchOrigin: searchOrigin,
      ),
    );
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabsBloc = _TestTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await bloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      tab.dispose();
    });

    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: focusRepository),
          ChangeNotifierProvider<ShamorZachorDataProvider>.value(
            value: shamorZachorDataProvider,
          ),
          ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
            value: shamorZachorProgressProvider,
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<WindowFullscreenCubit>(
              create: (_) => WindowFullscreenCubit(
                initial: false,
                persist: (_) async {},
              ),
            ),
            BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<TourCubit>.value(value: tourCubit),
          ],
          child: MaterialApp(
            home: TourTargetsScope(
              enabled: true,
              child: TextBookViewerBloc(
                tab: tab,
                isInCombinedView: false,
                openBookCallback: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return bloc;
  }

  testWidgets('Esc מנקה את הדגשת החיפוש כשהחלונית סגורה', (tester) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    final bloc = await pumpScreen(tester, searchText: 'בראשית');
    bloc.recordedEvents.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(
      bloc.recordedEvents.whereType<UpdateSearchText>().map((e) => e.text),
      contains(''),
    );
  });

  testWidgets('Esc בלי חיפוש פעיל אינו שולח ניקוי', (tester) async {
    final bloc = await pumpScreen(tester, searchText: '');
    bloc.recordedEvents.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(bloc.recordedEvents.whereType<UpdateSearchText>(), isEmpty);
  });

  testWidgets(
    'חיפוש טקסט מסומן מתחיל מברירות המחדל השמורות (issue #3690)',
    (tester) async {
      SearchDefaults.saveExactDefaults(const {
        'קידומות דקדוקיות': true,
      }, scope: SearchDefaultsScope.inBook);
      SearchDefaults.saveDistanceDefault(
        3,
        mode: SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      addTearDown(() {
        SearchDefaults.saveExactDefaults(
          const {},
          scope: SearchDefaultsScope.inBook,
        );
        SearchDefaults.saveDistanceDefault(
          0,
          mode: SearchMode.exact,
          scope: SearchDefaultsScope.inBook,
        );
      });
      final bloc = await pumpScreen(
        tester,
        searchText: 'תוצאה כללית',
        searchOrigin: InBookSearchOrigin.globalResult,
      );
      bloc.recordedEvents.clear();

      tester
          .widget<CombinedView>(find.byType(CombinedView))
          .openLeftPaneTab(1, searchText: 'תדע זרעך');
      await tester.pump();

      final event = bloc.recordedEvents.whereType<UpdateSearchText>().first;
      expect(event.text, 'תדע זרעך');
      expect(event.searchDistance, 3);
      expect(event.searchOrigin, InBookSearchOrigin.inBook);
      expect(event.searchOptions, {
        'תדע_0': {'קידומות דקדוקיות': true},
        'זרעך_1': {'קידומות דקדוקיות': true},
      });
    },
  );

  testWidgets('בחירת מילה והוספת מילה משמרות תבנית ברירות מחדל ובכל סדר', (
    tester,
  ) async {
    SearchDefaults.saveExactDefaults(const {
      'קידומות דקדוקיות': true,
    }, scope: SearchDefaultsScope.inBook);
    SearchDefaults.saveDistanceDefault(
      3,
      mode: SearchMode.exact,
      scope: SearchDefaultsScope.inBook,
    );
    SearchDefaults.saveAnyOrderDefault(true, scope: SearchDefaultsScope.inBook);
    addTearDown(() {
      SearchDefaults.saveExactDefaults(
        const {},
        scope: SearchDefaultsScope.inBook,
      );
      SearchDefaults.saveDistanceDefault(
        0,
        mode: SearchMode.exact,
        scope: SearchDefaultsScope.inBook,
      );
      SearchDefaults.saveAnyOrderDefault(
        false,
        scope: SearchDefaultsScope.inBook,
      );
    });
    final bloc = await pumpScreen(
      tester,
      searchText: 'חיפוש גלובלי',
      searchOrigin: InBookSearchOrigin.globalResult,
    );
    bloc.recordedEvents.clear();
    tester
        .widget<CombinedView>(find.byType(CombinedView))
        .openLeftPaneTab(1, searchText: 'תדע');
    await tester.pump();
    final selected = bloc.recordedEvents.whereType<UpdateSearchText>().first;
    bloc.showSearch(selected);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final field = find
        .descendant(
          of: find.byType(TextBookSearchView),
          matching: find.byType(TextField),
        )
        .first;
    expect(field, findsOneWidget);
    await tester.enterText(field, 'תדע זרעך');
    await tester.pump(const Duration(milliseconds: 800));
    final edited = bloc.recordedEvents.whereType<UpdateSearchText>().last;
    expect(edited.searchOptions, {
      'תדע_0': {'קידומות דקדוקיות': true},
      'זרעך_1': {'קידומות דקדוקיות': true},
    });
    expect(edited.matchPolicy?.anyOrder, isTrue);
  });

  testWidgets('Esc מנקה את הדגשת ה-?mark מקישור (issue #2067)', (tester) async {
    final bloc = await pumpScreen(tester, searchText: '', markLine: 0);
    bloc.recordedEvents.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(
      bloc.recordedEvents.whereType<ApplyMarkHighlight>().single,
      const ApplyMarkHighlight(),
    );
    // ניקוי ההדגשה ב-Esc מלמד שהמשתמש כבר יודע — טיפ ה-Esc נפתר (#4919).
    expect(tourCubit.state.resolvedTips, contains(LiveTipId.linkHighlightHint));
  });

  testWidgets(
    'הדגשה מקישור מציגה טיפ "הידעת?" על Esc (issue #4919)',
    (tester) async {
      final bloc = await pumpScreen(tester, searchText: '');
      expect(tourCubit.state.activeLiveTipId, isNull);

      bloc.emitStateForTest(
        (bloc.state as TextBookLoaded).copyWith(
          highlightText: 'בראשית',
          permanentHighlightLine: 0,
        ),
      );
      await tester.pump();

      expect(tourCubit.state.activeLiveTipId, LiveTipId.linkHighlightHint);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

TextBookLoaded _loadedState(
  TextBook book, {
  required String searchText,
  int? markLine,
  InBookSearchOrigin searchOrigin = InBookSearchOrigin.inBook,
}) {
  return TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: const ['בראשית ברא', 'שורה ב', 'שורה ג'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const <Link>[],
    visibleLinks: const <Link>[],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    removePunctuation: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: searchText,
    searchOrigin: searchOrigin,
    permanentHighlightLine: markLine,
    currentTitle: 'סימן א',
    searchMode: SearchMode.exact,
  );
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) => recordedEvents.add(event));
  }

  final List<TextBookEvent> recordedEvents = [];

  void emitStateForTest(TextBookState state) => emit(state);

  void showSearch(UpdateSearchText event) {
    emit(
      (state as TextBookLoaded).copyWith(
        showLeftPane: true,
        searchText: event.text,
        searchOptions: event.searchOptions,
        alternativeWords: event.alternativeWords,
        spacingValues: event.spacingValues,
        searchMode: event.searchMode,
        searchDistance: event.searchDistance,
        matchPolicy: event.matchPolicy,
        searchOrigin: event.searchOrigin,
        searchTemplate: event.searchTemplate,
      ),
    );
  }

  @override
  final TextBookRepository repository = TextBookRepository(
    fileSystem: FileSystemData.instance,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeShamorZachorDataProvider extends ShamorZachorDataProvider {
  @override
  bool get hasData => false;

  @override
  Future<void> ensureLoaded() async {}
}

class _FakeShamorZachorProgressProvider extends ShamorZachorProgressProvider {
  @override
  Future<void> ensureLoaded() async {}
}

import 'package:otzaria/widgets/navigation/book_layout_action.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/widgets/navigation/reader_nav_center.dart';
import 'package:provider/provider.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';

import '../../test_helpers/stub_navigation_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// רגרסיה ל-issue #891: "Right overflowed by" בשורת הכפתורים במסך צר.
/// סורק רוחבי חלון ומוודא שאף רוחב לא זורק שגיאת RenderFlex overflow.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FocusRepository focusRepository;
  late _FakeShamorZachorDataProvider shamorZachorDataProvider;
  late _FakeShamorZachorProgressProvider shamorZachorProgressProvider;
  late _TestBookmarkBloc bookmarkBloc;
  late PersonalNotesBloc personalNotesBloc;
  late TourCubit tourCubit;

  setUp(() async {
    await Settings.init(cacheProvider: _MemoryCacheProvider());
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

  Future<void> sweepWidths(
    WidgetTester tester, {
    bool showPageShapeView = false,
    bool showFixedPageView = false,
    bool hasDafPages = true,
  }) async {
    final book = TextBook(title: 'ספר בדיקה');
    final bloc = _ToolbarTextBookBloc(
      _loadedState(
        book,
        showPageShapeView: showPageShapeView,
        showFixedPageView: showFixedPageView,
      ),
    );
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabsBloc = _TestTabsBloc(
      TabsState(tabs: [tab], currentTabIndex: 0),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final navigationBloc = StubNavigationBloc();
    DafReaderCommands? commands;

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      commands?.dispose();
      await bloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      await navigationBloc.close();
      tab.dispose();
    });

    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // רוחב החלון המינימלי בדסקטופ הוא 420 (WindowPersistence.minSize).
    final overflowWidths = <double>[];
    final widths = showFixedPageView
        ? <double>[420, 800, 1400]
        : <double>[for (double width = 420; width <= 1400; width += 10) width];
    for (final width in widths) {
      tester.view.physicalSize = Size(width, 900);
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        navigationBloc: navigationBloc,
      );
      if (!hasDafPages && commands == null) {
        // כמו באפליקציה: הקורא נרשם אחרי שהסרגל כבר נבנה.
        commands = DafReaderCommands()
          ..register(tab)
          ..attachNavigation(
            first: () {},
            previous: () {},
            next: () {},
            last: () {},
            hasDafPages: false,
          );
        await tester.pump();
        await tester.pump();
      }
      if (showFixedPageView) {
        final major = hasDafPages ? 'הדף' : 'העמוד';
        final center = tester.widget<ReaderNavCenter>(
          find.byType(ReaderNavCenter),
        );
        expect(center.prevMajorTooltip, '$major הקודם');
        expect(center.nextMajorTooltip, '$major הבא');
        final actions = tester.widget<ResponsiveActionBar>(
          find.byKey(const ValueKey('responsive_actions')),
        );
        expect(actions.menuHeaderActions!.map((a) => a.tooltip), [
          '$major הקודם',
          'העמוד הקודם',
          'העמוד הבא',
          '$major הבא',
        ]);
        final book = actions.alwaysInMenu!.singleWhere(
          (a) => a.tooltip == 'ניווט בספר',
        );
        // אין מבנה פרקים (alt-TOC) לספר הבדיקה, ולכן אין כפתורי פרק.
        expect(book.submenuItems!.map((a) => a.tooltip), [
          'תחילת הספר',
          'סוף הספר',
        ]);
        expect(
          book.submenuItems!.map((a) => a.icon),
          isNot(contains(actions.menuHeaderActions!.first.icon)),
        );
        expect(
          actions.actions
              .singleWhere((a) => a.actionId == ToolbarActionId.bookLayout)
              .widget,
          isA<BookLayoutMenuButton>(),
        );
        // המפרשים נפתחים מידית הצד, כמו ב"מפרשים בצד".
        expect(
          actions.actions.map((a) => a.icon),
          isNot(contains(FluentIcons.panel_right_24_regular)),
        );
      }
      final exception = tester.takeException();
      if (exception != null) {
        overflowWidths.add(width);
        debugPrint('overflow at width=$width: $exception');
      }
    }

    expect(
      overflowWidths,
      isEmpty,
      reason: 'רוחבים עם overflow בסרגל: $overflowWidths',
    );
  }

  testWidgets(
    'fixed page host toolbar renders at narrow and wide widths',
    (tester) async => sweepWidths(tester, showFixedPageView: true),
  );

  testWidgets(
    'בספר בלי עמודי דף החיצים החיצוניים נקראים "העמוד" (#8632)',
    (tester) async =>
        sweepWidths(tester, showFixedPageView: true, hasDafPages: false),
  );

  testWidgets('פתיחת הקורא אינה טוענת את עץ שמור וזכור', (tester) async {
    await sweepWidths(tester, showFixedPageView: true);
    // הכפתור צריך רק את מזהי הספרים; העץ (פרקי כל ספרי הבסיס) נטען בשימוש.
    expect(shamorZachorDataProvider.treeLoads, 0);
  });

  final variant = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.android,
  });

  testWidgets(
    'סריקת רוחבים — אין overflow בסרגל העליון באף רוחב חלון',
    (tester) async => sweepWidths(tester),
    variant: variant,
  );

  testWidgets(
    'סריקת רוחבים בצורת הדף — כפתור ההגדרות המוביל לא גורם overflow',
    (tester) async => sweepWidths(tester, showPageShapeView: true),
    variant: variant,
  );
}

Future<void> _pumpTextBookScreen(
  WidgetTester tester, {
  required TextBookTab tab,
  required TextBookBloc textBookBloc,
  required TabsBloc tabsBloc,
  required SettingsBloc settingsBloc,
  required FocusRepository focusRepository,
  required ShamorZachorDataProvider shamorZachorDataProvider,
  required ShamorZachorProgressProvider shamorZachorProgressProvider,
  required BookmarkBloc bookmarkBloc,
  required PersonalNotesBloc personalNotesBloc,
  required TourCubit tourCubit,
  required NavigationBloc navigationBloc,
}) async {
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
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<TourCubit>.value(value: tourCubit),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
        ],
        child: MaterialApp(
          home: TextBookViewerBloc(
            tab: tab,
            isInCombinedView: false,
            openBookCallback: (_) {},
          ),
        ),
      ),
    ),
  );

  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

TextBookLoaded _loadedState(
  TextBook book, {
  bool showPageShapeView = false,
  bool showFixedPageView = false,
}) {
  return TextBookLoaded(
    book: book,
    showPageShapeView: showPageShapeView,
    showFixedPageView: showFixedPageView,
    showLeftPane: false,
    content: const ['שורה א', 'שורה ב', 'שורה ג'],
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
    searchText: '',
    currentTitle: 'סימן א',
    searchMode: SearchMode.exact,
  );
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

  @override
  bool addBookmark({
    required String ref,
    required Book book,
    required int index,
    List<String>? commentatorsToShow,
    BookmarkTargetKind targetKind = BookmarkTargetKind.book,
    String? label,
    String? workspaceId,
    ReadingAnchor? readingAnchor,
  }) {
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeShamorZachorDataProvider extends ShamorZachorDataProvider {
  _FakeShamorZachorDataProvider();

  int treeLoads = 0;

  @override
  bool get hasData => false;

  @override
  Future<void> ensureLoaded() async => treeLoads++;
}

class _FakeShamorZachorProgressProvider extends ShamorZachorProgressProvider {
  _FakeShamorZachorProgressProvider();

  @override
  Future<void> ensureLoaded() async {}
}

class _MemoryCacheProvider extends CacheProvider {
  final Map<String, Object?> _values = {};

  @override
  Future<void> init() async {}

  @override
  bool containsKey(String key) => _values.containsKey(key);

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      (_values[key] as bool?) ?? defaultValue;

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      (_values[key] as double?) ?? defaultValue;

  @override
  int? getInt(String key, {int? defaultValue}) =>
      (_values[key] as int?) ?? defaultValue;

  @override
  String? getString(String key, {String? defaultValue}) =>
      (_values[key] as String?) ?? defaultValue;

  @override
  Set<Object?> getKeys() => _values.keys.toSet();

  @override
  T? getValue<T>(String key, {T? defaultValue}) =>
      (_values[key] as T?) ?? defaultValue;

  @override
  Future<void> remove(String key) async => _values.remove(key);

  @override
  Future<void> removeAll() async => _values.clear();

  @override
  Future<void> setBool(String key, bool? value) async => _values[key] = value;

  @override
  Future<void> setDouble(String key, double? value) async =>
      _values[key] = value;

  @override
  Future<void> setInt(String key, int? value) async => _values[key] = value;

  @override
  Future<void> setObject<T>(String key, T? value) async => _values[key] = value;

  @override
  Future<void> setString(String key, String? value) async =>
      _values[key] = value;
}

// The fixed-page strategy wires commentary access even before any selection.
class _ToolbarTextBookBloc extends StubTextBookBloc {
  _ToolbarTextBookBloc(super.initialState);

  final TextBookRepository _repository = _ToolbarRepository();

  @override
  TextBookRepository get repository => _repository;
}

class _ToolbarRepository implements TextBookRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

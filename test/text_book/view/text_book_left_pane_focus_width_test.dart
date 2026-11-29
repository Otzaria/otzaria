import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';

/// ספר שנפתח מתוצאת חיפוש נפתח על לשונית החיפוש של חלונית הניווט, וכשהחלונית
/// פתוחה (סרגל נעוץ / טאב משוחזר) השדה שבתוכה קיבל פוקוס — והמקלדת כיסתה חצי
/// מסך למי שרק רצה לקרוא את התוצאה. הקריטריון הוא רוחב המסך ולא הפלטפורמה:
/// במסך צר השדה יושב בתוך החלונית, ובמסך רחב הוא מורם לסרגל שמעליה.
///
/// בטסט `Platform.isAndroid` הוא false (המריץ אינו אנדרואיד), כלומר מסך צר כאן
/// הוא המצב של אייפון.
void main() {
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

  /// מעלה את מסך הספר כפי שהוא נפתח מתוצאת חיפוש: `searchText` על הטאב קובע
  /// את הלשונית ההתחלתית (חיפוש), והחלונית פתוחה.
  Future<void> pumpScreen(
    WidgetTester tester, {
    required Size size,
    String searchText = 'חיים ארוכים',
    bool withBookmarks = false,
  }) async {
    final book = TextBook(title: 'ספר בדיקה');
    if (withBookmarks) bookmarkBloc.showForBook(book);
    final bloc = _TestTextBookBloc(_loadedState(book));
    final tab = TextBookTab(
      book: book,
      index: 0,
      searchText: searchText,
      blocOverride: bloc,
    );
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

    tester.view.physicalSize = size;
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
            BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<TourCubit>.value(value: tourCubit),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            localizationsDelegates: const [
              mui.DefaultMaterialLocalizations.delegate,
            ],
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
    // בקשת הפוקוס נדחית ל-postFrameCallback — נדרש pump נוסף.
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  bool anyTextFieldFocused(WidgetTester tester) => tester
      .widgetList<EditableText>(find.byType(EditableText))
      .any((field) => field.focusNode.hasFocus);

  testWidgets('אייפון (412): פתיחה מחיפוש אינה ממקדת שדה ואינה פותחת מקלדת', (
    tester,
  ) async {
    await pumpScreen(tester, size: const Size(412, 900));

    expect(
      find.byType(EditableText),
      findsWidgets,
      reason: 'במסך צר השדה מצויר בתוך החלונית',
    );
    expect(
      anyTextFieldFocused(tester),
      isFalse,
      reason: 'מיקוד השדה שבתוך החלונית פותח מקלדת בלי שהמשתמש ביקש לחפש',
    );
  });

  testWidgets('מסך רחב: שדה החיפוש שבחלונית כן מקבל פוקוס', (tester) async {
    await pumpScreen(tester, size: const Size(1600, 900));

    expect(
      anyTextFieldFocused(tester),
      isTrue,
      reason: 'במסך רחב החלונית אינה מסתירה את הספר, ומיקוד הרגע נצרך',
    );
  });

  // #5115: בלשונית 'ניווט' השדה הקבוע מקבל פוקוס בפתיחת החלונית, בפתיחה עם
  // הספר ובפתיחה חוזרת של המשתמש.
  testWidgets('מסך רחב: שדה הכותרת מקבל פוקוס בכל פתיחה של החלונית', (
    tester,
  ) async {
    await pumpScreen(tester, size: const Size(1600, 900), searchText: '');
    expect(anyTextFieldFocused(tester), isTrue);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(anyTextFieldFocused(tester), isFalse);

    final bloc = tester
        .element(find.byType(TextBookViewerBloc))
        .read<TextBookBloc>();
    bloc.add(const ToggleLeftPane(false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    bloc.add(const ToggleLeftPane(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(find.byType(OtzariaSearchField), findsWidgets);
    expect(anyTextFieldFocused(tester), isTrue);
  });

  testWidgets('אייפון (412): הקשה על לשונית החיפוש כן ממקדת את השדה', (
    tester,
  ) async {
    await pumpScreen(tester, size: const Size(412, 900), searchText: '');
    expect(anyTextFieldFocused(tester), isFalse);

    await tester.tap(find.text('חיפוש'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(
      anyTextFieldFocused(tester),
      isTrue,
      reason: 'מעבר יזום ללשונית החיפוש הוא בקשה מפורשת לחפש',
    );
  });

  testWidgets('אייפון (412): Ctrl+F כן ממקד את שדה החיפוש', (tester) async {
    await pumpScreen(tester, size: const Size(412, 900), searchText: '');
    expect(anyTextFieldFocused(tester), isFalse);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(
      anyTextFieldFocused(tester),
      isTrue,
      reason: 'קיצור החיפוש הוא בקשה מפורשת לחפש',
    );
  });
  TabController leftPaneController(WidgetTester tester) {
    final dynamic viewer = tester.state(find.byType(TextBookViewerBloc));
    return viewer.tabController as TabController;
  }

  FocusNode bookmarksFocus(WidgetTester tester) => tester
      .widget<BookmarkView>(
        find.byType(BookmarkView, skipOffstage: false),
      )
      .searchFocusNode!;

  for (final width in [360.0, 1600.0]) {
    testWidgets('סימניות הספר: מיקוד במעבר ראשון ברוחב $width', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        size: Size(width, 900),
        searchText: '',
        withBookmarks: true,
      );
      final controller = leftPaneController(tester);
      expect(controller.index, 0);
      controller.animateTo(controller.length - 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      final view = find.byType(BookmarkView);
      expect(view, findsOneWidget);
      final field = find.descendant(
        of: view,
        matching: find.byType(EditableText),
      );
      expect(field, findsOneWidget);
      expect(bookmarksFocus(tester).hasFocus, width >= 600);
      if (width < 600) {
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.tap(field);
        await tester.pump();
        expect(bookmarksFocus(tester).hasFocus, isTrue);
      }
      tester.widget<BookmarkView>(view).onOpened!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final state = tester
          .element(find.byType(TextBookViewerBloc))
          .read<TextBookBloc>()
          .state as TextBookLoaded;
      expect(state.showLeftPane, width >= 600);
    });
  }

  testWidgets('סגירת החלונית לפני בניית הסימניות אינה ממקדת אותן', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      size: const Size(1600, 900),
      searchText: '',
      withBookmarks: true,
    );
    final controller = leftPaneController(tester);
    controller.animateTo(controller.length - 1);
    final bloc = tester
        .element(find.byType(TextBookViewerBloc))
        .read<TextBookBloc>();
    bloc.add(const ToggleLeftPane(false));
    await tester.idle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect((bloc.state as TextBookLoaded).showLeftPane, isFalse);
    final views = tester.widgetList<BookmarkView>(
      find.byType(BookmarkView, skipOffstage: false),
    );
    expect(views.every((view) => !view.searchFocusNode!.hasFocus), isTrue);
  });

  testWidgets('מעבר מהיר מסימניות לחיפוש מבטל את בקשת המיקוד הישנה', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      size: const Size(1600, 900),
      searchText: '',
      withBookmarks: true,
    );
    final controller = leftPaneController(tester);
    controller.index = controller.length - 1;
    controller.index = controller.length - 2;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(controller.index, controller.length - 2);
    final views = tester.widgetList<BookmarkView>(
      find.byType(BookmarkView, skipOffstage: false),
    );
    expect(views.every((view) => !view.searchFocusNode!.hasFocus), isTrue);
    final dynamic viewer = tester.state(find.byType(TextBookViewerBloc));
    expect((viewer.textSearchFocusNode as FocusNode).hasFocus, isTrue);
  });

  testWidgets('מסלול חדש גובר על בקשת מיקוד ממתינה לסימניות', (
    tester,
  ) async {
    final overlayFocus = FocusNode();
    addTearDown(overlayFocus.dispose);
    await pumpScreen(
      tester,
      size: const Size(1600, 900),
      searchText: '',
      withBookmarks: true,
    );
    final controller = leftPaneController(tester);
    controller.animateTo(controller.length - 1);
    final route = MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: TextField(focusNode: overlayFocus, autofocus: true),
      ),
    );
    Navigator.of(tester.element(find.byType(TextBookViewerBloc))).push(route);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(overlayFocus.hasFocus, isTrue);
    final views = tester.widgetList<BookmarkView>(
      find.byType(BookmarkView, skipOffstage: false),
    );
    expect(views.every((view) => !view.searchFocusNode!.hasFocus), isTrue);
  });

  testWidgets('לשונית סימניות ריקה נפתחת ללא שדה או בקשת מיקוד', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      size: const Size(1600, 900),
      searchText: '',
    );
    final controller = leftPaneController(tester);
    controller.animateTo(controller.length - 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(find.byType(BookmarkView), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BookmarkView),
        matching: find.byType(EditableText),
      ),
      findsNothing,
    );
    expect(bookmarksFocus(tester).hasFocus, isFalse);
  });

}

TextBookLoaded _loadedState(TextBook book) {
  return TextBookLoaded(
    book: book,
    showLeftPane: true,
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

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {
      final current = state;
      if (event is ToggleLeftPane && current is TextBookLoaded) {
        emit(current.copyWith(showLeftPane: event.show));
      }
    });
  }

  @override
  final TextBookRepository repository = _FakeTextBookRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTextBookRepository extends TextBookRepository {
  _FakeTextBookRepository() : super(fileSystem: FileSystemData.instance);

  @override
  Future<String> getBookContent(TextBook book) async => 'שורה א\nשורה ב';
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

  void showForBook(Book book) {
    emit(
      BookmarkState(
        bookmarks: [Bookmark(ref: 'מיקום אישי', book: book, index: 1)],
      ),
    );
  }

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

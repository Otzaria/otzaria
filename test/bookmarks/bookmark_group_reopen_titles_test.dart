import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';

import '../helpers/memory_settings_cache.dart';

// issue #8472, QA: פתיחה חוזרת של סימניה מרוכזת, עם כותרות כמו באפליקציה.
// סימניית PDF נשמרת כ"<ספר> <כותרת> — עמוד N" (pdf_book_screen), והטאב
// הפתוח מציג את כותרת העמוד מתוכן העניינים (PdfPageReferenceLookup).

class _StubBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _StubBookmarkBloc(BookmarkGroup group)
    : super(BookmarkState(bookmarks: const [], groups: [group]));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// אוסף את בקשות הפתיחה של המסך, כדי להריץ אותן על TabsBloc אמיתי.
class _CapturingTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _CapturingTabsBloc() : super(const TabsState(tabs: [], currentTabIndex: 0));

  final List<TabsEvent> captured = [];

  @override
  void add(TabsEvent event) => captured.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubNavigationBloc extends Cubit<NavigationState>
    implements NavigationBloc {
  _StubNavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading));

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}

final _textA = TextBook(title: 'בראשית', filePath: '/fake/בראשית.txt');
final _textB = TextBook(title: 'שמות', filePath: '/fake/שמות.txt');
final _pdf = PdfBook(title: 'ברכות', path: '/fake/ברכות.pdf');
final _pdfOtherFile = PdfBook(title: 'ברכות', path: '/fake/ברכות-2.pdf');

/// לוחץ על הקבוצה במסך הסימניות ומחזיר את בקשות הפתיחה שנשלחו.
Future<List<TabsEvent>> _tapGroup(
  WidgetTester tester,
  BookmarkGroup group,
) async {
  final bookmarkBloc = _StubBookmarkBloc(group);
  final tabsBloc = _CapturingTabsBloc();
  final navBloc = _StubNavigationBloc();
  addTearDown(() async {
    await bookmarkBloc.close();
    await tabsBloc.close();
    await navBloc.close();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<NavigationBloc>.value(value: navBloc),
        ],
        child: const Scaffold(body: BookmarkView()),
      ),
    ),
  );
  await tester.pump();
  await tester.tap(find.text(group.name));
  await tester.pump();
  return List.of(tabsBloc.captured);
}

/// מריץ את הבקשות על TabsBloc אמיתי, כמו באפליקציה.
Future<void> _run(TabsBloc bloc, List<TabsEvent> events) async {
  for (final event in events) {
    bloc.add(event);
  }
  await pumpEventQueue(times: 200);
}

/// מיקום כל טאב: עמוד ב-PDF, שורה בספר טקסט.
List<String> _places(TabsState state) => [
  for (final tab in state.tabs)
    switch (tab) {
      PdfBookTab(:final book, :final pageNumber) => '${book.path}#$pageNumber',
      TextBookTab(:final book, :final index) => '${book.filePath}@$index',
      _ => tab.title,
    },
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  late TabsBloc bloc;
  setUp(() {
    bloc = TabsBloc(
      repository: _MemoryTabsRepository(),
      disposeDelay: Duration.zero,
    );
  });
  tearDown(() async {
    await bloc.close();
    await Future<void>.delayed(Duration.zero);
  });

  // כמו ש-PdfBookScreen מציב אחרי טעינת תוכן העניינים.
  void showOutlineTitles() {
    for (final tab in bloc.state.tabs) {
      if (tab is PdfBookTab) {
        tab.currentTitle.value = tab.pageNumber == 5 ? 'דף ה.' : 'דף מ.';
      }
    }
  }

  final pdfGroup = BookmarkGroup(
    name: 'דפים',
    items: [
      Bookmark(ref: 'ברכות דף ה. — עמוד 5', book: _pdf, index: 5),
      Bookmark(ref: 'ברכות דף מ. — עמוד 40', book: _pdf, index: 40),
    ],
  );

  testWidgets('פתיחה שנייה של קבוצת PDF עם תוכן עניינים אינה מוסיפה טאבים', (
    tester,
  ) async {
    final first = await _tapGroup(tester, pdfGroup);
    await tester.runAsync(() => _run(bloc, first));
    final afterFirst = _places(bloc.state);
    showOutlineTitles();
    final second = await _tapGroup(tester, pdfGroup);
    await tester.runAsync(() => _run(bloc, second));

    expect(_places(bloc.state), afterFirst);
  });

  testWidgets(
    'פתיחה שנייה של קבוצה עם שני מקומות בספר טקסט אינה מוסיפה טאבים',
    (
      tester,
    ) async {
      final textGroup = BookmarkGroup(
        name: 'פרקים',
        items: [
          Bookmark(ref: 'בראשית, פרק א', book: _textA, index: 3),
          Bookmark(ref: 'בראשית, פרק ג', book: _textA, index: 90),
        ],
      );
      final first = await _tapGroup(tester, textGroup);
      await tester.runAsync(() => _run(bloc, first));
      final afterFirst = _places(bloc.state);
      // כמו שהקורא מציב את הכותרת שבראש התצוגה.
      for (final tab in bloc.state.tabs.whereType<TextBookTab>()) {
        tab.currentTitle.value = tab.index == 3 ? 'פרק א' : 'פרק ג';
      }
      final second = await _tapGroup(tester, textGroup);
      await tester.runAsync(() => _run(bloc, second));

      expect(afterFirst, ['/fake/בראשית.txt@3', '/fake/בראשית.txt@90']);
      expect(_places(bloc.state), afterFirst);
      expect(bloc.state.currentTabIndex, 0);
    },
  );
}

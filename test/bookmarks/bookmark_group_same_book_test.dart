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

// issue #8472: סימניה מרוכזת עם שני מקומות באותו ספר פתחה רק אחד מהם.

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

  final mixedGroup = BookmarkGroup(
    name: 'לימוד',
    items: [
      Bookmark(ref: 'בראשית א', book: _textA, index: 3),
      Bookmark(ref: 'שמות ב', book: _textB, index: 17),
      Bookmark(ref: 'ברכות ה.', book: _pdf, index: 5),
      Bookmark(ref: 'ברכות מ.', book: _pdf, index: 40),
    ],
  );

  testWidgets('שני דפים באותו PDF נפתחים בשני טאבים, כל אחד במקומו', (
    tester,
  ) async {
    final events = await _tapGroup(tester, mixedGroup);
    await tester.runAsync(() => _run(bloc, events));

    expect(_places(bloc.state), [
      '/fake/בראשית.txt@3',
      '/fake/שמות.txt@17',
      '/fake/ברכות.pdf#5',
      '/fake/ברכות.pdf#40',
    ]);
    // המיקוד חוזר לספר הראשון בקבוצה.
    expect(bloc.state.currentTabIndex, 0);
  });

  testWidgets('שני מקומות באותו ספר טקסט נפתחים בשני טאבים', (tester) async {
    final group = BookmarkGroup(
      name: 'שני מקומות',
      items: [
        Bookmark(ref: 'בראשית א', book: _textA, index: 3),
        Bookmark(ref: 'בראשית ג', book: _textA, index: 90),
      ],
    );
    final events = await _tapGroup(tester, group);
    await tester.runAsync(() => _run(bloc, events));

    expect(_places(bloc.state), ['/fake/בראשית.txt@3', '/fake/בראשית.txt@90']);
    expect(bloc.state.currentTabIndex, 0);
  });

  testWidgets('המיקוד האחרון נוחת על המקום של הפריט הראשון, '
      'גם כשהוא השני מבין שני מקומות באותו ספר', (tester) async {
    final group = BookmarkGroup(
      name: 'ראשון כפול',
      items: [
        Bookmark(ref: 'ברכות מ.', book: _pdf, index: 40),
        Bookmark(ref: 'שמות ב', book: _textB, index: 17),
        Bookmark(ref: 'ברכות ה.', book: _pdf, index: 5),
      ],
    );
    final events = await _tapGroup(tester, group);
    await tester.runAsync(() => _run(bloc, events));

    expect(_places(bloc.state), [
      '/fake/ברכות.pdf#40',
      '/fake/שמות.txt@17',
      '/fake/ברכות.pdf#5',
    ]);
    expect(bloc.state.currentTabIndex, 0);
  });

  testWidgets('שני קבצים של אותה מסכת נפתחים בשני טאבים', (tester) async {
    final group = BookmarkGroup(
      name: 'שני קבצים',
      items: [
        Bookmark(ref: 'ברכות ה.', book: _pdf, index: 5),
        Bookmark(ref: 'ברכות מ.', book: _pdfOtherFile, index: 40),
      ],
    );
    final events = await _tapGroup(tester, group);
    await tester.runAsync(() => _run(bloc, events));

    expect(_places(bloc.state), [
      '/fake/ברכות.pdf#5',
      '/fake/ברכות-2.pdf#40',
    ]);
  });

  testWidgets('ספר שהיה פתוח לפני פתיחת הקבוצה מנוצל ומוזז פעם אחת', (
    tester,
  ) async {
    await tester.runAsync(() async {
      bloc.add(AddTab(PdfBookTab(book: _pdf, pageNumber: 100)));
      await pumpEventQueue(times: 50);
    });
    final events = await _tapGroup(tester, mixedGroup);
    await tester.runAsync(() => _run(bloc, events));

    expect(_places(bloc.state), [
      '/fake/ברכות.pdf#5',
      '/fake/בראשית.txt@3',
      '/fake/שמות.txt@17',
      '/fake/ברכות.pdf#40',
    ]);
    expect(bloc.state.currentTabIndex, 1);
  });

  testWidgets('פתיחה שנייה של אותה קבוצה אינה מוסיפה טאבים', (tester) async {
    final first = await _tapGroup(tester, mixedGroup);
    await tester.runAsync(() => _run(bloc, first));
    final second = await _tapGroup(tester, mixedGroup);
    await tester.runAsync(() => _run(bloc, second));

    expect(_places(bloc.state), [
      '/fake/בראשית.txt@3',
      '/fake/שמות.txt@17',
      '/fake/ברכות.pdf#5',
      '/fake/ברכות.pdf#40',
    ]);
    expect(bloc.state.currentTabIndex, 0);
  });
}

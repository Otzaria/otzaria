import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/bookmarks/utils/bookmark_location.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/book_bookmark_guard.dart';

class _History extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _StubBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _StubBookmarkBloc(List<Bookmark> bookmarks)
    : super(BookmarkState(bookmarks: bookmarks));

  final List<Book> addedBookBookmarks = [];

  @override
  bool addBookBookmark({required Book book, String? workspaceId}) {
    addedBookBookmarks.add(book);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryBookmarkRepository implements BookmarkRepository {
  List<Bookmark> saved = [];

  @override
  Future<List<Bookmark>> loadBookmarks() async => List.of(saved);

  @override
  Future<List<Bookmark>> mutateBookmarks(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async => saved = List.of(apply(List.of(saved)));

  @override
  Future<List<BookmarkGroup>> loadGroups() async => const [];

  @override
  Stream<void> get remoteChanges => const Stream<void>.empty();

  @override
  Stream<void> get groupsRemoteChanges => const Stream<void>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => registerFallbackValue(ClearHistory()));

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  final textBook = TextBook(
    title: 'משנה ברורה',
    categoryId: 3,
    fileType: 'txt',
  );
  final pdfBook = PdfBook(title: 'ספר סרוק', path: '/books/scan.pdf');

  Bookmark bookBookmark(Book book) => Bookmark(
    ref: book.title,
    book: book,
    index: book is PdfBook ? 1 : 0,
    followsLastPosition: true,
  );

  group('המודל', () {
    test('רשומה ישנה נטענת כסימניה רגילה ו-JSON שלה לא משתנה', () {
      final old = Bookmark(ref: 'משנה ברורה, א', book: textBook, index: 12);
      final json = old.toJson();
      expect(json.containsKey('followsLastPosition'), isFalse);
      expect(Bookmark.fromJson(json).followsLastPosition, isFalse);
    });

    test('סימניית ספר נשמרת ונטענת חזרה', () {
      final loaded = Bookmark.fromJson(bookBookmark(textBook).toJson());
      expect(loaded.followsLastPosition, isTrue);
      expect(loaded.copyWith(label: 'לימוד יומי').followsLastPosition, isTrue);
    });

    test('סימניית ספר אינה כפילות של סימניה בתחילת הספר', () {
      final atStart = Bookmark(ref: textBook.title, book: textBook, index: 0);
      expect(
        bookBookmark(textBook).bookmarkIdentity,
        isNot(atStart.bookmarkIdentity),
      );
    });

    test('ברשימה מוצג "במיקום האחרון" במקום המיקום', () {
      expect(bookmarkLocationSubtitle(bookBookmark(textBook)), 'במיקום האחרון');
      expect(bookmarkLocationSubtitle(bookBookmark(pdfBook)), 'במיקום האחרון');
    });
  });

  test('addBookBookmark שומר סימניית ספר אחת לצד סימניה בתחילת הספר', () async {
    final repository = _MemoryBookmarkRepository()
      ..saved = [Bookmark(ref: textBook.title, book: textBook, index: 0)];
    final bloc = BookmarkBloc(repository);
    addTearDown(bloc.close);
    await Future<void>.delayed(Duration.zero);

    expect(bloc.addBookBookmark(book: textBook), isTrue);
    expect(bloc.addBookBookmark(book: textBook), isFalse);
    await Future<void>.delayed(Duration.zero);

    expect(repository.saved, hasLength(2));
    final saved = repository.saved.last;
    expect(saved.followsLastPosition, isTrue);
    expect(saved.book, textBook);
    expect(saved.ref, textBook.title);
  });

  Future<_CapturingTabsBloc> pumpView(
    WidgetTester tester, {
    required List<Bookmark> bookmarks,
    required HistoryState history,
    Book? bookFilter,
    _StubBookmarkBloc? bookmarkBloc,
  }) async {
    final bloc = bookmarkBloc ?? _StubBookmarkBloc(bookmarks);
    final tabs = _CapturingTabsBloc();
    final navigation = _StubNavigationBloc();
    final historyBloc = _History();
    when(() => historyBloc.state).thenReturn(history);
    addTearDown(() async {
      await bloc.close();
      await tabs.close();
      await navigation.close();
      await historyBloc.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<BookmarkBloc>.value(value: bloc),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<NavigationBloc>.value(value: navigation),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
          ],
          child: Scaffold(body: BookmarkView(bookFilter: bookFilter)),
        ),
      ),
    );
    await tester.pump();
    return tabs;
  }

  Future<OpenOrFocusTab> tapBookmark(
    WidgetTester tester,
    _CapturingTabsBloc tabs,
    Book book,
  ) async {
    await tester.tap(
      find.ancestor(of: find.text(book.title), matching: find.byType(InkWell)),
    );
    await tester.pump();
    return tabs.captured.whereType<OpenOrFocusTab>().single;
  }

  testWidgets('סימניית ספר טקסט נפתחת במקום הקריאה האחרון', (tester) async {
    final tabs = await pumpView(
      tester,
      bookmarks: [bookBookmark(textBook)],
      history: HistoryLoaded([
        Bookmark(ref: 'משנה ברורה, רנ', book: textBook, index: 4180),
      ]),
    );
    final request = await tapBookmark(tester, tabs, textBook);
    expect((request.tab as TextBookTab).index, 4180);
    // ספר שכבר פתוח רק מקבל מיקוד ונשאר במקום שבו הקורא עומד.
    expect(request.matchBookOnly, isTrue);
  });

  testWidgets('סימניית ספר PDF נפתחת בעמוד האחרון', (tester) async {
    final tabs = await pumpView(
      tester,
      bookmarks: [bookBookmark(pdfBook)],
      history: HistoryLoaded([
        Bookmark(ref: 'ספר סרוק', book: pdfBook, index: 37),
      ]),
    );
    final request = await tapBookmark(tester, tabs, pdfBook);
    expect((request.tab as PdfBookTab).pageNumber, 37);
  });

  testWidgets('בלי היסטוריה סימניית הספר נפתחת בתחילתו', (tester) async {
    final tabs = await pumpView(
      tester,
      bookmarks: [bookBookmark(textBook)],
      history: HistoryLoaded(const []),
    );
    final request = await tapBookmark(tester, tabs, textBook);
    expect((request.tab as TextBookTab).index, 0);
  });

  testWidgets('"סימניות בספר זה" מוסיף סימניית ספר גם כשאין סימניות', (
    tester,
  ) async {
    final bloc = _StubBookmarkBloc(const []);
    await pumpView(
      tester,
      bookmarks: const [],
      history: HistoryLoaded(const []),
      bookFilter: textBook,
      bookmarkBloc: bloc,
    );
    await tester.tap(find.text('הוסף סימניה לספר (פתיחה במקום האחרון)'));
    await tester.pump();
    expect(bloc.addedBookBookmarks, [textBook]);
    await tester.pump(const Duration(seconds: 5));
  });

  // החלטת מתחזקים ב-PR #8022: סימניית הספר נוספת רק מ"סימניות בספר זה",
  // לא ממסך הסימניות הכללי (וגם לא מתפריט הקליק הימני — ראו
  // book_bookmark_menu_guard_test.dart).
  for (final count in [0, 1]) {
    testWidgets('מסך הסימניות הכללי לא מציע סימניית ספר ($count סימניות)', (
      tester,
    ) async {
      await pumpView(
        tester,
        bookmarks: [
          if (count == 1)
            Bookmark(ref: 'משנה ברורה, רנ', book: textBook, index: 4180),
        ],
        history: HistoryLoaded(const []),
      );
      expect(find.text(kBookBookmarkLabel), findsNothing);
      expect(find.byTooltip(kBookBookmarkLabel), findsNothing);
    });
  }

  testWidgets('"סימניות בספר זה" עם סימניות מציע סימניית ספר בכפתור', (
    tester,
  ) async {
    await pumpView(
      tester,
      bookmarks: [Bookmark(ref: 'משנה ברורה, רנ', book: textBook, index: 4180)],
      history: HistoryLoaded(const []),
      bookFilter: textBook,
    );
    expect(find.byTooltip(kBookBookmarkLabel), findsOneWidget);
  });
}

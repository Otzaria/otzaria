// issue #4453: לשונית "סימניות בספר זה" בחלונית הניווט — גם בספרי PDF, כמו
// בספרי טקסט (#6316).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_search_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/inline_bookmark_writes.dart';
import '../helpers/memory_settings_cache.dart';
import '../test_helpers/empty_tabs_repository.dart';

const _bookmarksTooltip = 'סימניות בספר זה';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-bookmarks-');
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
  });

  tearDown(() {
    Pdfrx.pdfiumModulePath = originalModulePath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester, [int rounds = 10]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<
    ({PdfBookTab tab, BookmarkBloc bookmarks, PdfBook book, TabsBloc tabs})
  >
  open(
    WidgetTester tester, {
    List<Bookmark> Function(PdfBook book)? bookmarks,
    PdfBook Function(String path)? createBook,
    String searchText = '',
    bool bookView = false,
    WorkspaceBloc? workspaces,
  }) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final file = File('${directory.path}/book.pdf');
    final book =
        createBook?.call(file.path) ??
        PdfBook(title: 'ספר בדיקה', path: file.path);
    final other = PdfBook(
      title: 'ספר אחר',
      path: '${directory.path}/other.pdf',
    );
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final pdf = pw.Document();
      for (var page = 1; page <= 3; page++) {
        pdf.addPage(pw.Page(build: (_) => pw.Text('page $page')));
      }
      await file.writeAsBytes(await pdf.save());
    });
    final tab = PdfBookTab(
      book: book,
      pageNumber: 1,
      searchText: searchText,
      openLeftPane: true,
    );
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    final tabsBloc = TabsBloc(repository: EmptyTabsRepository());
    tabsBloc.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = _SettingsBloc(bookView: bookView);
    final tour = TourCubit();
    final navigation = _NavigationBloc();
    final history = _HistoryBloc();
    final bookmarkBloc = BookmarkBloc(
      _BookmarkRepository([
        ...?bookmarks?.call(book),
        Bookmark(ref: 'ספר אחר עמוד 2', book: other, index: 2, label: 'זר'),
      ]),
    );
    await tester.runAsync(
      () => bookmarkBloc.stream.first.timeout(
        const Duration(seconds: 1),
        onTimeout: () => bookmarkBloc.state,
      ),
    );
    addTearDown(tabsBloc.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    addTearDown(navigation.close);
    addTearDown(history.close);
    addTearDown(bookmarkBloc.close);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<TourCubit>.value(value: tour),
            BlocProvider<NavigationBloc>.value(value: navigation),
            BlocProvider<HistoryBloc>.value(value: history),
            BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
            if (workspaces != null)
              BlocProvider<WorkspaceBloc>.value(value: workspaces),
          ],
          child: PdfBookScreen(tab: tab),
        ),
      ),
    );
    addTearDown(() async {
      final document = tab.pdfViewerController.isReady
          ? tab.pdfViewerController.document
          : null;
      await tester.pumpWidget(const SizedBox.shrink());
      if (document != null) await tester.runAsync(document.dispose);
    });
    await settle(tester, 30);
    return (tab: tab, bookmarks: bookmarkBloc, book: book, tabs: tabsBloc);
  }

  List<Bookmark> twoBookmarks(PdfBook book) => [
    Bookmark(ref: 'ספר בדיקה עמוד 1', book: book, index: 1, label: 'פתיחה'),
    Bookmark(ref: 'ספר בדיקה עמוד 3', book: book, index: 3, label: 'פרק חדש'),
  ];

  Finder bookmarksIcon() => find.descendant(
    of: find.byType(NavPanelTabHeader),
    matching: find.byTooltip(_bookmarksTooltip),
  );

  NavPanelTabHeader header(WidgetTester tester) =>
      tester.widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader));

  String? selectedLabel(WidgetTester tester) {
    final h = header(tester);
    final index = h.controller.index;
    if (h.leadingTab == null) return h.tabs[index].label;
    return index == 0 ? h.leadingTab!.label : h.tabs[index - 1].label;
  }

  testWidgets('Ctrl+B מוסיף סימניה ו-Ctrl+N בוחר מקום להערה, לפי ההגדרות', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    final fixture = await open(tester);
    Future<bool> pressCtrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      final handled = await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester, 3);
      return handled;
    }

    List<int> bookmarkedPages() => [
      for (final bookmark in fixture.bookmarks.state.bookmarks)
        if (bookmark.book.title == fixture.book.title) bookmark.index,
    ];

    await fixture.tab.pdfViewerController.goToPage(
      pageNumber: 2,
      duration: Duration.zero,
    );
    Focus.of(tester.element(find.byType(PdfViewer))).requestFocus();
    await settle(tester, 5);

    expect(await pressCtrl(LogicalKeyboardKey.keyB), isTrue);
    expect(bookmarkedPages(), [2]);

    expect(await pressCtrl(LogicalKeyboardKey.keyN), isTrue);
    expect(find.text(NotesMessages.choosePdfNotePoint), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 3);
    expect(find.text(NotesMessages.choosePdfNotePoint), findsNothing);

    await Settings.setValue(ShortcutValidator.addBookmarkKey, '');
    await Settings.setValue(ShortcutValidator.addNoteKey, 'ctrl+shift+n');
    expect(await pressCtrl(LogicalKeyboardKey.keyB), isFalse);
    expect(await pressCtrl(LogicalKeyboardKey.keyN), isFalse);
    expect(bookmarkedPages(), [2]);
    expect(find.text(NotesMessages.choosePdfNotePoint), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('קיצורי הסימניה וההערה פועלים גם כשהסמן בשדה של חלונית הניווט', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    final fixture = await open(tester);
    Future<void> pressCtrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester, 3);
    }

    await pressCtrl(LogicalKeyboardKey.keyF);
    await settle(tester);
    expect(ShortcutHelper.isEditingText, isTrue);

    await pressCtrl(LogicalKeyboardKey.keyB);
    expect(
      fixture.bookmarks.state.bookmarks.where(
        (bookmark) => bookmark.book.title == fixture.book.title,
      ),
      hasLength(1),
    );

    await pressCtrl(LogicalKeyboardKey.keyN);
    expect(find.text(NotesMessages.choosePdfNotePoint), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 3);
    expect(find.text(NotesMessages.choosePdfNotePoint), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('ספר PDF עם סימניות: לשונית הסימניות מציגה רק את סימניות הספר', (
    tester,
  ) async {
    final fixture = await open(tester, bookmarks: twoBookmarks);
    expect(bookmarksIcon(), findsOneWidget);
    expect(header(tester).controller.length, header(tester).tabs.length + 1);
    expect(selectedLabel(tester), 'ניווט');

    await tester.tap(bookmarksIcon());
    await settle(tester);
    expect(selectedLabel(tester), _bookmarksTooltip);
    expect(find.byType(BookmarkView), findsOneWidget);
    expect(find.text('פתיחה'), findsOneWidget);
    expect(find.text('פרק חדש'), findsOneWidget);
    expect(find.text('זר'), findsNothing);

    await tester.tap(find.text('פרק חדש'));
    await settle(tester, 20);
    expect(fixture.tab.pageNumber, 3);
    expect(
      fixture.tab.showLeftPane.value,
      isTrue,
      reason: 'חלונית שדוחקת את הדף נשארת פתוחה',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ספר PDF בלי סימניות: אין לשונית סימניות', (tester) async {
    await open(tester);
    expect(bookmarksIcon(), findsNothing);
    expect(header(tester).leadingTab, isNull);
    expect(header(tester).controller.length, 3);
    expect(selectedLabel(tester), 'ניווט');
  });

  testWidgets('מזהה טקסט משותף לא מערבב סימניות של מהדורות PDF', (
    tester,
  ) async {
    final fixture = await open(
      tester,
      createBook: (path) => PdfBook(id: 42, title: 'ספר בדיקה', path: path),
      bookmarks: (book) => [
        ...twoBookmarks(PdfBook(title: book.title, path: book.path)),
        Bookmark(
          ref: 'ספר בדיקה עמוד 2',
          book: PdfBook(id: 42, title: book.title, path: '${book.path}.other'),
          index: 2,
          label: 'מהדורה אחרת',
        ),
        Bookmark(
          ref: 'ספר בדיקה שורה 2',
          book: TextBook(id: 42, title: book.title),
          index: 2,
          label: 'מהדורת טקסט',
        ),
      ],
    );
    await tester.tap(bookmarksIcon());
    await settle(tester);
    expect(find.text('פרק חדש'), findsOneWidget);
    expect(find.text('מהדורה אחרת'), findsNothing);
    expect(find.text('מהדורת טקסט'), findsNothing);

    expect(fixture.bookmarks.clearBookmarksForBook(fixture.book), isTrue);
    await settle(tester);
    expect(bookmarksIcon(), findsNothing);
    expect(
      fixture.bookmarks.state.bookmarks.map((item) => item.label),
      unorderedEquals(['מהדורה אחרת', 'מהדורת טקסט', 'זר']),
    );
  });

  testWidgets('סימנייה בספר אישי שהועבר מנווטת בכרטיסייה הנוכחית', (
    tester,
  ) async {
    final fixture = await open(
      tester,
      createBook: (path) => PdfBook(
        id: 42,
        title: 'ספר בדיקה',
        path: path,
        source: BookSource.user,
      ),
      bookmarks: (book) => twoBookmarks(
        PdfBook(
          id: book.id,
          title: book.title,
          path: '${book.path}.old',
          source: book.source,
        ),
      ),
    );
    await tester.tap(bookmarksIcon());
    await settle(tester);
    for (final (label, page) in [('פרק חדש', 3), ('פתיחה', 1)]) {
      await tester.tap(find.text(label));
      await settle(tester, 20);
      expect(fixture.tabs.state.tabs, [same(fixture.tab)]);
      expect(fixture.tab.pdfViewerController.pageNumber, page);
      expect(fixture.tab.pageNumber, page);
    }
  });

  testWidgets('סימנייה בתצוגת ספר עוברת לכפולה בגבולות המסמך', (
    tester,
  ) async {
    final fixture = await open(
      tester,
      bookView: true,
      bookmarks: (book) => [
        Bookmark(ref: 'לפני השער', book: book, index: 0),
        Bookmark(ref: 'אחרי סוף הספר', book: book, index: 4),
      ],
    );
    final viewer = fixture.tab.pdfViewerController;
    await tester.tap(bookmarksIcon());
    await settle(tester);

    await tester.tap(find.text('אחרי סוף הספר'));
    await settle(tester, 20);
    expect(viewer.visibleRect.overlaps(viewer.layout.pageLayouts[2]), isTrue);
    expect(viewer.visibleRect.overlaps(viewer.layout.pageLayouts[0]), isFalse);

    await tester.tap(find.text('לפני השער'));
    await settle(tester, 20);
    expect(viewer.pageNumber, 1);
    expect(fixture.tab.pageNumber, viewer.pageNumber);
    expect(tester.takeException(), isNull);
  });

  testWidgets('סימנייה חדשה מציגה את הלשונית, ומחיקת האחרונה חוזרת לניווט', (
    tester,
  ) async {
    final fixture = await open(tester);
    fixture.bookmarks.addBookmark(
      ref: 'ספר בדיקה עמוד 2',
      book: fixture.book,
      index: 2,
      label: 'סימנייה חדשה',
    );
    await settle(tester);
    expect(bookmarksIcon(), findsOneWidget);
    expect(selectedLabel(tester), 'ניווט');

    await tester.tap(bookmarksIcon());
    await settle(tester);
    expect(find.text('סימנייה חדשה'), findsOneWidget);
    fixture.bookmarks.removeBookmark(
      fixture.bookmarks.state.bookmarks.indexWhere(
        (b) => b.label == 'סימנייה חדשה',
      ),
    );
    await settle(tester);
    expect(bookmarksIcon(), findsNothing);
    expect(find.byType(BookmarkView), findsNothing);
    expect(selectedLabel(tester), 'ניווט');
    expect(fixture.tab.showLeftPane.value, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('פתיחה מתוצאת חיפוש נשארת בלשונית החיפוש גם כשיש סימניות', (
    tester,
  ) async {
    final fixture = await open(
      tester,
      bookmarks: twoBookmarks,
      searchText: 'page',
    );
    expect(selectedLabel(tester), 'חיפוש');
    expect(find.byType(PdfBookSearchView), findsOneWidget);

    fixture.bookmarks.removeBookmark(0);
    await settle(tester);
    expect(bookmarksIcon(), findsOneWidget);
    fixture.bookmarks.removeBookmark(0);
    await settle(tester);
    expect(bookmarksIcon(), findsNothing);
    expect(selectedLabel(tester), 'חיפוש');
    expect(find.byType(PdfBookSearchView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('לשונית "דפים" נשארת נבחרת כשהסימניות מופיעות ונעלמות', (
    tester,
  ) async {
    final fixture = await open(tester);
    header(tester).controller.animateTo(2);
    await settle(tester);
    expect(selectedLabel(tester), 'דפים');

    fixture.bookmarks.addBookmark(
      ref: 'ספר בדיקה עמוד 2',
      book: fixture.book,
      index: 2,
      label: 'חדשה',
    );
    await settle(tester);
    expect(bookmarksIcon(), findsOneWidget);
    expect(selectedLabel(tester), 'דפים');

    fixture.bookmarks.removeBookmark(
      fixture.bookmarks.state.bookmarks.indexWhere((b) => b.label == 'חדשה'),
    );
    await settle(tester);
    expect(bookmarksIcon(), findsNothing);
    expect(selectedLabel(tester), 'דפים');
    expect(tester.takeException(), isNull);
  });

  testWidgets('מעבר שולחן עבודה: הלשונית מוצגת רק לסימניות של השולחן הפעיל', (
    tester,
  ) async {
    final workspaces = _StubWorkspaceBloc(
      WorkspaceState(
        workspaces: [
          Workspace(id: 'a', name: 'גמרא', tabs: []),
          Workspace(id: 'b', name: 'הלכה', tabs: []),
        ],
        activeWorkspaceId: 'a',
      ),
    );
    addTearDown(workspaces.close);
    await open(
      tester,
      workspaces: workspaces,
      bookmarks: (book) => [
        Bookmark(
          ref: 'ספר בדיקה עמוד 3',
          book: book,
          index: 3,
          label: 'של הלכה',
          workspaceId: 'b',
        ),
      ],
    );
    expect(bookmarksIcon(), findsNothing);
    expect(selectedLabel(tester), 'ניווט');

    workspaces.update(workspaces.state.copyWith(activeWorkspaceId: 'b'));
    await settle(tester);
    expect(bookmarksIcon(), findsOneWidget);
    expect(selectedLabel(tester), 'ניווט');
    await tester.tap(bookmarksIcon());
    await settle(tester);
    expect(find.text('של הלכה'), findsOneWidget);

    workspaces.update(workspaces.state.copyWith(activeWorkspaceId: 'a'));
    await settle(tester);
    expect(bookmarksIcon(), findsNothing);
    expect(selectedLabel(tester), 'ניווט');
    expect(tester.takeException(), isNull);
  });

  // PR #8022 אחרי #8076: סימניית ספר (פתיחה במקום האחרון) שנלחצת בלשונית
  // הסימניות של PDF שכבר פתוח לא קופצת לעמוד 1 של הסימניה אלא נשארת במקום.
  testWidgets('סימניית ספר בלשונית הסימניות של PDF פתוח נשארת בעמוד הנוכחי', (
    tester,
  ) async {
    final fixture = await open(
      tester,
      bookmarks: (book) => [
        Bookmark(
          ref: book.title,
          book: book,
          index: 1,
          label: 'כל הספר',
          followsLastPosition: true,
        ),
        Bookmark(ref: 'ספר בדיקה עמוד 3', book: book, index: 3, label: 'סוף'),
      ],
    );
    final viewer = fixture.tab.pdfViewerController;
    await tester.tap(bookmarksIcon());
    await settle(tester);
    await tester.tap(find.text('סוף'));
    await settle(tester, 20);
    expect(viewer.pageNumber, 3);

    await tester.tap(bookmarksIcon());
    await settle(tester);
    await tester.tap(find.text('כל הספר'));
    await settle(tester, 20);
    expect(fixture.tabs.state.tabs, [same(fixture.tab)]);
    expect(fixture.tabs.state.currentTabIndex, 0);
    expect(viewer.pageNumber, 3);
    expect(fixture.tab.pageNumber, 3);
    expect(tester.takeException(), isNull);
  });

  // אותו PDF פתוח בשתי כרטיסיות: סימניית הספר בלשונית הסימניות של הכרטיסייה
  // הפעילה לא מעבירה לכרטיסייה האחרת של הספר.
  testWidgets('סימניית ספר ב-PDF שפתוח בשתי כרטיסיות נשארת בכרטיסייה הפעילה', (
    tester,
  ) async {
    final fixture = await open(
      tester,
      bookmarks: (book) => [
        Bookmark(
          ref: book.title,
          book: book,
          index: 1,
          label: 'כל הספר',
          followsLastPosition: true,
        ),
        Bookmark(ref: 'ספר בדיקה עמוד 3', book: book, index: 3, label: 'סוף'),
      ],
    );
    final first = PdfBookTab(book: fixture.book, pageNumber: 2);
    fixture.tabs.emit(
      TabsState(tabs: [first, fixture.tab], currentTabIndex: 1),
    );
    await settle(tester);
    final viewer = fixture.tab.pdfViewerController;
    await tester.tap(bookmarksIcon());
    await settle(tester);
    await tester.tap(find.text('סוף'));
    await settle(tester, 20);
    expect(fixture.tabs.state.currentTabIndex, 1);
    expect(viewer.pageNumber, 3);

    await tester.tap(bookmarksIcon());
    await settle(tester);
    await tester.tap(find.text('כל הספר'));
    await settle(tester, 20);
    expect(fixture.tabs.state.tabs, [same(first), same(fixture.tab)]);
    expect(fixture.tabs.state.currentTabIndex, 1);
    expect(viewer.pageNumber, 3);
    expect(tester.takeException(), isNull);
  });
}

class _HistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _HistoryBloc() : super(HistoryLoaded(const []));
  @override
  void add(HistoryEvent event) {}
  @override
  String? get currentWorkspaceId => null;
  @override
  String? get currentWorkspaceName => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubWorkspaceBloc extends Cubit<WorkspaceState>
    implements WorkspaceBloc {
  _StubWorkspaceBloc(super.state);

  void update(WorkspaceState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc({required bool bookView})
    : super(SettingsState.initial().copyWith(pdfBookViewByDefault: bookView)) {
    on<SettingsEvent>((event, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NavigationBloc extends Cubit<NavigationState> implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading));
  @override
  void add(NavigationEvent event) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BookmarkRepository
    with InlineBookmarkWrites
    implements BookmarkRepository {
  _BookmarkRepository(List<Bookmark> initial)
    : _saved = initial.map((b) => b.toJson()).toList();
  List<Map<String, dynamic>> _saved;
  @override
  Future<List<Bookmark>> loadBookmarks() async =>
      _saved.map(Bookmark.fromJson).toList();
  @override
  Future<List<Bookmark>> mutateBookmarks(
    List<Bookmark> Function(List<Bookmark>) apply,
  ) async {
    final result = apply(await loadBookmarks());
    _saved = result.map((b) => b.toJson()).toList();
    return loadBookmarks();
  }

  @override
  Future<List<BookmarkGroup>> loadGroups() async => const [];
  @override
  Stream<void> get remoteChanges => const Stream.empty();
  @override
  Stream<void> get groupsRemoteChanges => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

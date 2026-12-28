import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

import '../helpers/memory_settings_cache.dart';

class _StubBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _StubBookmarkBloc(super.state);

  final removedIndexes = <int>[];
  final removedBookmarks = <Bookmark>[];
  final editedBookmarks = <Bookmark>[];
  final assigned = <String>[];
  BookmarkGroup? savedGroup;

  void replaceBookmarks(List<Bookmark> bookmarks) =>
      emit(state.copyWith(bookmarks: bookmarks));

  @override
  bool removeBookmark(int index) {
    removedIndexes.add(index);
    removedBookmarks.add(state.bookmarks[index]);
    return true;
  }

  @override
  void updateBookmarkLabel(int index, String? label) {
    editedBookmarks.add(state.bookmarks[index]);
  }

  @override
  BookmarkGroup? findSimilarGroup(
    Set<String> identities, {
    WorkspaceScope scope = WorkspaceScope.all,
  }) => null;

  @override
  void addGroup(BookmarkGroup group) => savedGroup = group;

  @override
  Future<int?> assignSharedBookmarks(String workspaceId) async {
    assigned.add(workspaceId);
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubWorkspaceBloc extends Cubit<WorkspaceState>
    implements WorkspaceBloc {
  _StubWorkspaceBloc(super.state);

  void removeActiveWorkspace() {
    final remaining = state.workspaces
        .where((workspace) => workspace.id != state.activeWorkspaceId)
        .toList();
    emit(
      state.copyWith(
        workspaces: remaining,
        activeWorkspaceId: remaining.first.id,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _StubTabsBloc(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Bookmark _bm(String label, int index, {String? workspaceId}) => Bookmark(
  ref: label,
  label: label,
  book: TextBook(title: 'ספר $index', filePath: '/fake/$index.txt'),
  index: index,
  workspaceId: workspaceId,
);

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  final bookmarks = [
    _bm('משותפת', 0),
    _bm('שלי', 1, workspaceId: 'a'),
    _bm('של אחר', 2, workspaceId: 'b'),
    _bm('יתומה', 3, workspaceId: 'gone'),
  ];

  Future<_StubBookmarkBloc> pump(
    WidgetTester tester, {
    String? activeWorkspaceId,
    List<BookmarkGroup> groups = const [],
    List<Bookmark>? items,
    TabsState? tabs,
  }) async {
    final bookmarkBloc = _StubBookmarkBloc(
      BookmarkState(bookmarks: items ?? bookmarks, groups: groups),
    );
    final workspaceBloc = _StubWorkspaceBloc(
      WorkspaceState(
        workspaces: [
          Workspace(id: 'a', name: 'א', tabs: []),
          Workspace(id: 'b', name: 'ב', tabs: []),
        ],
        isLoading: false,
        activeWorkspaceId: activeWorkspaceId,
      ),
    );
    addTearDown(bookmarkBloc.close);
    addTearDown(workspaceBloc.close);
    final tabsBloc = tabs == null ? null : _StubTabsBloc(tabs);
    if (tabsBloc != null) addTearDown(tabsBloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
            BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
            if (tabsBloc != null) BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: const Scaffold(body: BookmarkView()),
        ),
      ),
    );
    await tester.pump();
    return bookmarkBloc;
  }

  testWidgets('מוצגות שלי, משותפות ויתומות; של שולחן אחר מוסתרות', (
    tester,
  ) async {
    await pump(tester, activeWorkspaceId: 'a');

    expect(find.text('שלי'), findsOneWidget);
    expect(find.text('משותפת'), findsOneWidget);
    expect(find.text('יתומה'), findsOneWidget);
    expect(find.text('של אחר'), findsNothing);
  });

  testWidgets('בלי שולחן פעיל מוצג הכול', (tester) async {
    await pump(tester);

    expect(find.text('של אחר'), findsOneWidget);
    expect(find.text('שלי'), findsOneWidget);
  });

  testWidgets('קבוצות מסוננות לפי שולחן', (tester) async {
    await pump(
      tester,
      activeWorkspaceId: 'a',
      groups: [
        BookmarkGroup(name: 'קבוצה שלי', items: const [], workspaceId: 'a'),
        BookmarkGroup(name: 'קבוצה של אחר', items: const [], workspaceId: 'b'),
        BookmarkGroup(name: 'קבוצה משותפת', items: const []),
      ],
    );

    expect(find.text('קבוצה שלי'), findsOneWidget);
    expect(find.text('קבוצה משותפת'), findsOneWidget);
    expect(find.text('קבוצה של אחר'), findsNothing);
  });

  testWidgets('מחיקה מעבירה אינדקס ברשימה המלאה', (tester) async {
    final bloc = await pump(tester, activeWorkspaceId: 'a');

    // 'יתומה' היא הסימנייה הרביעית ברשימה המלאה; 'של אחר' (2) מוסתרת, ולכן
    // מקומה ברשימה המסוננת שונה מהאינדקס שהבלוק מצפה לו.
    final row = find.ancestor(
      of: find.text('יתומה'),
      matching: find.byType(Row),
    );
    final deleteIcon = find.descendant(
      of: row.first,
      matching: find.byIcon(FluentIcons.delete_24_regular),
    );
    await tester.tap(deleteIcon, warnIfMissed: false);
    await tester.pump();

    expect(bloc.removedIndexes, [3]);
    expect(bloc.removedBookmarks, [bookmarks[3]]);
  });

  testWidgets('עריכת תיאור אחרי רענון עדיין פונה לסימנייה שנבחרה', (
    tester,
  ) async {
    final bloc = await pump(tester, activeWorkspaceId: 'a');
    await tester.tap(
      find.descendant(
        of: find.ancestor(
          of: find.text('שלי'),
          matching: find.byType(CompactListRow),
        ),
        matching: find.byTooltip('ערוך תיאור'),
      ),
    );
    await tester.pumpAndSettle();

    bloc.replaceBookmarks(bookmarks.skip(1).toList());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('שמור'));
    await tester.pumpAndSettle();

    expect(bloc.editedBookmarks, [bookmarks[1]]);
  });

  testWidgets('מחיקה מתפריט אחרי רענון עדיין פונה לסימנייה שנבחרה', (
    tester,
  ) async {
    final bloc = await pump(tester, activeWorkspaceId: 'a');
    final region = find.ancestor(
      of: find.text('שלי'),
      matching: find.byType(AppContextMenuRegion),
    );
    final menu = tester.widget<AppContextMenuRegion>(region);
    final delete = menu.menuBuilder(tester.element(region), Offset.zero).last;

    bloc.replaceBookmarks(bookmarks.skip(1).toList());
    await tester.pumpAndSettle();
    delete.onTap!();

    expect(bloc.removedBookmarks, [bookmarks[1]]);
  });

  testWidgets('קבוצה נשמרת בשולחן שממנו צולמו הטאבים', (tester) async {
    final tab = PdfBookTab(
      book: PdfBook(title: 'מקורות', path: '/fake.pdf'),
      pageNumber: 1,
    );
    addTearDown(tab.dispose);
    final bloc = await pump(
      tester,
      activeWorkspaceId: 'a',
      tabs: TabsState(tabs: [tab], currentTabIndex: 0),
    );
    final workspace =
        tester.element(find.byType(BookmarkView)).read<WorkspaceBloc>()
            as _StubWorkspaceBloc;

    await tester.tap(find.text('סימנייה לכל הספרים הפתוחים'));
    await tester.pumpAndSettle();
    workspace.removeActiveWorkspace();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('שמור'));
    await tester.pumpAndSettle();

    expect(bloc.savedGroup?.workspaceId, 'a');
    expect(bloc.savedGroup?.items.single.book.title, 'מקורות');
  });

  testWidgets('כפתור השיוך מופיע רק עם משותפות ושולחן פעיל', (tester) async {
    final bloc = await pump(tester, activeWorkspaceId: 'a');
    final assignButton = find.byTooltip(
      'שייך את הסימניות המשותפות לשולחן עבודה זה',
    );
    expect(assignButton, findsOneWidget);

    await tester.tap(assignButton);
    await tester.pump();
    expect(bloc.assigned, ['a']);

    await pump(tester);
    expect(assignButton, findsNothing);

    await pump(
      tester,
      activeWorkspaceId: 'a',
      items: [_bm('שלי', 1, workspaceId: 'a')],
    );
    expect(assignButton, findsNothing);
  });
}

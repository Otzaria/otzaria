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
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

import '../helpers/memory_settings_cache.dart';

class _StubBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _StubBookmarkBloc(super.state);

  final removedIndexes = <int>[];
  final assigned = <String>[];

  @override
  bool removeBookmark(int index) {
    removedIndexes.add(index);
    return true;
  }

  @override
  int assignSharedBookmarks(String workspaceId, WorkspaceScope scope) {
    assigned.add(workspaceId);
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubWorkspaceBloc extends Cubit<WorkspaceState>
    implements WorkspaceBloc {
  _StubWorkspaceBloc(super.state);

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
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
            BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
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

    final deleteIcon = find.byIcon(FluentIcons.delete_24_regular);
    await tester.tap(deleteIcon.first, warnIfMissed: false);
    await tester.pump();

    // האינדקס מצביע לרשימה המלאה; 'של אחר' (2) מוסתר ולכן אינו נמחק.
    expect(bloc.removedIndexes, hasLength(1));
    expect(bloc.removedIndexes.single, isIn([0, 1, 3]));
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

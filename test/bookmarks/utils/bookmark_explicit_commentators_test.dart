import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/bookmarks/utils/section_bookmark.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';

import '../../helpers/inline_bookmark_writes.dart';
import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

class _Book extends TextBook {
  _Book({this.pendingToc, this.tocError}) : super(title: 'ספר בדיקה');

  final Future<List<TocEntry>>? pendingToc;
  final Object? tocError;

  @override
  Future<List<TocEntry>> get tableOfContents => tocError != null
      ? Future.error(tocError!)
      : pendingToc ?? Future.value(const []);
}

class _StubWorkspaceBloc extends Cubit<WorkspaceState>
    implements WorkspaceBloc {
  _StubWorkspaceBloc(super.state);

  void select(String id) => emit(state.copyWith(activeWorkspaceId: id));

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _MemoryBookmarkRepository
    with InlineBookmarkWrites
    implements BookmarkRepository {
  List<Bookmark> _bookmarks = [];

  @override
  Future<List<Bookmark>> loadBookmarks() async => List.of(_bookmarks);

  @override
  Future<List<Bookmark>> mutateBookmarks(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async => _bookmarks = List.of(apply(List.of(_bookmarks)));

  @override
  Future<List<BookmarkGroup>> loadGroups() async => const [];

  @override
  Stream<void> get remoteChanges => const Stream<void>.empty();

  @override
  Stream<void> get groupsRemoteChanges => const Stream<void>.empty();

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

TextBookLoaded _loaded(
  TextBook book, {
  List<TocEntry> toc = const [],
}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['שורה'],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const [],
  hasExplicitCommentators: true,
  commentatorGroups: const [],
  availableCommentators: const ['רש"י'],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: toc,
  removeNikud: false,
  removePunctuation: false,
  visibleIndices: const [0],
  continuousReadingMode: true,
  searchText: '',
);

/// שומר את [bookmark] כ-JSON ופותח ממנו טאב, כמו סימנייה או היסטוריה.
TextBookTab _reopen(Bookmark bookmark) {
  final tab = tabFromBookmark(Bookmark.fromJson(bookmark.toJson()));
  addTearDown(tab.dispose);
  return tab as TextBookTab;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  test('בחירה ריקה מפורשת בספר טעון נשמרת בסימנייה ונפתחת ריקה', () async {
    final book = _Book();
    final tab = TextBookTab(
      book: book,
      index: 0,
      blocOverride: StubTextBookBloc(_loaded(book)),
    );
    addTearDown(tab.dispose);

    final bookmark = (await bookmarkFromReadingTab(tab))!;

    expect(_reopen(bookmark).commentators, equals(const <String>[]));
  });

  test('בחירה ריקה מפורשת בטאב שלא נטען נשמרת בסימנייה', () async {
    final tab = TextBookTab(book: _Book(), index: 0, commentators: const []);
    addTearDown(tab.dispose);

    final bookmark = (await bookmarkFromReadingTab(
      tab,
      useStoredPositionFallback: true,
    ))!;

    expect(_reopen(bookmark).commentators, equals(const <String>[]));
  });

  testWidgets('סימנייה לקטע שומרת את השולחן המקורי ואת כיבוי המפרשים', (
    tester,
  ) async {
    final repository = _MemoryBookmarkRepository();
    final bloc = BookmarkBloc(repository);
    final workspace = _StubWorkspaceBloc(
      WorkspaceState(
        workspaces: [
          Workspace(id: 'a', name: 'א', tabs: []),
          Workspace(id: 'b', name: 'ב', tabs: []),
        ],
        activeWorkspaceId: 'a',
      ),
    );
    final toc = Completer<List<TocEntry>>();
    addTearDown(bloc.close);
    addTearDown(workspace.close);
    late BuildContext context;
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<BookmarkBloc>.value(value: bloc),
          BlocProvider<WorkspaceBloc>.value(value: workspace),
        ],
        child: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );

    final adding = addTextSectionBookmark(
      context,
      _loaded(_Book(pendingToc: toc.future)),
      0,
    );
    workspace.select('b');
    toc.complete(const []);
    await adding;
    await tester.pump();

    final saved = (await repository.loadBookmarks()).single;
    expect(saved.workspaceId, 'a');
    expect(_reopen(saved).commentators, equals(const <String>[]));
  });

  Future<String> sectionBookmarkRef(
    WidgetTester tester,
    TextBookLoaded state,
  ) async {
    final repository = _MemoryBookmarkRepository();
    final bloc = BookmarkBloc(repository);
    addTearDown(bloc.close);
    late BuildContext context;
    await tester.pumpWidget(
      BlocProvider<BookmarkBloc>.value(
        value: bloc,
        child: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    await addTextSectionBookmark(context, state, 0);
    await tester.pump();
    return (await repository.loadBookmarks()).single.ref;
  }

  List<TocEntry> toc() {
    final root = TocEntry(text: 'ספר בדיקה', index: 0);
    root.children.add(
      TocEntry(text: 'כו:', index: 0, level: 2, parent: root),
    );
    return [root];
  }

  testWidgets('סימנייה נוספת מתוכן העניינים שבזיכרון גם כשהמסד סגור', (
    tester,
  ) async {
    // מסד סגור (עדכון ספרייה) או חסר: תוכן העניינים שבזיכרון הקורא עדיין שם.
    final book = _Book(tocError: StateError('db closed'));
    final ref = await sectionBookmarkRef(tester, _loaded(book, toc: toc()));
    expect(ref, 'ספר בדיקה, כו:');
  });

  testWidgets('תוכן עניינים ריק בקורא (קריאה שנכשלה בפתיחה) נקרא שוב', (
    tester,
  ) async {
    final book = _Book(pendingToc: Future.value(toc()));
    final ref = await sectionBookmarkRef(tester, _loaded(book));
    expect(ref, 'ספר בדיקה, כו:');
  });

  test('סימנייה ישנה עם רשימה ריקה ממשיכה לקבל את ברירת המחדל', () {
    final legacy = Bookmark.fromJson({
      'ref': 'ספר בדיקה',
      'index': 0,
      'book': TextBook(title: 'ספר בדיקה').toJson(),
      'commentatorsToShow': <String>[],
    });

    expect(_reopen(legacy).commentators, isNull);
  });
}

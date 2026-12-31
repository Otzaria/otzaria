import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../unit/mocks/mock_settings_repository.mocks.dart';

class _LoadingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _LoadingTextBookBloc(super.initialState, TextBookLoaded loaded) {
    on<TextBookEvent>((event, emit) {
      if (event is LoadContent) emit(loaded);
    });
  }

  void replaceLoaded(TextBookLoaded loaded) => emit(loaded);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TextBookLoaded _loaded(TextBook book, List<TocEntry> toc, int index) =>
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: List.generate(20, (i) => 'שורה $i'),
      fontSize: 25,
      showSplitView: false,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      visibleLinks: const [],
      linksByLine: const {},
      tableOfContents: toc,
      removeNikud: false,
      visibleIndices: [index],
      searchText: '',
    );

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  testWidgets('המיקום שנשמר הוא הדף שאליו נווט בכרטיסיה ולא דף הפתיחה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final book = TextBook(title: 'כתובות');
    final toc = [
      TocEntry(text: 'דף ב', index: 0),
      TocEntry(text: 'דף כ', index: 10),
    ];
    final sourceTab = TextBookTab(book: book, index: 10);
    final tabBloc = _LoadingTextBookBloc(
      TextBookInitial.named(book, 10, false, const []),
      _loaded(book, toc, 10),
    );
    final tab = CommentatorsTab(
      sourceTab: sourceTab,
      startIndex: 10,
      blocOverride: tabBloc,
    );
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
      await tabBloc.close();
      sourceTab.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(tab.toJson()['initialIndex'], 10);

    await tester.tap(find.byTooltip('הפרק הקודם').first);
    await tester.pump();

    expect(tab.toJson()['initialIndex'], 0);
  });

  testWidgets('כותרת הכרטיסיה מציינת את המיקום הנוכחי ומתעדכנת בניווט '
      '(issue #5794)', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final book = TextBook(title: 'כתובות');
    final toc = [
      TocEntry(text: 'דף ב', index: 0),
      TocEntry(text: 'דף כ', index: 10),
    ];
    final sourceTab = TextBookTab(book: book, index: 10);
    final tabBloc = _LoadingTextBookBloc(
      TextBookInitial.named(book, 10, false, const []),
      _loaded(book, toc, 10),
    );
    final tab = CommentatorsTab(
      sourceTab: sourceTab,
      startIndex: 10,
      blocOverride: tabBloc,
    );
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
      await tabBloc.close();
      sourceTab.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('מפרשים על כתובות, דף כ'), findsOneWidget);

    await tester.tap(find.byTooltip('הפרק הקודם').first);
    await tester.pump();
    await tester.pump();

    expect(find.text('מפרשים על כתובות, דף ב'), findsOneWidget);

    tabBloc.replaceLoaded(_loaded(book, [TocEntry(text: 'דף ג', index: 0)], 0));
    await tester.pump();

    expect(find.text('מפרשים על כתובות, דף ג'), findsOneWidget);
  });

  testWidgets('Ctrl+B מוסיף סימניה למיקום המוצג בכרטיסיית המפרשים', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final book = TextBook(title: 'כתובות');
    final toc = [
      TocEntry(text: 'דף ב', index: 0),
      TocEntry(text: 'דף כ', index: 10),
    ];
    final sourceTab = TextBookTab(book: book, index: 10);
    final tabBloc = _LoadingTextBookBloc(
      TextBookInitial.named(book, 10, false, const []),
      _loaded(book, toc, 10),
    );
    final tab = CommentatorsTab(
      sourceTab: sourceTab,
      startIndex: 10,
      blocOverride: tabBloc,
    );
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    final bookmarks = _BookmarkBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
      await bookmarks.close();
      await tabBloc.close();
      sourceTab.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<BookmarkBloc>.value(value: bookmarks),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(bookmarks.addedIndexes, [10]);
    await tester.pump(const Duration(seconds: 4));
  });
}

class _BookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _BookmarkBloc() : super(BookmarkState.initial());

  final addedIndexes = <int>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #addBookmark) {
      addedIndexes.add(invocation.namedArguments[#index] as int);
      return true;
    }
    return super.noSuchMethod(invocation);
  }
}

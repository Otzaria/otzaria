import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';

/// חיפוש בספר שכל שורותיו כבר בקורא אינו קורא את הספר כולו שוב מהמסד
/// (btn-nav, Refs #1692).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FocusRepository focusRepository;
  late _TestBookmarkBloc bookmarkBloc;
  late PersonalNotesBloc personalNotesBloc;
  late TourCubit tourCubit;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    focusRepository = FocusRepository()..resetForTesting();
    bookmarkBloc = _TestBookmarkBloc();
    personalNotesBloc = PersonalNotesBloc();
    tourCubit = TourCubit();
  });

  tearDown(() async {
    await bookmarkBloc.close();
    await personalNotesBloc.close();
    await tourCubit.close();
    focusRepository.resetForTesting();
    await resetSectionSearchWorkerForTesting();
  });

  Future<_CountingRepository> searchInBook(
    WidgetTester tester, {
    List<bool>? loadedLineFlags,
    _CountingRepository? repository,
    TextBookBloc? openedBloc,
    String query = 'שורה',
  }) async {
    repository ??= _CountingRepository();
    final book = openedBloc?.state.book ?? TextBook(title: 'ספר בדיקה');
    final bloc =
        openedBloc ??
        TextBookBloc(
          repository: repository,
          initialState: TextBookInitial.named(book, 0, true, const []),
        );
    if (openedBloc == null) {
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      bloc.emit(
        TextBookLoaded(
          book: book,
          content: const ['שורה א', 'שורה ב'],
          loadedLineFlags: loadedLineFlags,
          fontSize: 18,
          showLeftPane: true,
          showSplitView: false,
          activeCommentators: const [],
          commentatorGroups: const [],
          availableCommentators: const [],
          links: const [],
          linksByLine: const {},
          tableOfContents: const [],
          removeNikud: false,
          visibleIndices: const [0],
          searchText: '',
        ),
      );
      // הקורא מחזיק את הספר כולו כפי שהוא נטען בפועל (גם הסך הכולל).
      if (loadedLineFlags == null) {
        bloc.add(
          ApplyFullBookContent(
            bookTitle: book.title,
            content: const ['שורה א', 'שורה ב'],
          ),
        );
      }
    }
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabsBloc = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await bloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      tab.dispose();
    });

    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: focusRepository),
          ChangeNotifierProvider<ShamorZachorDataProvider>.value(
            value: _FakeShamorZachorDataProvider(),
          ),
          ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
            value: _FakeShamorZachorProgressProvider(),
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
            home: TextBookViewerBloc(
              tab: tab,
              isInCombinedView: false,
              openBookCallback: (_) {},
            ),
          ),
        ),
      ),
    );
    await settle(tester);

    final modifier = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(modifier);
    await settle(tester);
    await tester.enterText(
      find.descendant(
        of: find.byType(TextBookSearchView),
        matching: find.byType(EditableText),
      ),
      query,
    );
    await settle(tester);
    return repository;
  }

  testWidgets('כל השורות בקורא: החיפוש לא קורא את הספר מהמסד', (
    tester,
  ) async {
    final repository = await searchInBook(tester);
    expect(repository.contentReads, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('שורה שלא נטענה: החיפוש קורא את הספר מהמסד כמו קודם', (
    tester,
  ) async {
    final repository = await searchInBook(
      tester,
      loadedLineFlags: const [true, false],
    );
    expect(repository.contentReads, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  // תצוגה מקדימה מהירה (כ-20 שורות מתחילת הספר) מסמנת את כל שורותיה
  // כטעונות, אבל אינה הספר כולו: החיפוש חייב לקרוא את הספר.
  testWidgets(
    'תצוגה מקדימה לפני טעינת הספר המלא: החיפוש קורא את הספר ומוצא את השורה האחרונה',
    (tester) async {
      final repository = _PreviewRepository();
      late final TextBookBloc bloc;
      await tester.runAsync(() async {
        bloc = TextBookBloc(
          repository: repository,
          quickPreviewLoader: (
            String title,
            int currentLine, {
            int? categoryId,
            String? fileType,
            BookSource preferSource = BookSource.official,
          }) async => _previewLines.join('\n'),
          initialState: TextBookInitial.named(
            TextBook(title: 'ספר בתצוגה מקדימה'),
            0,
            true,
            const [],
          ),
        );
      });
      await tester.runAsync(() async {
        bloc.add(
          const LoadContent(
            fontSize: 18,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        for (var i = 0; i < 1500 && bloc.state is! TextBookLoaded; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        // כמו בשתי הבדיקות הקודמות: חלונית הצד פתוחה.
        bloc.add(const ToggleLeftPane(true));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      final opened = bloc.state as TextBookLoaded;
      expect(opened.content, _previewLines);
      expect(opened.loadedLineFlags, everyElement(isTrue));
      expect(repository.contentReads, 1, reason: 'הטעינה ברקע עדיין רצה');

      await searchInBook(
        tester,
        repository: repository,
        openedBloc: bloc,
        query: 'אחרונה',
      );

      expect(repository.contentReads, 2);
      expect(
        find.descendant(
          of: find.byType(TextBookSearchView),
          matching: find.textContaining('אחרונה', findRichText: true),
        ),
        findsWidgets,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

final _previewLines = [for (var i = 0; i < 20; i++) 'שורה $i'];
final _wholeBook = [
  ..._previewLines,
  for (var i = 20; i < 60; i++) 'שורה $i',
  'שורה אחרונה',
];

/// ספר שאין לו טעינת טווחים: הקורא פותח בתצוגה מקדימה וטוען את הספר ברקע.
/// הטעינה ברקע (הקריאה הראשונה) לא מסתיימת במהלך הבדיקה.
class _PreviewRepository extends _CountingRepository {
  @override
  Future<String> getBookContent(TextBook book) {
    contentReads++;
    if (contentReads == 1) return Completer<String>().future;
    return Future.value(_wholeBook.join('\n'));
  }

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => null;

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  Future<List<String>> getAvailableCommentators(TextBook book) async =>
      const [];
}

class _CountingRepository extends TextBookRepository {
  _CountingRepository() : super(fileSystem: FileSystemData.instance);

  int contentReads = 0;

  @override
  Future<String> getBookContent(TextBook book) async {
    contentReads++;
    return 'שורה א\nשורה ב';
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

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

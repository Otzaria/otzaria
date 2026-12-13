import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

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
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/plugins/services/plugin_file_server.dart';
import 'package:otzaria/plugins/services/plugin_text_reader_registry.dart';
import 'package:otzaria/plugins/view/plugin_tab_page.dart';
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
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:provider/provider.dart';

import '../../plugins/services/plugin_text_reader_registry_test.dart'
    as fixture;
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';

/// מדמה מעבר מקלדת ל-WebView ב-Windows ובודק את בקשות המיקוד של Flutter.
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
    await PluginTextReaderRegistry.instance.select(fixture.plugin(), false);
    await bookmarkBloc.close();
    await personalNotesBloc.close();
    await tourCubit.close();
    focusRepository.resetForTesting();
  });

  testWidgets(
    'בקורא תוסף חיפוש וניווט זמינים ודיווח מיקום שומר על המיקוד (issue #6658)',
    (tester) async {
      final book = TextBook(title: 'ספר בדיקה');
      // ה-bloc נוצר לפני הטאב, ולכן המיקום של הטאב מועבר אליו דרך מתווך.
      final position = ValueNotifier<ReadingPosition?>(null);
      final bloc = TextBookBloc(
        repository: _FakeTextBookRepository(),
        readingPosition: position,
        initialState: TextBookInitial.named(book, 0, false, const []),
      );
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      void forward() => position.value = tab.lines.position.value;
      tab.lines.position.addListener(forward);
      final tabsBloc = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      await PluginTextReaderRegistry.instance.select(fixture.plugin(), true);
      // דף התוסף מפעיל את שרת הקבצים; הטיימר שלו שייך לשעון האמיתי.
      await tester.runAsync(() => PluginFileServer.instance.ensurePort());
      addTearDown(
        () => tester.runAsync(() => PluginFileServer.instance.close()),
      );

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tab.lines.position.removeListener(forward);
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
        position.dispose();
      });

      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<FocusRepository>.value(value: focusRepository),
            Provider<PluginSystemBloc>.value(value: _PluginSystemBloc()),
            // ה-host של ה-WebView רק שומר אותם; הדף עצמו אינו נבדק כאן.
            Provider<HistoryBloc>.value(value: _MockHistoryBloc()),
            Provider<NavigationBloc>.value(value: _MockNavigationBloc()),
            Provider<LibraryBloc>.value(value: _MockLibraryBloc()),
            Provider<CalendarCubit>.value(value: _MockCalendarCubit()),
            Provider<WorkspaceBloc>.value(value: _MockWorkspaceBloc()),
            Provider<CustomFoldersBloc>.value(value: _MockCustomFoldersBloc()),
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
      // הטעינה עוברת דרך IO אמיתי (הערות, הגדרות ספר), שאינו מתקדם בזמן המדומה.
      for (var i = 0; i < 100 && bloc.state is! TextBookLoaded; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await settle(tester);
      expect(bloc.state, isA<TextBookLoaded>());
      expect(PluginTextReaderRegistry.instance.usesPlugin(tab), isTrue);
      expect(find.byType(PluginTabPage), findsOneWidget);

      expect((bloc.state as TextBookLoaded).showLeftPane, isFalse);
      final modifier = ShortcutHelper.usesMacModifiers
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      await settle(tester);
      expect(
        (bloc.state as TextBookLoaded).showLeftPane,
        isTrue,
        reason: 'קיצור החיפוש זמין כשהמקלדת עדיין אצל Flutter',
      );
      bloc.add(const ToggleLeftPane(false));
      await settle(tester);

      await tester.tap(find.byTooltip('הדף/פרק הבא'));
      await settle(tester);
      expect(tab.index, 20);

      // המשתמש לחץ בתוך ה-WebView: המקלדת עברה לחלון הקלט הנייטיבי שלו,
      // ו-Flutter מקבל על ה-view שלו אירוע unfocused.
      tester.binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: ViewFocusState.unfocused,
          direction: ViewFocusDirection.undefined,
        ),
      );
      await settle(tester);
      expect(
        FocusManager.instance.primaryFocus,
        same(FocusManager.instance.rootScope),
      );
      tester.platformDispatcher.resetFocusedViewTestValues();

      // מה שהמטפל של reader.reportTextReaderLocation עושה בטאב.
      tab.lines.reportExternalLine(30);
      tab.currentTitle.value = 'פרק ג';
      await settle(tester);

      expect(
        (bloc.state as TextBookLoaded).visibleIndices,
        contains(30),
        reason: 'המיקום מתעדכן ברקע',
      );
      expect(tab.index, 30);
      expect((bloc.state as TextBookLoaded).currentTitle, 'פרק ג');
      expect(
        tester.platformDispatcher.testFocusEvents,
        isEmpty,
        reason: 'בקשת פוקוס ל-view גונבת את המקלדת מה-WebView של התוסף',
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _FakeTextBookRepository extends TextBookRepository {
  _FakeTextBookRepository() : super(fileSystem: FileSystemData.instance);

  @override
  Future<String> getBookContent(TextBook book) async =>
      List.generate(40, (index) => 'שורה $index').join('\n');

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => null;

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => [
    TocEntry(text: 'פרק א', index: 0),
    TocEntry(text: 'פרק ב', index: 20),
    TocEntry(text: 'פרק ג', index: 30),
  ];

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

class _PluginSystemBloc extends Fake implements PluginSystemBloc {
  @override
  get toolbarRegistry => null;
  @override
  get declarativeHost => null;
}

class _MockHistoryBloc extends Mock implements HistoryBloc {}

class _MockNavigationBloc extends Mock implements NavigationBloc {}

class _MockLibraryBloc extends Cubit<LibraryState> implements LibraryBloc {
  _MockLibraryBloc() : super(LibraryState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockCalendarCubit extends Mock implements CalendarCubit {}

class _MockWorkspaceBloc extends Mock implements WorkspaceBloc {}

class _MockCustomFoldersBloc extends Mock implements CustomFoldersBloc {}

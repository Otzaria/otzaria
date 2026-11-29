import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/splited_view/splited_view_screen.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/bloc/tour_state.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('commentary-opening-reader');
    AppPaths.debugOverrideDataRootPath(root.path);
    await Settings.setValue<bool>(
      SettingsRepository.keyEnablePerBookSettings,
      false,
    );
  });
  tearDown(() async {
    await PerBookSettings.settle();
    Link.clearContentCache();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  Future<TextBookLoaded> loadBook(WidgetTester tester, bool? override) async {
    late TextBookLoaded loaded;
    await tester.runAsync(() async {
      final book = TextBook(title: 'ספר בדיקה');
      await PerBookSettings.saveSettings(PerBookSettings.bookKey(book), {
        'defaultCommentaryOpen': ?override,
        'commentatorsFontSize': 37.0,
      });
      final bloc = TextBookBloc(
        repository: _Repository(),
        initialState: TextBookInitial.named(book, 0, false, const ['רש״י']),
      );
      try {
        final ready = bloc.stream.firstWhere(
          (state) => state is TextBookLoaded,
        );
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: true,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        loaded =
            (await ready.timeout(const Duration(seconds: 5))) as TextBookLoaded;
        expect(
          loaded.commentatorsFontSize,
          isNull,
          reason: 'שמירת תצוגה פר־ספר כבויה',
        );
      } finally {
        await bloc.close();
      }
    });
    return loaded;
  }

  Future<TextBookTab> pumpSplitedView(
    WidgetTester tester, {
    required bool showSplitView,
    required TextBookLoaded loaded,
    required bool globalDefault,
  }) async {
    final book = loaded.book;
    final textBookBloc = EmittingStubTextBookBloc(loaded);
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(
      SettingsState.initial().copyWith(defaultCommentaryOpen: globalDefault),
    );
    final tab = TextBookTab(
      book: book,
      index: 0,
      blocOverride: textBookBloc,
    );
    final tabsBloc = StubTabsBloc(
      TabsState(tabs: [tab], currentTabIndex: 0),
    );
    final tourCubit = _TestTourCubit();

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await textBookBloc.close();
      await personalNotesBloc.close();
      await settingsBloc.close();
      await tabsBloc.close();
      await tourCubit.close();
      tab.dispose();
    });

    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<TourCubit>.value(value: tourCubit),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SplitedViewScreen(
              content: loaded.content,
              openBookCallback: (_) {},
              searchTextController: TextEditingValue.empty,
              openLeftPaneTab: (_, {searchText}) {},
              onSelectedTextChanged: null,
              tab: tab,
              showSplitView: showSplitView,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    return tab;
  }

  for (final globalDefault in [true, false]) {
    for (final override in [true, false, null]) {
      testWidgets('פתיחה בפועל: כללי=$globalDefault, ספר=$override', (
        tester,
      ) async {
        final loaded = await loadBook(tester, override);
        await pumpSplitedView(
          tester,
          showSplitView: true,
          loaded: loaded,
          globalDefault: globalDefault,
        );
        expect(
          find.byType(TabbedCommentaryPanel),
          (override ?? globalDefault) ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(PanelOpenHandle),
          (override ?? globalDefault) ? findsNothing : findsOneWidget,
        );
      });
    }
  }

  testWidgets('override פתיחה אינו פותח חלונית במצב מפרשים מתחת', (
    tester,
  ) async {
    final loaded = await loadBook(tester, true);
    await pumpSplitedView(
      tester,
      showSplitView: false,
      loaded: loaded.copyWith(showSplitView: false),
      globalDefault: false,
    );
    expect(find.byType(PanelOpenHandle), findsOneWidget);
  });

  testWidgets('override פתיחה ממתין לבחירת מפרשים', (tester) async {
    final loaded = await loadBook(tester, true);
    await pumpSplitedView(
      tester,
      showSplitView: true,
      loaded: loaded.copyWith(activeCommentators: []),
      globalDefault: false,
    );
    expect(find.byType(PanelOpenHandle), findsOneWidget);
    final bloc =
        tester.element(find.byType(SplitedViewScreen)).read<TextBookBloc>()
            as EmittingStubTextBookBloc;
    bloc.emitState(loaded);
    await tester.pumpAndSettle();
    expect(find.byType(TabbedCommentaryPanel), findsOneWidget);
  });

  testWidgets('סגירה ידנית לפני טעינת מפרשים מונעת פתיחה מאוחרת', (
    tester,
  ) async {
    final loaded = await loadBook(tester, true);
    final tab = await pumpSplitedView(
      tester,
      showSplitView: true,
      loaded: loaded.copyWith(activeCommentators: []),
      globalDefault: false,
    );
    tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    final bloc =
        tester.element(find.byType(SplitedViewScreen)).read<TextBookBloc>()
            as EmittingStubTextBookBloc;
    bloc.emitState(loaded);
    await tester.pumpAndSettle();
    expect(find.byType(PanelOpenHandle), findsOneWidget);
  });

  testWidgets('סגירה לאחר פתיחה אוטומטית נשמרת בעדכון המפרשים', (tester) async {
    final loaded = await loadBook(tester, true);
    final tab = await pumpSplitedView(
      tester,
      showSplitView: true,
      loaded: loaded,
      globalDefault: false,
    );
    expect(find.byType(TabbedCommentaryPanel), findsOneWidget);
    tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    final bloc =
        tester.element(find.byType(SplitedViewScreen)).read<TextBookBloc>()
            as EmittingStubTextBookBloc;
    bloc.emitState(loaded.copyWith(activeCommentators: ['רש״י', 'תוספות']));
    await tester.pumpAndSettle();
    expect(find.byType(PanelOpenHandle), findsOneWidget);
  });
}

class _TestPersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _TestPersonalNotesBloc(super.initialState) {
    on<PersonalNotesEvent>((event, emit) => events.add(event));
  }

  final List<PersonalNotesEvent> events = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTourCubit extends Cubit<TourState> implements TourCubit {
  _TestTourCubit() : super(const TourState.inactive());

  @override
  Future<void> recordInteraction(TourInteraction interaction) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository extends TextBookRepository {
  _Repository() : super(fileSystem: FileSystemData.instance);

  static final _lines = List.generate(20, (i) => 'שורה $i');

  @override
  Future<bool> supportsContinuousReadingMode(TextBook book) async => true;

  @override
  Future<String> getBookContent(TextBook book) async => _lines.join('\n');

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    final start = startLine.clamp(0, _lines.length - 1);
    final end = endLine.clamp(start, _lines.length - 1);
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: _lines.length,
      lines: _lines.sublist(start, end + 1),
    );
  }

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => [
    TocEntry(text: 'סעיף', index: 5, level: 1),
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

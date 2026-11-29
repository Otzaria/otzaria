import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:provider/provider.dart';

import '../../support/book_sort_order_capture.dart';
import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {
  @override
  final navigationHistory = LibraryNavigationHistory();
}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _UpdateBloc extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {}

class _HistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _Calendar extends Cubit<CalendarState> implements CalendarCubit {
  _Calendar() : super(CalendarState.initial());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc(String viewMode, BookSortOrder order)
    : super(
        SettingsState.initial().copyWith(
          libraryViewMode: viewMode,
          libraryShowPreview: false,
          bookSortOrder: order,
        ),
      ) {
    on<UpdateBookSortOrder>(
      (event, emit) => emit(state.copyWith(bookSortOrder: event.order)),
    );
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Chronology extends BookChronologyRepository {
  final requests = <({List<Book> books, Completer<Map<Book, int>> result})>[];
  @override
  Future<Map<Book, int>> forBooks(Iterable<Book> books) {
    final result = Completer<Map<Book, int>>();
    requests.add((books: books.toList(), result: result));
    return result.future;
  }
}

class _Harness {
  final _LibraryBloc libraryBloc;
  final StreamController<LibraryState> libraryStates;
  final _SettingsBloc settings;
  final _Chronology chronology;
  _Harness(
    this.libraryBloc,
    this.libraryStates,
    this.settings,
    this.chronology,
  );

  Future<void> selectOrder(WidgetTester tester, BookSortOrder order) async {
    await tester.runAsync(() async {
      final changed = settings.stream.firstWhere(
        (state) => state.bookSortOrder == order,
      );
      settings.add(UpdateBookSortOrder(order));
      await changed;
    });
    await tester.pumpAndSettle();
    expect(settings.state.bookSortOrder, order);
  }
}

Future<void> _withBrowser(
  WidgetTester tester,
  List<Book> books,
  Future<void> Function(_Harness) body, {
  String viewMode = 'list',
  BookSortOrder initialOrder = BookSortOrder.chronological,
  List<Book>? searchResults,
}) async {
  final library = Library(categories: [])..books.addAll(books);
  final libraryBloc = _LibraryBloc();
  final states = StreamController<LibraryState>.broadcast();
  final settings = (await tester.runAsync(
    () async => _SettingsBloc(viewMode, initialOrder),
  ))!;
  final navigation = _NavigationBloc();
  final updates = _UpdateBloc();
  final tabs = _TabsBloc();
  final history = _HistoryBloc();
  final calendar = (await tester.runAsync(() async => _Calendar()))!;
  final chronology = _Chronology();
  whenListen(
    libraryBloc,
    states.stream,
    initialState: LibraryState(
      library: library,
      currentCategory: library,
      searchResults: searchResults,
    ),
  );
  whenListen(
    navigation,
    const Stream<NavigationState>.empty(),
    initialState: const NavigationState(currentScreen: Screen.library),
  );
  whenListen(
    updates,
    const Stream<LibraryUpdateState>.empty(),
    initialState: const LibraryUpdateState(),
  );
  whenListen(
    tabs,
    const Stream<TabsState>.empty(),
    initialState: TabsState(tabs: [], currentTabIndex: 0),
  );
  whenListen(
    history,
    const Stream<HistoryState>.empty(),
    initialState: HistoryInitial(),
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1400, 900);
  try {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: FocusRepository()),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<LibraryUpdateBloc>.value(value: updates),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<HistoryBloc>.value(value: history),
          BlocProvider<CalendarCubit>.value(value: calendar),
          BlocProvider<CustomFoldersBloc>(
            create: (_) => CustomFoldersBloc(addLibraryEvent: (_) {}),
          ),
        ],
        child: MaterialApp(
          theme: AppThemeData.light(
            AppThemeData.createColorScheme(
              AppSeedColors.defaultLight,
              Brightness.light,
            ),
            compactMenuMode: false,
          ).copyWith(platform: goldenPlatform),
          builder: (context, child) => RepaintBoundary(
            key: bookSortOrderCaptureKey,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(1.3),
              ),
              child: SettingsTextScope(
                language: SettingsLanguage.source,
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: child!,
                ),
              ),
            ),
          ),
          home: LibraryBrowser(chronologyRepository: chronology),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await body(_Harness(libraryBloc, states, settings, chronology));
    expect(tester.takeException(), isNull);
  } finally {
    await tester.runAsync(() async {
      await settings.close();
      await calendar.close();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    for (final request in chronology.requests) {
      if (!request.result.isCompleted) request.result.complete({});
    }
    await tester.pump();
    await states.close();
    await libraryBloc.close();
    await navigation.close();
    await updates.close();
    await tabs.close();
    await history.close();
    tester.view.reset();
  }
}

List<String> _visibleOrder(WidgetTester tester, List<Book> books) {
  final positions =
      [
        for (final book in books)
          (book.title, tester.getCenter(find.text(book.title))),
      ]..sort((a, b) {
        final row = a.$2.dy.compareTo(b.$2.dy);
        return row != 0 ? row : b.$2.dx.compareTo(a.$2.dx);
      });
  return positions.map((item) => item.$1).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final mode in ['list', 'grid']) {
    testWidgets('shelf $mode reorders only after chronology completes', (
      tester,
    ) async {
      final books = [
        TextBook(title: 'ספר אלף', order: 1),
        TextBook(title: 'ספר בית', order: 2),
        TextBook(title: 'ספר גימל', order: 3),
      ];
      await _withBrowser(
        tester,
        books,
        (h) async {
          expect(_visibleOrder(tester, books), books.map((book) => book.title));
          expect(h.chronology.requests, isEmpty);
          await captureBookSortOrder(tester, 'library-$mode-before');
          await h.selectOrder(tester, BookSortOrder.chronological);
          expect(_visibleOrder(tester, books), books.map((book) => book.title));
          expect(h.chronology.requests, hasLength(1));
          h.chronology.requests.single.result.complete({
            books[1]: 1800,
            books[2]: 1204,
          });
          await tester.pumpAndSettle();
          expect(_visibleOrder(tester, books), [
            'ספר גימל',
            'ספר בית',
            'ספר אלף',
          ]);
          await captureBookSortOrder(tester, 'library-$mode-after');
          await h.selectOrder(tester, BookSortOrder.catalog);
          expect(_visibleOrder(tester, books), books.map((book) => book.title));
        },
        viewMode: mode,
        initialOrder: BookSortOrder.catalog,
      );
    }, variant: TargetPlatformVariant.only(goldenPlatform));
  }

  testWidgets('late metadata for a replaced catalog cannot reorder its books', (
    tester,
  ) async {
    final oldBooks = [
      TextBook(title: 'ספר אלף', order: 1),
      TextBook(title: 'ספר בית', order: 2),
    ];
    final newBooks = [
      TextBook(title: 'ספר אלף', order: 1),
      TextBook(title: 'ספר בית', order: 2),
    ];
    await _withBrowser(tester, oldBooks, (h) async {
      final replacement = Library(categories: [])..books.addAll(newBooks);
      h.libraryStates.add(
        LibraryState(library: replacement, currentCategory: replacement),
      );
      await tester.pumpAndSettle();
      expect(h.chronology.requests, hasLength(2));
      h.chronology.requests.first.result.complete({oldBooks[1]: 1204});
      await tester.pumpAndSettle();
      expect(_visibleOrder(tester, newBooks), ['ספר אלף', 'ספר בית']);
      h.chronology.requests.last.result.complete({newBooks[1]: 1500});
      await tester.pumpAndSettle();
      expect(_visibleOrder(tester, newBooks), ['ספר בית', 'ספר אלף']);
    });
  }, variant: TargetPlatformVariant.only(goldenPlatform));

  testWidgets('a later alphabetical choice wins over pending chronology', (
    tester,
  ) async {
    final books = [
      TextBook(title: 'ספר בית', order: 1),
      TextBook(title: 'ספר אלף', order: 2),
    ];
    await _withBrowser(tester, books, (h) async {
      await h.selectOrder(tester, BookSortOrder.alphabetical);
      h.chronology.requests.single.result.complete({books[0]: 1204});
      await tester.pumpAndSettle();
      expect(_visibleOrder(tester, books), ['ספר אלף', 'ספר בית']);
    });
  }, variant: TargetPlatformVariant.only(goldenPlatform));

  testWidgets('search relevance is preserved while shelf chronology loads', (
    tester,
  ) async {
    final books = [
      TextBook(title: 'ספר אלף', order: 1),
      TextBook(title: 'ספר בית', order: 2),
    ];
    await _withBrowser(tester, books, (h) async {
      h.chronology.requests.single.result.complete({books[0]: 1204});
      await tester.pumpAndSettle();
      expect(_visibleOrder(tester, books), ['ספר בית', 'ספר אלף']);
    }, searchResults: books.reversed.toList());
  }, variant: TargetPlatformVariant.only(goldenPlatform));

  test('flattened trees and show-more use the same sorted shelf', () {
    final books = List.generate(
      502,
      (i) => TextBook(title: 'ספר $i', order: i),
    );
    final library = Library(categories: [])..books.addAll(books);
    final rows = buildFlatLibraryRows(
      category: library,
      expandedPaths: {},
      bookSortOrder: BookSortOrder.chronological,
      deathYears: {books.last: 1204},
    );
    expect(rows.first.book, same(books.last));
    expect(rows.last.kind, FlatLibraryRowKind.showMore);
    expect(rows.last.showMoreBooks!.first, same(books.last));
    expect(rows.last.showMoreBooks, hasLength(502));
  });
}

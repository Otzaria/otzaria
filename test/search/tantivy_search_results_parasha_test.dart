import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/services/search_result_parasha_resolver.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/search/models/search_engine_types.dart';

import '../test_helpers/memory_cache_provider.dart';

String _referenceForSegment(int segment) => switch (segment) {
  152 => 'בראשית ו:ח',
  153 => 'בראשית ו:ט',
  _ => 'בראשית ו:י',
};

SearchResult _result(
  int segment, {
  bool isPdf = false,
  TextStatus textStatus = TextStatus.ok,
  bool continuesToNextLine = false,
  List<MergedSibling> merged = const [],
}) => SearchResult(
  id: BigInt.from(segment),
  title: 'בראשית',
  reference: _referenceForSegment(segment),
  text: 'נח מצא חן',
  segment: BigInt.from(segment),
  isPdf: isPdf,
  filePath: 'id:1',
  mergedCount: merged.length + 1,
  merged: merged,
  textStatus: textStatus,
  continuesToNextLine: continuesToNextLine,
);

class _SearchBloc extends SearchBloc {
  _SearchBloc(SearchState initial) {
    emit(initial);
  }

  /// כל פענוח קורא את קטלוג הספרייה (DataRepository.library).
  int resolves = 0;

  void updateResults(List<SearchResult> results) =>
      emit(state.copyWith(results: results, totalResults: results.length));

  void emitState(SearchState next) => emit(next);

  @override
  void add(SearchEvent event) {}

  @override
  Future<IndexedBookResolution> resolveBookForIndexedPath(
    String indexedFilePath, {
    required String indexedTitle,
  }) async {
    resolves++;
    return (book: TextBook(id: 1, title: indexedTitle), isStale: false);
  }
}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _LibraryBloc extends Bloc<LibraryEvent, LibraryState>
    implements LibraryBloc {
  _LibraryBloc() : super(LibraryState(library: Library(categories: const [])));

  void startRefresh() => emit(state.copyWith(isLoading: true));

  void completeRefresh() => emit(
    state.copyWith(library: Library(categories: const []), isLoading: false),
  );

  void failRefresh() =>
      emit(state.copyWith(isLoading: false, error: 'refresh failed'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  _TabsBloc() : super(TabsState.initial()) {
    on<TabsEvent>((event, emit) {
      if (event is OpenOrFocusTab) opened.add(event);
    });
  }

  final List<OpenOrFocusTab> opened = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _Harness = ({
  SearchingTab tab,
  _SearchBloc search,
  _TabsBloc tabs,
  _LibraryBloc library,
  VoidCallback rebuild,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    final library = Library(categories: const []);
    library.books.add(TextBook(id: 1, title: 'בראשית'));
    DataRepository.instance.library = Future.value(library);
  });

  Future<void> pumpLabels(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
  }

  Future<_Harness> pumpResults(
    WidgetTester tester, {
    List<SearchResult>? results,
    Future<Map<int, String>> Function(TextBook, Iterable<int>)? loadLabels,
    int Function()? generation,
    ThemeData? theme,
    double textScale = 1,
  }) async {
    final search = _SearchBloc(
      SearchState(
        searchQuery: 'נח מצא חן',
        totalResults: results?.length ?? 2,
        configuration: const SearchConfiguration(
          resultGrouping: ResultGroupingMode.sameSection,
        ),
        results: results ?? [_result(152), _result(153)],
      ),
    );
    final settings = _SettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        enablePerBookSettings: false,
        copyWithHeaders: 'book_and_path',
        copyHeaderFormat: 'separate_line_before',
      ),
    );
    final tab = SearchingTab('חיפוש', 'נח מצא חן', searchBloc: search);
    final tabs = _TabsBloc();
    final library = _LibraryBloc();
    final resolver = SearchResultParashaResolver(
      resolveBook: search.resolveBookForIndexedPath,
      loadLabels: (book, indices) async {
        final labels = loadLabels == null
            ? {
                for (final i in indices) i: i < 153 ? 'פרשת בראשית' : 'פרשת נח',
              }
            : await loadLabels(book, indices);
        return labels.map(
          (segment, label) => MapEntry(
            segment,
            (label: label, lineReference: _referenceForSegment(segment)),
          ),
        );
      },
      catalogGeneration: generation ?? () => 1,
    );
    late StateSetter rebuildHost;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          rebuildHost = setState;
          return MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
            ),
            home: MultiBlocProvider(
              providers: [
                BlocProvider<SearchBloc>.value(value: search),
                BlocProvider<SettingsBloc>.value(value: settings),
                BlocProvider<TabsBloc>.value(value: tabs),
                BlocProvider<LibraryBloc>.value(value: library),
              ],
              child: Scaffold(
                body: TantivySearchResults(
                  tab: tab,
                  parashaResolver: resolver,
                ),
              ),
            ),
          );
        },
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      for (final event in tabs.opened) {
        event.tab.dispose();
      }
      tab.dispose();
      await search.close();
      await settings.close();
      await tabs.close();
      await library.close();
    });
    await pumpLabels(tester);
    return (
      tab: tab,
      search: search,
      tabs: tabs,
      library: library,
      rebuild: () => rebuildHost(() {}),
    );
  }

  testWidgets('מציג מראה מקום מיד ומעשיר את כל הקבוצה לאחר הקריאה', (
    tester,
  ) async {
    final pending = Completer<Map<int, String>>();
    final requests = <List<int>>[];
    await pumpResults(
      tester,
      loadLabels: (book, indices) {
        requests.add(indices.toList());
        return pending.future;
      },
    );
    expect(find.text('בראשית ו:ח'), findsOneWidget);
    expect(find.text('בראשית ו:ט'), findsOneWidget);
    expect(requests, [
      [152, 153],
    ]);
    pending.complete({152: 'פרשת בראשית', 153: 'פרשת נח'});
    await pumpLabels(tester);
    expect(find.text('בראשית ו:ח · פרשת בראשית'), findsOneWidget);
    expect(find.text('בראשית ו:ט · פרשת נח'), findsOneWidget);
  });

  testWidgets('בנייה וטעינת המשך שומרות מטמון ומבקשות רק שורות חסרות', (
    tester,
  ) async {
    final requests = <List<int>>[];
    final harness = await pumpResults(
      tester,
      results: [_result(152)],
      loadLabels: (book, indices) async {
        requests.add(indices.toList());
        return {for (final i in indices) i: 'פרשת נח'};
      },
    );
    harness.rebuild();
    await pumpLabels(tester);
    harness.search.updateResults([_result(152), _result(153)]);
    await pumpLabels(tester);
    expect(requests, [
      [152],
      [153],
    ]);
  });

  testWidgets('תוצאות מיושנות ולא זמינות שומרות את מראה המקום המקורי', (
    tester,
  ) async {
    final requests = <List<int>>[];
    await pumpResults(
      tester,
      results: [
        _result(152, textStatus: TextStatus.stale),
        _result(153, textStatus: TextStatus.unavailable),
        _result(154),
      ],
      loadLabels: (book, indices) async {
        requests.add(indices.toList());
        return {for (final i in indices) i: 'פרשת נח'};
      },
    );
    expect(requests, [
      [154],
    ]);
    expect(find.text('בראשית ו:ח'), findsOneWidget);
    expect(find.text('בראשית ו:ט'), findsOneWidget);
    expect(find.text('בראשית ו:י · פרשת נח'), findsOneWidget);
  });

  testWidgets('השלמת רענון מעדכנת את הטאב הפתוח ושומרת גלילה', (tester) async {
    var generation = 1;
    var calls = 0;
    final next = Completer<Map<int, String>>();
    final harness = await pumpResults(
      tester,
      results: List.generate(20, (i) => _result(153 + i)),
      generation: () => generation,
      loadLabels: (book, indices) {
        calls++;
        return calls == 1
            ? Future.value({for (final i in indices) i: 'פרשת נח'})
            : next.future;
      },
    );
    final results = harness.search.state.results;
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    scroll.jumpTo(250);
    await pumpLabels(tester);
    final offset = scroll.offset;
    expect(offset, greaterThan(0));
    expect(find.textContaining('· פרשת נח'), findsWidgets);

    harness.library.startRefresh();
    await pumpLabels(tester);
    expect(calls, 1);
    generation++;
    harness.library.completeRefresh();
    await pumpLabels(tester);
    expect(calls, 2);
    expect(find.textContaining('· פרשת נח'), findsNothing);
    expect(scroll.offset, offset);

    next.complete({
      for (final result in results) result.segment.toInt(): 'פרשת לך לך',
    });
    await pumpLabels(tester);
    expect(find.textContaining('· פרשת לך לך'), findsWidgets);
    expect(scroll.offset, offset);
    expect(harness.search.state.results, same(results));
  });

  testWidgets(
    'בנייה בזמן רענון הספרייה אינה קוראת את הקטלוג, והתוויות נטענות בסופו',
    (tester) async {
      var generation = 1;
      var calls = 0;
      final harness = await pumpResults(
        tester,
        results: [_result(153)],
        generation: () => generation,
        loadLabels: (book, indices) async {
          calls++;
          return {153: generation == 1 ? 'פרשת נח' : 'פרשת שמות'};
        },
      );
      final before = harness.search.resolves;
      final loadsBefore = calls;
      // עדכון הספרייה מחליף את המסד ומאפס את הקטלוג, ואז הרענון מתחיל.
      generation++;
      harness.library.startRefresh();
      harness.rebuild();
      await pumpLabels(tester);
      // קריאה כאן הייתה בונה קטלוג מהמסד החדש, והרענון היה בונה אותו שוב.
      expect(harness.search.resolves, before);
      expect(calls, loadsBefore);
      harness.library.completeRefresh();
      await pumpLabels(tester);
      expect(harness.search.resolves, before + 1);
      expect(calls, loadsBefore + 1);
      expect(find.text('בראשית ו:ט · פרשת שמות'), findsOneWidget);
    },
  );

  testWidgets('רענון שנכשל: בנייה אחריו טוענת את התוויות פעם אחת', (
    tester,
  ) async {
    var generation = 1;
    var calls = 0;
    final harness = await pumpResults(
      tester,
      results: [_result(153)],
      generation: () => generation,
      loadLabels: (book, indices) async {
        calls++;
        return {153: generation == 1 ? 'פרשת נח' : 'פרשת שמות'};
      },
    );
    final loadsBefore = calls;
    generation++;
    harness.library.startRefresh();
    harness.rebuild();
    await pumpLabels(tester);
    expect(calls, loadsBefore);
    // ההורה נבנה מחדש כש-loadedLibrary חוזר לקטלוג הקודם.
    harness.library.failRefresh();
    harness.rebuild();
    await pumpLabels(tester);
    expect(calls, loadsBefore + 1);
    expect(find.text('בראשית ו:ט · פרשת שמות'), findsOneWidget);
  });

  testWidgets('תוצאות חדשות בזמן רענון מקבלות תוויות בסופו', (tester) async {
    var generation = 1;
    final harness = await pumpResults(
      tester,
      results: [_result(153)],
      generation: () => generation,
      loadLabels: (book, indices) async => {
        for (final i in indices) i: generation == 1 ? 'פרשת נח' : 'פרשת שמות',
      },
    );
    generation++;
    harness.library.startRefresh();
    harness.rebuild();
    await pumpLabels(tester);
    harness.search.updateResults([_result(152), _result(153)]);
    await pumpLabels(tester);
    harness.library.completeRefresh();
    await pumpLabels(tester);
    expect(find.textContaining('· פרשת נח'), findsNothing);
    expect(find.textContaining('· פרשת שמות'), findsNWidgets(2));
  });

  testWidgets('החלפת קטלוג עם אותו results טוענת תווית מעודכנת', (
    tester,
  ) async {
    var generation = 1;
    final second = Completer<Map<int, String>>();
    var calls = 0;
    final harness = await pumpResults(
      tester,
      results: [_result(153)],
      generation: () => generation,
      loadLabels: (book, indices) {
        calls++;
        return calls == 1 ? Future.value({153: 'פרשת נח'}) : second.future;
      },
    );
    final results = harness.search.state.results;
    expect(find.text('בראשית ו:ט · פרשת נח'), findsOneWidget);
    generation++;
    harness.rebuild();
    await pumpLabels(tester);
    expect(identical(results, harness.search.state.results), isTrue);
    expect(calls, 2);
    expect(find.text('בראשית ו:ט · פרשת נח'), findsNothing);
    expect(find.text('בראשית ו:ט'), findsOneWidget);
    second.complete({153: 'פרשת שמות'});
    await pumpLabels(tester);
    expect(find.text('בראשית ו:ט · פרשת שמות'), findsOneWidget);
  });

  testWidgets('דור שהתחלף בזמן הקריאה נטען מחדש גם בלי פליטת state', (
    tester,
  ) async {
    var generation = 1;
    final first = Completer<Map<int, String>>();
    var calls = 0;
    await pumpResults(
      tester,
      results: [_result(153)],
      generation: () => generation,
      loadLabels: (book, indices) {
        calls++;
        return calls == 1 ? first.future : Future.value({153: 'פרשת שמות'});
      },
    );
    generation++;
    first.complete({153: 'פרשת נח'});
    await pumpLabels(tester);
    expect(calls, 2);
    expect(find.text('בראשית ו:ט · פרשת שמות'), findsOneWidget);
    expect(find.text('בראשית ו:ט · פרשת נח'), findsNothing);
  });

  testWidgets('בזמן קריאה ממתינה התור שומר רק את התוצאות האחרונות', (
    tester,
  ) async {
    final first = Completer<Map<int, String>>();
    final requests = <List<int>>[];
    final harness = await pumpResults(
      tester,
      results: [_result(152)],
      loadLabels: (book, indices) {
        requests.add(indices.toList());
        return indices.single == 152
            ? first.future
            : Future.value({154: 'פרשת נח'});
      },
    );
    harness.search.updateResults([_result(153)]);
    await tester.pump();
    harness.search.updateResults([_result(154)]);
    await tester.pump();
    first.complete({152: 'פרשת בראשית'});
    await pumpLabels(tester);
    expect(requests, [
      [152],
      [154],
    ]);
    expect(find.text('בראשית ו:י · פרשת נח'), findsOneWidget);
    expect(find.textContaining('פרשת בראשית'), findsNothing);
  });

  testWidgets('ספירה וטעינה על אותן תוצאות אינן מתחילות מחדש את קריאת הפרשה', (
    tester,
  ) async {
    final pending = Completer<Map<int, String>>();
    final requests = <List<int>>[];
    final harness = await pumpResults(
      tester,
      loadLabels: (book, indices) {
        requests.add(indices.toList());
        return pending.future;
      },
    );
    final search = harness.search;
    // התקדמות הספירה וטעינת עמוד המשך פולטות state עם אותה רשימת תוצאות.
    for (var found = 10; found <= 30; found += 10) {
      search.emitState(
        search.state.copyWith(
          totalResults: found,
          isCounting: true,
          isLoading: true,
        ),
      );
      await tester.pump();
    }
    search.emitState(
      search.state.copyWith(isCounting: false, isLoading: false),
    );
    await tester.pump();
    pending.complete({152: 'פרשת בראשית', 153: 'פרשת נח'});
    await pumpLabels(tester);
    expect(requests, [
      [152, 153],
    ]);
    expect(find.text('בראשית ו:ח · פרשת בראשית'), findsOneWidget);
    expect(find.text('בראשית ו:ט · פרשת נח'), findsOneWidget);
  });

  testWidgets('קריאה שנכשלה נקראת שוב במקטע התוצאות הבא, לא בספירה', (
    tester,
  ) async {
    final requests = <List<int>>[];
    final harness = await pumpResults(
      tester,
      results: [_result(152)],
      loadLabels: (book, indices) async {
        requests.add(indices.toList());
        if (requests.length == 1) throw StateError('database busy');
        return {for (final i in indices) i: 'פרשת בראשית'};
      },
    );
    await pumpLabels(tester);
    final search = harness.search;
    search.emitState(search.state.copyWith(totalResults: 40, isCounting: true));
    await pumpLabels(tester);
    expect(requests, [
      [152],
    ]);
    search.updateResults([_result(152), _result(153)]);
    await pumpLabels(tester);
    expect(requests, [
      [152],
      [152, 153],
    ]);
    expect(find.text('בראשית ו:ח · פרשת בראשית'), findsOneWidget);
  });

  testWidgets('סגירה בזמן קריאה אינה מפרסמת תווית או שגיאת setState', (
    tester,
  ) async {
    final pending = Completer<Map<int, String>>();
    await pumpResults(tester, loadLabels: (book, indices) => pending.future);
    await tester.pumpWidget(const SizedBox.shrink());
    pending.completeError(StateError('read completed after dispose'));
    await pumpLabels(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('העתקה שומרת את מראה המקום המקורי ללא תווית הפרשה', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpResults(tester, results: [_result(153)]);
    expect(find.text('בראשית ו:ט · פרשת נח'), findsOneWidget);
    await tester.tap(find.byTooltip('העתק טקסט'));
    await tester.pump();
    expect(copied, 'בראשית, ו:ט\nנח מצא חן');
  });

  testWidgets('לחיצה על תוצאה חוצת גבול שומרת מיקום ושורות הדגשה', (
    tester,
  ) async {
    final harness = await pumpResults(
      tester,
      results: [_result(152, continuesToNextLine: true)],
    );
    await tester.tap(find.text('בראשית ו:ח · פרשת בראשית'));
    final deadline = Stopwatch()..start();
    while (harness.tabs.opened.isEmpty &&
        deadline.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(harness.tabs.opened, hasLength(1));
    final event = harness.tabs.opened.single;
    final opened = event.tab as TextBookTab;
    expect(event.targetTitle, 'בראשית ו:ח');
    expect(opened.index, 152);
    expect(opened.book.id, 1);
    expect(
      (opened.blocState as TextBookInitial).initialSearchResultLines,
      {152, 153},
    );
  });

  testWidgets('אחות מאוחדת מציגה את הפרשה שלה ופותחת את מיקומה המקורי', (
    tester,
  ) async {
    final sibling = MergedSibling(
      id: BigInt.from(6173024),
      title: 'בראשית',
      reference: 'בראשית ו:ט',
      segment: BigInt.from(153),
      isPdf: false,
      filePath: 'id:1',
    );
    final moved = MergedSibling(
      id: BigInt.from(6173025),
      title: 'בראשית',
      reference: 'בראשית ו:יא',
      segment: BigInt.from(154),
      isPdf: false,
      filePath: 'id:1',
    );
    final harness = await pumpResults(
      tester,
      results: [
        _result(152, merged: [sibling, moved]),
      ],
    );
    await tester.tap(find.text('נמצאו 3 תוצאות בטווח זה'));
    await tester.pump();
    expect(find.text('בראשית — בראשית ו:ט · פרשת נח'), findsOneWidget);
    expect(find.text('בראשית — בראשית ו:יא'), findsOneWidget);
    await tester.tap(find.text('בראשית — בראשית ו:ט · פרשת נח'));
    final deadline = Stopwatch()..start();
    while (harness.tabs.opened.isEmpty &&
        deadline.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(harness.tabs.opened, hasLength(1));
    expect(harness.tabs.opened.single.targetTitle, 'בראשית ו:ט');
    expect((harness.tabs.opened.single.tab as TextBookTab).index, 153);
  });

  testWidgets('תוצאת PDF נשארת ללא פרשה וללא קריאת מסד', (tester) async {
    await pumpResults(
      tester,
      results: [_result(153, isPdf: true)],
      loadLabels: (book, indices) async {
        fail('PDF אינו מקבל פרשה ממקטעי טקסט');
      },
    );
    expect(find.text('בראשית ו:ט'), findsOneWidget);
    expect(find.textContaining('פרשת'), findsNothing);
  });

  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1000.0]) {
      testWidgets(
        'תווית הפרשה נפרשת ב־RTL, $appearance, רוחב $width, טקסט1.3',
        (
          tester,
        ) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final brightness = appearance == 'dark'
              ? Brightness.dark
              : Brightness.light;
          final seed = appearance == 'white' ? Colors.white : Colors.blue;
          final theme = AppThemeData.light(
            AppThemeData.createColorScheme(seed, brightness),
            compactMenuMode: false,
            variant: appearance == 'white'
                ? AppThemeVariant.white
                : AppThemeVariant.standard,
          );
          await pumpResults(
            tester,
            results: [_result(153)],
            theme: theme,
            textScale: 1.3,
          );
          final label = find.text('בראשית ו:ט · פרשת נח');
          expect(label, findsOneWidget);
          expect(tester.getSize(label).width, lessThan(width));
          expect(tester.widget<Text>(label).maxLines, 2);
          expect(Directionality.of(tester.element(label)), TextDirection.rtl);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

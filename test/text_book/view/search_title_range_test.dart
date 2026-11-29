import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/search_title_range_dialog.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';
import 'package:otzaria/widgets/navigation/search_pane_base.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });
  setUp(() {
    DataRepository.instance.library = Future.value(Library(categories: []));
  });

  testWidgets('בחירת כותרות מקוננות משתמשת במיקום ולא בשם החוזר', (
    tester,
  ) async {
    final result = await _openDialog(tester, _toc());
    await tester.tap(find.byKey(const ValueKey('search-range-start')));
    await _settle(tester);
    await tester.tap(find.text('פרק ראשון, כותרת חוזרת').last);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('search-range-end')));
    await _settle(tester);
    await tester.tap(find.text('פרק שני, כותרת חוזרת').last);
    await _settle(tester);
    await tester.tap(find.text('החל טווח'));
    await _settle(tester);
    expect((await result.future)!.range!.start, 4);
    expect((await result.future)!.range!.end, 8);
  });

  testWidgets('שמות זהים באותו נתיב נבדלים בשורה וטווח הפוך חסום', (
    tester,
  ) async {
    final toc = [
      TocEntry(text: 'זהה', index: 2, level: 2),
      TocEntry(text: 'זהה', index: 8, level: 2),
    ];
    final result = await _openDialog(tester, toc);
    final start = _field(tester, 'search-range-start');
    expect(start.entries.map((entry) => entry.label), [
      'תחילת הספר',
      'זהה (שורה 3)',
      'זהה (שורה 9)',
    ]);
    await _choose(tester, start: 8, end: 2);
    final apply = tester.widget<ActionButton>(
      find.widgetWithText(ActionButton, 'החל טווח'),
    );
    expect(apply.onPressed, isNull);
    expect(
      find.text('כותרת הסיום חייבת להיות אחרי כותרת ההתחלה.'),
      findsOneWidget,
    );
    await _choose(tester, start: 2, end: 2);
    expect(
      tester
          .widget<ActionButton>(find.widgetWithText(ActionButton, 'החל טווח'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('ביטול'));
    await _settle(tester);
    expect(await result.future, isNull);
  });

  testWidgets('סוף הספר הוא גבול פתוח והסרת הטווח שונה מביטול', (tester) async {
    var result = await _openDialog(tester, _toc());
    await _choose(tester, start: 6, end: -1);
    await tester.tap(find.text('החל טווח'));
    await _settle(tester);
    final range = (await result.future)!.range!;
    expect(range.start, 6);
    expect(range.end, isNull);
    result = await _openDialog(tester, _toc(), initialRange: range);
    await tester.tap(find.text('כל הספר'));
    await _settle(tester);
    expect(await result.future, (range: null));
  });

  for (final query in ['שלום', '/שלום/']) {
    testWidgets('טווח קבוע, ביטול וניקוי בחיפוש $query', (tester) async {
      final harness = await _pumpPane(tester, query: query);
      expect(harness.lines, [1, 3, 5, 7, 9]);
      await _openPaneRange(tester);
      await _choose(tester, start: 2, end: 6);
      await tester.tap(find.text('החל טווח'));
      await _settle(tester);
      expect(harness.lines, [3, 5]);

      harness.bloc.replace(
        (harness.bloc.state as TextBookLoaded).copyWith(
          visibleIndices: [8],
        ),
      );
      await _settle(tester);
      expect(harness.lines, [
        3,
        5,
      ], reason: 'ניווט אינו מזיז טווח שנבחר במפורש');
      await _openPaneRange(tester);
      await _choose(tester, start: 8, end: -1);
      await tester.tap(find.text('ביטול'));
      await _settle(tester);
      expect(harness.lines, [3, 5]);

      await tester.tap(find.byTooltip('חפש רק בקטע הנוכחי'));
      await _settle(tester);
      expect(harness.lines, [9]);
      expect(find.byTooltip('בחירת טווח כותרות'), findsOneWidget);

      await _openPaneRange(tester);
      await tester.tap(find.text('כל הספר'));
      await _settle(tester);
      expect(harness.lines, [1, 3, 5, 7, 9]);
      expect(find.byTooltip('בחירת טווח כותרות'), findsOneWidget);
    }, skip: !ready);
  }

  testWidgets('חיפוש מורכב בחלונית מוצא התאמות אחרי 5,000 תוצאות מחוץ לטווח', (
    tester,
  ) async {
    final repository = _Repository([
      for (var i = 0; i < 5002; i++) _result(i),
    ]);
    final harness = await _pumpPane(
      tester,
      query: 'שלום עולם',
      repository: repository,
      toc: [
        TocEntry(text: 'תחילה', index: 0),
        TocEntry(text: 'הטווח המבוקש', index: 5000, level: 2),
        TocEntry(text: 'סיום', index: 5002, level: 2),
      ],
      complex: true,
    );
    repository.requests.clear();
    await _openPaneRange(tester);
    await _choose(tester, start: 5000, end: 5002);
    await tester.tap(find.text('החל טווח'));
    await _settle(tester);
    expect(harness.lines, [5000, 5001]);
    expect(repository.requests.map((r) => r.offset), [0, 5000]);
    expect(
      repository.requests.every((r) => r.expectedSnapshot == 'one'),
      isTrue,
    );
  }, skip: !ready);

  testWidgets('מגבלת הקטע הקיים אינה מחמיצה התאמות אחרי העמוד הראשון', (
    tester,
  ) async {
    final harness = await _pumpPane(
      tester,
      query: 'שלום עולם',
      repository: _Repository([for (var i = 0; i < 5002; i++) _result(i)]),
      toc: [
        TocEntry(text: 'תחילה', index: 0),
        TocEntry(text: 'הטווח המבוקש', index: 5000, level: 2),
      ],
      complex: true,
    );
    harness.bloc.replace(
      (harness.bloc.state as TextBookLoaded).copyWith(
        visibleIndices: [5000],
      ),
    );
    await _settle(tester);
    await tester.tap(find.byTooltip('חפש רק בקטע הנוכחי'));
    await _settle(tester);
    expect(harness.lines, [5000, 5001]);
  }, skip: !ready);

  testWidgets('מעבר ספר מאפס טווח ותוכן ומונע החלה מדיאלוג ישן', (
    tester,
  ) async {
    final harness = await _pumpPane(tester);
    await _openPaneRange(tester);
    await _choose(tester, start: 2, end: 6);
    await tester.tap(find.text('החל טווח'));
    await _settle(tester);
    expect(harness.lines, [3, 5]);
    await _openPaneRange(tester);
    harness.bloc.replace(
      _loaded(
        book: TextBook(id: 2, title: 'ספר שני', topics: 'בדיקות'),
        content: ['שלום בספר השני', 'תוכן', 'שלום בסוף'],
        toc: [TocEntry(text: 'תחילה', index: 0)],
      ),
    );
    await _settle(tester);
    await _choose(tester, start: 8, end: -1);
    await tester.tap(find.text('החל טווח'));
    await _settle(tester);
    expect(harness.lines, [0, 2]);
    expect(find.byTooltip('בחירת טווח כותרות'), findsOneWidget);
  }, skip: !ready);

  testWidgets('ספר בלי תוכן עניינים אינו מציע בורר כותרות', (tester) async {
    await _pumpPane(tester, toc: []);
    expect(find.byTooltip('בחירת טווח כותרות'), findsNothing);
  }, skip: !ready);

  testWidgets('טעינת תוכן עניינים מחדש מאפסת גבולות ישנים', (tester) async {
    final harness = await _pumpPane(tester);
    await _openPaneRange(tester);
    await _choose(tester, start: 2, end: 6);
    await tester.tap(find.text('החל טווח'));
    await _settle(tester);
    expect(harness.lines, [3, 5]);
    harness.bloc.replace(
      (harness.bloc.state as TextBookLoaded).copyWith(
        tableOfContents: _toc(),
      ),
    );
    await _settle(tester);
    expect(harness.lines, [1, 3, 5, 7, 9]);
    expect(find.byTooltip('בחירת טווח כותרות'), findsOneWidget);
  }, skip: !ready);

  testWidgets('בורר הטווח נגיש גם בחלונית חיפוש ברוחב 360', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final harness = await _pumpPane(tester);
    expect(tester.takeException(), isNull);
    await _openPaneRange(tester);
    await _choose(tester, start: 2, end: 6);
    await tester.tap(find.text('החל טווח'));
    await _settle(tester);
    expect(harness.lines, [3, 5]);
    expect(tester.takeException(), isNull);
  }, skip: !ready);

  for (final replacement in [
    TextBook(
      title: 'ספר בדיקה',
      categoryId: 2,
      fileType: 'txt',
      versionTitle: 'א',
      topics: 'בדיקות',
    ),
    TextBook(
      title: 'ספר בדיקה',
      categoryId: 1,
      fileType: 'docx',
      versionTitle: 'א',
      topics: 'בדיקות',
    ),
    TextBook(
      title: 'ספר בדיקה',
      categoryId: 1,
      fileType: 'txt',
      versionTitle: 'ב',
      topics: 'בדיקות',
    ),
  ]) {
    testWidgets(
      'זהות ספר מלאה מאפסת טווח גם בשם זהה וללא id: '
      '${replacement.categoryId}/${replacement.fileType}/${replacement.versionTitle}',
      (tester) async {
        final toc = _toc();
        final harness = await _pumpPane(
          tester,
          book: TextBook(
            title: 'ספר בדיקה',
            categoryId: 1,
            fileType: 'txt',
            versionTitle: 'א',
            topics: 'בדיקות',
          ),
          toc: toc,
        );
        await _openPaneRange(tester);
        await _choose(tester, start: 2, end: 6);
        await tester.tap(find.text('החל טווח'));
        await _settle(tester);
        expect(harness.lines, [3, 5]);
        await _openPaneRange(tester);
        harness.bloc.replace(
          _loaded(
            book: replacement,
            content: ['שלום בספר השני', 'תוכן', 'שלום בסוף'],
            toc: toc,
          ),
        );
        await _settle(tester);
        await tester.tap(find.text('החל טווח'));
        await _settle(tester);
        expect(harness.lines, [0, 2]);
        expect(find.byTooltip('בחירת טווח כותרות'), findsOneWidget);
      },
      skip: !ready,
    );
  }

  for (final variant in [AppThemeVariant.standard, AppThemeVariant.white]) {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets('הטווח מתאים לרוחב 360 וטקסט מוגדל: $variant/$brightness', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final theme = AppThemeData.light(
          AppThemeData.createColorScheme(
            variant == AppThemeVariant.white
                ? AppSeedColors.white
                : AppSeedColors.defaultLight,
            brightness,
          ),
          compactMenuMode: false,
          variant: variant,
        );
        await _openDialog(tester, _toc(), theme: theme, textScale: 1.3);
        expect(tester.takeException(), isNull);
        expect(find.text('החל טווח'), findsOneWidget);
      });
    }
  }

  testWidgets('הדיאלוג שומר את שפת הממשק ואת כיווניותה', (tester) async {
    await _openDialog(tester, _toc(), language: SettingsLanguage.english);
    expect(find.text('Search heading range'), findsOneWidget);
    expect(find.text('From heading (inclusive)'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.byType(SearchTitleRangeDialog))),
      TextDirection.ltr,
    );
  });
}

AppDropdownField<int> _field(WidgetTester tester, String key) =>
    tester.widget<AppDropdownField<int>>(find.byKey(ValueKey(key)));

Future<void> _choose(
  WidgetTester tester, {
  required int start,
  required int end,
}) async {
  _field(tester, 'search-range-start').onSelected!(start);
  await tester.pump();
  _field(tester, 'search-range-end').onSelected!(end);
  await tester.pump();
}

Future<void> _openPaneRange(WidgetTester tester) async {
  await tester.tap(find.byIcon(OtzariaIcons.text_bullet_list_24_regular));
  await _settle(tester);
}

Future<Completer<({SearchTitleRange? range})?>> _openDialog(
  WidgetTester tester,
  List<TocEntry> toc, {
  SearchTitleRange? initialRange,
  ThemeData? theme,
  double textScale = 1,
  SettingsLanguage language = SettingsLanguage.hebrew,
}) async {
  final result = Completer<({SearchTitleRange? range})?>();
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: SettingsTextScope(
        language: language,
        child: Directionality(
          textDirection: language.textDirection,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => result.complete(
                  await showSearchTitleRangeDialog(
                    context,
                    bookTitle: 'ספר בדיקה',
                    tableOfContents: toc,
                    initialRange: initialRange,
                  ),
                ),
                child: const Text('פתח'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('פתח'));
  await _settle(tester);
  return result;
}

Future<_Harness> _pumpPane(
  WidgetTester tester, {
  String query = 'שלום',
  TextBook? book,
  List<TocEntry>? toc,
  SearchRepository? repository,
  bool complex = false,
}) async {
  final bloc = _BookBloc(_loaded(book: book, toc: toc ?? _toc()));
  final settings = StubSettingsBloc(SettingsState.initial());
  final focus = FocusNode();
  final key = GlobalKey<TextBookSearchViewState>();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await bloc.close();
    await settings.close();
    focus.dispose();
    await resetSectionSearchWorkerForTesting();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<SettingsBloc>.value(value: settings),
        ],
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: TextBookSearchView(
              key: key,
              contentLoader: () async => (bloc.state as TextBookLoaded).content,
              lines: LineScrollController(),
              focusNode: focus,
              closeLeftPaneCallback: () {},
              initialQuery: query,
              initialSearchMode: complex
                  ? SearchMode.advanced
                  : SearchMode.exact,
              initialMatchPolicy: complex
                  ? const SearchMatchPolicy(
                      proximityScope: SearchScope.sameParagraph,
                    )
                  : SearchMatchPolicy.standard,
              searchRepository: repository ?? _Repository([]),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return _Harness(bloc, key);
}

class _Harness {
  _Harness(this.bloc, this.key);
  final _BookBloc bloc;
  final GlobalKey<TextBookSearchViewState> key;
  List<int> get lines =>
      key.currentState!.searchResults.map((r) => r.index).toList();
}

class _BookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _BookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }
  void replace(TextBookLoaded state) => emit(state);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository extends SearchRepository {
  _Repository(this.results);
  final List<SearchResult> results;
  final requests = <SearchEngineRequest>[];
  @override
  Future<String> searchSnapshot() async => 'one';
  @override
  Future<void> cancelLexicalSearch(int requestId) async {}
  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async {
    requests.add(request);
    return results.skip(request.offset).take(request.limit).toList();
  }
}

List<TocEntry> _toc() {
  final root = TocEntry(text: 'ספר בדיקה', index: 0);
  final first = TocEntry(text: 'פרק ראשון', index: 2, level: 2, parent: root);
  final second = TocEntry(text: 'פרק שני', index: 6, level: 2, parent: root);
  first.children.add(
    TocEntry(text: 'כותרת חוזרת', index: 4, level: 3, parent: first),
  );
  second.children.add(
    TocEntry(text: 'כותרת חוזרת', index: 8, level: 3, parent: second),
  );
  root.children.addAll([first, second]);
  return [root];
}

TextBookLoaded _loaded({
  TextBook? book,
  List<String>? content,
  required List<TocEntry> toc,
}) => TextBookLoaded(
  book: book ?? TextBook(id: 1, title: 'ספר בדיקה', topics: 'בדיקות'),
  showLeftPane: true,
  content:
      content ??
      [
        '<h1>ספר בדיקה</h1>',
        'שלום לפני',
        '<h2>פרק ראשון</h2>',
        'שלום א',
        '<h3>כותרת חוזרת</h3>',
        'שלום ב',
        '<h2>פרק שני</h2>',
        'שלום ג',
        '<h3>כותרת חוזרת</h3>',
        'שלום ד',
      ],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: toc,
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

SearchResult _result(int line) => SearchResult(
  id: BigInt.from(line),
  title: 'ספר בדיקה',
  reference: 'שורה $line',
  text: 'שלום עולם',
  segment: BigInt.from(line),
  isPdf: false,
  filePath: 'book.txt',
  mergedCount: 1,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

/// החיפוש הליטרלי פועל ב-isolate; שעון ה-pump לבדו אינו מעביר את תשובתו.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  final pane = find.byType(SearchPaneBase, skipOffstage: false);
  do {
    if (DateTime.now().isAfter(deadline)) {
      fail('החיפוש לא הסתיים בתוך חמש שניות');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  } while (tester.binding.hasScheduledFrame ||
      (pane.evaluate().isNotEmpty &&
          tester.widget<SearchPaneBase>(pane).progressWidget != null));
}

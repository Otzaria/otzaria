import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';

import '../../../test_helpers/reader_settings_rebuilds.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

/// עזר משותף לבדיקות issue #7071 (קובץ לכל בדיקה: מטמונים סטטיים של צורת
/// הדף נשמרים בין בדיקות באותו קובץ).
///
/// issue #7071: בבא בתרא קלח. — לרש"י אין קישורים אחרי דף פא, ובצורת הדף
/// הטור שלו הציג את רש"י מדף ב (תחילת הספר) במקום לומר שאין רש"י כאן.
const _left = 'Rashi';
const _right = 'Rashbam';
const _lineCount = 1800;

List<String> _lines(String title) => [
  for (var i = 0; i < _lineCount; i++) '$title paragraph $i',
];

final _content = [for (var i = 0; i < _lineCount; i++) 'שורה $i'];

Link _link(int source, String title, int target) => Link(
  heRef: '',
  index1: source,
  path2: '$title.txt',
  index2: target,
  connectionType: LinkTypes.commentary,
  targetCategoryId: 1,
  targetFileType: 'txt',
);

/// רשב"ם מקושר לאורך כל הספר; רש"י רק לשורות [rashiSources].
List<Link> _linksWithRashiOn(Iterable<int> rashiSources) => [
  for (var i = 1; i <= _lineCount; i += 4) _link(i, _right, i),
  for (final source in rashiSources) _link(source, _left, source),
];

/// פותח את צורת הדף בשורה [initialIndex] כשלרש"י קישורים רק לשורות
/// [rashiSources], ובודק שהטור שלו אומר שאין בו פירוש כאן.
Future<void> expectNoRashiHere(
  WidgetTester tester, {
  required int initialIndex,
  required Iterable<int> rashiSources,
}) async {
  final root = Directory.systemTemp.createTempSync('7071-');
  AppPaths.debugOverrideDataRootPath(root.path);
  addTearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    LibraryProviderManager.instance.resetForTesting();
    await root.delete(recursive: true);
  });
  LibraryProviderManager.instance.resetForTesting();
  final (bloc, _) = await _pumpPageShape(
    tester,
    initialIndex: initialIndex,
    links: _linksWithRashiOn(rashiSources),
  );
  await _pumpUntil(
    tester,
    () =>
        _viewerFor(_right).evaluate().isNotEmpty &&
        !(bloc.state as TextBookLoaded).linksLoading &&
        (bloc.state as TextBookLoaded).links.isNotEmpty,
  );
  await tester.pumpAndSettle();

  final state = bloc.state as TextBookLoaded;
  expect(
    state.links.where((l) => l.path2 == '$_left.txt'),
    isEmpty,
    reason: 'אין קישורי רש"י בחלון הקישורים סביב שורה $initialIndex',
  );
  // הטור השני ממשיך כרגיל.
  expect(_viewerFor(_right), findsOneWidget);
  // הטור של רש"י אינו מציג טקסט ממקום אחר בספר...
  expect(_viewerFor(_left), findsNothing);
  expect(find.textContaining('$_left paragraph'), findsNothing);
  // ...אלא אומר שאין לו פירוש בקטע הזה.
  expect(find.text('אין $_left בקטע זה'), findsOneWidget);
}

/// האם טור רש"י אומר שאין בו פירוש, כשרש"י מקושר רק לשורה [rashiSource]:
/// פעם בפתיחה בשורה [openAt] וגלילה אל [scrollTo], ופעם בפתיחה ישירה ב-[scrollTo].
/// הקישורים נטענים מחדש רק כשהנראה מתקרב לקצה החלון, ולכן ההחלטה חייבת להיות
/// לפי שורות שבוודאות נטענו — אחרת אותו מקום מוצג אחרת לפי דרך ההגעה אליו.
Future<({bool scrolled, bool opened})> rashiEmptyScrolledVsOpened(
  WidgetTester tester, {
  required int openAt,
  required int scrollTo,
  required int rashiSource,
}) async {
  final root = Directory.systemTemp.createTempSync('7071-');
  AppPaths.debugOverrideDataRootPath(root.path);
  addTearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    LibraryProviderManager.instance.resetForTesting();
    await root.delete(recursive: true);
  });
  final links = _linksWithRashiOn([rashiSource + 1]);
  final empty = find.text('אין $_left בקטע זה');

  Future<TextBookBloc> open(int index) async {
    LibraryProviderManager.instance.resetForTesting();
    final (bloc, _) = await _pumpPageShape(
      tester,
      initialIndex: index,
      links: links,
    );
    await _pumpUntilLinksLoaded(tester, bloc);
    return bloc;
  }

  final bloc = await open(openAt);
  final lines = _tabOf(tester).lines;
  unawaited(lines.scrollToLine(scrollTo, duration: Duration.zero));
  await _pumpUntil(
    tester,
    () => (bloc.state as TextBookLoaded).visibleIndices.contains(scrollTo),
  );
  await _pumpUntilLinksLoaded(tester, bloc);
  final scrolled = empty.evaluate().isNotEmpty;

  await open(scrollTo);
  return (scrolled: scrolled, opened: empty.evaluate().isNotEmpty);
}

/// מעבר בתוך חלון טעון, מעבר כשהקישור הישן עדיין שמור, וחלון ריק לגמרי.
Future<void> expectRashiTracksWindow(WidgetTester tester) async {
  final root = Directory.systemTemp.createTempSync('7071-');
  AppPaths.debugOverrideDataRootPath(root.path);
  addTearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    LibraryProviderManager.instance.resetForTesting();
    await root.delete(recursive: true);
  });
  LibraryProviderManager.instance.resetForTesting();
  final (bloc, tab) = await _pumpPageShape(
    tester,
    initialIndex: 925,
    links: [_link(911, _left, 911), _link(1161, _left, 1161)],
  );
  final viewer = _viewerFor(_left);
  final empty = find.text('אין $_left בקטע זה');
  TextBookLoaded loaded() => bloc.state as TextBookLoaded;
  await _pumpUntil(
    tester,
    () =>
        viewer.evaluate().isNotEmpty &&
        loaded().links.isNotEmpty &&
        !loaded().linksLoading,
  );
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();

  List<int> commentaryPositions() {
    if (viewer.evaluate().isEmpty) return const [];
    final pane = tester.widget<SimpleTextViewer>(viewer);
    return pane.positionsListener!.itemPositions.value
        .map((position) => position.index)
        .toList();
  }

  Future<void> moveTo(int index) async {
    unawaited(tab.lines.scrollToLine(index, duration: Duration.zero));
    await _pumpUntil(
      tester,
      () => loaded().visibleIndices.contains(index) && !loaded().linksLoading,
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(loaded().visibleIndices, contains(index));
  }

  final initialPositions = commentaryPositions();
  await moveTo(990);
  final gapIsEmpty = empty.evaluate().isNotEmpty;
  expect(loaded().links.any((link) => link.index1 == 911), isTrue);
  await moveTo(925);
  final returnedPositions = commentaryPositions();

  await moveTo(1100);
  await _pumpUntil(
    tester,
    () => loaded().links.any((link) => link.index1 == 1161),
  );
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
  expect(loaded().links.map((link) => link.index1), containsAll([911, 1161]));
  final nextPositions = commentaryPositions();

  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final (emptyBloc, _) = await _pumpPageShape(
    tester,
    initialIndex: 1770,
    links: [_link(911, _left, 911), _link(1161, _left, 1161)],
  );
  await _pumpUntil(tester, () {
    final state = emptyBloc.state as TextBookLoaded;
    return state.shownCommentators?.contains(_left) == true &&
        !state.linksLoading &&
        (viewer.evaluate().isNotEmpty || empty.evaluate().isNotEmpty);
  });
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
  expect((emptyBloc.state as TextBookLoaded).links, isEmpty);

  expect(
    [
      if (!initialPositions.contains(910)) 'initial target missing',
      if (!gapIsEmpty) 'gap in loaded window shows commentary',
      if (!returnedPositions.contains(910)) 'return target missing',
      if (!nextPositions.contains(1160)) 'retained link overrides new target',
      if (empty.evaluate().isEmpty) 'window without links shows commentary',
    ],
    isEmpty,
  );
}

Future<void> _pumpUntilLinksLoaded(
  WidgetTester tester,
  TextBookBloc bloc,
) async {
  await _pumpUntil(
    tester,
    () =>
        _viewerFor(_right).evaluate().isNotEmpty &&
        !(bloc.state as TextBookLoaded).linksLoading &&
        (bloc.state as TextBookLoaded).links.isNotEmpty,
  );
  await tester.pumpAndSettle();
}

/// שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את טורי המפרשים; גודל גופן
/// המפרשים, שהטור הצדדי מציג, עדיין בונה אותם.
Future<void> expectCommentaryPanesIgnoreUnshownSettings(
  WidgetTester tester,
) async {
  final root = Directory.systemTemp.createTempSync('speed67-');
  AppPaths.debugOverrideDataRootPath(root.path);
  addTearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    LibraryProviderManager.instance.resetForTesting();
    await root.delete(recursive: true);
  });
  LibraryProviderManager.instance.resetForTesting();
  final settings = EmittingSettingsBloc();
  final (bloc, _) = await _pumpPageShape(
    tester,
    initialIndex: 10,
    links: _linksWithRashiOn([for (var i = 1; i <= 40; i++) i]),
    settingsBloc: settings,
  );
  await _pumpUntilLinksLoaded(tester, bloc);
  expect(_viewerFor(_left), findsOneWidget);
  expect(_viewerFor(_right), findsOneWidget);

  final rebuilds = countRebuildsUnder('_CommentaryPane');
  await saveSettingsNoReaderShows(tester, settings);
  expect(rebuilds(), 0);

  final grown = await saveSetting(
    tester,
    settings,
    rebuilds,
    (s) => s.copyWith(commentatorsFontFamily: 'QaFont'),
  );
  expect(grown, greaterThan(0));
}

TextBookTab _tabOf(WidgetTester tester) =>
    tester.widget<PageShapeScreen>(find.byType(PageShapeScreen)).tab!;

Finder _viewerFor(String title) => find.byWidgetPredicate(
  (widget) =>
      widget is SimpleTextViewer &&
      !widget.isMainText &&
      widget.bookTitle == title,
);

Future<(TextBookBloc, TextBookTab)> _pumpPageShape(
  WidgetTester tester, {
  required int initialIndex,
  required List<Link> links,
  SettingsBloc? settingsBloc,
}) async {
  tester.view.physicalSize = const Size(1800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final provider = _FakeCommentaryProvider();
  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: {
      for (final title in [_left, _right])
        BookCompositeKey.create(title: title, categoryId: 1, fileType: 'txt'):
            provider,
    },
    providers: [provider],
  );

  // כותרת לכל בדיקה: מטמוני התוכן הסטטיים נשמרים בין בדיקות לפי כותרת.
  final book = TextBook(title: 'main $initialIndex');
  final tab = TextBookTab(
    book: book,
    index: initialIndex,
    showPageShapeView: true,
  );
  tab.pageShapeLayout.setOverride(
    PageShapeTabLayout(
      commentators: const {'left': _left, 'right': _right},
      visibility: const {'bottom': false, 'bottomRight': false},
    ),
  );
  final bloc = TextBookBloc(
    initialState: TextBookInitial.named(
      book,
      initialIndex,
      false,
      const [_left, _right],
      showPageShapeView: true,
    ),
    repository: _TextBookRepository(links),
    readingPosition: tab.lines.position,
    pageShapeLayout: tab.pageShapeLayout,
    protectionLoader: (_) async => BookProtection.none,
    bookNotesLoader: (_) async => BookNotes.empty,
    quickPreviewLoader: (
      _,
      _, {
      categoryId,
      fileType,
      preferSource = BookSource.official,
    }) async => null,
  );
  final settings = settingsBloc ?? StubSettingsBloc(SettingsState.initial());
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
  final navigation = StubNavigationBloc(
    const NavigationState(currentScreen: Screen.reading),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await bloc.close();
    await settings.close();
    await notes.close();
    await tabs.close();
    await navigation.close();
    tab.dispose();
  });

  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TextBookBloc>.value(value: bloc),
        BlocProvider<SettingsBloc>.value(value: settings),
        BlocProvider<PersonalNotesBloc>.value(value: notes),
        BlocProvider<TabsBloc>.value(value: tabs),
        BlocProvider<NavigationBloc>.value(value: navigation),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: PageShapeScreen(
            openBookCallback: (_) {},
            tab: tab,
          ),
        ),
      ),
    ),
  );
  bloc.add(
    const LoadContent(
      fontSize: 18,
      showSplitView: false,
      removeNikud: false,
      loadCommentators: false,
    ),
  );
  await _pumpUntil(tester, () => bloc.state is TextBookLoaded);
  expect(bloc.state, isA<TextBookLoaded>());
  bloc.add(const UpdateAvailableCommentators([_left, _right], []));
  return (bloc, tab);
}

/// טעינת טור מפרש עוברת דרך Isolate.run, ולכן ממתינים בזמן אמת עד לתנאי.
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _TextBookRepository extends TextBookRepository {
  _TextBookRepository(this._links) : super(fileSystem: FileSystemData.instance);

  final List<Link> _links;

  @override
  Future<String> getBookContent(TextBook book) async => _content.join('\n');

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => null;

  @override
  Future<bool> supportsContinuousReadingMode(TextBook book) async => false;

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => [
    // כמו במסד: רק קישורי חלון השורות המבוקש (index1 מבוסס 1).
    for (final link in _links)
      if (link.index1 - 1 >= startIndex && link.index1 - 1 <= endIndex) link,
  ];
}

class _FakeCommentaryProvider extends Fake implements LibraryProvider {
  @override
  String get displayName => 'Fake';

  @override
  bool get isInitialized => true;

  @override
  int get priority => 0;

  @override
  String get providerId => 'fake';

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];

  @override
  Future<Set<String>> getAvailableBookTitles() async => {
    '$_left|1|txt',
    '$_right|1|txt',
  };

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => _lines(title).join('\n');

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];

  @override
  Future<String> getLinkContent(Link link) async => '';

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      true;

  @override
  Future<void> initialize() async {}
}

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

import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

/// תשתית משותפת לבדיקות סמני העוגן בצורת הדף (#7015, #7846): טור בלי
/// חלוקה לקטעים, ושני מפרשים שמקושרים לסמנים שבתוכו.
const _mainTitle = 'main';
const markersLeft = 'Magen Avraham';
const markersRight = 'Taz';
const _lineCount = 1800;

/// שורה 18 היא סימן שלם בפסקה אחת (כמו הטור), ובה סמני עוגן כל 300 תווים.
const markersLongLine = 18;
const markerStep = 300;
const markerCount = 18;

List<String> _lines(String title) => [
  for (var i = 0; i < _lineCount; i++) '$title paragraph $i: שבת ' * 8,
];

final markersContent = [
  for (var i = 0; i < _lineCount; i++)
    if (i == markersLongLine) 'שבת קודש ' * 600 else 'סעיף $i',
];

int markerCommentaryLine(int k) => 300 + k * 10;

final _links = [
  for (var i = 1; i <= 60; i++)
    if (i != markersLongLine + 1) ...[
      _link(i, markersLeft, i * 8),
      _link(i, markersRight, i * 8),
    ],
  for (var k = 0; k < markerCount; k++) ...[
    _link(
      markersLongLine + 1,
      markersLeft,
      markerCommentaryLine(k),
      anchor: k * markerStep,
    ),
    _link(
      markersLongLine + 1,
      markersRight,
      markerCommentaryLine(k),
      anchor: k * markerStep,
    ),
  ],
];

Link _link(int source, String title, int target, {int? anchor}) => Link(
  heRef: '',
  index1: source,
  path2: '$title.txt',
  index2: target,
  connectionType: LinkTypes.commentary,
  targetCategoryId: 1,
  targetFileType: 'txt',
  anchorStart: anchor,
  anchorLabel: anchor == null ? null : 'א',
);

/// ספריית נתונים זמנית ומנהל ספקים נקי לבדיקה אחת.
void useTempMarkersDataRoot(String prefix) {
  final root = Directory.systemTemp.createTempSync(prefix);
  AppPaths.debugOverrideDataRootPath(root.path);
  addTearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    LibraryProviderManager.instance.resetForTesting();
    await root.delete(recursive: true);
  });
  LibraryProviderManager.instance.resetForTesting();
}

Finder markersCommentaryViewer() => find.byWidgetPredicate(
  (widget) => widget is SimpleTextViewer && !widget.isMainText,
);

Future<(TextBookBloc, TextBookTab)> pumpMarkersPageShape(
  WidgetTester tester,
) async {
  tester.view.physicalSize = const Size(1800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final provider = _FakeCommentaryProvider();
  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: {
      for (final title in [markersLeft, markersRight])
        BookCompositeKey.create(title: title, categoryId: 1, fileType: 'txt'):
            provider,
    },
    providers: [provider],
  );

  final book = TextBook(title: _mainTitle);
  final tab = TextBookTab(book: book, index: 0, showPageShapeView: true);
  tab.pageShapeLayout.setOverride(
    PageShapeTabLayout(
      commentators: const {'left': markersLeft, 'right': markersRight},
      visibility: const {'bottom': false, 'bottomRight': false},
    ),
  );
  final bloc = TextBookBloc(
    initialState: TextBookInitial.named(
      book,
      0,
      false,
      const [markersLeft, markersRight],
      showPageShapeView: true,
    ),
    repository: _TextBookRepository(),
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
  final settings = StubSettingsBloc(SettingsState.initial());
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
  await pumpMarkersUntil(tester, () => bloc.state is TextBookLoaded);
  expect(bloc.state, isA<TextBookLoaded>());
  bloc.add(const UpdateAvailableCommentators([markersLeft, markersRight], []));
  return (bloc, tab);
}

/// טעינת טור מפרש עוברת דרך Isolate.run, ולכן ממתינים בזמן אמת עד לתנאי.
/// הסמן שקו הסנכרון (שליש התצוגה) עובר בו בתוך הסימן הארוך.
int markerAtSyncLine(TextBookTab tab) {
  final paragraph = tab.lines.positionsListener.itemPositions.value.firstWhere(
    (p) => p.index == markersLongLine,
  );
  final passed =
      (1 / 3 - paragraph.itemLeadingEdge) /
      (paragraph.itemTrailingEdge - paragraph.itemLeadingEdge);
  return (passed * markersContent[markersLongLine].length).floor() ~/
      markerStep;
}

/// שורת המפרש (1-based) שבקו הסנכרון, בשני הטורים.
void expectMarkersCommentaryTarget(
  WidgetTester tester,
  Matcher target, {
  String reason = '',
}) {
  for (final name in [markersLeft, markersRight]) {
    final positions = tester
        .widgetList<SimpleTextViewer>(markersCommentaryViewer())
        .firstWhere((w) => w.bookTitle == name)
        .positionsListener!
        .itemPositions
        .value;
    final atLine = positions
        .where((p) => p.itemLeadingEdge <= 1 / 3 && p.itemTrailingEdge > 1 / 3)
        .map((p) => p.index + 1)
        .firstOrNull;
    expect(atLine, target, reason: '$name $reason positions=$positions');
  }
}

Future<void> pumpMarkersUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _TextBookRepository extends TextBookRepository {
  _TextBookRepository() : super(fileSystem: FileSystemData.instance);

  @override
  Future<String> getBookContent(TextBook book) async =>
      markersContent.join('\n');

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
  }) async => _links;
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
    '$markersLeft|1|txt',
    '$markersRight|1|txt',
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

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
import 'package:otzaria/settings/engine/app_settings_store.dart';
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
import 'package:otzaria/text_display/text_display_exports.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

const _mainTitle = 'main';
const _left = 'Magen Avraham';
const _right = 'Taz';
const _lineCount = 1800;

/// שורה 18 היא סימן שלם בפסקה אחת (כמו הטור), ובה סמני עוגן כל 300 תווים.
const _longLine = 18;
const _markerStep = 300;
const _markerCount = 18;

List<String> _lines(String title) => [
  for (var i = 0; i < _lineCount; i++) '$title paragraph $i: שבת ' * 8,
];

final _content = [
  for (var i = 0; i < _lineCount; i++)
    if (i == _longLine) 'שבת קודש ' * 600 else 'סעיף $i',
];

int _markerTarget(int k) => 300 + k * 10;

final _links = [
  for (var i = 1; i <= 60; i++)
    if (i != _longLine + 1) ...[
      _link(i, _left, i * 8),
      _link(i, _right, i * 8),
    ],
  for (var k = 0; k < _markerCount; k++) ...[
    _link(_longLine + 1, _left, _markerTarget(k), anchor: k * _markerStep),
    _link(_longLine + 1, _right, _markerTarget(k), anchor: k * _markerStep),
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'Inside a long paragraph the columns follow the inline marker already read (#7015)',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('7015-markers-');
      AppPaths.debugOverrideDataRootPath(root.path);
      addTearDown(() async {
        AppPaths.debugOverrideDataRootPath(null);
        LibraryProviderManager.instance.resetForTesting();
        await root.delete(recursive: true);
      });
      LibraryProviderManager.instance.resetForTesting();
      final (bloc, tab) = await _pumpPageShape(tester);
      await _pumpUntil(
        tester,
        () => _commentaryViewer().evaluate().length == 2,
      );
      final main = find.byWidgetPredicate(
        (w) => w is SimpleTextViewer && w.isMainText,
      );
      for (final dy in [-500.0, -700.0]) {
        await tester.drag(main, Offset(0, dy));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
      }

      // היכן קו הסנכרון (שליש התצוגה) עובר בתוך הפסקה, לפי גובה הפריט.
      final paragraph = tab.lines.positionsListener.itemPositions.value
          .firstWhere((p) => p.index == _longLine);
      final passed =
          (1 / 3 - paragraph.itemLeadingEdge) /
          (paragraph.itemTrailingEdge - paragraph.itemLeadingEdge);
      final offset = (passed * _content[_longLine].length).floor();
      final k = offset ~/ _markerStep;
      // הקו באמצע הסימן, רחוק מהסמן הראשון ומהאחרון.
      expect(
        k,
        inInclusiveRange(2, _markerCount - 3),
        reason: 'passed=$passed',
      );

      void expectCommentaryTarget(Matcher target) {
        for (final name in [_left, _right]) {
          final positions = tester
              .widgetList<SimpleTextViewer>(_commentaryViewer())
              .firstWhere((w) => w.bookTitle == name)
              .positionsListener!
              .itemPositions
              .value;
          final atLine = positions
              .where(
                (p) => p.itemLeadingEdge <= 1 / 3 && p.itemTrailingEdge > 1 / 3,
              )
              .map((p) => p.index + 1)
              .firstOrNull;
          expect(
            atLine,
            target,
            reason: '$name offset=$offset positions=$positions',
          );
        }
      }

      final markerTarget = inInclusiveRange(
        _markerTarget(k - 1),
        _markerTarget(k + 1),
      );
      expectCommentaryTarget(markerTarget);

      bloc.add(
        const ApplyDisplayPatch(
          target: TextTarget.body,
          patch: TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        (bloc.state as TextBookLoaded).bodyDisplayProfile.showAnchorMarkers,
        isFalse,
      );
      expectCommentaryTarget(equals(_markerTarget(0)));

      bloc.add(
        const ApplyDisplayPatch(
          target: TextTarget.body,
          patch: TextDisplayPatch(anchorMarkers: MarkVisibility.show),
        ),
      );
      await tester.pumpAndSettle();
      expectCommentaryTarget(markerTarget);
    },
  );
}

Finder _commentaryViewer() => find.byWidgetPredicate(
  (widget) => widget is SimpleTextViewer && !widget.isMainText,
);

Future<(TextBookBloc, TextBookTab)> _pumpPageShape(
  WidgetTester tester,
) async {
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

  final book = TextBook(title: _mainTitle);
  final tab = TextBookTab(book: book, index: 0, showPageShapeView: true);
  tab.pageShapeLayout.setOverride(
    PageShapeTabLayout(
      commentators: const {'left': _left, 'right': _right},
      visibility: const {'bottom': false, 'bottomRight': false},
    ),
  );
  final bloc = TextBookBloc(
    initialState: TextBookInitial.named(
      book,
      0,
      false,
      const [_left, _right],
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
  _TextBookRepository() : super(fileSystem: FileSystemData.instance);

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

import 'dart:io';
import 'dart:convert';
import 'dart:async';

import 'package:otzaria/core/diagnostics/app_context_snapshot.dart';
import 'package:otzaria/app_report/services/page_shape_sync_diagnostics.dart';

import 'package:otzaria/text_book/view/page_shape/utils/commentary_sync_helper.dart';

import 'package:flutter/material.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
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
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

late List<dynamic> _books;
late List<String> _content, _names;
late List<Link> _links;
late _TestTextBookBloc _activeBloc;
late TextBookTab _activeTab;
const _columns = ['left', 'right', 'bottom', 'bottomRight'];
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fixture = Platform.environment['OTZARIA_SYNC_REPRO_DATA'];
    final data = fixture == null
        ? <String, Object>{
            'books': [
              for (final (id, title) in [
                (382, 'main'),
                (3839, 'Magen Avraham'),
                (3843, 'Taz'),
              ])
                {
                  'id': id,
                  'title': title,
                  'lines': [
                    for (var i = 0; i < 1800; i++)
                      '$title paragraph $i: \u05e9\u05d1\u05ea ' * 8,
                  ],
                },
            ],
            'links': [
              for (var i = 1; i <= 1400; i++) ...[
                [i, 3839, i],
                [i, 3843, (i * 1.2).floor()],
              ],
            ],
          }
        : jsonDecode(File(fixture).readAsStringSync()) as Map;
    _books = data['books'] as List;
    _content = List<String>.from(_books[0]['lines'] as List);
    _names = [for (final b in _books.skip(1)) b['title'] as String];
    _links = [
      for (final l in data['links'] as List)
        Link(
          heRef: '',
          index1: l[0] as int,
          path2: '${_books.firstWhere((b) => b['id'] == l[1])['title']}.txt',
          index2: l[2] as int,
          connectionType: LinkTypes.commentary,
          targetCategoryId: 1,
          targetFileType: 'txt',
        ),
    ];
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });
  testWidgets(
    '6078: partial main content and active search keep both commentaries following after manual scroll',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('6078-repro-');
      AppPaths.debugOverrideDataRootPath(root.path);
      addTearDown(() async {
        AppPaths.debugOverrideDataRootPath(null);
        LibraryProviderManager.instance.resetForTesting();
        await root.delete(recursive: true);
      });
      LibraryProviderManager.instance.resetForTesting();
      final provider = _FakeCommentaryProvider(_names[0]);
      await _pumpPageShape(
        tester,
        provider,
        bookTitle: _books[0]['title'] as String,
        columns: const {'left', 'right'},
      );
      await _pumpUntil(
        tester,
        () => _commentaryViewer().evaluate().length == 2,
      );
      expect(_commentaryViewer(), findsNWidgets(2));
      SimpleTextViewer viewer(String title) => tester
          .widgetList<SimpleTextViewer>(_commentaryViewer())
          .firstWhere((w) => w.bookTitle == title);
      var captures = 0;
      final probe = Object();
      _activeTab.pageShapeSyncDiagnostics.register(probe, () {
        captures++;
        return {'probe': true};
      });
      addTearDown(() => _activeTab.pageShapeSyncDiagnostics.unregister(probe));
      for (final target
          in (Platform.environment['OTZARIA_SYNC_REPRO_DATA'] == null
              ? [200, 500, 800, 1000, 800, 500, 200]
              : [2063, 2507, 2948, 4087, 2948, 2507, 2063])) {
        _activeBloc.add(SelectSearchResult(target));
        await tester.pump();
        unawaited(_activeTab.lines.jumpToLine(target));
        await tester.pump();
        // The arriving range fills only the requested window, leaving the rest unloaded.
        final s = _activeBloc.state as TextBookLoaded;
        final loaded = [
          for (var i = 0; i < _content.length; i++)
            i < 250 || (i >= target - 80 && i <= target + 180),
        ];
        _activeBloc.publish(
          s.copyWith(
            content: [
              for (var i = 0; i < _content.length; i++)
                loaded[i] ? _content[i] : '',
            ],
            loadedLineFlags: loaded,
            contentVersion: s.contentVersion + 1,
            visibleIndices: [target],
          ),
        );
        await tester.pumpAndSettle();
        for (final name in _names) {
          final expected =
              CommentarySyncIndex(_links.where((l) => l.path2 == '$name.txt'))
                  .targetIndexFor(
                    CommentarySyncHelper.getLogicalIndex(target, _content),
                  )!;
          final positions = viewer(name).positionsListener!.itemPositions.value;
          expect(
            positions.any(
              (p) =>
                  p.index == expected &&
                  (p.itemLeadingEdge - 1 / 3).abs() < .03,
            ),
            isTrue,
            reason:
                '$name target=$target expected=$expected positions=$positions',
          );
        }
        final taz = viewer(_names[1]);
        final before = taz.positionsListener!.itemPositions.value
            .map((p) => p.index)
            .toSet();
        await tester.drag(find.byWidget(taz), const Offset(0, -350));
        await tester.pumpAndSettle();
        final after = taz.positionsListener!.itemPositions.value
            .map((p) => p.index)
            .toSet();
        expect(
          after,
          isNot(equals(before)),
          reason: 'manual scroll must actually move Taz',
        );
        _activeBloc.publish(
          (_activeBloc.state as TextBookLoaded).copyWith(
            contentVersion: target + 10000,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          taz.positionsListener!.itemPositions.value
              .map((p) => p.index)
              .toSet(),
          after,
          reason: 'background state must preserve manual scroll',
        );
        _activeBloc.publish(
          (_activeBloc.state as TextBookLoaded).copyWith(
            clearSelectedIndex: true,
            clearSearchResultNavigation: true,
          ),
        );
        await tester.pumpAndSettle();
        final main = find.byWidgetPredicate(
          (w) => w is SimpleTextViewer && w.isMainText,
        );
        await tester.drag(main, const Offset(0, -650));
        await tester.pumpAndSettle();
        final reference = _activeTab.lines.lineCrossingViewport(1 / 3)!;
        for (final name in _names) {
          final expected =
              CommentarySyncIndex(_links.where((l) => l.path2 == '$name.txt'))
                  .targetIndexFor(
                    CommentarySyncHelper.getLogicalIndex(reference, _content),
                  )!;
          final positions = viewer(name).positionsListener!.itemPositions.value;
          expect(
            positions.any(
              (p) =>
                  p.index == expected &&
                  p.itemLeadingEdge < 1 &&
                  p.itemTrailingEdge > 0,
            ),
            isTrue,
            reason:
                'main manual scroll: $name source=$reference target=$expected positions=$positions',
          );
        }
      }
      expect(
        captures,
        0,
        reason: 'scrolling and search must not capture diagnostics',
      );
      final taz = viewer(_names[1]);
      final before = [
        for (final p in taz.positionsListener!.itemPositions.value)
          (p.index, p.itemLeadingEdge, p.itemTrailingEdge),
      ];
      final report = describeReadingSync(
        TabsState(tabs: [_activeTab], currentTabIndex: 0),
      )!;
      final readers = report['readers'] as List;
      final panes = (readers.single as Map)['panes'] as List;
      expect(panes, hasLength(3));
      expect(captures, 1);
      for (final pane in panes.cast<Map>().where((p) => p['column'] != null)) {
        expect(pane['attached'], true);
        expect(pane['lastRequestedTarget'], isA<int>());
        expect(
          pane['positions'] as List,
          hasLength(lessThanOrEqualTo(PageShapeSyncDiagnostics.maxPositions)),
        );
        expect(
          pane['mainVisibleIndices'] as List,
          hasLength(lessThanOrEqualTo(PageShapeSyncDiagnostics.maxPositions)),
        );
        expect(
          pane['loadedRanges'] as List,
          hasLength(lessThanOrEqualTo(PageShapeSyncDiagnostics.maxRanges)),
        );
      }
      final bytes = utf8.encode(jsonEncode(report)).length;
      expect(bytes, lessThan(16 * 1024));
      final readsBeforeCapture = provider.reads;
      expect(jsonEncode(report), isNot(contains(_names[0])));
      final clock = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        _activeTab.pageShapeSyncDiagnostics.collect();
      }
      clock.stop();
      expect(
        provider.reads,
        readsBeforeCapture,
        reason: "capturing must not read book data",
      );
      expect([
        for (final p in taz.positionsListener!.itemPositions.value)
          (p.index, p.itemLeadingEdge, p.itemTrailingEdge),
      ], before);
      debugPrint(
        'readingSync: $bytes bytes; 1000 captures ${clock.elapsedMicroseconds} us',
      );
      final textGate = provider.textGate = Completer<void>();
      viewer(_names.first).onSwitchCommentator!(_names.last);
      await tester.pump();
      try {
        final duringSwitch =
            (_activeTab.pageShapeSyncDiagnostics.collect()['panes'] as List)
                .cast<Map>()
                .singleWhere((pane) => pane['column'] == 'left');
        expect(duringSwitch['loading'], isTrue);
        expect(duringSwitch['bookId'], isNull);
        expect(duringSwitch['lastRequestedTarget'], isNull);
        expect(duringSwitch['positions'], isNull);
      } finally {
        textGate.complete();
      }
      _activeTab.pageShapeSyncDiagnostics.unregister(probe);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(_activeTab.pageShapeSyncDiagnostics.collect()['paneCount'], 0);
    },
  );
}

Finder _commentaryViewer() => find.byWidgetPredicate(
  (widget) => widget is SimpleTextViewer && !widget.isMainText,
);

Future<void> _pumpPageShape(
  WidgetTester tester,
  _FakeCommentaryProvider provider, {
  required String bookTitle,
  Set<String> columns = const {'right'},
}) async {
  final commentator = _names.first;
  tester.view.physicalSize = const Size(1800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: {
      for (final commentator in _names)
        BookCompositeKey.create(
          title: commentator,
          categoryId: 1,
          fileType: 'txt',
        ): provider,
    },
    providers: [provider],
  );

  await PageShapeSettingsManager.saveConfiguration(
    bookTitle,
    {
      for (final c in _columns)
        c: c == 'left'
            ? _names[0]
            : c == 'right'
            ? _names[1]
            : null,
    },
    columnVisibility: {
      for (final c in _columns) c: c == 'left' || c == 'right',
    },
  );
  final book = TextBook(title: bookTitle);
  final bloc = _TestTextBookBloc(_state(book, commentator));
  _activeBloc = bloc;
  final settings = StubSettingsBloc(SettingsState.initial());
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
  _activeTab = tab;
  void onPosition() {
    final position = tab.lines.position.value;
    if (position != null) {
      bloc.add(UpdateVisibleIndecies(position.visibleLines));
    }
  }

  tab.lines.position.addListener(onPosition);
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
    tab.lines.position.removeListener(onPosition);
    tab.dispose();
  });

  await tester.pumpWidget(const SizedBox.shrink());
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
            defaultsLoader: (book, available) async => (
              commentators: <String, String?>{
                for (final c in _columns)
                  c: c == 'left'
                      ? _names[0]
                      : c == 'right'
                      ? _names[1]
                      : null,
              },
              visibility: <String, bool>{
                for (final c in _columns) c: columns.contains(c),
              },
            ),
          ),
        ),
      ),
    ),
  );
  await _pumpUntil(
    tester,
    () => find
        .byWidgetPredicate((w) => w is SimpleTextViewer && w.isMainText)
        .evaluate()
        .isNotEmpty,
  );
  await tester.pump();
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

TextBookLoaded _state(TextBook book, String commentator) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: [
    for (var i = 0; i < _content.length; i++) i < 250 ? _content[i] : '',
  ],
  loadedLineFlags: [for (var i = 0; i < _content.length; i++) i < 250],
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: _names,
  availableCommentators: _names,
  commentatorGroups: const [],
  commentatorsLoaded: true,
  links: _links,
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '\u05e9\u05d1\u05ea',
  searchResultLines: Platform.environment['OTZARIA_SYNC_REPRO_DATA'] == null
      ? {200, 500, 800, 1000}
      : {4087, 2507, 2948, 2063},
);

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  int _request = 0;
  void publish(TextBookLoaded state) => emit(state);
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {
      if (event is UpdateVisibleIndecies) {
        final s = state as TextBookLoaded;
        emit(s.copyWith(visibleIndices: event.visibleIndecies));
      }
      if (event is SelectSearchResult) {
        final s = state as TextBookLoaded;
        emit(
          s.copyWith(
            selectedIndex: event.index,
            searchResultNavigation: (
              line: event.index!,
              requestId: ++_request,
              isInitial: false,
            ),
          ),
        );
      }
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCommentaryProvider extends Fake implements LibraryProvider {
  _FakeCommentaryProvider(this.title);

  final String title;
  int textFailures = 0;
  int reads = 0;
  bool missing = false;
  Completer<void>? textGate;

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
    for (final name in _names) '$name|1|txt',
  };

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async {
    reads++;
    await textGate?.future;
    if (textFailures > 0) {
      textFailures--;
      throw const DbReadWorkerBusy('test commentary load');
    }
    if (missing) return null;
    return (_books.firstWhere((b) => b['title'] == title)['lines'] as List)
        .join('\n');
  }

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

import 'dart:async';
import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_fixed_page_events.dart';
import 'package:otzaria/plugins/services/plugin_lazy_activation_service.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/models/fixed_page_presentation.dart';
import 'package:otzaria/tzurat_hadaf/models/fixed_page_session.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _MockHistoryBloc extends Mock implements HistoryBloc {}

class _MockNavigationBloc extends Mock implements NavigationBloc {}

class _MockCalendarCubit extends Mock implements CalendarCubit {}

class _MockWorkspaceBloc extends Mock implements WorkspaceBloc {}

class _MockSearchRepository extends Mock implements SearchRepository {}

class _MockPersonalNotesRepository extends Mock
    implements PersonalNotesRepository {}

class _MockBookOpenCoordinator extends Mock implements BookOpenCoordinator {}

class _StubTabsBloc extends Mock implements TabsBloc {
  TabsState currentState = TabsState.initial();

  @override
  TabsState get state => currentState;
}

const _tract = 'ברכות';
const _protectedBookId = 2;
const _protectedText = ' את שמע';

DafPage _page(String stem, {List<DafElement> extra = const []}) => DafPage(
  tract: _tract,
  page: stem,
  width: 600,
  height: 900,
  boldEm: 1,
  leadEm: 1,
  sources: const ['ברכות ב.'],
  sourceDetails: const [
    DafTextSource(ref: 'ברכות ב.', title: 'ברכות', lineIndex: 4),
  ],
  elements: [
    DafElement(
      classes: const ['line', 'g'],
      right: 10,
      top: 10,
      width: 80,
      height: 5,
      fontSize: 3,
      runs: const [
        DafRun('מאימתי קורין', [], DafRunSource(0, 0)),
        DafRun(_protectedText, [], DafRunSource(0, 2)),
      ],
    ),
    ...extra,
  ],
);

/// כותרת בלי זרם ושורת "תופסת": אין להן זרם בחירה, ובכל זאת עוגן מקור.
final _unstreamed = [
  DafElement(
    classes: const ['head'],
    right: 10,
    top: 20,
    width: 80,
    height: 5,
    fontSize: 3,
    runs: const [DafRun('פרק ראשון', [], DafRunSource(0, 5))],
  ),
  DafElement(
    classes: const ['line', 'catch'],
    right: 10,
    top: 30,
    width: 20,
    height: 5,
    fontSize: 3,
    runs: const [DafRun('מאימתי', [], DafRunSource(0, 0))],
  ),
];

const _stems = ['ב-א', 'ב-ב'];

DafSourceCoverage _coverage([DafPage Function(String) build = _page]) =>
    DafSourceCoverage({
      for (final stem in _stems)
        DafSourceCoverage.pageKey(_tract, stem): [
          for (final (e, el) in build(stem).elements.indexed)
            for (final (i, run) in el.runs.indexed)
              DafCoveredRun(
                e,
                i,
                DafSourceCoverage.textHash(run.text),
                source: DafCoveredSource(
                  run.text == _protectedText ? _protectedBookId : 1,
                  run.text == _protectedText ? 'ספר מוגן' : 'ברכות',
                  4,
                  4,
                  'content',
                ),
              ),
        ],
    });

class _PageSource implements TalmudDafPageSource, DafPresentedPages {
  _PageSource([
    this.build = _page,
    this.loadPage,
    this.stems = _stems,
    this.side = DafFirstSide.left,
  ]);

  final DafFirstSide side;

  @override
  FixedPagePresentation presentation(String tract) =>
      FixedPagePresentation(firstSide: side);

  final DafPage Function(String) build;
  final Future<DafPage> Function(String)? loadPage;
  final List<String> stems;

  @override
  List<DafTract> get tracts => [DafTract(_tract, 0, stems.length)];

  @override
  List<DafPageRef> pages(String tract) => [
    for (final (i, stem) in stems.indexed) DafPageRef(_tract, stem, i),
  ];

  @override
  Future<DafPage> load(DafPageRef ref) async {
    final loader = loadPage;
    return loader == null ? build(ref.page) : await loader(ref.page);
  }
}

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: 'test.plugin',
  name: 'Test Plugin',
  version: '1.0.0',
  installPath: '/',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'test.plugin',
    name: 'Test Plugin',
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.x',
    permissions: const ['reader.fixed_page'],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'Test Plugin',
    toolTabOrder: 1,
    defaultPinned: true,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

Matcher _codedError(String code) => throwsA(
  isA<Exception>().having((e) => e.toString(), 'message', contains(code)),
);

TextBookTab _tab({bool fixedPage = true}) {
  final tab = TextBookTab(book: TextBook(title: 'ברכות'), index: 0);
  tab.bloc.emit(
    TextBookLoaded.initial(
      book: tab.book,
      index: tab.index,
      showLeftPane: false,
      splitView: false,
    ).copyWith(content: const ['שורה'], showFixedPageView: fixedPage),
  );
  return tab;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _StubTabsBloc tabsBloc;
  final readers = <DafReaderCommands>[];
  final navigation = <String>[];

  PluginBridgeAdapter adapter() => PluginBridgeAdapter(
    _plugin(),
    dependencies: PluginBridgeDependencies(
      historyBloc: _MockHistoryBloc(),
      tabsBloc: tabsBloc,
      navigationBloc: _MockNavigationBloc(),
      calendarCubit: _MockCalendarCubit(),
      workspaceBloc: _MockWorkspaceBloc(),
      searchRepository: _MockSearchRepository(),
      personalNotesRepository: _MockPersonalNotesRepository(),
      bookOpenCoordinator: _MockBookOpenCoordinator(),
      bookmarkBloc: BookmarkBloc(BookmarkRepository()),
      themePayloadBuilder: () => <String, dynamic>{},
      showConfirmDialog: ({required title, required content}) async => true,
      showWarningDialog: ({
        required title,
        required content,
        required subtitle,
      }) async => true,
    ),
    pluginRepository: PluginRegistryRepository(),
  );

  Future<dynamic> call(String action, [Map<String, dynamic>? args]) =>
      adapter().execute('reader', action, args ?? {});

  FixedPageVolume volume({
    DafSourceCoverage? coverage,
    bool covered = true,
    BookProtection base = BookProtection.none,
    TextBook? selectedBook,
    DafPage Function(String) build = _page,
    TextDisplayProfile? Function()? displayProfile,
    Future<DafPage> Function(String)? loadPage,
    List<String> stems = _stems,
    DafFirstSide side = DafFirstSide.left,
  }) {
    final source = _PageSource(build, loadPage, stems, side);
    return FixedPageVolume(
      tract: _tract,
      pages: source.pages(_tract),
      source: source,
      coverage: covered ? coverage ?? _coverage(build) : null,
      labelOf: (stem) => TalmudDafPosition.fromStem(stem)!.tocLabel,
      style: () async => const DafStyle(),
      baseProtection: () => base,
      displayProfile: displayProfile,
      selectedBook: selectedBook,
      resolveSource: (s) async => s.bookId == _protectedBookId
          ? const BookProtection(level: 1)
          : BookProtection.none,
    );
  }

  FixedPageReaderSession open(
    TextBookTab tab, {
    DafSourceCoverage? coverage,
    bool covered = true,
    BookProtection base = BookProtection.none,
    TextBook? selectedBook,
    DafPage Function(String) build = _page,
    TextDisplayProfile? Function()? displayProfile,
    String stem = 'ב-א',
  }) {
    final reader = DafReaderCommands()..register(tab);
    readers.add(reader);
    reader.attachNavigation(
      first: () => navigation.add('first'),
      previous: () => navigation.add('previous'),
      next: () => navigation.add('next'),
      last: () => navigation.add('last'),
    );
    final session = reader.fixedPage;
    session.attachVolume(
      volume(
        coverage: coverage,
        covered: covered,
        base: base,
        selectedBook: selectedBook,
        build: build,
        displayProfile: displayProfile,
      ),
      goTo: navigation.add,
    );
    final ref = TalmudDafRef(_tract, stem);
    session.reportVisible(ref, [ref]);
    tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);
    return session;
  }

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    tabsBloc = _StubTabsBloc();
    navigation.clear();
  });

  tearDown(() {
    for (final r in readers) {
      r.dispose();
    }
    readers.clear();
    FixedPageReaderSession.onChanged = null;
  });

  group('reader.getFixedPageInfo', () {
    test('ללא חלונית קריאה — לא זמין ולא פעיל', () async {
      final info = await call('getFixedPageInfo') as Map<String, dynamic>;
      expect(info['available'], isFalse);
      expect(info['active'], isFalse);
      expect(info['ready'], isFalse);
      expect(info['currentPage'], isNull);
    });

    test('בתצוגת טקסט — לא פעיל, ושאר המתודות unsupported', () async {
      tabsBloc.currentState = TabsState(
        tabs: [_tab(fixedPage: false)],
        currentTabIndex: 0,
      );
      final info = await call('getFixedPageInfo') as Map<String, dynamic>;
      expect(info['active'], isFalse);
      expect(info['bookId'], 'ברכות');
      expect(call('getFixedPageLayout'), _codedError('error.unsupported'));
      expect(
        call('goToFixedPage', {'step': 1}),
        _codedError('error.unsupported'),
      );
      expect(call('getFixedPagePages'), _codedError('error.unsupported'));
    });

    test('פעיל אך עדיין נטען — unavailable', () async {
      tabsBloc.currentState = TabsState(tabs: [_tab()], currentTabIndex: 0);
      final info = await call('getFixedPageInfo') as Map<String, dynamic>;
      expect(info['active'], isTrue);
      expect(info['ready'], isFalse);
      expect(call('getFixedPageLayout'), _codedError('error.unavailable'));
    });

    test('מהדורה, עמוד נוכחי ועמודים גלויים', () async {
      open(_tab());
      final info = await call('getFixedPageInfo') as Map<String, dynamic>;
      expect(info['available'], isTrue);
      expect(info['ready'], isTrue);
      expect(info['pageCount'], 2);
      expect(info['edition'], {
        'id': null,
        'name': null,
        'volume': _tract,
        'rendererVersion': kDafRendererVersion,
        'maxPageFormatVersion': kDafMaxPageFormatVersion,
      });
      expect(info['currentPage'], {
        'index': 0,
        'stem': 'ב-א',
        'label': 'דף ב.',
        'daf': 2,
        'amud': 'a',
      });
      expect(info['visiblePages'], hasLength(1));
    });
  });

  group('reader.getFixedPagePages', () {
    test('עמוד אחר עמוד, עם hasMore', () async {
      open(_tab());
      final first =
          await call('getFixedPagePages', {'limit': 1}) as Map<String, dynamic>;
      expect(first['total'], 2);
      expect(first['hasMore'], isTrue);
      expect((first['pages'] as List).single['stem'], 'ב-א');
      final rest = await call('getFixedPagePages', {
        'offset': 1,
      }) as Map<String, dynamic>;
      expect((rest['pages'] as List).single['stem'], 'ב-ב');
      expect(rest['hasMore'], isFalse);
    });

    test('limit מחוץ לתחום — invalid_params', () {
      open(_tab());
      expect(
        call('getFixedPagePages', {'limit': 501}),
        _codedError('error.invalid_params'),
      );
      expect(
        call('getFixedPagePages', {'offset': -1}),
        _codedError('error.invalid_params'),
      );
    });
  });

  group('reader.goToFixedPage', () {
    test('לפי דף ועמוד, גזע ואינדקס', () async {
      open(_tab());
      expect(await call('goToFixedPage', {'daf': 2, 'amud': 'b'}), isTrue);
      expect(await call('goToFixedPage', {'stem': 'ב-א'}), isTrue);
      expect(await call('goToFixedPage', {'index': 1}), isTrue);
      expect(navigation, ['ב-ב', 'ב-א', 'ב-ב']);
    });

    test('הבא והקודם דרך פקודות הקורא; בקצה מחזיר false', () async {
      final session = open(_tab());
      const first = TalmudDafRef(_tract, 'ב-א');
      const last = TalmudDafRef(_tract, 'ב-ב');
      session.reportVisible(first, [first, last]);
      expect(await call('goToFixedPage', {'step': -1}), isFalse);
      expect(await call('goToFixedPage', {'step': 1}), isTrue);
      expect(navigation, ['next']);
    });

    test('הצד הראשון של הכרך קובע אם יש כפולה נוספת', () {
      final reader = DafReaderCommands();
      readers.add(reader);
      reader.attachNavigation(
        first: () {},
        previous: () {},
        next: () => navigation.add('next'),
        last: () {},
      );
      reader.report(layout: DafBookLayout.cover, scale: 1);
      const first = TalmudDafRef(_tract, 'ב-א');
      for (final (side, moves) in [
        (DafFirstSide.right, false),
        (DafFirstSide.left, true),
      ]) {
        final session = FixedPageReaderSession(reader)
          ..attachVolume(volume(side: side), goTo: navigation.add)
          ..reportVisible(first, [first]);
        addTearDown(session.dispose);
        expect(session.step(1), moves, reason: side.name);
      }
      expect(navigation, ['next']);
    });

    test('עמוד שאינו בכרך — not_found; פרמטרים שגויים — invalid_params', () {
      open(_tab());
      expect(
        call('goToFixedPage', {'stem': 'ק-א'}),
        _codedError('error.not_found'),
      );
      expect(
        call('goToFixedPage', {'index': 2}),
        _codedError('error.not_found'),
      );
      for (final args in [
        <String, dynamic>{},
        {'stem': 'ב-א', 'index': 0},
        {'step': 2},
        {'step': 1, 'daf': 2},
        {'amud': 'a'},
        {'daf': 2, 'amud': 'c'},
        {'daf': 0},
        {'index': 1.5},
      ]) {
        expect(
          call('goToFixedPage', args),
          _codedError('error.invalid_params'),
          reason: '$args',
        );
      }
      expect(navigation, isEmpty);
    });
  });

  group('reader.setFixedPageView', () {
    test('show חייב להיות בוליאני', () {
      tabsBloc.currentState = TabsState(tabs: [_tab()], currentTabIndex: 0);
      expect(
        call('setFixedPageView', {'show': 'yes'}),
        _codedError('error.invalid_params'),
      );
    });

    test('ספר בלי צורת דף — unsupported; ללא ספר — unsupported', () async {
      expect(
        call('setFixedPageView', {'show': true}),
        _codedError('error.unsupported'),
      );
      tabsBloc.currentState = TabsState(
        tabs: [_tab(fixedPage: false)],
        currentTabIndex: 0,
      );
      expect(
        call('setFixedPageView', {'show': true}),
        _codedError('error.unsupported'),
      );
      expect(await call('setFixedPageView', {'show': false}), isTrue);
    });
  });

  group('reader.getFixedPageLayout', () {
    const queueStems = ['ב-א', 'ב-ב', 'ג-א'];

    Future<dynamic> layoutFor(String stem) =>
        call('getFixedPageLayout', {'stem': stem});

    test('שתי הכנות ממתינות מגבילות טעינה ובקשה שלישית נדחית', () async {
      final firstStarted = Completer<void>();
      final firstPage = Completer<DafPage>();
      final loaded = <String>[];
      open(_tab()).attachVolume(
        volume(
          stems: queueStems,
          covered: false,
          loadPage: (stem) async {
            loaded.add(stem);
            if (stem != queueStems.first) return _page(stem);
            firstStarted.complete();
            return firstPage.future;
          },
        ),
        goTo: navigation.add,
      );

      final first = layoutFor(queueStems[0]);
      await firstStarted.future;
      final second = layoutFor(queueStems[1]);
      try {
        await expectLater(
          layoutFor(queueStems[2]),
          _codedError('error.unavailable'),
        );
        expect(loaded, [queueStems[0]]);
      } finally {
        firstPage.complete(_page(queueStems[0]));
        await Future.wait([first, second]);
      }
      expect(loaded, queueStems.take(2));
      final retried = await layoutFor(queueStems[2]);
      expect(retried['page']['stem'], queueStems[2]);
    });

    test('כשל בטעינה משחרר את התור ואת העמוד לניסיון חוזר', () async {
      final firstStarted = Completer<void>();
      final failFirst = Completer<DafPage>();
      final loaded = <String>[];
      open(_tab()).attachVolume(
        volume(
          stems: queueStems,
          covered: false,
          loadPage: (stem) async {
            loaded.add(stem);
            if (loaded.length != 1) return _page(stem);
            firstStarted.complete();
            return failFirst.future;
          },
        ),
        goTo: navigation.add,
      );

      final failed = expectLater(
        layoutFor(queueStems[0]),
        _codedError('error.unavailable'),
      );
      await firstStarted.future;
      final second = layoutFor(queueStems[1]);
      failFirst.completeError(StateError('Test page load failed'));
      await failed;
      expect((await second)['page']['stem'], queueStems[1]);
      final retried = await layoutFor(queueStems[0]);
      expect(retried['page']['stem'], queueStems[0]);
      expect(loaded, [queueStems[0], queueStems[1], queueStems[0]]);
    });

    test('פרופיל התצוגה מחליף את הפריסה ושומר אימות מול המקור', () async {
      var profile = const TextDisplayProfile(holyName: HolyNameDisplay.asIs);
      open(
        _tab(),
        displayProfile: () => profile,
        build: (stem) {
          final page = _page(stem);
          final element = page.elements.single;
          return page.copyWith(
            elements: [
              element.copyWith(
                runs: [
                  element.runs.first.copyWith(text: 'מֵאֵימָתַי קוֹרִין'),
                  element.runs.last,
                ],
              ),
            ],
          );
        },
      );
      Future<List<dynamic>> runs() async {
        final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
        expect(layout['text']['partial'], isTrue);
        return (layout['elements'] as List).single['runs'] as List;
      }

      final original = await runs();
      expect(original.first['text'], 'מֵאֵימָתַי קוֹרִין');

      profile = const TextDisplayProfile(
        holyName: HolyNameDisplay.asIs,
        nikud: MarkVisibility.hide,
      );
      final updated = await runs();
      expect(updated.first['text'], 'מאימתי קורין');
      expect(updated.last['text'], isNull);
      expect(updated.last['withheldReason'], 'protected');
    });

    test('מבנה הפריסה: גאומטריה, עוגני מקור וטקסט מוגן שנשמר', () async {
      open(_tab());
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      expect(() => jsonEncode(layout), returnsNormally);
      expect(layout['page']['stem'], 'ב-א');
      expect(layout['coordinateSystem']['origin'], 'top-left');
      final size = layout['size'] as Map<String, dynamic>;
      expect(size['width'], greaterThan(0));
      expect(size['height'], closeTo(size['width'] * 1.5, 0.05));
      expect(layout['sources'], [
        {'index': 0, 'ref': 'ברכות ב.', 'title': 'ברכות', 'lineIndex': 4},
      ]);
      final element = (layout['elements'] as List).single as Map;
      expect(element['kind'], 'g');
      expect(element['stream'], 'g');
      expect(element['bounds'], hasLength(4));
      final runs = (element['runs'] as List).cast<Map<String, dynamic>>();
      expect(runs[0]['text'], 'מאימתי קורין');
      expect(runs[0]['textWithheld'], isFalse);
      expect(runs[0]['source'], {
        'sourceIndex': 0,
        'ref': 'ברכות ב.',
        'title': 'ברכות',
        'lineIndex': 4,
        'bookId': 1,
        'bookTitle': 'ברכות',
      });
      expect(runs[0]['words'], hasLength(2));
      expect((runs[0]['words'] as List).first, hasLength(4));
      expect(runs[0].containsKey('clusters'), isFalse);
      expect(runs[0]['font']['role'], 'square');

      expect(runs[0]['rect'], hasLength(4));
      expect(runs[0].containsKey('start'), isFalse);

      // ריצה מוגנת: רק מלבן ושורת מקור, בלי אורך, מילים וגופן.
      expect(runs[1].keys.toSet(), {
        'run',
        'rect',
        'isMark',
        'text',
        'textWithheld',
        'withheldReason',
        'source',
      });
      expect(runs[1]['text'], isNull);
      expect(runs[1]['rect'], hasLength(4));
      expect(runs[1]['withheldReason'], 'protected');
      expect(runs[1]['source'], {
        'sourceIndex': 0,
        'ref': 'ברכות ב.',
        'title': 'ברכות',
        'lineIndex': 4,
        'bookId': _protectedBookId,
        'bookTitle': 'ספר מוגן',
      });
      expect(element.containsKey('scaleX'), isFalse);
      expect(jsonEncode(layout), isNot(contains('את שמע')));
      expect(layout['text'], {
        'available': true,
        'withheldReason': null,
        'partial': true,
      });
    });

    test('boxes: none מוותר על התיבות; clusters מוסיף תיבת אשכול', () async {
      open(_tab());
      final none = await call('getFixedPageLayout', {
        'boxes': 'none',
      }) as Map<String, dynamic>;
      final run = ((none['elements'] as List).single['runs'] as List).first;
      expect((run as Map).containsKey('words'), isFalse);
      final clusters = await call('getFixedPageLayout', {
        'stem': 'ב-ב',
        'boxes': 'clusters',
      }) as Map<String, dynamic>;
      expect(clusters['page']['stem'], 'ב-ב');
      final runs = (clusters['elements'] as List).single['runs'] as List;
      expect((runs.first as Map)['clusters'], isNotEmpty);
      final hidden = runs.last as Map;
      expect(hidden.containsKey('clusters'), isFalse);
      expect(hidden.containsKey('words'), isFalse);
      expect(
        call('getFixedPageLayout', {'boxes': 'all'}),
        _codedError('error.invalid_params'),
      );
    });

    test('בלי מיפוי מקורות מאושר — כל הטקסט נשמר', () async {
      open(_tab(), covered: false);
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      expect(layout['text']['available'], isFalse);
      expect(layout['text']['withheldReason'], 'uncovered');
      final runs = (layout['elements'] as List).single['runs'] as List;
      expect(runs.every((r) => r['text'] == null && r['textWithheld']), isTrue);
    });

    test('ספר פתוח מוגן — כל הטקסט נשמר', () async {
      open(_tab(), base: const BookProtection(level: 2));
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      expect(layout['text']['withheldReason'], 'protected');
      expect(jsonEncode(layout), isNot(contains('מאימתי')));
    });

    test('ריצה מוגנת ראשונה: ההיסט של הגלויה אחריה אינו נמסר', () async {
      open(
        _tab(),
        build: (stem) {
          final page = _page(stem);
          final el = page.elements.single;
          return page.copyWith(
            elements: [
              el.copyWith(runs: el.runs.reversed.toList()),
            ],
          );
        },
      );
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      final runs = (layout['elements'] as List).single['runs'] as List;
      expect(runs.first['textWithheld'], isTrue);
      expect(runs.last['text'], 'מאימתי קורין');
      for (final run in runs.cast<Map>()) {
        expect(run.containsKey('start'), isFalse);
        expect(run.containsKey('end'), isFalse);
      }
      expect(jsonEncode(layout), isNot(contains('את שמע')));
    });

    test('ריצה גלויה אחרי מוגנת מאותו מקור — בלי עוגן מילים', () async {
      open(
        _tab(),
        build: (stem) {
          final page = _page(stem);
          final el = page.elements.single;
          return page.copyWith(
            elements: [
              el.copyWith(
                runs: [
                  ...el.runs,
                  const DafRun(' בערבית', [], DafRunSource(0, 4)),
                ],
              ),
            ],
          );
        },
      );
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      final runs = (layout['elements'] as List).single['runs'] as List;
      expect(runs.last['text'], ' בערבית');
      for (final run in runs.cast<Map>()) {
        expect((run['source'] as Map).containsKey('wordStart'), isFalse);
        expect((run['source'] as Map).containsKey('wordEnd'), isFalse);
      }
    });

    test('עוגן מקור בכותרת ובתופסת שאין להן זרם בחירה', () async {
      open(
        _tab(),
        build: (stem) {
          final page = _page(stem, extra: _unstreamed);
          final first = page.elements.first;
          return page.copyWith(
            elements: [
              first.copyWith(runs: [first.runs.first]),
              ...page.elements.skip(1),
            ],
          );
        },
      );
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      final elements = (layout['elements'] as List).cast<Map>();
      Map source(int element) =>
          (elements.singleWhere((e) => e['element'] == element)['runs'] as List)
                  .single['source']
              as Map;
      expect(elements.singleWhere((e) => e['element'] == 1)['stream'], isNull);
      expect(source(0)['wordStart'], 0);
      expect(source(0)['wordEnd'], 2);
      expect(source(1)['wordStart'], 5);
      expect(source(1)['wordEnd'], 7);
      expect(source(2)['wordStart'], 0);
      expect(source(2)['wordEnd'], 1);
    });

    test('עוגן של ריצה שהדפוס בה שונה מהמקור הוא כל טווח המקור', () async {
      open(
        _tab(),
        build: (stem) {
          final page = _page(stem);
          return page.copyWith(
            elements: [
              page.elements.single.copyWith(
                runs: const [
                  DafRun(
                    'ת"ש',
                    [],
                    DafRunSource(0, 3, sourceWords: 2, textWords: 1),
                  ),
                  DafRun(
                    ' נמי',
                    [],
                    DafRunSource(0, 5, sourceWords: 0, textWords: 1),
                  ),
                ],
              ),
            ],
          );
        },
      );
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      final runs = (layout['elements'] as List).single['runs'] as List;
      expect(
        [
          for (final run in runs.cast<Map>())
            (run['source']['wordStart'], run['source']['wordEnd']),
        ],
        [(3, 5), (5, 5)],
      );
    });

    group('כותרת בכמה שורות', () {
      const text = 'פרק ראשון מאימתי קורין';
      DafPage build(String stem, {List<DafRun> more = const []}) {
        final page = _page(stem);
        return page.copyWith(
          elements: [
            DafElement(
              classes: const ['head'],
              right: 10,
              top: 20,
              width: 80,
              height: 12,
              fontSize: 3,
              rows: [text.indexOf(' מאימתי')],
              runs: [
                const DafRun(text, [], DafRunSource(0, 5)),
                ...more,
              ],
            ),
          ],
        );
      }

      test('כל שורה היא רשומה, עם הטקסט ומילות המקור שלה בלבד', () async {
        open(_tab(), build: build);
        final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
        final rows = (layout['elements'] as List).cast<Map>();
        expect(
          [for (final e in rows) (e['element'], e['row'])],
          [
            (0, 0),
            (0, 1),
          ],
        );
        final runs = [for (final e in rows) (e['runs'] as List).single as Map];
        expect([for (final r in runs) r['text']].join(), text);
        expect(
          [
            for (final r in runs)
              (r['source']['wordStart'], r['source']['wordEnd']),
          ],
          [(5, 7), (7, 9)],
        );
      });

      test('ריצה מוגנת בשורה השנייה מסתירה היסטים גם בראשונה', () async {
        open(
          _tab(),
          build: (stem) => build(
            stem,
            more: const [DafRun(_protectedText, [], DafRunSource(0, 9))],
          ),
        );
        final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
        final rows = (layout['elements'] as List).cast<Map>();
        expect(rows, hasLength(2));
        for (final row in rows) {
          expect(row.containsKey('scaleX'), isFalse);
          for (final run in (row['runs'] as List).cast<Map>()) {
            expect(run.containsKey('start'), isFalse);
          }
        }
        expect(jsonEncode(layout), isNot(contains('את שמע')));
      });
    });

    test('קו מפריד נמסר ב-rules', () async {
      open(
        _tab(),
        build: (stem) => _page(
          stem,
          extra: [
            DafElement(
              classes: const ['rule'],
              right: 10,
              top: 50,
              width: 30,
              height: 1,
              runs: const [],
            ),
          ],
        ),
      );
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      expect((layout['rules'] as List).single['element'], 1);
      expect(((layout['rules'] as List).single['rect'] as List)[3], isPositive);
      expect(layout['elements'], hasLength(1));
    });

    test('ספר פתוח שאינו רשמי — כל הטקסט נשמר כלא נתמך', () async {
      open(_tab(), selectedBook: TextBook(title: 'ברכות'));
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      expect(layout['text']['withheldReason'], 'unsupported');
      expect(jsonEncode(layout), isNot(contains('מאימתי')));
    });

    test('כרך שהוחלף בזמן החישוב — unavailable', () async {
      final session = open(_tab());
      final pending = call('getFixedPageLayout');
      session.attachVolume(volume(), goTo: navigation.add);
      await expectLater(pending, _codedError('error.unavailable'));
    });

    test('טקסט שהשתנה מול המיפוי — נשמר כלא מכוסה', () async {
      final altered = DafSourceCoverage({
        for (final stem in _stems)
          DafSourceCoverage.pageKey(_tract, stem): [
            DafCoveredRun(0, 0, DafSourceCoverage.textHash('אחר')),
          ],
      });
      open(_tab(), coverage: altered);
      final layout = await call('getFixedPageLayout') as Map<String, dynamic>;
      expect(layout['text']['withheldReason'], 'uncovered');
    });
  });

  group('reader.fixedPageChanged', () {
    test('נשלח במעבר עמוד ובסגירה, ולא אחריה', () async {
      final events = <Map<String, dynamic>>[];
      PluginFixedPageEvents.sink = (topic, payload) async {
        expect(topic, 'reader.fixedPageChanged');
        events.add(payload);
      };
      addTearDown(() {
        PluginFixedPageEvents.sink = (_, _) async {};
      });
      PluginFixedPageEvents.install();
      final tab = _tab();
      final session = open(tab);
      expect(events.single['reason'], 'edition');
      expect(events.single['tabId'], isNotEmpty);
      expect(events.single['currentPage']['stem'], 'ב-א');

      final next = TalmudDafRef(_tract, 'ב-ב');
      session.reportVisible(next, [next]);
      session.reportVisible(next, [next]);
      expect(events.map((e) => e['reason']), ['edition', 'pages']);
      expect(events.last['currentPage']['stem'], 'ב-ב');

      readers.removeLast().dispose();
      expect(events.last['reason'], 'closed');
      expect(events.last['ready'], isFalse);
      expect(events.last['tabId'], events.first['tabId']);
      expect(DafReaderCommands.forTab(tab), isNull);

      session.reportVisible(next, [TalmudDafRef(_tract, 'ב-א')]);
      expect(events, hasLength(3));
    });

    test('activationEvents מעיר תוסף רקע עצל', () async {
      const pluginId = 'lazy.fixed.page';
      final lazy = PluginLazyActivationService.instance;
      final activated = <String>[];
      lazy.syncPlugin(
        pluginId,
        broadcastTopics: {'reader.fixedPageChanged'},
        scheduleStartup: false,
      );
      lazy.backgroundActivator = (id) async => activated.add(id);
      addTearDown(() {
        lazy.removePlugin(pluginId);
        lazy.backgroundActivator = null;
      });
      PluginFixedPageEvents.sink =
          PluginRuntimeDispatcher.instance.dispatchEvent;
      PluginFixedPageEvents.install();
      open(_tab());
      await pumpEventQueue();
      expect(activated, [pluginId]);
    });

    test('מופע מושהה שומר את האחרון של כל לשונית', () {
      String? key(String tabId, String reason) =>
          PluginRuntimeDispatcher.queueKeyFor('reader.fixedPageChanged', {
            'tabId': tabId,
            'reason': reason,
          });
      expect(key('a', 'closed'), isNot(key('b', 'pages')));
      expect(key('a', 'closed'), key('a', 'pages'));
    });
  });
}

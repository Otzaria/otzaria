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
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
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

DafPage _page(String stem) => DafPage(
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
        DafRun(' את שמע', [], DafRunSource(0, 2)),
      ],
    ),
  ],
);

const _stems = ['ב-א', 'ב-ב'];

DafSourceCoverage _coverage() => DafSourceCoverage({
  for (final stem in _stems)
    DafSourceCoverage.pageKey(_tract, stem): [
      for (final (i, run) in _page(stem).elements.single.runs.indexed)
        DafCoveredRun(
          0,
          i,
          DafSourceCoverage.textHash(run.text),
          source: DafCoveredSource(
            i == 0 ? 1 : _protectedBookId,
            i == 0 ? 'ברכות' : 'ספר מוגן',
            4,
            4,
            'content',
          ),
        ),
    ],
});

class _PageSource implements TalmudDafPageSource {
  @override
  List<DafTract> get tracts => [DafTract(_tract, 0, _stems.length)];

  @override
  List<DafPageRef> pages(String tract) => [
    for (final (i, stem) in _stems.indexed) DafPageRef(_tract, stem, i),
  ];

  @override
  Future<DafPage> load(DafPageRef ref) async => _page(ref.page);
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
  final sessions = <FixedPageReaderSession>[];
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

  FixedPageReaderSession open(
    TextBookTab tab, {
    DafSourceCoverage? coverage,
    bool covered = true,
    BookProtection base = BookProtection.none,
    String stem = 'ב-א',
  }) {
    final session = FixedPageReaderSession(tab)..register();
    sessions.add(session);
    final source = _PageSource();
    session.attachVolume(
      FixedPageVolume(
        tract: _tract,
        pages: source.pages(_tract),
        source: source,
        coverage: covered ? coverage ?? _coverage() : null,
        labelOf: (stem) => TalmudDafPosition.fromStem(stem)!.tocLabel,
        style: () async => const DafStyle(),
        baseProtection: () => base,
        resolveSource: (s) async => s.bookId == _protectedBookId
            ? const BookProtection(level: 1)
            : BookProtection.none,
      ),
      goTo: navigation.add,
      next: () => navigation.add('next'),
      previous: () => navigation.add('previous'),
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
    for (final s in sessions) {
      s.dispose();
    }
    sessions.clear();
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
      open(_tab());
      expect(await call('goToFixedPage', {'step': -1}), isFalse);
      expect(await call('goToFixedPage', {'step': 1}), isTrue);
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
        'wordStart': 0,
        'wordEnd': 2,
        'bookId': 1,
        'bookTitle': 'ברכות',
      });
      expect(runs[0]['words'], hasLength(2));
      expect((runs[0]['words'] as List).first, hasLength(4));
      expect(runs[0].containsKey('clusters'), isFalse);
      expect(runs[0]['font']['role'], 'square');

      expect(runs[1]['text'], isNull);
      expect(runs[1]['textWithheld'], isTrue);
      expect(runs[1]['withheldReason'], 'protected');
      expect(runs[1]['source']['wordStart'], 2);
      expect(runs[1]['source']['wordEnd'], 4);
      expect(runs[1]['source']['bookId'], _protectedBookId);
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
      final first =
          ((clusters['elements'] as List).single['runs'] as List).first as Map;
      expect(first['clusters'], isNotEmpty);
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
      expect(events.single['currentPage']['stem'], 'ב-א');

      final next = TalmudDafRef(_tract, 'ב-ב');
      session.reportVisible(next, [next]);
      session.reportVisible(next, [next]);
      expect(events.map((e) => e['reason']), ['edition', 'pages']);
      expect(events.last['currentPage']['stem'], 'ב-ב');

      sessions.remove(session);
      session.dispose();
      expect(events.last['reason'], 'closed');
      expect(events.last['ready'], isFalse);
      expect(FixedPageReaderSession.forTab(tab), isNull);

      session.reportVisible(next, [TalmudDafRef(_tract, 'ב-א')]);
      expect(events, hasLength(3));
    });
  });
}

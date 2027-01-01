import 'dart:async';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_plugin_api.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';

import '../../helpers/inline_bookmark_removal.dart';
import '../../test_helpers/memory_cache_provider.dart';

class _MockHistoryBloc extends Mock implements HistoryBloc {}

class _MockNavigationBloc extends Mock implements NavigationBloc {}

class _MockCalendarCubit extends Mock implements CalendarCubit {}

class _MockWorkspaceBloc extends Mock implements WorkspaceBloc {}

class _StubWorkspaceBloc extends Mock implements WorkspaceBloc {
  WorkspaceState currentState = const WorkspaceState(workspaces: []);

  @override
  WorkspaceState get state => currentState;
}

class _StubHistoryBloc extends Mock implements HistoryBloc {
  HistoryState currentState = HistoryLoaded([]);
  HistoryEvent? lastEvent;

  @override
  HistoryState get state => currentState;

  @override
  void add(HistoryEvent event) => lastEvent = event;
}

class _MockSearchRepository extends Mock implements SearchRepository {}

class _MockPersonalNotesRepository extends Mock
    implements PersonalNotesRepository {}

class _MockBookOpenCoordinator extends Mock implements BookOpenCoordinator {}

class _StubTabsBloc extends Mock implements TabsBloc {
  TabsState currentState = TabsState.initial();

  @override
  TabsState get state => currentState;
}

/// מחסן סימניות בזיכרון — עוקף את Hive, שאינו פתוח בבדיקות.
class _InMemoryBookmarkRepository extends BookmarkRepository
    with InlineBookmarkRemoval {
  List<Bookmark> stored = [];

  @override
  Future<List<Bookmark>> loadBookmarks() async => stored;

  @override
  Future<List<Bookmark>> mutateBookmarks(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async {
    stored = apply(List<Bookmark>.from(stored));
    return List<Bookmark>.from(stored);
  }

  @override
  Future<void> clearBookmarks() async => stored = [];
}

class _InMemoryHistoryRepository extends HistoryRepository {
  _InMemoryHistoryRepository(this.stored);

  List<Bookmark> stored;

  @override
  Stream<void> get remoteChanges => const Stream.empty();

  @override
  Future<List<Bookmark>> loadHistory() async => stored;

  @override
  Future<List<Bookmark>> mutateHistory(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async => stored = apply(stored);
}

InstalledPlugin _plugin(List<String> permissions) => InstalledPlugin(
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
    permissions: permissions,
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

TextBookTab _loadedTextTab({
  String title = 'ספר בדיקה לתוספים',
  List<String> available = const [],
  List<String> active = const [],
  bool pageShape = false,
  bool fixedPage = false,
  String? selectedText,
  int? selectedStart,
  int? selectedEnd,
  List<String> content = const ['שורה א', 'שורה ב', 'שורה ג'],
  BookProtection protection = BookProtection.none,
}) {
  final tab = TextBookTab(book: TextBook(title: title), index: 1);
  tab.bloc.emit(
    TextBookLoaded.initial(
      book: tab.book,
      index: tab.index,
      showLeftPane: false,
      splitView: false,
    ).copyWith(
      content: content,
      protection: protection,
      availableCommentators: available,
      activeCommentators: active,
      showPageShapeView: pageShape,
      showFixedPageView: fixedPage,
      selectedTextForNote: selectedText,
      selectedTextSectionIndex: selectedText == null ? null : 1,
      selectedTextStart: selectedStart,
      selectedTextEnd: selectedEnd,
    ),
  );
  return tab;
}

void main() {
  late _StubTabsBloc tabsBloc;
  late BookmarkBloc bookmarkBloc;
  late _InMemoryBookmarkRepository bookmarkRepository;
  late _StubWorkspaceBloc workspaceBloc;
  late _StubHistoryBloc historyBloc;

  PluginBridgeDependencies dependenciesFor(WorkspaceBloc workspaceBloc) =>
      PluginBridgeDependencies(
        historyBloc: historyBloc,
        tabsBloc: tabsBloc,
        navigationBloc: _MockNavigationBloc(),
        calendarCubit: _MockCalendarCubit(),
        workspaceBloc: workspaceBloc,
        searchRepository: _MockSearchRepository(),
        personalNotesRepository: _MockPersonalNotesRepository(),
        bookOpenCoordinator: _MockBookOpenCoordinator(),
        bookmarkBloc: bookmarkBloc,
        themePayloadBuilder: () => <String, dynamic>{},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
      );

  PluginBridgeAdapter buildAdapter({WorkspaceBloc? rpcWorkspaceBloc}) =>
      PluginBridgeAdapter(
        _plugin(const [
          'reader.open',
          'bookmarks.read',
          'bookmarks.write',
          'history.read',
          'history.write',
          'library.books.read',
        ]),
        dependencies: dependenciesFor(workspaceBloc),
        instanceId: rpcWorkspaceBloc == null
            ? PluginInstanceIds.defaultForeground
            : PluginInstanceIds.background,
        windowDependenciesResolver: rpcWorkspaceBloc == null
            ? null
            : () => dependenciesFor(rpcWorkspaceBloc).window,
        pluginRepository: PluginRegistryRepository(),
      );

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    tabsBloc = _StubTabsBloc();
    bookmarkRepository = _InMemoryBookmarkRepository();
    bookmarkBloc = BookmarkBloc(bookmarkRepository);
    workspaceBloc = _StubWorkspaceBloc();
    historyBloc = _StubHistoryBloc();
  });

  group('reader.getHighlightCapabilities', () {
    test('תצוגה משולבת — הדגשות, בחירה ותפריט הקשר בטקסט הראשי', () async {
      tabsBloc.currentState = TabsState(
        tabs: [_loadedTextTab()],
        currentTabIndex: 0,
      );
      final data = await buildAdapter().execute(
        'reader',
        'getHighlightCapabilities',
        {},
      ) as Map<String, dynamic>;
      expect(data['surface'], 'combined');
      expect(data['highlights'], isTrue);
      expect(data['selection'], isTrue);
      expect(data['contextMenu'], ['mainText', 'commentary']);
    });

    test('צורת הדף מדווחת surface נפרד', () async {
      tabsBloc.currentState = TabsState(
        tabs: [_loadedTextTab(pageShape: true)],
        currentTabIndex: 0,
      );
      final data = await buildAdapter().execute(
        'reader',
        'getHighlightCapabilities',
        {},
      ) as Map<String, dynamic>;
      expect(data['surface'], 'pageShape');
      expect(data['highlights'], isTrue);
    });

    test('צורת הדף הקבועה: בחירה, תפריט בטקסט והדגשות', () async {
      tabsBloc.currentState = TabsState(
        tabs: [_loadedTextTab(fixedPage: true, selectedText: 'שורה')],
        currentTabIndex: 0,
      );
      final adapter = buildAdapter();
      final data = await adapter.execute(
        'reader',
        'getHighlightCapabilities',
        {},
      ) as Map<String, dynamic>;
      expect(data['surface'], 'fixedPage');
      expect(data['highlights'], isTrue);
      expect(data['selection'], isTrue);
      expect(data['contextMenu'], ['mainText']);
      final selection = await adapter.execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;
      expect(selection['text'], 'שורה');
      // הטקסט מהעמוד המודפס אינו ממופה לעמודות בשורת הספר.
      expect(selection['start'], isNull);
      expect(selection['end'], isNull);
    });

    test('צורת הדף הקבועה: בחירה שמופתה במדויק מעוגנת בשורת הספר', () async {
      tabsBloc.currentState = TabsState(
        tabs: [
          _loadedTextTab(
            fixedPage: true,
            selectedText: 'ב',
            selectedStart: 5,
            selectedEnd: 6,
          ),
        ],
        currentTabIndex: 0,
      );
      final selection = await buildAdapter().execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;
      expect(selection['sectionIndex'], 1);
      expect(selection['renderedSelectedText'], 'ב');
      expect(selection['renderedRange'], isNotNull);
    });

    test('צורת הדף הקבועה: בחירה מדויקת בכמה שורות מעוגנת בכל שורה', () async {
      tabsBloc.currentState = TabsState(
        tabs: [_loadedTextTab(fixedPage: true, selectedText: 'ב\nשורה ג')],
        currentTabIndex: 0,
      );
      final selection = await buildAdapter().execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;
      final sections = (selection['sections'] as List)
          .cast<Map<String, dynamic>>();
      expect(sections.map((s) => s['sectionIndex']), [1, 2]);
      expect(sections.map((s) => s['renderedSelectedText']), ['ב', 'שורה ג']);
    });

    test('צורת הדף הקבועה: בחירה מדויקת בספר מוגן נחתכת במגבלה', () async {
      final lines = List.generate(60, (i) => 'שורה ${i + 100}');
      tabsBloc.currentState = TabsState(
        tabs: [
          _loadedTextTab(
            fixedPage: true,
            content: lines,
            protection: const BookProtection(level: 1),
            selectedText: lines.sublist(1).join('\n'),
          ),
        ],
        currentTabIndex: 0,
      );
      final selection = await buildAdapter().execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;
      final sections = (selection['sections'] as List)
          .cast<Map<String, dynamic>>();
      expect(sections, hasLength(BookProtection.copySegmentLimit));
      expect(sections.last['sectionIndex'], BookProtection.copySegmentLimit);
    });

    test('ב-PDF אין הדגשות ובחירה, ותפריט ההקשר בעמוד ובמפרשים', () async {
      tabsBloc.currentState = TabsState(
        tabs: [
          PdfBookTab(
            book: PdfBook(title: 'ספר', path: 'a.pdf'),
            pageNumber: 1,
          ),
        ],
        currentTabIndex: 0,
      );
      final data = await buildAdapter().execute(
        'reader',
        'getHighlightCapabilities',
        {},
      ) as Map<String, dynamic>;
      expect(data['surface'], 'pdf');
      expect(data['highlights'], isFalse);
      expect(data['selection'], isFalse);
      expect(data['contextMenu'], ['pdf', 'commentary']);
    });

    test('ללא חלונית קריאה — surface null והכל כבוי', () async {
      final data = await buildAdapter().execute(
        'reader',
        'getHighlightCapabilities',
        {},
      ) as Map<String, dynamic>;
      expect(data['surface'], isNull);
      expect(data['highlights'], isFalse);
    });
  });

  group('reader page-shape layout', () {
    PageShapeLayoutSnapshot layout() => const PageShapeLayoutSnapshot(
      available: ['ביאור הלכה', 'רש"י'],
      left: PageShapeCommentatorState(
        commentator: 'ביאור הלכה',
        visible: false,
      ),
      right: [PageShapeCommentatorState(commentator: 'רש"י', visible: true)],
      bottom: null,
      bottomRight: null,
    );

    void attachLayout(TextBookTab tab, PageShapeLayoutSnapshot initial) {
      var current = initial;
      tab.pageShapePluginController.attach(
        readLayout: () => current,
        setVisibility: (commentator, visible) {
          current = current.withCommentatorVisibility(commentator, visible);
          return current;
        },
      );
    }

    test('getPageShapeLayout מחזיר null בלי מסך צורת הדף פעיל', () async {
      final tab = _loadedTextTab(pageShape: true);
      tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);

      expect(
        await buildAdapter().execute('reader', 'getPageShapeLayout', {}),
        isNull,
      );
    });

    test('getPageShapeLayout מחזיר נראות נפרדת לכל מפרש', () async {
      final tab = _loadedTextTab(
        pageShape: true,
        available: const ['ביאור הלכה', 'רש"י'],
      );
      attachLayout(tab, layout());
      tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);

      final data = await buildAdapter().execute(
        'reader',
        'getPageShapeLayout',
        {},
      ) as Map<String, dynamic>;

      expect(data['left'], {'commentator': 'ביאור הלכה', 'visible': false});
      expect(data['right'], [
        {'commentator': 'רש"י', 'visible': true},
      ]);
    });

    test(
      'setPageShapeCommentatorVisibility מחזיר את הנראות המעודכנת',
      () async {
        final tab = _loadedTextTab(pageShape: true);
        attachLayout(tab, layout());
        tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);

        final hidden = await buildAdapter().execute(
          'reader',
          'setPageShapeCommentatorVisibility',
          {'commentator': 'רש"י', 'visible': false},
        ) as Map<String, dynamic>;
        expect(hidden['right'], [
          {'commentator': 'רש"י', 'visible': false},
        ]);

        final restored = await buildAdapter().execute(
          'reader',
          'setPageShapeCommentatorVisibility',
          {'commentator': 'רש"י', 'visible': true},
        ) as Map<String, dynamic>;
        expect(restored['right'], [
          {'commentator': 'רש"י', 'visible': true},
        ]);
      },
    );

    test('setPageShapeCommentatorVisibility דוחה מפרש שאינו משובץ', () async {
      final tab = _loadedTextTab(pageShape: true);
      attachLayout(tab, layout());
      tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);

      expect(
        () => buildAdapter().execute(
          'reader',
          'setPageShapeCommentatorVisibility',
          {'commentator': 'מפרש אחר', 'visible': true},
        ),
        _codedError('error.not_found'),
      );
    });
  });

  group('reader.scrollToSection', () {
    test('גולל את הספר הפתוח בלי לסמן כברירת מחדל', () async {
      final tab = _loadedTextTab();
      tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);

      final result = await buildAdapter().execute('reader', 'scrollToSection', {
        'sectionIndex': 2,
      });

      expect(result, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect((tab.bloc.state as TextBookLoaded).permanentHighlightLine, isNull);
    });

    test('highlight: true מסמן את הקטע', () async {
      final tab = _loadedTextTab();
      tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);

      await buildAdapter().execute('reader', 'scrollToSection', {
        'sectionIndex': 1,
        'highlight': true,
      });

      await Future<void>.delayed(Duration.zero);
      expect((tab.bloc.state as TextBookLoaded).permanentHighlightLine, 1);
    });

    test('ללא חלונית קריאה מחזיר false', () async {
      expect(
        await buildAdapter().execute('reader', 'scrollToSection', {
          'sectionIndex': 0,
        }),
        isFalse,
      );
    });

    test('sectionIndex שאינו מספר שלם אי-שלילי נדחה', () async {
      expect(
        () => buildAdapter().execute('reader', 'scrollToSection', {
          'sectionIndex': -1,
        }),
        _codedError('error.invalid_params'),
      );
      expect(
        () => buildAdapter().execute('reader', 'scrollToSection', {
          'sectionIndex': 'שתיים',
        }),
        _codedError('error.invalid_params'),
      );
    });
  });

  group('reader.setActiveCommentators', () {
    test('add ו-remove מצטברים על הבחירה הקיימת', () async {
      final tab = _loadedTextTab(
        available: const ['רש"י', 'רמב"ן', 'אבן עזרא'],
        active: const ['רש"י', 'רמב"ן'],
      );
      tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);

      final data = await buildAdapter().execute(
        'reader',
        'setActiveCommentators',
        {
          'add': ['אבן עזרא'],
          'remove': ['רמב"ן'],
        },
      ) as Map<String, dynamic>;

      expect(data['active'], ['רש"י', 'אבן עזרא']);
    });

    test('מפרש שאינו קיים בספר נדחה', () async {
      tabsBloc.currentState = TabsState(
        tabs: [
          _loadedTextTab(available: const ['רש"י']),
        ],
        currentTabIndex: 0,
      );
      expect(
        () => buildAdapter().execute('reader', 'setActiveCommentators', {
          'add': ['מפרש דמיוני'],
        }),
        _codedError('error.not_found'),
      );
    });

    test('בלי add ובלי remove — invalid_params', () async {
      tabsBloc.currentState = TabsState(
        tabs: [
          _loadedTextTab(available: const ['רש"י']),
        ],
        currentTabIndex: 0,
      );
      expect(
        () => buildAdapter().execute(
          'reader',
          'setActiveCommentators',
          <String, dynamic>{},
        ),
        _codedError('error.invalid_params'),
      );
    });

    test('ב-PDF מחזיר null — הבחירה אינה נתמכת לכתיבה', () async {
      tabsBloc.currentState = TabsState(
        tabs: [
          PdfBookTab(
            book: PdfBook(title: 'ספר', path: 'a.pdf'),
            pageNumber: 1,
          ),
        ],
        currentTabIndex: 0,
      );
      expect(
        await buildAdapter().execute('reader', 'setActiveCommentators', {
          'add': ['רש"י'],
        }),
        isNull,
      );
    });
  });

  group('bookmarks.*', () {
    Bookmark bookmark(String title, int index) => Bookmark(
      ref: '$title $index',
      book: TextBook(title: title),
      index: index,
    );

    /// ⚠️ זורע גם את המחסן וגם את ה-state.
    ///
    /// `BookmarkBloc` מיישר את התצוגה לתוצאה **המוסמכת** של המחסן אחרי כל
    /// שינוי — זה בדיוק התיקון לכך שחלון אחד מחק את מה שהשני כתב. זריעת
    /// state בלי מחסן מתארת מצב שאינו קיים ביצור, ובו הסימניות "נמחקות".
    void seedBookmarks(List<Bookmark> bookmarks) {
      bookmarkRepository.stored = List<Bookmark>.from(bookmarks);
      bookmarkBloc.emit(BookmarkState(bookmarks: bookmarks));
    }

    test('list מחזיר את הסימניות של ה-bloc', () async {
      seedBookmarks([bookmark('בראשית', 3), bookmark('שמות', 1)]);

      final data = await buildAdapter().execute('bookmarks', 'list', {
        'limit': 10,
      }) as List;

      expect(data, hasLength(2));
      expect((data.first as Map)['title'], 'בראשית');
      expect((data.first as Map)['index'], 3);
    });

    test('remove מוחק לפי זהות ו-index', () async {
      seedBookmarks([bookmark('בראשית', 3), bookmark('בראשית', 7)]);

      final removed = await buildAdapter().execute('bookmarks', 'remove', {
        'bookId': 'בראשית',
        'index': 7,
      });

      expect(removed, isTrue);
      expect(bookmarkBloc.state.bookmarks.single.index, 3);
    });

    test('סימניית ספר אינה מוצגת או נמחקת דרך API של מיקום קבוע', () async {
      final last = Bookmark(
        ref: 'בראשית',
        book: TextBook(title: 'בראשית'),
        index: 0,
        followsLastPosition: true,
      );
      final fixed = bookmark('בראשית', 0);
      seedBookmarks([last, fixed]);
      final adapter = buildAdapter();
      final data = await adapter.execute('bookmarks', 'list', {}) as List;
      expect(data, hasLength(1));
      expect((data.single as Map)['ref'], fixed.ref);
      expect(
        await adapter.execute('bookmarks', 'remove', {
          'bookId': 'בראשית',
          'index': 0,
        }),
        isTrue,
      );
      expect(bookmarkBloc.state.bookmarks.single.followsLastPosition, isTrue);
      expect(
        await adapter.execute('bookmarks', 'remove', {'bookId': 'בראשית'}),
        isFalse,
      );
    });

    test('remove ללא התאמה מחזיר false', () async {
      seedBookmarks([bookmark('בראשית', 3)]);
      expect(
        await buildAdapter().execute('bookmarks', 'remove', {'bookId': 'שמות'}),
        isFalse,
      );
      expect(bookmarkBloc.state.bookmarks, hasLength(1));
    });

    test('בלי מזהה ספר — invalid_params', () async {
      expect(
        () =>
            buildAdapter().execute('bookmarks', 'remove', <String, dynamic>{}),
        _codedError('error.invalid_params'),
      );
      expect(
        () => buildAdapter().execute('bookmarks', 'add', <String, dynamic>{}),
        _codedError('error.invalid_params'),
      );
    });

    void activateWorkspaces(String activeId) {
      workspaceBloc.currentState = WorkspaceState(
        workspaces: [
          Workspace(id: 'a', name: 'א', tabs: const []),
          Workspace(id: 'b', name: 'ב', tabs: const []),
        ],
        activeWorkspaceId: activeId,
      );
    }

    Bookmark wsBookmark(String title, int index, String? workspaceId) =>
        Bookmark(
          ref: '$title $index',
          book: TextBook(title: title),
          index: index,
          workspaceId: workspaceId,
        );

    test('list מסנן לשולחן הפעיל ומחזיר workspaceId', () async {
      activateWorkspaces('a');
      seedBookmarks([
        wsBookmark('בראשית', 1, 'a'),
        wsBookmark('שמות', 2, 'b'),
        wsBookmark('ויקרא', 3, null),
      ]);

      final data =
          await buildAdapter().execute('bookmarks', 'list', {}) as List;

      expect(data.map((e) => (e as Map)['title']), ['בראשית', 'ויקרא']);
      expect((data.first as Map)['workspaceId'], 'a');
      expect((data.last as Map)['workspaceId'], isNull);
    });

    test('list עם allWorkspaces מחזיר את כל הסימניות', () async {
      activateWorkspaces('a');
      seedBookmarks([wsBookmark('בראשית', 1, 'a'), wsBookmark('שמות', 2, 'b')]);

      final data = await buildAdapter().execute('bookmarks', 'list', {
        'allWorkspaces': true,
      }) as List;

      expect(data, hasLength(2));
    });

    test('list ברקע משתמש בשולחן החלון שנבחר לבקשה', () async {
      activateWorkspaces('a');
      final activeWindow = _StubWorkspaceBloc()
        ..currentState = workspaceBloc.state.copyWith(activeWorkspaceId: 'b');
      seedBookmarks([wsBookmark('בראשית', 1, 'a'), wsBookmark('שמות', 2, 'b')]);

      final data = await buildAdapter(
        rpcWorkspaceBloc: activeWindow,
      ).execute('bookmarks', 'list', {}) as List;

      expect(data.map((e) => (e as Map)['title']), ['שמות']);
    });

    test('remove אינו מוחק סימנייה של שולחן אחר', () async {
      activateWorkspaces('a');
      seedBookmarks([wsBookmark('בראשית', 1, 'b')]);

      final removed = await buildAdapter().execute('bookmarks', 'remove', {
        'bookId': 'בראשית',
      });

      expect(removed, isFalse);
      expect(bookmarkBloc.state.bookmarks, hasLength(1));
    });

    test('add משייך לשולחן שבו התחילה הבקשה גם אם התחלף', () async {
      activateWorkspaces('b');
      final book = TextBook(title: 'בראשית');
      final category = Category(
        title: 'x',
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [book],
        parent: null,
      );
      final library = Library(categories: [category]);
      category.parent = library;
      final loadingLibrary = Completer<Library>();
      DataRepository.instance.library = loadingLibrary.future;
      addTearDown(DataRepository.instance.invalidateLibraryCache);

      final added = buildAdapter().execute('bookmarks', 'add', {
        'bookId': 'בראשית',
        'ref': 'בראשית 1',
        'index': 1,
      });
      activateWorkspaces('a');
      loadingLibrary.complete(library);

      expect(await added, isTrue);
      expect(bookmarkBloc.state.bookmarks.single.workspaceId, 'b');
    });

    test('remove — התאמה עם שמירה מוצלחת מחזיר true ומתמיד לדיסק', () async {
      seedBookmarks([bookmark('בראשית', 3)]);

      final removed = await buildAdapter().execute('bookmarks', 'remove', {
        'bookId': 'בראשית',
        'index': 3,
      });

      expect(removed, isTrue);
      expect(bookmarkRepository.stored, isEmpty);
    });

    test('ה-API אינו זמין כשה-bloc לא חובר', () async {
      final adapter = PluginBridgeAdapter(
        _plugin(const ['bookmarks.read']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: tabsBloc,
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _MockCalendarCubit(),
          workspaceBloc: _MockWorkspaceBloc(),
          searchRepository: _MockSearchRepository(),
          personalNotesRepository: _MockPersonalNotesRepository(),
          bookOpenCoordinator: _MockBookOpenCoordinator(),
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
      expect(
        () => adapter.execute('bookmarks', 'list', <String, dynamic>{}),
        _codedError('error.unavailable'),
      );
    });
  });

  group('tools.gematria', () {
    test('חישוב רגיל', () async {
      final data = await buildAdapter().execute('tools', 'gematria', {
        'text': 'אברהם',
      }) as Map<String, dynamic>;
      expect(data['value'], 248);
      expect(data['method'], 'regular');
      expect(data['words'], 1);
    });

    test('withKolel מוסיף את מספר המילים', () async {
      final data = await buildAdapter().execute('tools', 'gematria', {
        'text': 'אברהם יצחק',
        'withKolel': true,
      }) as Map<String, dynamic>;
      expect(data['words'], 2);
      expect(data['value'], 248 + 208 + 2);
    });

    test('method לא מוכר וטקסט ריק נדחים', () async {
      expect(
        () => buildAdapter().execute('tools', 'gematria', {
          'text': 'אברהם',
          'method': 'mystery',
        }),
        _codedError('error.invalid_params'),
      );
      expect(
        () => buildAdapter().execute('tools', 'gematria', {'text': '  '}),
        _codedError('error.invalid_params'),
      );
    });
  });

  group('tools.dictionary', () {
    test('מונח חסר או ארוך מדי נדחה', () async {
      expect(
        () =>
            buildAdapter().execute('tools', 'dictionary', <String, dynamic>{}),
        _codedError('error.invalid_params'),
      );
      expect(
        () =>
            buildAdapter().execute('tools', 'dictionary', {'term': 'א' * 201}),
        _codedError('error.invalid_params'),
      );
    });

    test('dictionaries חייב להיות רשימת שמות', () async {
      for (final bad in <Object>[
        'מילון פשיטא',
        [1],
        List.filled(21, 'x'),
        ['x' * 101],
      ]) {
        expect(
          () => buildAdapter().execute('tools', 'dictionary', {
            'term': 'אבא',
            'dictionaries': bad,
          }),
          _codedError('error.invalid_params'),
          reason: '$bad',
        );
      }
    });

    test('ברירת המחדל "פשיטא" בלבד; dictionaries בוחר מילון בשמו', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const other = 'מילון שיח ישראל';
      final byDefault = await buildAdapter().execute('tools', 'dictionary', {
        'term': 'אבידתא',
      });
      final chosen = await buildAdapter().execute('tools', 'dictionary', {
        'term': 'אבידתא',
        'dictionaries': [other],
      });
      final peshita = await buildAdapter().execute('tools', 'dictionary', {
        'term': 'גברא',
      });

      final defaultAramaic = (byDefault as Map)['aramaic'] as List;
      final chosenAramaic = (chosen as Map)['aramaic'] as List;
      expect(
        defaultAramaic.every((e) => e['dictionary'] == 'מילון פשיטא'),
        isTrue,
      );
      final peshitaAramaic = (peshita as Map)['aramaic'] as List;
      expect(peshitaAramaic, isNotEmpty);
      expect(
        peshitaAramaic.every((e) => e['dictionary'] == 'מילון פשיטא'),
        isTrue,
      );
      expect(chosenAramaic, isNotEmpty);
      expect(chosenAramaic.every((e) => e['dictionary'] == other), isTrue);
    });
  });

  group('history.*', () {
    Bookmark entry(
      String title, {
      String? id,
      String? name,
      bool isSearch = false,
    }) => Bookmark(
      ref: title,
      book: TextBook(title: title),
      index: 0,
      workspaceId: id,
      workspaceName: name,
      isSearch: isSearch,
    );

    setUp(() {
      workspaceBloc.currentState = WorkspaceState(
        workspaces: [
          Workspace(id: 'a', name: 'א', tabs: const []),
          Workspace(id: 'b', name: 'ב', tabs: const []),
          Workspace(id: 'c', name: 'כפול', tabs: const []),
          Workspace(id: 'd', name: 'כפול', tabs: const []),
        ],
        activeWorkspaceId: 'a',
      );
    });

    test('list מסנן לשולחן הפעיל, כולל רשומה ישנה לפי שם', () async {
      historyBloc.currentState = HistoryLoaded([
        entry('בראשית', id: 'a', name: 'א'),
        entry('שמות', id: 'b', name: 'ב'),
        entry('ויקרא', name: 'א'),
        entry('במדבר', id: '', name: 'ב'),
        entry('דברים'),
        entry('יהושע', name: 'שם ישן'),
        entry('שופטים', name: 'כפול'),
        entry('רות', id: 'deleted'),
        entry('תורה', id: 'b', isSearch: true),
      ]);

      final data = await buildAdapter().execute('history', 'list', {}) as List;
      expect(data.map((e) => (e as Map)['title']), [
        'בראשית',
        'ויקרא',
        'דברים',
        'יהושע',
        'שופטים',
        'רות',
      ]);

      final all = await buildAdapter().execute('history', 'list', {
        'allWorkspaces': true,
      }) as List;
      expect(all, hasLength(8));
      expect((data.first as Map)['workspaceId'], 'a');
      expect((data[1] as Map)['workspaceId'], isNull);

      final searches =
          await buildAdapter().execute('history', 'listSearches', {}) as List;
      expect(searches.map((e) => (e as Map)['query']), ['תורה']);
    });

    test('remove שומר על הרשומה הגלויה גם כשהאינדקס השתנה', () async {
      final hidden = entry('בראשית', id: 'b', name: 'ב');
      final visible = entry('בראשית', id: 'a', name: 'א');
      historyBloc.currentState = HistoryLoaded([hidden, visible]);

      final removed = await buildAdapter().execute('history', 'remove', {
        'bookId': 'בראשית',
        'index': 0,
      });

      expect(removed, isTrue);
      expect(
        historyBloc.lastEvent,
        isA<RemoveHistory>().having((event) => event.index, 'index', 1),
      );

      final repository = _InMemoryHistoryRepository([visible, hidden]);
      final refreshedBloc = HistoryBloc(repository);
      addTearDown(refreshedBloc.close);
      await refreshedBloc.stream.firstWhere((state) => state is HistoryLoaded);
      final removal = refreshedBloc.stream.firstWhere(
        (state) => state is HistoryLoaded,
      );
      refreshedBloc.add(historyBloc.lastEvent!);
      await removal;
      expect(repository.stored.map((item) => item.workspaceId), ['b']);

      final removedAcrossWorkspaces = await buildAdapter().execute(
        'history',
        'remove',
        {'bookId': 'בראשית', 'index': 0, 'allWorkspaces': true},
      );

      expect(removedAcrossWorkspaces, isTrue);
      expect(
        historyBloc.lastEvent,
        isA<RemoveHistory>()
            .having((event) => event.index, 'index', 0)
            .having((event) => event.bookmark, 'bookmark', same(hidden)),
      );
    });

    group('add', () {
      setUp(() {
        final category = Category(
          title: 'x',
          description: '',
          shortDescription: '',
          order: 0,
          subCategories: [],
          books: [
            TextBook(id: 7, title: 'בראשית'),
            PdfBook(title: 'סרוק', path: 'a.pdf'),
          ],
          parent: null,
        );
        final library = Library(categories: [category]);
        category.parent = library;
        DataRepository.instance.library = Future.value(library);
        addTearDown(DataRepository.instance.invalidateLibraryCache);
      });

      test('רושם את ספר הספרייה במקום ובכתובת שנמסרו', () async {
        final added = await buildAdapter().execute('history', 'add', {
          'id': 7,
          'index': 12,
          'ref': 'בראשית פרק ב',
        });

        expect(added, isTrue);
        final entry =
            (historyBloc.lastEvent! as BulkAddHistory).snapshots.single;
        expect(entry.book.id, 7);
        expect(entry.book.title, 'בראשית');
        expect(entry.index, 12);
        expect(entry.ref, 'בראשית פרק ב');
        expect(entry.isSearch, isFalse);
      });

      test('מחליף את הרשומה הקודמת של הספר ושומר על המפרשים שבה', () async {
        final previous = Bookmark(
          ref: 'בראשית פרק א',
          book: TextBook(id: 7, title: 'בראשית'),
          index: 1,
          historySlot: 'slot',
          commentatorsToShow: const ['רש"י'],
        );
        historyBloc.currentState = HistoryLoaded([previous]);

        await buildAdapter().execute('history', 'add', {
          'bookId': 'בראשית',
          'index': 12,
          'ref': 'בראשית פרק ב',
        });

        final repository = _InMemoryHistoryRepository([previous]);
        final bloc = HistoryBloc(repository);
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((state) => state is HistoryLoaded);
        final written = bloc.stream.firstWhere(
          (state) => state is HistoryLoaded,
        );
        bloc.add(historyBloc.lastEvent!);
        await written;
        expect(repository.stored.single.index, 12);
        expect(repository.stored.single.commentatorsToShow, ['רש"י']);
      });

      test('ב-PDF האינדקס הוא מספר עמוד', () async {
        await buildAdapter().execute('history', 'add', {
          'bookId': 'סרוק',
          'index': 3,
        });

        final entry =
            (historyBloc.lastEvent! as BulkAddHistory).snapshots.single;
        expect(entry.index, 3);
        expect(entry.ref, 'סרוק עמוד 3');
        await expectLater(
          buildAdapter().execute('history', 'add', {
            'bookId': 'סרוק',
            'index': 0,
          }),
          _codedError('error.invalid_params'),
        );
      });

      test('ספר שאינו בספרייה וקלט שגוי אינם נרשמים', () async {
        expect(
          await buildAdapter().execute('history', 'add', {
            'bookId': 'אין כזה',
            'index': 0,
          }),
          isFalse,
        );
        for (final bad in <Map<String, dynamic>>[
          {'index': 0},
          {'bookId': 'בראשית'},
          {'bookId': 'בראשית', 'index': -1},
          {'bookId': 'בראשית', 'index': 0, 'ref': 5},
          {'bookId': 'בראשית', 'index': 0, 'ref': 'א' * 501},
        ]) {
          await expectLater(
            buildAdapter().execute('history', 'add', bad),
            _codedError('error.invalid_params'),
            reason: '$bad',
          );
        }
        expect(historyBloc.lastEvent, isNull);
      });
    });

    test('library.listRecentBooks מציג קריאות גלויות בלבד', () async {
      DataRepository.instance.library = Future.value(Library(categories: []));
      addTearDown(DataRepository.instance.invalidateLibraryCache);
      historyBloc.currentState = HistoryLoaded([
        entry('שמות', id: 'b'),
        entry('בראשית', id: 'a'),
      ]);

      final data = await buildAdapter().execute(
        'library',
        'listRecentBooks',
        {},
      ) as List;

      expect(data.map((e) => (e as Map)['title']), ['בראשית']);
    });
  });
}

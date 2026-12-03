import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/bridge/plugin_reference_resolver.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _HistoryBloc extends Fake implements HistoryBloc {}

class _NavigationBloc extends Fake implements NavigationBloc {}

class _CalendarCubit extends Fake implements CalendarCubit {}

class _WorkspaceBloc extends Fake implements WorkspaceBloc {}

class _SearchRepository extends Fake implements SearchRepository {}

class _NotesRepository extends Fake implements PersonalNotesRepository {}

class _BookOpenCoordinator extends Fake implements BookOpenCoordinator {}

class _MockBookOpenCoordinator extends Mock implements BookOpenCoordinator {}

class _TabsBloc extends Fake implements TabsBloc {
  _TabsBloc(TextBookTab tab)
    : state = TabsState(tabs: [tab], currentTabIndex: 0);

  @override
  final TabsState state;
}

class _PluginRegistry extends Fake implements PluginRegistryRepository {
  @override
  Future<bool?> getPermission(String pluginId, String permission) async => null;
}

PluginBridgeAdapter _adapterFor(
  TextBookTab tab, {
  BookOpenCoordinator? bookOpenCoordinator,
  Future<List<PluginReferenceHit>> Function(String)? resolveReference,
}) => PluginBridgeAdapter(
  InstalledPlugin(
    pluginId: 'test.reader.identity',
    name: 'Test Plugin',
    version: '1.0.0',
    installPath: '/',
    entrypointPath: 'index.html',
    enabled: true,
    pinned: true,
    manifest: PluginManifest(
      schemaVersion: 1,
      id: 'test.reader.identity',
      name: 'Test Plugin',
      version: '1.0.0',
      description: '',
      author: '',
      homepage: '',
      entrypoint: 'index.html',
      minAppVersion: '1.0.0',
      sdkVersion: '1.x',
      permissions: const ['reader.open', 'library.read'],
      networkEnabled: false,
      networkAllowlist: const [],
      toolTabTitle: 'Test Plugin',
      toolTabOrder: 1,
      defaultPinned: true,
      publishedDataTypes: const [],
    ),
    installedAt: DateTime(2026),
    updatedAt: DateTime(2026),
  ),
  dependencies: PluginBridgeDependencies(
    historyBloc: _HistoryBloc(),
    tabsBloc: _TabsBloc(tab),
    navigationBloc: _NavigationBloc(),
    calendarCubit: _CalendarCubit(),
    workspaceBloc: _WorkspaceBloc(),
    searchRepository: _SearchRepository(),
    personalNotesRepository: _NotesRepository(),
    bookOpenCoordinator: bookOpenCoordinator ?? _BookOpenCoordinator(),
    resolveReference: resolveReference,
    themePayloadBuilder: () => <String, dynamic>{},
    showConfirmDialog: ({required title, required content}) async => true,
    showWarningDialog: ({
      required title,
      required content,
      required subtitle,
    }) async => true,
  ),
  pluginRepository: _PluginRegistry(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DataRepository repository;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    repository = DataRepository.instance;
    repository.invalidateLibraryCache();
  });
  tearDown(() => repository.invalidateLibraryCache());

  for (final method in ['getCurrentRef', 'getCurrentState']) {
    test('reader.$method משלים זהות ספר שנפתח בכותרת בלבד — 6263', () async {
      const title = 'רש"י על בראשית';
      final tab = TextBookTab(book: TextBook(title: title), index: 604)
        ..currentTitle.value = 'פרק יב, פסוק ג';
      addTearDown(tab.dispose);
      final category = Category(
        title: 'בדיקה',
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: const [],
        books: [TextBook(id: 101, title: title)],
        parent: null,
      );
      final library = Library(categories: [category]);
      category.parent = library;
      repository.library = Future.value(library);
      final adapter = _adapterFor(tab);
      addTearDown(adapter.dispose);

      final result =
          await adapter.execute('reader', method, {}) as Map<String, dynamic>;

      expect(result['currentId'], 101);
      expect(result['bookUid'], 'id:101');
      expect(result['currentType'], 'text');
      expect(result['currentSource'], 'library');
      expect(result['currentIndex'], 604);
      expect(result['currentRef'], 'פרק יב, פסוק ג');
      if (method == 'getCurrentState') {
        final entry = (result['openTabs'] as List).single as Map;
        expect(entry['id'], 101);
        expect(entry['bookUid'], 'id:101');
        expect(entry['bookId'], title);
      }
      expect(tab.book.id, isNull);
    });
  }

  test(
    'getCurrentState מצלם את החלונית הפעילה פעם אחת בזמן טעינת קטלוג',
    () async {
      final loading = Completer<Library>();
      repository.library = loading.future;
      final tab = TextBookTab(book: TextBook(title: 'בראשית'), index: 604)
        ..currentTitle.value = 'מיקום ראשון';
      addTearDown(tab.dispose);
      final adapter = _adapterFor(tab);
      addTearDown(adapter.dispose);

      final pending = adapter.execute('reader', 'getCurrentState', {});
      await pumpEventQueue();
      tab.lines.reportExternalLine(700);
      tab.currentTitle.value = 'מיקום אחר';
      final library = Library(categories: [])
        ..books = [TextBook(id: 101, title: tab.book.title)];
      loading.complete(library);

      final result = await pending as Map<String, dynamic>;
      final entry = (result['openTabs'] as List).single as Map;
      expect(result['bookUid'], entry['bookUid']);
      expect(result['currentRef'], 'מיקום ראשון');
      expect(entry['currentRef'], result['currentRef']);
      expect(result['currentIndex'], 604);
      expect(entry['index'], result['currentIndex']);
    },
  );

  test('מזהה מהקורא מחזיר את המקטע מהחלונית החיה', () async {
    final tab = TextBookTab(book: TextBook(title: 'ספר מפה'), index: 0)
      ..currentTitle.value = 'פרק א';
    addTearDown(tab.dispose);
    tab.bloc.emit(
      TextBookLoaded.initial(
        book: tab.book,
        index: 0,
        showLeftPane: false,
        splitView: false,
      ).copyWith(content: const ['בְּרֵאשִׁית ברא'], removeNikud: true),
    );
    repository.library = Future.value(
      Library(categories: [])
        ..books = [TextBook(id: 101, title: tab.book.title)],
    );
    final adapter = _adapterFor(tab);
    addTearDown(adapter.dispose);

    final location =
        await adapter.execute('reader', 'getCurrentRef', {}) as Map;
    expect(location['bookUid'], 'id:101');
    repository.library = Future.value(
      Library(categories: [])
        ..books = [TextBook(id: 101, title: tab.book.title)],
    );
    final map = await adapter.execute('reader', 'getSectionTextMap', {
      'bookId': 'כותרת קודמת',
      'bookUid': location['bookUid'],
      'sectionIndex': location['currentIndex'],
      'layer': 'both',
    }) as Map;

    expect(map['sourceText'], 'בְּרֵאשִׁית ברא');
    expect(map['renderedText'], 'בראשית ברא');
    expect(map['currentRef'], 'פרק א');
    await expectLater(
      adapter.execute('reader', 'getSectionTextMap', {
        'bookId': tab.book.title,
        'bookUid': 'db:other:101',
        'sectionIndex': location['currentIndex'],
      }),
      throwsA(predicate((error) => '$error'.contains('error.not_found'))),
    );
  });

  test('מזהה מהקורא פותר גם ספר מהקטלוג שמחוץ לעץ', () async {
    const title = 'מהדורה אישית';
    final tab = TextBookTab(
      book: TextBook(title: title, source: BookSource.user),
      index: 0,
    );
    addTearDown(tab.dispose);
    repository.library = Future.value(
      Library(categories: [])
        ..books = [TextBook(id: 101, title: title)]
        ..offTreeBooks = [
          TextBook(id: 101, title: title, source: BookSource.user),
        ],
    );
    final adapter = _adapterFor(tab);
    addTearDown(adapter.dispose);

    final location =
        await adapter.execute('reader', 'getCurrentRef', {}) as Map;
    final metadata = await adapter.execute('library', 'getBookMetadata', {
      'bookUid': location['bookUid'],
    });

    expect(location['bookUid'], 'uid:101');
    expect(
      metadata,
      isA<Map>().having((value) => value['bookUid'], 'bookUid', 'uid:101'),
    );
  });

  test('קריאות שצריכות רק הפניה חוזרות לפני השלמת הקטלוג', () async {
    final loading = Completer<Library>();
    repository.library = loading.future;
    final tab = TextBookTab(book: TextBook(title: 'ספר בחירה'), index: 0)
      ..currentTitle.value = 'פרק א';
    addTearDown(tab.dispose);
    final state =
        TextBookLoaded.initial(
          book: tab.book,
          index: 0,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          content: const ['ישן וחדש'],
          selectedTextForNote: 'ישן',
          selectedTextSectionIndex: 0,
          selectedTextStart: 0,
          selectedTextEnd: 3,
        );
    tab.bloc.emit(state);
    final adapter = _adapterFor(tab);
    addTearDown(adapter.dispose);

    Map? selection;
    Map? section;
    final requests = [
      adapter.execute('reader', 'getSelection', {}).then((value) {
        selection = value as Map?;
      }),
      adapter
          .execute('reader', 'getSectionTextMap', {
            'bookId': tab.book.title,
            'sectionIndex': tab.index,
          })
          .then((value) {
            section = value as Map?;
          }),
    ];
    await pumpEventQueue();
    final completedBeforeCatalog = selection != null && section != null;
    tab.bloc.emit(
      state.copyWith(
        selectedTextForNote: 'חדש',
        selectedTextStart: 5,
        selectedTextEnd: 8,
      ),
    );
    loading.complete(Library(categories: []));
    await Future.wait(requests);

    expect(
      (completedBeforeCatalog, selection?['text'], section?['currentRef']),
      (true, 'ישן', 'פרק א'),
    );
  });

  test('ציטוט מקוצר שומר את שם ההלכות בכותרת שהקורא מעביר', () async {
    final books = {
      330: TextBook(id: 330, title: 'משנה תורה, הלכות תרומות', categoryId: 1),
      4222: TextBook(
        id: 4222,
        title: 'כסף משנה על משנה תורה, הלכות תרומות',
        categoryId: 1,
      ),
    };
    final category = Category(
      title: 'הלכה',
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: [],
      books: books.values.toList(),
      parent: null,
    );
    final library = Library(categories: [category]);
    category.parent = library;
    DataRepository.instance.library = Future.value(library);

    final repository = FindRefRepository(
      dataRepository: DataRepository.instance,
      respectHiddenLibrary: false,
      isReferenceBooksCacheLoaded: () => true,
      searchReferenceBooks: (query, {int limit = 50}) => [
        for (final MapEntry(key: id, value: book) in books.entries)
          if (query == normalizeForFindRefMatch(book.title))
            ReferenceBookHit(
              bookId: id,
              title: book.title,
              normalizedTitle: query,
              filePath: '',
              fileType: 'txt',
              matchRank: 0,
              orderIndex: 0,
            ),
      ],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      getAllAltTocFlatEntries: () async => const [],
      getAltStructureBookIds: () async => const [],
      getCategoryPath: (_) async => '',
      getCategoryPathSync: (_) => '',
      getAllUserBooks: () async => const [],
      resolveLineRefs: (ids, key) async => {
        if (key == 'ה יח')
          for (final MapEntry(key: id, value: book) in books.entries)
            if (ids.contains(id))
              id: (
                lineIndex: id + 100,
                lineId: id + 1000,
                heRef: '${book.title}, ה, יח',
              ),
      },
    );
    addTearDown(repository.dispose);
    final tab = TextBookTab(book: books[330]!, index: 0);
    addTearDown(tab.dispose);
    final mockCoordinator = _MockBookOpenCoordinator();
    final adapter = _adapterFor(
      tab,
      bookOpenCoordinator: mockCoordinator,
      resolveReference: buildPluginReferenceResolver(repository),
    );
    addTearDown(adapter.dispose);
    for (final MapEntry(key: id, value: book) in books.entries) {
      expect(
        await adapter.execute('reader', 'openBookAtRef', {
          'bookId': book.title,
          'ref': 'בפ״ה מהל׳ תרומות הי״ח',
        }),
        isTrue,
      );
      verify(
        mockCoordinator.openBook(book, id + 100, '', ignoreHistory: true),
      ).called(1);
    }
    const otherSection = 'בפ״ה מהל׳ ביכורים הי״ח';
    expect(
      await adapter.execute('reader', 'openBookAtRef', {
        'bookId': books[330]!.title,
        'ref': otherSection,
        'index': 9,
      }),
      isTrue,
    );
    verify(
      mockCoordinator.openBook(
        books[330]!,
        9,
        otherSection,
        ignoreHistory: true,
      ),
    ).called(1);
  });
}

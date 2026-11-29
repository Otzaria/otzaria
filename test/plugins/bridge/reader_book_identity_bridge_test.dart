import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _HistoryBloc extends Fake implements HistoryBloc {}

class _NavigationBloc extends Fake implements NavigationBloc {}

class _CalendarCubit extends Fake implements CalendarCubit {}

class _WorkspaceBloc extends Fake implements WorkspaceBloc {}

class _SearchRepository extends Fake implements SearchRepository {}

class _NotesRepository extends Fake implements PersonalNotesRepository {}

class _BookOpenCoordinator extends Fake implements BookOpenCoordinator {}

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

PluginBridgeAdapter _adapterFor(TextBookTab tab) => PluginBridgeAdapter(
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
    bookOpenCoordinator: _BookOpenCoordinator(),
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
}

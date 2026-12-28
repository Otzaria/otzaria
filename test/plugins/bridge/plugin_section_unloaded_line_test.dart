import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/migration/models/book.dart' as migration;
import 'package:otzaria/migration/models/category.dart' as migration;
import 'package:otzaria/migration/models/line.dart' as migration;
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:path/path.dart' as path;

import '../../helpers/seforim_fixture_db.dart';
import '../../test_helpers/memory_cache_provider.dart';

class _History extends Mock implements HistoryBloc {}

class _Navigation extends Mock implements NavigationBloc {}

class _Calendar extends Mock implements CalendarCubit {}

class _Workspace extends Mock implements WorkspaceBloc {}

class _Search extends Mock implements SearchRepository {}

class _Notes extends Mock implements PersonalNotesRepository {}

class _Coordinator extends Mock implements BookOpenCoordinator {}

class _Tabs extends Mock implements TabsBloc {
  _Tabs(this.state);
  @override
  TabsState state;
}

class _Grants extends PluginRegistryRepository {
  @override
  Future<bool?> getPermission(String pluginId, String permission) async => true;
}

/// קורא פתוח שהחזיק רק את השורה הראשונה: האחרות שוחררו מחוץ לחלון, כמו
/// בכרטיסייה ששורותיה נטענות בטווחים.
class _Reader extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _Reader(TextBook book)
    : super(
        TextBookLoaded.initial(
          book: book,
          index: 0,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          content: const ['בראשית א', '', ''],
          loadedLineFlags: const [true, false, false],
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: 'test.unloaded.line',
  name: 'test',
  version: '1.0.0',
  installPath: '/',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'test.unloaded.line',
    name: 'test',
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.x',
    permissions: const ['reader.open', 'library.content.read'],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'test',
    toolTabOrder: 1,
    defaultPinned: true,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  late TextBookTab reader;
  late PluginBridgeAdapter adapter;
  late _Tabs tabs;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('unloaded-line-');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(path.join(temporary.path, 'data'));
    final databasePath = SeforimFixtureDb.create(
      temporary,
      SeforimFixtureVariant.full,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      temporary.path,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      databasePath,
    );
    await SqliteDataProvider.instance.dispose();
    await SqliteDataProvider.instance.initialize();
    final book = TextBook(id: SeforimFixtureIds.bereshitId, title: 'בראשית');
    DataRepository.instance.library = Future.value(
      Library(categories: [])..books = [book],
    );
    reader = TextBookTab(book: book, index: 0, blocOverride: _Reader(book));
    tabs = _Tabs(TabsState(tabs: [reader], currentTabIndex: 0));
    adapter = PluginBridgeAdapter(
      _plugin(),
      dependencies: PluginBridgeDependencies(
        historyBloc: _History(),
        tabsBloc: tabs,
        navigationBloc: _Navigation(),
        calendarCubit: _Calendar(),
        workspaceBloc: _Workspace(),
        searchRepository: _Search(),
        personalNotesRepository: _Notes(),
        bookOpenCoordinator: _Coordinator(),
        themePayloadBuilder: () => {},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
      ),
      pluginRepository: _Grants(),
    );
  });

  tearDown(() async {
    adapter.dispose();
    await reader.bloc.close();
    DataRepository.instance.invalidateLibraryCache();
    await SqliteDataProvider.instance.dispose();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    await temporary.delete(recursive: true);
  });

  test(
    'שורה שהקורא הפתוח עוד לא טען נמסרת לתוסף מהספר ולא ריקה (issue #8390)',
    () async {
      final map = Map<String, dynamic>.from(
        await adapter.execute('reader', 'getSectionTextMap', {
          'bookId': 'בראשית',
          'sectionIndex': 1,
          'layer': 'both',
        }) as Map,
      );
      expect(map['sourceText'], 'שורה ב');
      expect(map['renderedText'], 'שורה ב');

      final found = Map<String, dynamic>.from(
        await adapter.execute('reader', 'findTextOccurrences', {
          'bookId': 'בראשית',
          'sectionIndex': 2,
          'query': 'שורה',
        }) as Map,
      );
      expect(found['totalCount'], 1);
    },
  );

  test('שורה טעונה נקראת מהקורא הפתוח כמו קודם', () async {
    final map = Map<String, dynamic>.from(
      await adapter.execute('reader', 'getSectionTextMap', {
        'bookId': 'בראשית',
        'sectionIndex': 0,
        'layer': 'both',
      }) as Map,
    );
    expect(map['sourceText'], 'בראשית א');
  });

  test('שורה ריקה שלא נטענה בספר אישי נשארת שורה קיימת', () async {
    final repo = await UserBooksDatabaseHolder.instance.repository;
    final category = await repo.insertCategory(
      const migration.Category(title: 'ספרים אישיים'),
    );
    final source = await repo.insertSource('personal', -1);
    final id = await repo.insertBook(
      migration.Book(
        categoryId: category,
        sourceId: source,
        title: 'ספר אישי',
        fileType: 'txt',
        totalLines: 3,
      ),
    );
    for (final entry in ['ראשון', '', 'שלישי'].indexed) {
      await repo.insertLine(
        migration.Line(
          bookId: id,
          lineIndex: entry.$1,
          content: entry.$2,
        ),
      );
    }
    final book = TextBook(
      id: id,
      title: 'ספר אישי',
      categoryId: category,
      source: BookSource.user,
    );
    await reader.bloc.close();
    reader = TextBookTab(book: book, index: 0, blocOverride: _Reader(book));
    tabs.state = TabsState(tabs: [reader], currentTabIndex: 0);
    final map = Map<String, dynamic>.from(
      await adapter.execute('reader', 'getSectionTextMap', {
        'bookId': 'ספר אישי',
        'sectionIndex': 1,
        'layer': 'both',
      }) as Map,
    );
    expect(map['sourceText'], '');
    expect(map['renderedText'], '');
  });

  test('אינדקס מעבר לסוף אינו מוחלף בשורה האחרונה', () async {
    await expectLater(
      adapter.execute('reader', 'getSectionTextMap', {
        'bookId': 'בראשית',
        'sectionIndex': 10,
      }),
      throwsA(predicate((error) => '$error'.contains('error.not_found'))),
    );
  });

  test('UID זר אינו נבחר לפי הכותרת של הכרטיסייה', () async {
    await expectLater(
      adapter.execute('reader', 'getSectionTextMap', {
        'bookId': 'בראשית',
        'bookUid': 'id:999999',
        'sectionIndex': 1,
      }),
      throwsA(predicate((error) => '$error'.contains('error.not_found'))),
    );
  });

  test('getBookContent מחזיר את כל הספר גם כשהוא פתוח בקורא חלקי', () async {
    final text = await adapter.execute('library', 'getBookContent', {
      'bookId': 'בראשית',
    });
    expect(text, 'בראשית א\nשורה ב\nשורה ג');
  });
}

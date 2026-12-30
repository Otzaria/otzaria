import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:path/path.dart' as p;

import '../../test_helpers/memory_cache_provider.dart';

const _title = 'ספר אישי';
const _other = 'ספר אחר';
const _lines = [
  'בראשית ברא אלהים את השמים ואת הארץ',
  'והארץ היתה תהו ובהו וחשך על פני תהום',
  'ויאמר אלהים יהי אור ויהי אור',
];

class _MockHistoryBloc extends Mock implements HistoryBloc {}

class _MockNavigationBloc extends Mock implements NavigationBloc {}

class _MockCalendarCubit extends Mock implements CalendarCubit {}

class _MockWorkspaceBloc extends Mock implements WorkspaceBloc {}

class _MockSearchRepository extends Mock implements SearchRepository {}

class _MockBookOpenCoordinator extends Mock implements BookOpenCoordinator {}

class _StubTabsBloc extends Mock implements TabsBloc {
  @override
  TabsState get state => TabsState.initial();
}

class _StubPluginRegistryRepository extends PluginRegistryRepository {
  @override
  Future<bool?> getPermission(String pluginId, String permission) async => true;
}

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: 'test.notes',
  name: 'Notes Test',
  version: '1.0.0',
  installPath: '/',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'test.notes',
    name: 'Notes Test',
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.x',
    permissions: const ['notes.read', 'notes.write'],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'Notes Test',
    toolTabOrder: 1,
    defaultPinned: true,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

final _notFound = throwsA(
  isA<Exception>().having(
    (e) => e.toString(),
    'message',
    contains('error.not_found'),
  ),
);

/// notes.* מול המסדים האמיתיים: הערה שייכת לספר שנמסר, ולא רק קיימת.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final notes = PersonalNotesDatabase.instance;
  late Directory root;
  late SeforimRepository userBooks;
  late int rootCategory, sourceId;
  late PluginBridgeAdapter adapter;
  late List<TextBook> catalog;

  Future<void> closeAll() async {
    await SqliteDataProvider.instance.dispose();
    await UserBooksDatabaseHolder.instance.close();
    await CacheDatabaseHolder.instance.close();
    await notes.close();
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('plugin_notes_owner_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(p.join(root.path, 'data'));
    await closeAll();
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      p.join(root.path, 'library'),
    );
    userBooks = await UserBooksDatabaseHolder.instance.repository;
    rootCategory = await userBooks.insertCategory(
      const migration_models.Category(title: 'ספרים אישיים'),
    );
    sourceId = await userBooks.insertSource('personal', -1);
    catalog = [];
    adapter = PluginBridgeAdapter(
      _plugin(),
      dependencies: PluginBridgeDependencies(
        historyBloc: _MockHistoryBloc(),
        tabsBloc: _StubTabsBloc(),
        navigationBloc: _MockNavigationBloc(),
        calendarCubit: _MockCalendarCubit(),
        workspaceBloc: _MockWorkspaceBloc(),
        searchRepository: _MockSearchRepository(),
        personalNotesRepository: PersonalNotesRepository(),
        bookOpenCoordinator: _MockBookOpenCoordinator(),
        themePayloadBuilder: () => <String, dynamic>{},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
      ),
      pluginRepository: _StubPluginRegistryRepository(),
    );
  });

  tearDown(() async {
    await closeAll();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  void publish() => DataRepository.instance.library = Future.value(
    Library(
      categories: [
        for (final book in catalog)
          Category(
            title: 'תיקייה ${book.categoryId}',
            description: '',
            shortDescription: '',
            order: book.categoryId!,
            subCategories: const [],
            books: [book],
            parent: null,
          ),
      ],
    ),
  );

  Future<TextBook> addBook(String folder, {String title = _title}) async {
    final category = await userBooks.insertCategory(
      migration_models.Category(
        title: folder,
        parentId: rootCategory,
        level: 1,
      ),
    );
    final file = File(p.join(root.path, folder, '$title.txt'));
    await file.create(recursive: true);
    await file.writeAsString(_lines.join('\n'));
    final id = await userBooks.insertBook(
      migration_models.Book(
        categoryId: category,
        sourceId: sourceId,
        title: title,
        isPersonal: true,
        isContentExternal: true,
        filePath: file.path,
        fileType: 'txt',
      ),
    );
    final book = TextBook(
      id: id,
      title: title,
      source: BookSource.user,
      categoryId: category,
      fileType: 'txt',
    );
    catalog.add(book);
    publish();
    return book;
  }

  Future<dynamic> call(String action, Map<String, dynamic> args) =>
      adapter.execute('notes', action, args);

  String uid(TextBook book) => 'uid:${book.id}';

  Future<String> noteIn(TextBook book, {bool whole = false}) async =>
      (await call('add', {
            'bookUid': uid(book),
            if (whole) 'scope': 'book' else 'lineNumber': 2,
            'content': 'הערה',
            'returnNote': true,
          }) as Map)['id']
          as String;

  final attempts = <String, Map<String, dynamic>>{
    'delete': {},
    'update': {'content': 'אחר'},
    'setLocation': {'lineNumber': 3},
  };

  Future<void> expectRefused(String noteId, Map<String, dynamic> book) async {
    final before = await notes.getNote(noteId);
    for (final MapEntry(key: action, value: args) in attempts.entries) {
      await expectLater(
        call(action, {...book, 'noteId': noteId, ...args}),
        _notFound,
        reason: action,
      );
      expect(await notes.getNote(noteId), before, reason: action);
    }
  }

  Future<void> expectAllowed(String noteId, Map<String, dynamic> book) async {
    for (final action in ['update', 'setLocation', 'delete']) {
      await call(action, {...book, 'noteId': noteId, ...attempts[action]!});
    }
    expect(await notes.getNote(noteId), isNull);
  }

  test('הערה של ספר אחר אינה נמחקת, נערכת או זזה', () async {
    final mine = await addBook('א');
    final other = await addBook('ב', title: _other);
    final id = await noteIn(other);
    await expectRefused(id, {'bookUid': uid(mine)});
    await expectRefused(id, {'bookId': '$_title|user'});
    await expectRefused(id, {'bookId': _other});
    await expectAllowed(id, {'bookUid': uid(other)});
  });

  test('ספרים אישיים באותה כותרת: רק הספר שההערה נכתבה בו', () async {
    final a = await addBook('א');
    final b = await addBook('ב');
    final inA = await noteIn(a), inB = await noteIn(b);
    await expectRefused(inA, {'bookUid': uid(b)});
    await expectRefused(inB, {'bookUid': uid(a)});
    await expectAllowed(inA, {'bookUid': uid(a)});
    await expectAllowed(inB, {'bookUid': uid(b)});
  });

  test('הערה של ספר שהוסר נגישה דרך המפתח המשותף', () async {
    final a = await addBook('א');
    final b = await addBook('ב');
    final old = await noteIn(a);
    final removed = await noteIn(a);
    await notes.updateNote((await notes.getNote(old))!.withoutEvidence());
    await expectAllowed(old, {'bookUid': uid(b)});

    await userBooks.deleteBookCompletely(a.id!);
    catalog.remove(a);
    publish();
    await expectRefused(removed, {'bookUid': uid(b)});
    const key = {'bookId': '$_title|user'};
    await call('update', {...key, 'noteId': removed, 'content': 'נערך'});
    expect((await notes.getNote(removed))!.content, 'נערך');
    await call('delete', {...key, 'noteId': removed});
    expect(await notes.getNote(removed), isNull);
  });

  test('מחיקה של הערה שכבר נמחקה מצליחה, כמו קודם', () async {
    final book = await addBook('א');
    final id = await noteIn(book);
    for (var i = 0; i < 2; i++) {
      expect(
        await call('delete', {'bookUid': uid(book), 'noteId': id}),
        isTrue,
      );
    }
  });

  test('מפתח ההערות בלי bookUid ממשיך לזהות הערה לפי המזהה שלה', () async {
    final a = await addBook('א');
    await addBook('ב');
    final id = await noteIn(a);
    const book = {'bookId': '$_title|user'};
    await call('update', {...book, 'noteId': id, 'content': 'נערך'});
    expect((await notes.getNote(id))!.content, 'נערך');
    await call('delete', {...book, 'noteId': id});
    expect(await notes.getNote(id), isNull);
  });
}

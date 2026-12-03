import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_status.dart';
import 'package:otzaria/attached_libraries/models/attached_update_manifest.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_library_update_service.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_api_catalog.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _method = 'library.listAttachedDatabases';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AttachedLibrariesRepository originalRepository;
  late AttachedLibraryUpdateService originalUpdates;
  late _ReadOnlyRepository repository;
  late _CachedUpdates updates;
  late _Registry registry;
  late PluginBridgeAdapter adapter;

  PluginBridgeAdapter createAdapter(InstalledPlugin plugin) {
    final result = PluginBridgeAdapter(
      plugin,
      windowDependenciesResolver: () =>
          throw StateError('קריאת מטא־נתונים אינה תלויה בחלון פעיל'),
      dependencies: PluginBridgeDependencies(
        historyBloc: _History(),
        tabsBloc: _Tabs(),
        navigationBloc: _Navigation(),
        calendarCubit: _Calendar(),
        workspaceBloc: _Workspace(),
        searchRepository: _Search(),
        personalNotesRepository: _Notes(),
        bookOpenCoordinator: _BookOpen(),
        themePayloadBuilder: () => {},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
      ),
      pluginRepository: registry,
    );
    addTearDown(result.dispose);
    return result;
  }

  Future<List<dynamic>> list() async =>
      await adapter
              .execute('library', 'listAttachedDatabases', {})
              .timeout(
                const Duration(seconds: 1),
              )
          as List<dynamic>;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    originalRepository = AttachedLibrariesRepository.instance;
    originalUpdates = AttachedLibraryUpdateService.instance;
    repository = _ReadOnlyRepository();
    updates = _CachedUpdates();
    registry = _Registry();
    AttachedLibrariesRepository.instance = repository;
    AttachedLibraryUpdateService.instance = updates;
    // ה-API אינו תלוי בטעינת ספרי הקטלוג או בפתיחת SQLite.
    DataRepository.instance.library = Completer<Library>().future;
    adapter = createAdapter(_plugin());
  });

  tearDown(() {
    AttachedLibrariesRepository.instance = originalRepository;
    AttachedLibraryUpdateService.instance = originalUpdates;
    DataRepository.instance.library = Future.value(Library(categories: []));
  });

  test('רשימה ריקה חוזרת בלי להמתין לקטלוג ובלי סריקה או בדיקת רשת', () async {
    expect(await list(), isEmpty);
    expect(repository.reads, 1);
    expect(updates.reads, isEmpty);
  });

  test(
    'מטא־נתונים בלבד, לרבות מסד מוסתר ומסד שאינו זמין',
    () async {
      repository.current = [
        _library('one', version: '42').copyWith(hidden: true),
        _library('two', status: AttachedLibraryStatus.unreachable),
      ];
      final results = await list();
      expect(results, [
        {
          'slug': 'one',
          'displayName': 'ספריית one',
          'dbVersion': '42',
          'status': 'ok',
          'updateAvailable': null,
        },
        {
          'slug': 'two',
          'displayName': 'ספריית two',
          'dbVersion': null,
          'status': 'unreachable',
          'updateAvailable': null,
        },
      ]);
      final encoded = jsonEncode(results);
      expect(encoded, isNot(contains('/private')));
      expect(encoded, isNot(contains('folderPath')));
      expect(encoded, isNot(contains('manifest')));
    },
  );

  final offer = AttachedUpdateOffer(
    manifest: const AttachedUpdateManifest(
      libraryId: 'one',
      dbVersion: 43,
      full: AttachedUpdateArtifact(
        compression: AttachedUpdateCompression.zstd,
        size: 100,
        sha256: 'digest',
        parts: [],
      ),
    ),
    manifestBytes: Uint8List(0),
    signature: Uint8List(0),
    domain: 'private.example',
  );
  for (final (status, available) in <(AttachedUpdateStatus, bool?)>[
    (const AttachedUpdateIdle(), null),
    (const AttachedUpdateChecking(), null),
    (const AttachedUpdateUpToDate(), false),
    (const AttachedUpdateInstalled(43), false),
    (AttachedUpdateAvailable(offer), true),
    (
      AttachedUpdateInProgress(offer, phase: AttachedUpdatePhase.download),
      true,
    ),
    (const AttachedUpdateFailed(AttachedUpdateError.network), null),
    (AttachedUpdateFailed(AttachedUpdateError.fileLocked, offer: offer), true),
  ]) {
    test(
      'מצב עדכון שמור ${status.runtimeType} מחזיר $available בלי בדיקה חדשה',
      () async {
        final library = _library('one', version: '42');
        repository.current = [library];
        updates.current[library.path] = status;
        expect((await list()).single['updateAvailable'], available);
        expect(updates.reads, [library.path]);
      },
    );
  }

  test('כל קריאה מקבלת צילום חדש בלי לשנות תשובה קודמת או את המקור', () async {
    final first = _library('one', version: '42');
    repository.current = [first];
    final before = await list();
    repository.current = [
      _library('one', version: '43'),
      _library('two', status: AttachedLibraryStatus.duplicateSlug),
    ];
    updates.current[first.path] = const AttachedUpdateInstalled(43);
    final after = await list();
    expect(before, hasLength(1));
    expect(before.single['dbVersion'], '42');
    expect(before.single['updateAvailable'], isNull);
    expect(after, hasLength(2));
    expect(after.first['dbVersion'], '43');
    expect(after.first['updateAvailable'], isFalse);
    (after.first as Map)['displayName'] = 'שינוי של התוסף';
    expect(repository.current.first.displayName, 'ספריית one');
  });

  for (final (declared, granted) in [
    (false, false),
    (false, true),
    (true, false),
  ]) {
    test(
      'אין חשיפת רשימה בלי הרשאה: הצהרה=$declared, הענקה=$granted',
      () async {
        final plugin = _plugin(
          permissions: declared ? ['library.books.read'] : [],
        );
        registry.granted = granted;
        final handler = PluginBridgeHandler(
          plugin,
          adapter: createAdapter(plugin),
          registry: registry,
        );
        final response = await handler.handleRpcForTesting([
          {'method': _method, 'payload': <String, dynamic>{}},
        ]) as Map;
        expect(response['success'], isFalse);
        expect(response['error']['code'], 'permission_denied');
        expect(repository.reads, 0);
      },
    );
  }

  test('שלילת הרשאה בזמן ההמתנה חלה רק על מופעי התוסף שנשלל', () async {
    final revoked = _plugin();
    final other = _plugin(id: 'test.attached.metadata.other');
    repository.current = [_library('one')];
    final pendingGrant = Completer<bool?>();
    registry.pendingGrant = pendingGrant.future;
    final revokedHandler = PluginBridgeHandler(
      revoked,
      adapter: adapter,
      registry: registry,
    );
    final otherHandler = PluginBridgeHandler(
      other,
      adapter: createAdapter(other),
      registry: registry,
    );
    final request = [
      {'method': _method, 'payload': <String, dynamic>{}},
    ];
    final revokedCall = revokedHandler.handleRpcForTesting(request);
    final otherCall = otherHandler.handleRpcForTesting(request);
    expect(registry.permissionReads, [revoked.pluginId, other.pluginId]);
    PluginRegistryRepository.revokePendingFileAccess(revoked.pluginId);
    pendingGrant.complete(true);
    final rejected = await revokedCall as Map;
    final accepted = await otherCall as Map;
    expect(rejected['success'], isFalse);
    expect(rejected['error']['code'], 'error.permission_denied');
    expect(accepted['success'], isTrue);
    expect(repository.reads, 1);
  });

  test('מופע שדפו הוחלף בזמן בדיקת ההרשאה לא מקבל נתונים', () async {
    final plugin = _plugin();
    final handler = PluginBridgeHandler(
      plugin,
      adapter: adapter,
      registry: registry,
    );
    final pendingGrant = Completer<bool?>();
    registry.pendingGrant = pendingGrant.future;
    final call = handler.handleRpcForTesting([
      {'method': _method, 'payload': <String, dynamic>{}},
    ]);
    expect(registry.permissionReads, [plugin.pluginId]);
    adapter.releaseBookContentPage();
    pendingGrant.complete(true);
    final response = await call as Map;
    expect(response['success'], isFalse);
    expect(response['error']['code'], 'error.unavailable');
    expect(repository.reads, 0);
  });

  test('קריאה מורשית דרך הגשר מחזירה את אותו חוזה ואת גרסת ה-SDK', () async {
    repository.current = [_library('one')];
    final handler = PluginBridgeHandler(
      _plugin(),
      adapter: adapter,
      registry: registry,
    );
    final response = await handler.handleRpcForTesting([
      {'method': _method, 'payload': <String, dynamic>{}},
    ]) as Map;
    expect(response['success'], isTrue);
    expect((response['data'] as List).single['slug'], 'one');
    expect(pluginApiMethodPermissions[_method], 'library.books.read');
    expect(pluginApiValidationPermissions[_method], 'library.books.read');
    expect(pluginApiPermissionHints[_method], 'library.books.read');
    expect(pluginApiMinVersions[_method], '0.9.99');
  });
}

AttachedLibrary _library(
  String slug, {
  String? version,
  AttachedLibraryStatus status = AttachedLibraryStatus.ok,
}) => AttachedLibrary(
  slug: slug,
  displayName: 'ספריית $slug',
  path: '/private/$slug/seforim.db',
  folderPath: '/private',
  status: status,
  fingerprint: version == null
      ? null
      : AttachedLibraryFingerprint(
          size: 100,
          modifiedMs: 1,
          dbVersion: version,
        ),
  addedAt: DateTime(2026),
);

class _ReadOnlyRepository implements AttachedLibrariesRepository {
  List<AttachedLibrary> current = [];
  int reads = 0;
  @override
  List<AttachedLibrary> get libraries {
    reads++;
    return current;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('אסור לסרוק או לשנות מסדים בקריאת מטא־נתונים');
}

class _CachedUpdates implements AttachedLibraryUpdateService {
  final current = <String, AttachedUpdateStatus>{};
  final reads = <String>[];
  @override
  AttachedUpdateStatus statusForMetadata(AttachedLibrary library) {
    reads.add(library.path);
    return current[library.path] ?? const AttachedUpdateIdle();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('אסור לבדוק רשת או להתקין עדכון בקריאת מטא־נתונים');
}

class _Registry extends PluginRegistryRepository {
  bool granted = true;
  Future<bool?>? pendingGrant;
  final permissionReads = <String>[];

  @override
  Future<bool?> getPermission(String pluginId, String permission) async {
    permissionReads.add(pluginId);
    return pendingGrant == null ? granted : await pendingGrant;
  }
}

class _History extends Mock implements HistoryBloc {}

class _Navigation extends Mock implements NavigationBloc {}

class _Calendar extends Mock implements CalendarCubit {}

class _Workspace extends Mock implements WorkspaceBloc {}

class _Search extends Mock implements SearchRepository {}

class _Notes extends Mock implements PersonalNotesRepository {}

class _BookOpen extends Mock implements BookOpenCoordinator {}

class _Tabs extends Mock implements TabsBloc {
  @override
  TabsState get state => TabsState.initial();
}

InstalledPlugin _plugin({
  String id = 'test.attached.metadata',
  List<String> permissions = const ['library.books.read'],
}) => InstalledPlugin(
  pluginId: id,
  name: 'Metadata',
  version: '1.0.0',
  installPath: '/',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: id,
    name: 'Metadata',
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '0.9.99',
    sdkVersion: '1.x',
    permissions: permissions,
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'Metadata',
    toolTabOrder: 1,
    defaultPinned: false,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

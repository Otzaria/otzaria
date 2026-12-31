import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/memory_settings_cache.dart';

const _plugin = 'closed.window.plugin';
const _other = 'other.plugin';
const _calendar = 'builtin.calendar';
const _slot = 2;

class _PluginStateBloc extends Cubit<PluginSystemState>
    implements PluginSystemBloc {
  _PluginStateBloc() : super(const PluginSystemLoaded([]));

  @override
  final repository = PluginRegistryRepository();

  @override
  void add(PluginSystemEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<String> _ids(Iterable<OpenedTab> tabs) => [
  for (final tab in tabs.expand(leafPanes))
    tab is ToolTab ? tab.toolId : tab.title,
];

/// #7883, דרך רביעית שלא נסגרה ב-PR #8446: חלון שנסגר (Ctrl+Shift+T,
/// משבצת שנשארה, הפעלה הבאה) שומר את הסשן שלו. השבתה בזמן שהוא סגור לא
/// נגעה בו, ושחזורו החזיר את כרטיסיות התוסף. הסשן נושא עכשיו סימן מים של
/// היומן, והחלון המשוחזר סוגר את מה שנסגר אחריו.
void main() {
  WidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late UserStateDatabase database;
  late WindowSessionStore sessions;
  late PluginTabClosures closures;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('closed_window_plugin');
    RunnerWindowChannel.debugSupportedOverride = false;
    database = UserStateDatabase.openAt(p.join(tempDir.path, 'user_state.db'));
    await database.database;
    sessions = WindowSessionStore(database: database);
    closures = PluginTabClosures.memory();
    PluginTabClosures.instanceForTesting = closures;
  });

  tearDown(() async {
    PluginTabClosures.instanceForTesting = null;
    database.close();
    RunnerWindowChannel.debugSupportedOverride = null;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  TabsRepository repositoryAt(int slot) => TabsRepository(
    sessions: sessions,
    window: WindowTabsSession(slot: () => slot),
  );

  /// חלון עם [tabs] וצופה ביומן, כמו `MainWindowScreen`.
  Future<(TabsBloc, PluginTabClosureWatcher)> openWindow({
    List<OpenedTab>? tabs,
    int slot = _slot,
    bool watchFirst = false,
  }) async {
    final repository = repositoryAt(slot);
    final bloc = TabsBloc(repository: repository, session: repository.window);
    final watcher = PluginTabClosureWatcher(
      tabs: bloc,
      plugins: _PluginStateBloc(),
      closures: closures,
    );
    if (watchFirst) watcher.start();
    if (tabs == null) {
      bloc.add(LoadTabs());
    } else {
      bloc.add(ReplaceAllTabs(tabs, 0));
    }
    await pumpEventQueue();
    if (!watchFirst) watcher.start();
    await pumpEventQueue();
    return (bloc, watcher);
  }

  /// סגירת החלון: הכרטיסיות נשמרות לסשן (ה-flush של `TabsBloc.close`).
  Future<void> closeWindow((TabsBloc, PluginTabClosureWatcher) window) async {
    window.$2.dispose();
    await window.$1.close();
  }

  test('closed window restored after a disable has no tab of the plugin '
      '(fails on 32641b219: the tab came back)', () async {
    final a = await openWindow(
      tabs: [
        ToolTab(toolId: _plugin, title: 'תוסף'),
        ToolTab(toolId: _calendar, title: 'לוח'),
      ],
    );
    await closeWindow(a);

    await closures.record(_plugin, PluginTabClosureKind.disable);

    final restored = await openWindow();
    addTearDown(() => closeWindow(restored));
    expect(_ids(restored.$1.state.tabs), [_calendar]);
  });

  test('the same when the journal is read only after the window loaded '
      '(the watcher closes the tab)', () async {
    final a = await openWindow(
      tabs: [
        ToolTab(toolId: _plugin, title: 'תוסף'),
        ToolTab(toolId: _calendar, title: 'לוח'),
      ],
    );
    await closeWindow(a);
    await closures.record(_plugin, PluginTabClosureKind.disable);

    // יומן שעוד לא נקרא כשהחלון טוען את הסשן.
    final stored = List.of(closures.entries);
    final read = Completer<List<PluginTabClosure>>();
    closures = PluginTabClosures(read: () => read.future);
    PluginTabClosures.instanceForTesting = closures;

    final restored = await openWindow(watchFirst: true);
    addTearDown(() => closeWindow(restored));
    expect(_ids(restored.$1.state.tabs), [_plugin, _calendar]);

    read.complete(stored);
    await pumpEventQueue();
    expect(_ids(restored.$1.state.tabs), [_calendar]);
  });

  test('a pane of a split tab closes, the other pane and the active tab '
      'stay', () async {
    final a = await openWindow(
      tabs: [
        ToolTab(toolId: _calendar, title: 'לוח'),
        CombinedTab(
          leftTab: ToolTab(toolId: _plugin, title: 'תוסף'),
          rightTab: ToolTab(toolId: _other, title: 'אחר'),
        ),
      ],
    );
    a.$1.add(SetCurrentTab(1));
    await pumpEventQueue();
    await closeWindow(a);
    await closures.record(_plugin, PluginTabClosureKind.disable);

    final restored = await openWindow();
    addTearDown(() => closeWindow(restored));
    expect(_ids(restored.$1.state.tabs), [_calendar, _other]);
    expect(restored.$1.state.currentTabIndex, 1);
  });

  test('a tab opened after the plugin was enabled again is kept', () async {
    await closures.record(_plugin, PluginTabClosureKind.disable);
    await closures.record(_plugin, PluginTabClosureKind.enable);
    final a = await openWindow(
      tabs: [ToolTab(toolId: _plugin, title: 'תוסף')],
    );
    await closeWindow(a);

    final restored = await openWindow();
    addTearDown(() => closeWindow(restored));
    expect(_ids(restored.$1.state.tabs), [_plugin]);
  });

  test(
    'a session without a watermark (older version) closes nothing',
    () async {
      await sessions.save(
        _slot,
        tabsJson: '[${_toolJson(_plugin)}]',
        currentIndex: 0,
      );
      await closures.record(_plugin, PluginTabClosureKind.disable);

      final restored = await openWindow();
      addTearDown(() => closeWindow(restored));
      expect(_ids(restored.$1.state.tabs), [_plugin]);
    },
  );

  test('the watermark survives the closed-windows list and the restore '
      'into another slot', () async {
    await sessions.save(
      5,
      tabsJson: '[]',
      currentIndex: 0,
      pluginClosureSeq: 7,
    );
    final saved = (await sessions.load(5))!;
    expect(saved.pluginClosureSeq, 7);

    await sessions.saveClosed([saved], removeSlot: 5);
    final closed = (await sessions.loadClosed()).single;
    expect(closed.pluginClosureSeq, 7);

    await sessions.saveClosed(const [], activate: closed.atSlot(3));
    expect((await sessions.load(3))!.pluginClosureSeq, 7);
  });

  test('a database of the previous version gets the column', () async {
    final path = p.join(tempDir.path, 'old.db');
    final old = sqlite3.sqlite3.open(path);
    old.execute('''
      CREATE TABLE window_sessions (
        slot INTEGER PRIMARY KEY,
        tabs_json TEXT NOT NULL,
        current_index INTEGER NOT NULL,
        active_workspace_id TEXT,
        bounds_json TEXT,
        updated_at INTEGER NOT NULL
      )
    ''');
    old.execute(
      "INSERT INTO window_sessions VALUES (1, '[]', 0, NULL, NULL, 0)",
    );
    old.execute('PRAGMA user_version = 1');
    old.close();

    final upgraded = UserStateDatabase.openAt(path);
    addTearDown(upgraded.close);
    await upgraded.database;
    final store = WindowSessionStore(database: upgraded);
    expect((await store.load(1))!.pluginClosureSeq, isNull);
    await store.save(1, tabsJson: '[]', currentIndex: 0, pluginClosureSeq: 4);
    expect((await store.load(1))!.pluginClosureSeq, 4);
  });

  test('merging sessions keeps the oldest watermark', () async {
    await sessions.save(
      1,
      tabsJson: '[]',
      currentIndex: 0,
      pluginClosureSeq: 9,
    );
    await sessions.save(
      4,
      tabsJson: '[${_toolJson(_plugin)}]',
      currentIndex: 0,
      pluginClosureSeq: 3,
    );
    await sessions.adoptInto(1);
    expect((await sessions.load(1))!.pluginClosureSeq, 3);
  });
}

String _toolJson(String toolId) {
  final tab = ToolTab(toolId: toolId, title: 'x');
  final json = tab.toJson();
  tab.dispose();
  return _encode(json);
}

String _encode(Object? value) => const JsonEncoder().convert(value);

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';

import '../helpers/memory_settings_cache.dart';

class _TabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}

const _plugin = 'test.plugin';

/// #7883, סעיף 1 של סגירת #8446: עריכה שהתחילה אחרי שהאזהרה הוצגה (למשל
/// בחלון אחר, בזמן שהדיאלוג פתוח) לא אושרה, ולכן ההשבתה אינה סוגרת את
/// הכרטיסייה שלה. היא נשארת עם הודעת "התוסף מושבת", ונסגרת באזהרה משלה.
void main() {
  final registry = PluginUnsavedChangesRegistry.instance;
  late TabsBloc bloc;
  late ToolTab edited;
  late ToolTab clean;

  PluginInstanceKey keyOf(ToolTab tab) =>
      (pluginId: tab.toolId, instanceId: tab.instanceId);

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    edited = ToolTab(toolId: _plugin, title: 'עריכה');
    clean = ToolTab(toolId: _plugin, title: 'נקייה');
    bloc = TabsBloc(repository: _TabsRepository());
    bloc.add(ReplaceAllTabs([edited, clean], 0));
    await bloc.stream.firstWhere((s) => s.tabs.length == 2);
  });

  tearDown(() async {
    registry.removeInstance(keyOf(edited));
    registry.removeInstance(keyOf(clean));
    await bloc.close();
  });

  Future<List<String>> prune() async {
    bloc.add(const PrunePluginTabs({_plugin}));
    await pumpEventQueue();
    return bloc.state.tabs.map((t) => t.title).toList();
  }

  test('עריכה שלא הוצגה באזהרה: הכרטיסייה שלה נשארת', () async {
    registry.set(keyOf(edited), hasChanges: true, message: 'טיוטה');
    expect(await prune(), ['עריכה']);
  });

  test('עריכה שהוצגה באזהרה, באותה הודעה: נסגרת', () async {
    registry.set(keyOf(edited), hasChanges: true, message: 'טיוטה');
    registry.markShownForClosing([keyOf(edited)]);
    expect(await prune(), isEmpty);
  });

  test('ההודעה השתנתה אחרי האזהרה: נשארת', () async {
    registry.set(keyOf(edited), hasChanges: true, message: 'טיוטה');
    registry.markShownForClosing([keyOf(edited)]);
    registry.set(keyOf(edited), hasChanges: true, message: 'טיוטה ועוד שורה');
    expect(await prune(), ['עריכה']);
  });
}

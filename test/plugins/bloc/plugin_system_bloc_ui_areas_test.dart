import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/plugins/models/plugin_ui_area.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_installer_service.dart';
import 'package:otzaria/plugins/services/plugin_library_books_registry.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/plugins/services/plugin_search_field_actions_registry.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';
import 'package:otzaria/plugins/services/plugin_ui_area_access.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../helpers/memory_settings_cache.dart';
import '../ui_area_test_support.dart';

/// מול מסד אמיתי: מה שמוצג בפועל אחרי טעינה, עדכון תוסף, שינוי הרשאה ואיפוס.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = 'test.areas';
  late Directory tempDir;
  late PluginRegistryRepository repo;
  late PluginSystemBloc bloc;

  InstalledPlugin plugin({String version = '1.0.0'}) => uiAreaPlugin(
    version: version,
    permissions: allAreasPermissions,
    startup: allAreasStartup,
  );
  Map<String, bool> grants({bool master = true}) => {
    for (final permission in allAreasPermissions)
      permission: master || permission != 'app.startup_contributions',
  };

  Set<String> shown() => {
    for (final (owner, item) in PluginToolbarRegistry.instance.getAll())
      if (owner == id) item.id,
    for (final (owner, item) in ContextMenuRegistry.instance.getAll())
      if (owner == id) item.id,
    for (final (owner, item) in PluginSearchDialogRegistry.instance.getAll())
      if (owner == id) item.id,
    for (final (owner, item)
        in PluginSearchFieldActionsRegistry.instance.actionsFor(
          PluginSearchField.fullText,
        ))
      if (owner == id) item.id,
    for (final provider
        in PluginLibraryBooksRegistry.instance.referenceProviders)
      if (provider.pluginId == id) provider.id,
  };
  const everything = {'bar', 'more', 'menu', 'open', 'source', 'mic', 'books'};

  Future<void> run(PluginSystemEvent event) async {
    final loaded = bloc.stream.firstWhere((s) => s is PluginSystemLoaded);
    bloc.add(event);
    await loaded.timeout(const Duration(seconds: 10));
  }

  Future<void> set(PluginUiArea area, {required bool allowed}) async {
    bloc.add(
      SetPluginUiAreaRequested(pluginId: id, area: area, allowed: allowed),
    );
    for (
      var i = 0;
      i < 100 && PluginUiAreaAccess.instance.allows(id, area) != allowed;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria-ui-areas-');
    await Settings.init(cacheProvider: MemorySettingsCache());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    await PluginSystemDatabase.instance.close();
    repo = PluginRegistryRepository();
    await repo.savePluginWithPermissions(plugin(), grants());
    bloc = PluginSystemBloc(
      repository: repo,
      installerService: PluginInstallerService(repository: repo),
    );
    await run(LoadPlugins());
  });

  tearDown(() async {
    await repo.deletePlugin(id);
    await run(LoadPlugins());
    await bloc.close();
    await PluginSystemDatabase.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('ברירת המחדל זהה למצב בלי הגדרה: כל הרכיבים מוצגים', () {
    expect(shown(), everything);
  });

  test('כל אזור מסיר ומחזיר מיד רק את הרכיבים שלו', () async {
    const byArea = {
      PluginUiArea.contextMenus: {'menu'},
      PluginUiArea.readerToolbars: {'bar'},
      PluginUiArea.overflowMenus: {'more'},
      PluginUiArea.searchFields: {'mic'},
      PluginUiArea.searchDialog: {'open', 'source'},
      PluginUiArea.externalSearch: {'source'},
      PluginUiArea.libraryLookup: {'books'},
    };
    for (final MapEntry(key: area, value: items) in byArea.entries) {
      await set(area, allowed: false);
      expect(shown(), everything.difference(items), reason: area.name);
      await set(area, allowed: true);
      expect(shown(), everything, reason: area.name);
    }
  });

  test('הבחירה שורדת הפעלה מחדש ועדכון גרסה עם הרשאות חדשות', () async {
    await set(PluginUiArea.contextMenus, allowed: false);
    await PluginSystemDatabase.instance.close();
    await repo.savePluginWithPermissions(plugin(version: '2.0.0'), grants());
    await run(LoadPlugins());
    expect(shown(), everything.difference({'menu'}));
  });

  test('כיבוי ההגדרה הראשית והדלקתה מחזירים את הבחירות הפרטניות', () async {
    await set(PluginUiArea.libraryLookup, allowed: false);
    await run(
      const SetPluginPermissionRequested(
        pluginId: id,
        permission: 'app.startup_contributions',
        granted: false,
      ),
    );
    expect(shown(), isEmpty);
    expect(await repo.getBlockedUiAreas(), {
      id: {'libraryLookup'},
    });
    await run(
      const SetPluginPermissionRequested(
        pluginId: id,
        permission: 'app.startup_contributions',
        granted: true,
      ),
    );
    expect(shown(), everything.difference({'books'}));
  });

  test('אזור פתוח אינו מעניק הרשאה שהמשתמש כיבה', () async {
    await run(
      const SetPluginPermissionRequested(
        pluginId: id,
        permission: 'reader.context_menu',
        granted: false,
      ),
    );
    await set(PluginUiArea.contextMenus, allowed: false);
    await set(PluginUiArea.contextMenus, allowed: true);
    expect(shown(), everything.difference({'menu'}));
    expect(await repo.getPermission(id, 'reader.context_menu'), isFalse);
  });

  test('איפוס נתוני התוסף משאיר את הבחירה, והסרה מוחקת אותה', () async {
    await set(PluginUiArea.searchDialog, allowed: false);
    await repo.clearPluginData(id);
    expect(await repo.getBlockedUiAreas(), {
      id: {'searchDialog'},
    });
    await repo.deletePlugin(id);
    expect(await repo.getBlockedUiAreas(), isEmpty);
    await repo.savePluginWithPermissions(plugin(), grants());
    await run(LoadPlugins());
    expect(shown(), everything);
  });
}

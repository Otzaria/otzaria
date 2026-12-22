import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_startup_contributions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';

/// שומר את האזורים החסומים בזיכרון, כמו הטבלה ב-DB.
class MemoryUiAreaRepository implements PluginRegistryRepository {
  final Map<String, Set<String>> blocked = {};

  /// רץ באמצע קריאה, לפני שהתוצאה שלה מוחזרת.
  Future<void> Function()? duringRead;

  @override
  Future<Map<String, Set<String>>> getBlockedUiAreas() async {
    final snapshot = {
      for (final entry in blocked.entries) entry.key: {...entry.value},
    };
    final hook = duringRead;
    duringRead = null;
    await hook?.call();
    return snapshot;
  }

  @override
  Future<void> setUiAreaBlocked(
    String pluginId,
    String area, {
    required bool blocked,
  }) async {
    final areas = this.blocked.putIfAbsent(pluginId, () => {});
    blocked ? areas.add(area) : areas.remove(area);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

InstalledPlugin uiAreaPlugin({
  String id = 'test.areas',
  String version = '1.0.0',
  List<String> permissions = const [],
  Map<String, dynamic>? startup,
}) => InstalledPlugin(
  pluginId: id,
  name: 'תוסף אזורים',
  version: version,
  installPath: '/tmp/$id',
  entrypointPath: '/tmp/$id/index.html',
  enabled: true,
  pinned: false,
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  manifest: PluginManifest(
    schemaVersion: 1,
    id: id,
    name: 'תוסף אזורים',
    version: version,
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '0.9.0',
    sdkVersion: '1.x',
    permissions: permissions,
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'Tab',
    toolTabOrder: 0,
    defaultPinned: false,
    publishedDataTypes: const [],
    startup: startup == null
        ? null
        : PluginStartupContributions.fromJson(startup),
  ),
);

/// תוסף שתורם לכל שבעת האזורים.
const allAreasPermissions = [
  'app.startup_contributions',
  'reader.toolbar',
  'reader.context_menu',
  'search.dialog',
  'search.field_actions',
  'library.books.provide',
];

const allAreasStartup = <String, dynamic>{
  'toolbarItems': [
    {'id': 'bar', 'title': 'בסרגל', 'icon': 'apps_24_regular'},
    {
      'id': 'more',
      'title': 'בתפריט',
      'icon': 'apps_24_regular',
      'placement': 'overflow',
    },
  ],
  'contextMenuItems': [
    {'id': 'menu', 'title': 'בלחיצה ימנית'},
  ],
  'searchDialogItems': [
    {
      'id': 'open',
      'type': 'checkbox',
      'title': 'חפש בתוסף',
      'openPluginOnSubmit': true,
      'resultsAction': 'המשך בתוסף',
    },
    {
      'id': 'source',
      'type': 'switch',
      'title': 'מקור חיצוני',
      'resultsProvider': 'extsource',
    },
  ],
  'searchFieldActions': [
    {'id': 'mic', 'title': 'הכתבה'},
  ],
  'libraryBooks': [
    {
      'id': 'books',
      'provider': 'extbooks',
      'title': 'ספרי התוסף',
      'referenceSearch': true,
    },
  ],
};

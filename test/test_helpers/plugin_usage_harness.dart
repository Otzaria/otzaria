import 'dart:convert';

import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';

/// תוסף עם דף כלי, לבדיקות של מעקב השימוש בהרחבות.
InstalledPlugin usagePlugin(
  String id, {
  String? name,
  String version = '1.0.0',
  bool enabled = true,
  bool runOnStartup = false,
  bool networkAccess = false,
  String sourceType = 'packaged',
  List<String> permissions = const [],
}) => InstalledPlugin(
  pluginId: id,
  name: name ?? id,
  version: version,
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: enabled,
  pinned: false,
  runOnStartupGranted: runOnStartup,
  networkAccessGranted: networkAccess,
  sourceType: sourceType,
  devRootPath: sourceType == 'packaged' ? null : '/dev/$id',
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': name ?? id,
    'version': version,
    'entrypoint': 'index.html',
    'permissions': permissions,
    'network': {'enabled': networkAccess},
    'contributes': {
      'toolTab': {'title': name ?? id},
    },
  }),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

/// [PluginUsageTracker] עם שעון ואחסון נשלטים.
class PluginUsageHarness {
  PluginUsageHarness({List<InstalledPlugin>? plugins})
    : plugins = plugins ?? [usagePlugin('ext')] {
    restartApp();
  }

  DateTime now = DateTime(2026, 3, 1, 9);
  String? raw;
  bool ready = true;
  bool offline = false;
  int writes = 0;
  List<InstalledPlugin> plugins;
  final Map<String, PluginTrustMark> marks = {};
  late PluginUsageTracker tracker;

  /// הפעלה חדשה של אוצריא על אותו אחסון.
  void restartApp() => tracker = PluginUsageTracker(
    reader: () => ready ? raw : throw StateError('settings not ready'),
    writer: (json) async {
      raw = json;
      writes++;
    },
    clock: () => now,
  );

  void nextDay() => now = now.add(const Duration(days: 1));

  PluginTrustMark markOf(InstalledPlugin plugin) =>
      marks[plugin.pluginId] ?? PluginTrustMark.none;

  void sync() =>
      tracker.sync(plugins, trustMarkOf: markOf, isOfflineMode: offline);

  /// [days] ימי שימוש חדשים, כל אחד בתאריך אחר.
  void useAppFor(int days) {
    for (var i = 0; i < days; i++) {
      nextDay();
      sync();
    }
  }

  Map<String, dynamic> get stored => jsonDecode(raw!) as Map<String, dynamic>;

  int idleDaysOf(String id) =>
      ((stored['plugins'] as Map)[id] as Map)['idle'] as int;

  List<String> get unused => [
    for (final plugin in plugins)
      if (tracker.isUnused(plugin, markOf(plugin))) plugin.pluginId,
  ];

  List<String> get due => [
    for (final plugin in tracker.dueForNotice(plugins, trustMarkOf: markOf))
      plugin.pluginId,
  ];
}

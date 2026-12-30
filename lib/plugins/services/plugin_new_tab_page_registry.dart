import 'package:flutter/foundation.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';

/// בעלות התוסף על '+' שורדת סגירת WebView; מתחרה אינו ממתין להשתלטות עתידית.
class PluginNewTabPageRegistry extends ChangeNotifier {
  static final PluginNewTabPageRegistry instance = PluginNewTabPageRegistry._();
  PluginNewTabPageRegistry._() : _repository = PluginRegistryRepository();
  @visibleForTesting
  PluginNewTabPageRegistry.forTesting(PluginRegistryRepository repository)
    : _repository = repository;
  final PluginRegistryRepository _repository;
  @visibleForTesting
  PluginRegistryRepository? repositoryForTesting;

  String? _activePluginId;

  /// Returns false when another plugin already owns the new-tab button.
  /// Re-registering the current owner is an idempotent success.
  bool register(String pluginId) {
    if (_activePluginId == pluginId) return true;
    if (_activePluginId != null) return false;
    selectOwner(pluginId);
    return true;
  }

  /// שינוי בעלים שכבר אושר ונשמר בהרשאות התוספים.
  void selectOwner(String pluginId) {
    if (_activePluginId == pluginId) return;
    _activePluginId = pluginId;
    notifyListeners();
  }

  void remove(String pluginId) {
    if (_activePluginId != pluginId) return;
    _activePluginId = null;
    notifyListeners();
  }

  bool get hasActiveRegistration => _activePluginId != null;

  String? get activePluginId => _activePluginId;

  /// Opens the registered plugin page. With no registration the button is hidden.
  Future<void> open({AppWindowKeys? windowKeys, int? viewId}) async {
    final owner = windowKeys ?? AppWindowKeys.current;
    if (activePluginId == null) return;
    final repository = repositoryForTesting ?? _repository;
    final pluginId = await repository.getNewTabPageOwner();
    if (pluginId == null) {
      final current = activePluginId;
      if (current != null) remove(current);
      return;
    }
    selectOwner(pluginId);
    final plugin = await repository.getPlugin(pluginId);
    final newTab =
        plugin?.manifest.allowMultipleInstances == true &&
        await repository.getKV(
              pluginId,
              pluginNewTabPagePermission,
              pluginNewTabPagePreferenceKey,
            ) ==
            'true';
    if (activePluginId != pluginId) return;
    PluginUsageTracker.instance.recordUse(pluginId);
    if (newTab) {
      PluginPageLauncher.instance.openInNewTab(
        pluginId,
        atEnd: true,
        events: const [
          (
            topic: 'plugin.page_opened',
            payload: {'source': 'newTabButton', 'newTabCreated': true},
          ),
        ],
        windowKeys: owner,
        viewId: viewId,
      );
      return;
    }
    PluginPageLauncher.instance.open(
      pluginId,
      topic: 'plugin.page_opened',
      payload: const {'source': 'newTabButton'},
      windowKeys: owner,
      viewId: viewId,
    );
  }
}

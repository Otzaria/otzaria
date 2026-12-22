import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/plugin_ui_area.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';

/// בחירת המשתמש באילו אזורים כל תוסף רשאי להציג רכיבים.
///
/// מצמצם בלבד: ההרשאות נאכפות בנפרד, ואזור פתוח אינו מעניק הרשאה. הרישומים
/// שואלים כאן בזמן ההצגה וההפעלה ולא בזמן הרישום. לכן תוסף אינו מקבל שגיאה,
/// רישום חוזר אינו עוקף חסימה, והרכיב חוזר מיד כשהמשתמש פותח את האזור.
class PluginUiAreaAccess extends ChangeNotifier {
  static final PluginUiAreaAccess instance = PluginUiAreaAccess._();
  PluginUiAreaAccess._();

  @visibleForTesting
  PluginUiAreaAccess.forTesting();

  Map<String, Set<PluginUiArea>> _blocked = const {};
  int _revision = 0;

  bool allows(String pluginId, PluginUiArea area) =>
      !(_blocked[pluginId]?.contains(area) ?? false);

  Set<PluginUiArea> blockedAreas(String pluginId) =>
      Set.unmodifiable(_blocked[pluginId] ?? const <PluginUiArea>{});

  /// טוען את הבחירות השמורות. בחירה שנעשתה בזמן הקריאה גוברת עליה.
  Future<void> load(PluginRegistryRepository repository) async {
    Map<String, Set<PluginUiArea>> loaded;
    int revision;
    do {
      revision = _revision;
      loaded = {
        for (final entry in (await repository.getBlockedUiAreas()).entries)
          entry.key: {
            // שם שנשמר בגרסה חדשה יותר נשאר ב-DB ואינו נאכף כאן.
            for (final name in entry.value) ?PluginUiArea.fromName(name),
          },
      };
    } while (revision != _revision);
    _apply(loaded);
  }

  Future<void> setAllowed(
    PluginRegistryRepository repository,
    String pluginId,
    PluginUiArea area, {
    required bool allowed,
  }) async {
    await repository.setUiAreaBlocked(pluginId, area.name, blocked: !allowed);
    _revision++;
    _apply({
      ..._blocked,
      pluginId: allowed
          ? ({...?_blocked[pluginId]}..remove(area))
          : {...?_blocked[pluginId], area},
    });
  }

  void _apply(Map<String, Set<PluginUiArea>> next) {
    next.removeWhere((_, areas) => areas.isEmpty);
    if (_equality.equals(_blocked, next)) return;
    _blocked = next;
    notifyListeners();
  }

  static const _equality = MapEquality<String, Set<PluginUiArea>>(
    values: SetEquality(),
  );
}

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/plugin_search_dialog_item.dart';
import 'package:otzaria/plugins/models/plugin_ui_area.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/services/plugin_condition_evaluator.dart';
import 'package:otzaria/plugins/services/plugin_external_search_service.dart';
import 'package:otzaria/plugins/services/plugin_ui_area_access.dart';

/// רישום שורות חיפוש סטטיות של תוספים.
///
/// הרישום מכיל הצהרות מניפסט בלבד, ולכן פתיחת דיאלוג החיפוש אינה מפעילה
/// WebView או שולחת אירוע לתוסף.
class PluginSearchDialogRegistry extends ChangeNotifier {
  static final PluginSearchDialogRegistry instance =
      PluginSearchDialogRegistry._();
  PluginSearchDialogRegistry._() {
    _attachEvaluator(PluginConditionEvaluator.instance);
    _attachAreaAccess(PluginUiAreaAccess.instance);
  }

  @visibleForTesting
  PluginSearchDialogRegistry.forTesting({
    PluginConditionEvaluator? evaluator,
    PluginUiAreaAccess? areaAccess,
  }) {
    if (evaluator != null) _attachEvaluator(evaluator);
    if (areaAccess != null) _attachAreaAccess(areaAccess);
  }

  PluginSearchDialogRegistry.detached();

  final Map<PluginInstanceKey, List<PluginSearchDialogItem>> _items = {};
  PluginConditionEvaluator? _evaluator;
  PluginUiAreaAccess? _areaAccess;

  void _attachEvaluator(PluginConditionEvaluator evaluator) {
    _evaluator = evaluator;
    evaluator.addListener(notifyListeners);
  }

  void _attachAreaAccess(PluginUiAreaAccess areaAccess) {
    _areaAccess = areaAccess;
    areaAccess.addListener(notifyListeners);
  }

  /// שורה של מקור חיצוני שייכת לשני האזורים: בלי מדור התוצאות אין לסימון
  /// שלה משמעות.
  bool _isAreaAllowed(String pluginId, PluginSearchDialogItem item) {
    final access = _areaAccess;
    return access == null ||
        access.allows(pluginId, PluginUiArea.searchDialog) &&
            (item.resultsProvider == null ||
                access.allows(pluginId, PluginUiArea.externalSearch));
  }

  @override
  void dispose() {
    _evaluator?.removeListener(notifyListeners);
    _areaAccess?.removeListener(notifyListeners);
    super.dispose();
  }

  void registerPayload(
    String pluginId,
    Map<String, dynamic> payload, {
    String instanceId = PluginInstanceIds.pluginLevel,
  }) {
    final item = PluginSearchDialogItem.fromPayload(payload);
    final items = _items.putIfAbsent(
      (pluginId: pluginId, instanceId: instanceId),
      () => [],
    );
    final existing = items.indexWhere((candidate) => candidate.id == item.id);
    if (existing < 0 &&
        items.length >= PluginSearchDialogItem.maxItemsPerPlugin) {
      throw const PluginSearchDialogItemException(
        'a plugin can register at most 4 search dialog items',
      );
    }
    // הצהרת resultsProvider היא מניפסט-בלבד, ולכן הספק נרשם כבר בסנכרון
    // התוספים — טאב חיפוש משוחזר מפעיל את המדור מיד עם עליית האפליקציה,
    // בלי להמתין ל-boot של התוסף (המנוע מוּעָר בעת הבקשה הראשונה).
    if (item.resultsProvider != null && this == instance) {
      PluginExternalSearchService.instance.register(
        item.resultsProvider!,
        pluginId,
      );
    }
    if (existing >= 0) {
      items[existing] = item;
    } else {
      items.add(item);
    }
    notifyListeners();
  }

  void remove(
    String pluginId,
    String itemId, {
    String instanceId = PluginInstanceIds.pluginLevel,
  }) {
    final items = _items[(pluginId: pluginId, instanceId: instanceId)];
    if (items == null) return;
    final before = items.length;
    items.removeWhere((item) => item.id == itemId);
    _items.removeWhere((_, list) => list.isEmpty);
    if (items.length != before) notifyListeners();
  }

  /// האם למופע [key] יש פריטים רשומים בדיאלוג החיפוש.
  bool hasInstance(PluginInstanceKey key) => _items[key]?.isNotEmpty ?? false;

  /// ניקוי מלא ברמת התוסף — כל המופעים והרישומים הדקלרטיביים.
  void removeAll(String pluginId) {
    final before = _items.length;
    _items.removeWhere((key, _) => key.pluginId == pluginId);
    if (_items.length != before) notifyListeners();
  }

  /// השורות המוצגות בפועל — שורה שתנאי ה-`when` שלה אינו מתקיים מסוננת החוצה
  /// (ונשארת רשומה, כך שהיא חוזרת כשהתנאי מתקיים). שורה זהה שנרשמה מכמה
  /// מופעים מוצגת פעם אחת.
  List<(String pluginId, PluginSearchDialogItem item)> getAll() {
    final deduped = <(String, String), (String, PluginSearchDialogItem)>{};
    for (final entry in _items.entries) {
      final pluginId = entry.key.pluginId;
      for (final item in entry.value) {
        if (!(_evaluator?.isVisible(pluginId, item.when) ?? true)) continue;
        if (!_isAreaAllowed(pluginId, item)) continue;
        final dedupeKey = (pluginId, item.id);
        if (!deduped.containsKey(dedupeKey) ||
            entry.key.instanceId != PluginInstanceIds.pluginLevel) {
          deduped[dedupeKey] = (pluginId, item);
        }
      }
    }
    return List.unmodifiable(deduped.values);
  }

  /// [selections] (`<pluginId>/<itemId>`) בלי שורות באזור שהמשתמש חסם. הבחירה
  /// עצמה נשארת שמורה וחוזרת לתוקף כשהאזור נפתח.
  Map<String, bool> withoutBlockedAreas(Map<String, bool> selections) {
    final blocked = {
      for (final MapEntry(key: (:pluginId, instanceId: _), value: items)
          in _items.entries)
        for (final item in items)
          if (!_isAreaAllowed(pluginId, item)) '$pluginId/${item.id}',
    };
    if (blocked.isEmpty) return selections;
    return {
      for (final entry in selections.entries)
        if (!blocked.contains(entry.key)) entry.key: entry.value,
    };
  }
}

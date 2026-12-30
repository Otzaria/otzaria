import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';

/// מנווט לדף תוסף ומוסר לו אירועים בחלון שפתח אותו, גם כשה-boot עדיין ממתין.
class PluginPageLauncher {
  static final PluginPageLauncher instance = PluginPageLauncher._();
  PluginPageLauncher._();

  final _navigators = Expando<void Function(String pluginId)>();

  void Function(String pluginId)? get navigator =>
      _navigators[AppWindowKeys.current];
  set navigator(void Function(String pluginId)? value) =>
      _navigators[AppWindowKeys.current] = value;

  void register(AppWindowKeys keys, void Function(String pluginId) navigator) =>
      _navigators[keys] = navigator;

  final _instanceOpeners = Expando<String? Function(String pluginId)>();
  final _endOpeners = Expando<String? Function(String pluginId)>();
  final _titledInstanceOpeners =
      Expando<String? Function(String pluginId, String? title)>();

  /// [opener] פותח כרטיסיה חדשה של התוסף ומחזיר את מזהה המופע שלה, או `null`
  /// כשהפתיחה נדחתה (למשל כלי שאינו זמין).
  ///
  /// [titledOpener] כמו [opener], וגם מקבל כותרת מותאמת לכרטיסיה החדשה. בלעדיו
  /// [openNewInstance] עם `title` פותח את המופע עם הכותרת הרגילה.
  /// [endOpener] פותח מופע מכפתור הפלוס בקצה השורה בחלון שלחץ עליו.
  ///
  /// [hasOpenTab] אומר אם לתוסף יש כרטיסיה פתוחה בחלון. [openInNewTab] משתמש בו:
  /// בלי כרטיסיה פתוחה אין "עוד מופע", והבקשה נפתחת כפתיחה רגילה.
  void registerInstanceOpener(
    AppWindowKeys keys,
    String? Function(String pluginId) opener, {
    String? Function(String pluginId, String? title)? titledOpener,
    String? Function(String pluginId)? endOpener,
    bool Function(String pluginId)? hasOpenTab,
    bool Function(PluginInstanceKey)? hasOpenInstance,
  }) {
    _instanceOpeners[keys] = opener;
    _titledInstanceOpeners[keys] = titledOpener;
    _endOpeners[keys] = endOpener;
    _openTabProbes[keys] = hasOpenTab;
    _openInstanceProbes.remove(keys);
    if (hasOpenInstance != null) _openInstanceProbes[keys] = hasOpenInstance;
  }

  final _openTabProbes = Expando<bool Function(String pluginId)>();
  final Map<AppWindowKeys, bool Function(PluginInstanceKey)>
  _openInstanceProbes = {};

  void unregisterInstanceOpener(
    AppWindowKeys keys,
    String? Function(String pluginId) opener,
  ) {
    if (_instanceOpeners[keys] != opener) return;
    _instanceOpeners[keys] = null;
    _titledInstanceOpeners[keys] = null;
    _endOpeners[keys] = null;
    _openTabProbes[keys] = null;
    _openInstanceProbes.remove(keys);
  }

  void unregister(
    AppWindowKeys keys,
    void Function(String pluginId) navigator,
  ) {
    if (_navigators[keys] == navigator) _navigators[keys] = null;
  }

  final Map<
    ({String pluginId, int? viewId}),
    List<({String topic, Map<String, dynamic> payload})>
  >
  _pending = {};

  /// אירועים שמיועדים למופע מסוים שנפתחה עבורו כרטיסיה חדשה. בלעדיהם האירוע
  /// היה נמסר ל"דף המוכן הראשון" של התוסף — כלומר למופע הקיים.
  final Map<
    PluginInstanceKey,
    List<({String topic, Map<String, dynamic> payload})>
  >
  _pendingByInstance = {};
  final Map<PluginInstanceKey, ({int? viewId, DateTime openedAt})>
  _pendingInstanceOrigins = {};

  /// אירוע של פתיחה יתומה פג; טאב חי שטרם נטען שומר את בקשת הפתיחה שלו.
  static const Duration pendingInstanceEventTtl = Duration(seconds: 60);

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  void _dropExpiredInstanceEvents() {
    final cutoff = clock().subtract(pendingInstanceEventTtl);
    final expired = [
      for (final entry in _pendingInstanceOrigins.entries)
        if (entry.value.openedAt.isBefore(cutoff) &&
            !_openInstanceProbes.values.any((probe) => probe(entry.key)))
          entry.key,
    ];
    for (final key in expired) {
      _pendingInstanceOrigins.remove(key);
      _pendingByInstance.remove(key);
    }
  }

  final Map<PluginInstanceKey, int?> _readyPages = {};

  /// מופעים נוספים (שנפתחו דרך `newTab`). פתיחה רגילה לעולם אינה מוסרת להם
  /// אירוע: היעד שלה הוא המופע הראשי בלבד.
  final Set<PluginInstanceKey> _extraInstances = {};
  final Map<({String pluginId, int? viewId}), Future<void>> _deliveryChain = {};

  bool hasPendingFor(String pluginId, {String? instanceId}) {
    _dropExpiredInstanceEvents();
    return _pending.entries.any(
          (entry) => entry.key.pluginId == pluginId && entry.value.isNotEmpty,
        ) ||
        _pendingByInstance.entries.any(
          (entry) =>
              entry.key.pluginId == pluginId &&
              (instanceId == null || entry.key.instanceId == instanceId) &&
              entry.value.isNotEmpty,
        );
  }

  PluginInstanceKey? _readyPage(String pluginId, int? viewId) => _readyPages
      .entries
      .where(
        (entry) =>
            entry.key.pluginId == pluginId &&
            !_extraInstances.contains(entry.key) &&
            (viewId == null || entry.value == viewId),
      )
      .firstOrNull
      ?.key;

  void open(
    String pluginId, {
    String? topic,
    Map<String, dynamic> payload = const {},
    int? viewId,
    AppWindowKeys? windowKeys,
  }) {
    openWithEvents(
      pluginId,
      events: [
        if (topic != null) (topic: topic, payload: payload),
      ],
      viewId: viewId,
      windowKeys: windowKeys,
    );
  }

  /// Opens a plugin once and delivers all supplied events in order.
  ///
  /// Events are delivered to the ready primary page or queued until it is
  /// ready. Navigation is requested only once, even when [events] has more
  /// than one entry.
  void openWithEvents(
    String pluginId, {
    required List<({String topic, Map<String, dynamic> payload})> events,
    int? viewId,
    AppWindowKeys? windowKeys,
  }) {
    if (windowKeys != null && _navigators[windowKeys] == null) return;
    final ready = events.isEmpty ? null : _readyPage(pluginId, viewId);
    for (final event in events) {
      if (ready != null) {
        _enqueueDelivery(
          pluginId,
          event.topic,
          event.payload,
          viewId: viewId,
          instanceId: ready.instanceId,
        );
      } else {
        _pending
            .putIfAbsent((pluginId: pluginId, viewId: viewId), () => [])
            .add(event);
      }
    }
    _navigators[windowKeys ?? AppWindowKeys.current]?.call(pluginId);
  }

  /// פותח את התוסף בכרטיסיה חדשה (מופע נוסף) ומוסר את [topic] למופע הזה בלבד.
  ///
  /// מחזיר את מזהה המופע החדש, או `null` כשלא נפתח מופע: אין פותח רשום
  /// לחלון (נסגר), או שהפותח דחה את הבקשה.
  ///
  /// [title] הוא הכותרת של הכרטיסיה החדשה. הוא נקבע רק בפתיחה.
  String? openNewInstance(
    String pluginId, {
    String? topic,
    Map<String, dynamic> payload = const {},
    int? viewId,
    AppWindowKeys? windowKeys,
    String? title,
    bool atEnd = false,
  }) {
    final keys = windowKeys ?? AppWindowKeys.current;
    final opener = atEnd ? _endOpeners[keys] : _instanceOpeners[keys];
    if (opener == null) return null;
    final titledOpener = _titledInstanceOpeners[keys];
    final instanceId = !atEnd && title != null && titledOpener != null
        ? titledOpener(pluginId, title)
        : opener(pluginId);
    if (instanceId == null) return null;
    if (topic != null) {
      final key = (pluginId: pluginId, instanceId: instanceId);
      _pendingInstanceOrigins[key] = (viewId: viewId, openedAt: clock());
      _pendingByInstance.putIfAbsent(key, () => []).add((
        topic: topic,
        payload: payload,
      ));
    }
    return instanceId;
  }

  /// לחיצה על לחצן או פריט תפריט הקשר שהוגדרו עם `newTab`: פותח מופע נוסף
  /// ומוסר את [events] אליו בלבד.
  ///
  /// כשאין לתוסף כרטיסיה פתוחה בחלון הפתיחה היא רגילה (כמו `open`), כי אין
  /// מופע ראשי שצריך להשאיר לצידו. מחזיר `false` רק כשהמופע הנוסף נדחה
  /// (תקרה, כלי שאינו זמין או חלון שנסגר); ההודעה למשתמש כבר הוצגה.
  bool openInNewTab(
    String pluginId, {
    required List<({String topic, Map<String, dynamic> payload})> events,
    bool atEnd = false,
    int? viewId,
    AppWindowKeys? windowKeys,
  }) {
    final keys = windowKeys ?? AppWindowKeys.current;
    final hasOpenTab = _openTabProbes[keys];
    if (hasOpenTab != null && !hasOpenTab(pluginId)) {
      openWithEvents(
        pluginId,
        events: events,
        viewId: viewId,
        windowKeys: windowKeys,
      );
      return true;
    }
    final instanceId = openNewInstance(
      pluginId,
      atEnd: atEnd,
      topic: events.isEmpty ? null : events.first.topic,
      payload: events.isEmpty ? const {} : events.first.payload,
      viewId: viewId,
      windowKeys: windowKeys,
    );
    if (instanceId == null) return false;
    final key = (pluginId: pluginId, instanceId: instanceId);
    for (final event in events.skip(1)) {
      _pendingByInstance.putIfAbsent(key, () => []).add(event);
    }
    return true;
  }

  void markPageReady(
    String pluginId, {
    String instanceId = PluginInstanceIds.defaultForeground,
    int? viewId,
    bool isPrimary = true,
  }) {
    _dropExpiredInstanceEvents();
    final key = (pluginId: pluginId, instanceId: instanceId);
    _readyPages[key] = viewId;
    if (isPrimary) {
      _extraInstances.remove(key);
    } else {
      _extraInstances.add(key);
    }
    _pendingInstanceOrigins.remove((
      pluginId: pluginId,
      instanceId: instanceId,
    ));
    final targeted = _pendingByInstance.remove((
      pluginId: pluginId,
      instanceId: instanceId,
    ));
    if (targeted != null) {
      for (final event in targeted) {
        _enqueueDelivery(
          pluginId,
          event.topic,
          event.payload,
          viewId: viewId,
          instanceId: instanceId,
        );
      }
      // מופע שנפתח דרך openNewInstance מקבל רק אירועים שנועדו לו. אירועים
      // כלליים (openSelf רגיל כשלא היה דף מוכן) ממתינים לדף הראשי של התוסף.
      return;
    }
    if (!isPrimary) return;
    final pending = [
      ...?_pending.remove((pluginId: pluginId, viewId: viewId)),
      if (viewId != null)
        ...?_pending.remove((pluginId: pluginId, viewId: null)),
    ];
    for (final event in pending) {
      _enqueueDelivery(
        pluginId,
        event.topic,
        event.payload,
        viewId: viewId,
        instanceId: instanceId,
      );
    }
  }

  void markPageClosed(
    String pluginId, {
    String instanceId = PluginInstanceIds.defaultForeground,
    int? viewId,
  }) {
    final key = (pluginId: pluginId, instanceId: instanceId);
    _pendingByInstance.remove(key);
    _pendingInstanceOrigins.remove(key);
    _extraInstances.remove(key);
    final ownerView = _readyPages.containsKey(key)
        ? _readyPages.remove(key)
        : viewId;
    if (_readyPages.entries.any(
      (entry) => entry.key.pluginId == pluginId && entry.value == ownerView,
    )) {
      return;
    }
    _pending.remove((pluginId: pluginId, viewId: ownerView));
    _deliveryChain.remove((pluginId: pluginId, viewId: ownerView));
  }

  /// סגירה לפני יצירת דף אינה משאירה אירועים שממתינים לחלון שכבר איננו.
  void forgetWindow(int viewId) {
    final closedInstances = [
      for (final entry in _pendingInstanceOrigins.entries)
        if (entry.value.viewId == viewId) entry.key,
    ];
    for (final key in closedInstances) {
      _pendingInstanceOrigins.remove(key);
      _pendingByInstance.remove(key);
    }
    _pending.removeWhere((key, _) => key.viewId == viewId);
    _deliveryChain.removeWhere((key, _) => key.viewId == viewId);
    _extraInstances.removeWhere((key) => _readyPages[key] == viewId);
    _readyPages.removeWhere((_, owner) => owner == viewId);
  }

  void _enqueueDelivery(
    String pluginId,
    String topic,
    Map<String, dynamic> payload, {
    int? viewId,
    required String instanceId,
  }) {
    final key = (pluginId: pluginId, viewId: viewId);
    final previous = _deliveryChain[key] ?? Future<void>.value();
    final next = previous.then(
      (_) => PluginRuntimeDispatcher.instance.dispatchEventToPlugin(
        pluginId,
        topic,
        payload,
        resumeForegroundIfNeeded: true,
        instanceId: instanceId,
      ),
    );
    _deliveryChain[key] = next.catchError((_) {});
  }
}

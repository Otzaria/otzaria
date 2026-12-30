import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';

/// מה המשתמש עשה בהודעה על תוספים והרחבות שאינם בשימוש.
enum UnusedPluginsChoice { removed, manage, later, never }

/// מזין את [PluginUsageTracker] ומחליט מתי להציג את ההודעה. מופע אחד
/// לתהליך, בחלון הראשי.
///
/// הרשימה נקראת מ-[PluginRegistryRepository] ולא מ-[PluginSystemBloc], כי
/// ל-bloc של חלון זה לא מגיעים שינויים שנעשו בחלון אחר.
///
/// אין כאן פנייה לרשת, ובלי תוסף מועמד גם אין טיימר.
class UnusedPluginsNotifier with WidgetsBindingObserver {
  UnusedPluginsNotifier({
    required this._plugins,
    required this._settings,
    required this._readPlugins,
    required this._canShow,
    required this._show,
    required this._onManage,
    PluginUsageTracker? tracker,
  }) : _tracker = tracker ?? PluginUsageTracker.instance;

  /// ההמתנה מ-[start] ועד שההודעה רשאית להופיע. המעקב עצמו מתחיל כשרשימת
  /// התוספים נטענת, כדי שגם הפעלה קצרה וגם שימוש מוקדם ייספרו.
  static const Duration startDelay = Duration(seconds: 20);

  /// ההמתנה מהרגע שיש מועמד, כדי לא לקטוע את מה שהמשתמש התחיל.
  static const Duration showDelay = Duration(seconds: 10);

  /// ניסיון חוזר כשדיאלוג אחר או הסיור המודרך תופסים את המסך.
  static const Duration busyRetryDelay = Duration(minutes: 1);

  final PluginSystemBloc _plugins;
  final SettingsBloc _settings;
  final Future<List<InstalledPlugin>> Function() _readPlugins;
  final PluginUsageTracker _tracker;

  /// האם מותר להציג דיאלוג כעת.
  final bool Function() _canShow;
  final Future<UnusedPluginsChoice?> Function(List<InstalledPlugin> plugins)
  _show;
  final VoidCallback _onManage;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _timer;
  Timer? _startTimer;
  List<InstalledPlugin> _installed = const [];
  bool _loaded = false;
  int _readGeneration = 0;
  bool _busy = false;
  bool _disposed = false;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    _subscriptions
      ..add(_plugins.stream.listen((_) => _refresh()))
      ..add(
        PluginRegistryRepository.inventoryChanges.listen((_) => _refresh()),
      )
      ..add(
        _settings.stream
            .map(
              (state) => (state.isOfflineMode, state.unusedPluginsNotice),
            )
            .distinct()
            .listen((_) => _sync()),
      );
    _startTimer = Timer(startDelay, _scheduleIfDue);
    _refresh();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _timer?.cancel();
    _startTimer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // במחשב חלון מקבל מיקוד גם בלי המשתמש, למשל כשהנעילה נפתחת.
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      _tracker.noteAppActive();
    }
    _scheduleIfDue();
  }

  /// לחיצה, גלילה או הקשה בכל חלון. בלעדיהן אוצריא שנשארת פתוחה כמה ימים
  /// הייתה נספרת כיום אחד; תוכנה פתוחה שאיש לא נגע בה אינה יום שימוש.
  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent ||
        event is PointerScrollEvent ||
        event is PointerPanZoomStartEvent) {
      _onActivity();
    }
  }

  bool _onKey(KeyEvent event) {
    _onActivity();
    return false;
  }

  void _onActivity() {
    if (_tracker.noteAppActive()) _scheduleIfDue();
  }

  /// קורא את המותקנים מהמסד. לפני הטעינה הראשונה של ה-bloc אין קריאה, כדי
  /// לא להוסיף שאילתה למסלול העלייה.
  Future<void> _refresh() async {
    if (_disposed || _plugins.state is! PluginSystemLoaded) return;
    final generation = ++_readGeneration;
    final List<InstalledPlugin> plugins;
    try {
      plugins = await _readPlugins();
    } catch (error) {
      debugPrint('Unused plugins check could not read the plugins: $error');
      return;
    }
    // קריאה שהתחילה אחריה מחזירה מצב חדש יותר.
    if (_disposed || generation != _readGeneration) return;
    _installed = plugins;
    _loaded = true;
    _sync();
  }

  void _sync() {
    if (!_loaded) return;
    _tracker.sync(_installed, isOfflineMode: _settings.state.isOfflineMode);
    _scheduleIfDue();
  }

  List<InstalledPlugin> _due() => _settings.state.unusedPluginsNotice
      ? _tracker.dueForNotice(_installed)
      : const [];

  void _scheduleIfDue([Duration delay = showDelay]) {
    if (_disposed ||
        _busy ||
        (_startTimer?.isActive ?? true) ||
        (_timer?.isActive ?? false) ||
        _due().isEmpty) {
      return;
    }
    _timer = Timer(delay, () => unawaited(_tryShow()));
  }

  Future<void> _tryShow() async {
    if (_disposed || _busy) return;
    final due = _due();
    if (due.isEmpty) return;
    if (!_canShow()) return _scheduleIfDue(busyRetryDelay);
    _busy = true;
    try {
      _tracker.noticeShown();
      final choice = await _show(due);
      if (_disposed) return;
      switch (choice) {
        case UnusedPluginsChoice.manage:
          _onManage();
        case UnusedPluginsChoice.never:
          _tracker.mute([for (final plugin in due) plugin.pluginId]);
        case UnusedPluginsChoice.removed || UnusedPluginsChoice.later || null:
      }
    } finally {
      _busy = false;
    }
  }
}

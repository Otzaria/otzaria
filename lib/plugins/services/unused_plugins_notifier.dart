import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';

/// מה המשתמש עשה בהודעה על תוספים והרחבות שאינם בשימוש.
enum UnusedPluginsChoice { removed, manage, later, never }

/// מזין את [PluginUsageTracker] ומחליט מתי להציג את ההודעה. מופע אחד
/// לתהליך, בחלון הראשי.
///
/// אין כאן פנייה לרשת, ובלי תוסף מועמד גם אין טיימר.
class UnusedPluginsNotifier with WidgetsBindingObserver {
  UnusedPluginsNotifier({
    required this._plugins,
    required this._settings,
    required this._canShow,
    required this._show,
    required this._onManage,
    PluginUsageTracker? tracker,
  }) : _tracker = tracker ?? PluginUsageTracker.instance;

  /// ההמתנה מהפריים הראשון ועד [start]: שום חלק מהבדיקה אינו במסלול העלייה.
  static const Duration startDelay = Duration(seconds: 20);

  /// ההמתנה מהרגע שיש מועמד, כדי לא לקטוע את מה שהמשתמש התחיל.
  static const Duration showDelay = Duration(seconds: 10);

  /// ניסיון חוזר כשדיאלוג אחר או הסיור המודרך תופסים את המסך.
  static const Duration busyRetryDelay = Duration(minutes: 1);

  final PluginSystemBloc _plugins;
  final SettingsBloc _settings;
  final PluginUsageTracker _tracker;

  /// האם מותר להציג דיאלוג כעת.
  final bool Function() _canShow;
  final Future<UnusedPluginsChoice?> Function(List<InstalledPlugin> plugins)
  _show;
  final VoidCallback _onManage;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _timer;
  bool _busy = false;
  bool _disposed = false;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _subscriptions
      ..add(_plugins.stream.listen((_) => _sync()))
      ..add(
        _settings.stream
            .map(
              (state) => (state.isOfflineMode, state.unusedPluginsNotice),
            )
            .distinct()
            .listen((_) => _sync()),
      );
    _sync();
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _tracker.noteAppActive();
    _scheduleIfDue();
  }

  List<InstalledPlugin> get _installed => switch (_plugins.state) {
    PluginSystemLoaded(:final plugins) => plugins,
    _ => const [],
  };

  void _sync() {
    if (_plugins.state is! PluginSystemLoaded) return;
    _tracker.sync(_installed, isOfflineMode: _settings.state.isOfflineMode);
    _scheduleIfDue();
  }

  List<InstalledPlugin> _due() => _settings.state.unusedPluginsNotice
      ? _tracker.dueForNotice(_installed)
      : const [];

  void _scheduleIfDue([Duration delay = showDelay]) {
    if (_disposed || _busy || (_timer?.isActive ?? false) || _due().isEmpty) {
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

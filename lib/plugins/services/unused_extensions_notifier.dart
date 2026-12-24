import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';

/// בחירת המשתמש בהודעה על הרחבות שאינן בשימוש.
enum UnusedExtensionsChoice { manage, later, never }

/// מזין את [PluginUsageTracker] ומחליט מתי להציג את ההודעה. מופע אחד
/// לתהליך, בחלון הראשי.
///
/// בלי הרחבה מועמדת אין טיימר ואין פנייה לרשת.
class UnusedExtensionsNotifier with WidgetsBindingObserver {
  UnusedExtensionsNotifier({
    required this._plugins,
    required this._updates,
    required this._settings,
    required this._canShow,
    required this._show,
    required this._onManage,
    PluginUsageTracker? tracker,
    Future<void> Function()? loadTrust,
  }) : _tracker = tracker ?? PluginUsageTracker.instance,
       _loadTrust = loadTrust ?? PluginTrustStore.instance.load;

  /// ההמתנה מהפריים הראשון ועד [start]: שום חלק מהבדיקה אינו במסלול העלייה.
  static const Duration startDelay = Duration(seconds: 20);

  /// ההמתנה מהרגע שיש מועמדת, כדי לא לקטוע את מה שהמשתמש התחיל.
  static const Duration showDelay = Duration(seconds: 10);

  /// ניסיון חוזר כשדיאלוג אחר או הסיור המודרך תופסים את המסך.
  static const Duration busyRetryDelay = Duration(minutes: 1);

  final PluginSystemBloc _plugins;
  final PluginUpdatesCubit _updates;
  final SettingsBloc _settings;
  final PluginUsageTracker _tracker;
  final Future<void> Function() _loadTrust;

  /// האם מותר להציג דיאלוג כעת.
  final bool Function() _canShow;
  final Future<UnusedExtensionsChoice?> Function(List<InstalledPlugin> plugins)
  _show;
  final VoidCallback _onManage;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _timer;
  bool _busy = false;
  bool _disposed = false;

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    // לפני טעינת האמון, תוסף מאומת נראה כמו הרחבה ונרשם לשווא.
    await _loadTrust();
    if (_disposed) return;
    _subscriptions
      ..add(_plugins.stream.listen((_) => _sync()))
      ..add(_updates.stream.listen((_) => _sync()))
      ..add(
        _settings.stream
            .map(
              (state) => (state.isOfflineMode, state.unusedExtensionsNotice),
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
    _tracker.sync(
      _installed,
      trustMarkOf: _updates.state.trustMarkFor,
      isOfflineMode: _settings.state.isOfflineMode,
    );
    _scheduleIfDue();
  }

  List<InstalledPlugin> _due() => !_settings.state.unusedExtensionsNotice
      ? const []
      : _tracker.dueForNotice(
          _installed,
          trustMarkOf: _updates.state.trustMarkFor,
        );

  void _scheduleIfDue([Duration delay = showDelay]) {
    if (_disposed || _busy || (_timer?.isActive ?? false) || _due().isEmpty) {
      return;
    }
    _timer = Timer(delay, () => unawaited(_tryShow()));
  }

  Future<void> _tryShow() async {
    if (_disposed || _busy || _due().isEmpty) return;
    _busy = true;
    var retry = false;
    try {
      // הרחבה שאומתה מאז תחילת הספירה, או שסיווגה לא הוכרע, יוצאת מההודעה.
      await _updates.ensureChecked(_installed);
      if (_disposed) return;
      final due = _due().where(_updates.isTrustConfirmed).toList();
      if (due.isEmpty) return;
      if (!_canShow()) {
        retry = true;
        return;
      }
      _tracker.noticeShown();
      final choice = await _show(due);
      if (_disposed) return;
      switch (choice) {
        case UnusedExtensionsChoice.manage:
          _onManage();
        case UnusedExtensionsChoice.never:
          _tracker.mute([for (final plugin in due) plugin.pluginId]);
        case UnusedExtensionsChoice.later || null:
      }
    } finally {
      _busy = false;
      if (retry) _scheduleIfDue(busyRetryDelay);
    }
  }
}

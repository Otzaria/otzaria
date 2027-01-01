part of 'plugin_runtime_dispatcher.dart';

/// השהיה וחידוש של מופעים קדמיים: התאמה לנראות, מנעולי מחזור החיים,
/// התור של מופע מושהה וחלון החסד.
extension _PluginRuntimeForegroundLifecycle on PluginRuntimeDispatcher {
  void _scheduleForegroundReconciliation() {
    PluginUsageTracker.instance.updateShownPages({
      for (final key in _desiredForegroundKeys) key.pluginId,
    });
    for (final key in _desiredForegroundKeys) {
      final instance = _instances[key];
      final runtime = instance?.runtime;
      if (runtime == null ||
          instance?.suspensionState != PluginSuspensionState.suspendRequested ||
          defaultTargetPlatform != TargetPlatform.windows) {
        continue;
      }
      // Resume מבטל TrySuspend ממתין; אין להמתין למנעול שמחזיק אותה בקשה.
      instance!.suspensionState = PluginSuspensionState.resumeRequested;
      unawaited(
        runtime
            .cancelPendingSuspend()
            .timeout(_nativeLifecycleTimeout)
            .catchError((
              Object e,
            ) {
              debugPrint(
                'PluginRuntimeDispatcher: suspend cancellation failed: $e',
              );
            }),
      );
    }
    unawaited(_serializeLifecycle(_reconcileForeground));
  }

  Set<PluginInstanceKey> get _desiredForegroundKeys {
    if (!_appVisible) return const {};
    if (_windows.length == 1) {
      final window = _windows.values.single;
      return window.isForeground ? window.visibleKeys : const {};
    }
    return {
      for (final window in _windows.values)
        if (window.isForeground) ...window.visibleKeys,
    };
  }

  Future<void> _serializeLifecycle(Future<void> Function() action) {
    final next = _lifecycleLock.then((_) => action());
    // catchError כדי ששגיאה בלינק אחד לא תשבור את השרשרת כולה.
    _lifecycleLock = next.catchError((_) {});
    return next;
  }

  Future<void> _serializeInstanceLifecycle(
    PluginInstanceKey key,
    Future<void> Function() action,
  ) {
    final instance = _instances[key];
    if (instance == null) return Future.value();
    final runtime = instance.runtime;
    final generation = instance.eventOptionsGeneration;
    final next = instance.lifecycleLock.then((_) async {
      if (!identical(_instances[key], instance) ||
          !identical(instance.runtime, runtime) ||
          instance.eventOptionsGeneration != generation) {
        return;
      }
      await action();
    });
    instance.lifecycleLock = next.catchError((_) {});
    return next;
  }

  /// משווה בין המופעים הרצויים-להרצה לרצים-בפועל ומשהה/מחדש בהתאם.
  /// הרצויים = המופעים המוצגים בטאב הפעיל כשמסך העיון גלוי, אחרת אף אחד.
  Future<void> _reconcileForeground() async {
    if (_shutdownMode != _PluginRuntimeShutdownMode.idle) return;
    final desired = _desiredForegroundKeys;
    if (setEquals(desired, _runningForegroundKeys)) return;
    final previous = _runningForegroundKeys;
    _runningForegroundKeys = Set.unmodifiable(desired);
    // חידוש לפני השהיה: המופע החדש כבר על המסך, וכל עוד הוא מוקפא הוא נראה
    // שחור. ההשהיה של המופע שעזבו יכולה לחכות — היא לא נראית למשתמש.
    for (final key in desired) {
      if (previous.contains(key)) continue;
      unawaited(
        _serializeInstanceLifecycle(key, () async {
          if (!_desiredForegroundKeys.contains(key)) return;
          final instance = _instances[key];
          if (instance != null && instance.released) {
            instance.host?.restoreWebView();
            return;
          }
          final runtime = instance?.runtime;
          final generation = instance?.eventOptionsGeneration;
          if (!await _resumeForeground(key) &&
              instance != null &&
              runtime != null &&
              _ownsLifecycle(key, instance, runtime, generation!)) {
            _runningForegroundKeys = {..._runningForegroundKeys}..remove(key);
          }
        }),
      );
    }
    for (final key in previous) {
      if (!desired.contains(key)) {
        unawaited(
          _serializeInstanceLifecycle(key, () => _suspendForeground(key)),
        );
      }
    }
  }

  Future<void> _suspendForeground(PluginInstanceKey key) async {
    final instance = _instances[key];
    final runtime = instance?.runtime;
    if (instance == null ||
        runtime == null ||
        _desiredForegroundKeys.contains(key)) {
      return;
    }
    if (instance.suspensionState == PluginSuspensionState.suspendedConfirmed ||
        instance.suspensionState == PluginSuspensionState.hidden) {
      return;
    }
    final generation = instance.eventOptionsGeneration;
    instance.suspensionState = PluginSuspensionState.suspendRequested;
    instance.suspendedAt ??= clock();
    // המשתמש עזב את הטאב — בקשת פוקוס שנזכרה תחטוף את המקלדת מהטאב החדש.
    instance.pendingKeyboardFocus = false;
    instance.pendingFocusTrustsPage = true;
    // מודיעים ל-JS לפני ההקפאה כדי שיעצור timers בעצמו — זו ההגנה היחידה
    // בפלטפורמות שבהן pause נייטיב אינו נתמך (macOS/iOS/Linux).
    await _dispatchLifecycleEvent(runtime, key.pluginId, 'plugin.suspended');
    if (!_ownsLifecycle(key, instance, runtime, generation)) return;
    if (_desiredForegroundKeys.contains(key)) {
      await _resumeForeground(key);
      return;
    }
    instance.suspendAttempts++;
    final succeeded = await _setNativeSuspended(
      runtime,
      key,
      suspended: true,
      isCurrent: () => _ownsLifecycle(key, instance, runtime, generation),
    );
    if (!_ownsLifecycle(key, instance, runtime, generation)) return;
    if (_desiredForegroundKeys.contains(key)) {
      instance.suspendCancelled++;
      await _resumeForeground(key);
      return;
    }
    if (instance.suspensionState == PluginSuspensionState.resumeRequested) {
      instance.suspendCancelled++;
      // ההחייאה ביטלה pause, אבל המשתמש כבר הסתיר שוב את הטאב.
      await _suspendForeground(key);
      return;
    }
    if (!succeeded) {
      instance.suspensionState = PluginSuspensionState.failed;
      instance.suspendFailures++;
    } else if (defaultTargetPlatform == TargetPlatform.windows) {
      instance.suspensionState = PluginSuspensionState.suspendedConfirmed;
      instance.suspendConfirmed++;
    } else {
      instance.suspensionState = PluginSuspensionState.hidden;
    }
    _scheduleDiscardCheck();
  }

  bool _ownsLifecycle(
    PluginInstanceKey key,
    PluginRuntimeInstance instance,
    PluginRuntime runtime,
    int generation,
  ) =>
      identical(_instances[key], instance) &&
      identical(instance.runtime, runtime) &&
      instance.eventOptionsGeneration == generation;

  static const _nativeLifecycleTimeout = Duration(seconds: 6);

  Future<bool> _setNativeSuspended(
    PluginRuntime runtime,
    PluginInstanceKey key, {
    required bool suspended,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) return false;
    try {
      return await runtime.setSuspended(
        suspended,
        isCurrent: isCurrent,
        isShown: () => _desiredForegroundKeys.contains(key),
      );
    } catch (e) {
      debugPrint(
        'PluginRuntimeDispatcher: ${suspended ? 'pause' : 'resume'} failed '
        'for ${key.pluginId}: $e',
      );
      return false;
    }
  }

  Future<bool> _resumeForeground(PluginInstanceKey key) async {
    final instance = _instances[key];
    final runtime = instance?.runtime;
    if (instance == null || runtime == null) return false;
    final generation = instance.eventOptionsGeneration;
    final elapsed = Stopwatch()..start();
    instance.suspensionState = PluginSuspensionState.resumeRequested;
    final succeeded = await _setNativeSuspended(
      runtime,
      key,
      suspended: false,
      isCurrent: () => _ownsLifecycle(key, instance, runtime, generation),
    );
    if (!_ownsLifecycle(key, instance, runtime, generation)) return false;
    instance.lastResumeMicros = elapsed.elapsedMicroseconds;
    if (!succeeded) {
      instance.suspensionState = PluginSuspensionState.failed;
      return false;
    }
    instance.suspensionState = PluginSuspensionState.active;
    instance.suspendedAt = null;
    _eventTimedOutRuntimes.remove(runtime);
    await _dispatchLifecycleEvent(runtime, key.pluginId, 'plugin.resumed');
    if (!_ownsLifecycle(key, instance, runtime, generation)) return false;
    await _flushQueued(key, runtime);
    if (!_ownsLifecycle(key, instance, runtime, generation)) return false;
    await _flushPendingKeyboardFocus(key);
    return true;
  }

  /// מוסר ב-eval אחד את מה שהצטבר בזמן ההשהיה. ההרשאה נבדקת שוב, כדי
  /// שהרשאה שנשללה בזמן ההשהיה תכובד.
  Future<void> _flushQueued(
    PluginInstanceKey key,
    PluginRuntime runtime,
  ) async {
    final instance = _instances[key];
    if (instance == null || instance.queued.isEmpty) return;
    final generation = instance.eventOptionsGeneration;
    final events = instance.queued.values.toList(growable: false);
    instance.clearQueue();
    final allowed = <PluginQueuedEvent>[];
    for (final event in events) {
      if ((event.isCurrent?.call() ?? true) &&
          (event.targeted ||
              await _canReceiveEvent(key.pluginId, event.topic))) {
        allowed.add(event);
      }
    }
    if (allowed.isEmpty ||
        !_ownsLifecycle(key, instance, runtime, generation)) {
      return;
    }
    allowed.removeWhere((event) => !(event.isCurrent?.call() ?? true));
    if (allowed.isEmpty) return;
    final batch = allowed
        .map((e) => '[${jsonEncode(e.topic)},${e.json}]')
        .join(',');
    try {
      // timeout: eval על WebView תקוע עלול לא להשלים לעולם, וכל שרשרת
      // ה-lifecycle (שרצה תחת מנעול) הייתה נתקעת איתו.
      await runtime
          .evaluate(
            '(function(q){for(var i=0;i<q.length;i++){'
            'window.dispatchEvent(new CustomEvent(q[i][0],'
            '{detail:q[i][1]}));}})([$batch]);',
          )
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('Failed to flush queued events to ${key.pluginId}: $e');
    }
  }

  void _enqueue(
    PluginRuntimeInstance instance,
    String? queueKey,
    String topic,
    String json, {
    bool targeted = false,
    bool Function()? isCurrent,
  }) {
    final key = queueKey ?? '#${_oneShotSequence++}';
    if (queueKey == null) {
      if (instance.queuedOneShots >=
          PluginRuntimeDispatcher._maxQueuedOneShots) {
        final oldest = instance.queued.keys.firstWhere(
          (k) => k.startsWith('#'),
        );
        instance.queued.remove(oldest);
        instance.queuedOneShots--;
        debugPrint(
          'PluginRuntimeDispatcher: queue full for ${instance.pluginId}, '
          'dropped oldest event',
        );
      }
      instance.queuedOneShots++;
    } else {
      instance.queued.remove(key);
    }
    instance.queued[key] = PluginQueuedEvent(
      topic,
      json,
      targeted: targeted,
      isCurrent: isCurrent,
    );
  }

  Future<void> _dispatchLifecycleEvent(
    PluginRuntime runtime,
    String pluginId,
    String topic,
  ) async {
    try {
      // timeout: ראו _flushQueued — לא נותנים ל-WebView תקוע להקפיא את מנעול
      // ה-lifecycle לצמיתות.
      await runtime
          .evaluate(
            "window.dispatchEvent(new CustomEvent('$topic', { detail: null }));",
          )
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('Failed to dispatch $topic to plugin $pluginId: $e');
    }
  }

  /// חלון חסד להשלמת טיפול אסינכרוני לפני הקפאה חוזרת של טאב מושהה.
  static const _suspendGrace = Duration(seconds: 90);

  void _scheduleSuspendAfterGrace(
    PluginInstanceKey key,
    PluginRuntime runtime,
  ) {
    final instance = _instances[key];
    if (instance == null) return;
    // אירוע נוסף בתוך החלון מאריך אותו — הטאב עדיין בעבודה.
    instance.graceTimer?.cancel();
    late final Timer timer;
    timer = Timer(_suspendGrace, () {
      if (!identical(_instances[key], instance) ||
          !identical(instance.graceTimer, timer)) {
        return;
      }
      instance.graceTimer = null;
      unawaited(
        _serializeInstanceLifecycle(key, () async {
          final current = _instances[key];
          final stillRegistered = identical(current?.runtime, runtime);
          if (!stillRegistered ||
              _desiredForegroundKeys.contains(key) ||
              (current?.eventsPaused ?? false)) {
            return;
          }
          await _suspendForeground(key);
        }),
      );
    });
    instance.graceTimer = timer;
  }
}

part of 'plugin_runtime_dispatcher.dart';

/// מסירת אירועים למופעים: שידור, אירוע ממוקד, בדיקת הרשאה, קידוד ויעדים.
extension _PluginRuntimeEventDelivery on PluginRuntimeDispatcher {
  /// Events whose work must continue in the non-suspended background host.
  /// All other broadcast events retain the legacy foreground-first behavior.
  static const Set<String> _backgroundEventTopics = {
    'reader.sectionContentChanged',
  };

  static bool _isWindowUiEvent(String topic, int? viewId) =>
      topic == PluginRuntimeDispatcher._fullscreenTopic ||
      (topic == 'theme.changed' && viewId != null);

  /// [payload] כפי שהמופע [key] מקבל את [topic] — ראו [_encodePayload].
  String? _encodeFor(
    PluginInstanceKey key,
    String topic,
    Map<String, dynamic> payload,
  ) => _encodePayload(
    topic,
    payload,
    raw: _instances[key]?.rawDivineNamesTopics.contains(topic) ?? false,
  );

  /// [payload] מקודד כפי שתוסף מקבל אותו ([PluginDivineNamesPayload]). כשל
  /// בגרסה הגולמית נופל לגרסה המסוננת, ולא להפך; null — אין גרסה בטוחה.
  static String? _encodePayload(
    String topic,
    Map<String, dynamic> payload, {
    required bool raw,
  }) {
    try {
      return jsonEncode(PluginDivineNamesPayload.select(payload, raw: raw));
    } catch (e) {
      debugPrint(
        'PluginRuntimeDispatcher: $topic payload (raw: $raw) failed: $e',
      );
      return raw ? _encodePayload(topic, payload, raw: false) : null;
    }
  }

  static const _maxPendingRedeliveries = 5;

  /// בודק אם מותר לשלוח [topic] ל-[pluginId]: התוסף מופעל ויש לו הרשאת
  /// events.subscribe לנושא. משתמש ב-cache למניעת שאילתות SQLite חוזרות.
  Future<bool> _canReceiveEvent(String pluginId, String topic) async {
    final isEnabled =
        _enabledCache[pluginId] ?? await _repository.getIsEnabled(pluginId);
    _enabledCache[pluginId] = isEnabled;
    if (!isEnabled) return false;

    final permissions = _permissionCache[pluginId] ??= {};
    final permKey = 'events.subscribe:$topic';
    if (!permissions.containsKey(permKey)) {
      permissions[permKey] = await _repository.getPermission(pluginId, permKey);
    }
    return permissions[permKey] == true;
  }

  Future<void> _throttleSelection(Map<String, dynamic> payload) {
    // בלי מופע אין למי למסור, ו-timer היה נשאר תלוי אחרי כל בחירה.
    if (_instancesByPlugin.isEmpty) return Future.value();
    if (_selectionTimer != null) {
      _pendingSelection = payload;
      return Future.value();
    }
    _selectionTimer = Timer(
      PluginRuntimeDispatcher.selectionThrottle,
      _flushSelection,
    );
    return _dispatchBroadcast(PluginRuntimeDispatcher._selectionTopic, payload);
  }

  void _flushSelection() {
    _selectionTimer = null;
    final pending = _pendingSelection;
    _pendingSelection = null;
    if (pending == null) return;
    _selectionTimer = Timer(
      PluginRuntimeDispatcher.selectionThrottle,
      _flushSelection,
    );
    unawaited(
      _dispatchBroadcast(PluginRuntimeDispatcher._selectionTopic, pending),
    );
  }

  Future<void> _dispatchBroadcast(
    String topic,
    Map<String, dynamic> payload, {
    String? onlyPluginId,
    int? viewId,
    bool Function()? isCurrent,
  }) async {
    await PluginSafeMode.ready;
    if (!(isCurrent?.call() ?? true)) return;
    if (PluginSafeMode.isActive) return;
    if (_shutdownMode != _PluginRuntimeShutdownMode.idle) return;
    // הנקודה היחידה שדרכה עוברות כל הודעות שינוי ההגדרות — תנאי `when`
    // מוערכים מחדש כאן, בלי תלות באתר ה-UI שגרם לשינוי.
    if (topic == 'settings.changed') {
      PluginConditionEvaluator.instance.notifySettingsChanged();
    }
    // מקודד רק אם יש יעד שעבר את בדיקת ההרשאה, ולכל היותר פעם אחת לכל גרסה —
    // גם כשהקידוד נכשל, כדי שהכשל לא יחזור לכל תוסף.
    final encoded = <bool, String?>{};
    String? json({required bool raw}) => encoded.containsKey(raw)
        ? encoded[raw]
        : encoded[raw] = _encodePayload(topic, payload, raw: raw);
    debugPrint('PluginRuntimeDispatcher: Dispatching $topic');

    // מסירה מקבילית: WebView תקוע של תוסף אחד לא יחסום את המסירה לשאר.
    // אירועי עבודה שייכים למופע הרקע (אינו מושהה ביציאה ממסך העיון); theme
    // הוא אירוע UI ולכן מעדיפים עבורו את הקדמיים.
    final queueKey = PluginRuntimeDispatcher.queueKeyFor(topic, payload);
    final pluginIds = onlyPluginId != null
        ? [if (_instancesByPlugin.containsKey(onlyPluginId)) onlyPluginId]
        : _instancesByPlugin.keys.toList(growable: false);
    await Future.wait([
      for (final pluginId in pluginIds)
        _broadcastEventToPlugin(
          pluginId,
          topic,
          json,
          queueKey: queueKey,
          viewId: viewId,
          isCurrent: isCurrent,
        ),
    ]);
    if (_isWindowUiEvent(topic, viewId) ||
        onlyPluginId != null ||
        !(isCurrent?.call() ?? true)) {
      return;
    }

    // הערה עצלה: תוסף עם contributes.startup שהצהיר על הנושא ואין לו מופע
    // שמסוגל לקבל אותו — מקבל מנוע רק עכשיו, כשהאירוע באמת קרה.
    PluginLazyActivationService.instance.onBroadcast(
      topic,
      payload,
      requireSubscription: viewId != null,
      isCurrent: isCurrent,
      hasUsableInstance: (pluginId) {
        final keys = _instancesByPlugin[pluginId];
        if (keys == null || keys.isEmpty) return false;
        // מופע רקע באמצע boot עוד לא מסוגל לקבל אירועים.
        if (_backgroundRuntimeOf(pluginId) != null &&
            !PluginLazyActivationService.instance.isBootPending(pluginId)) {
          return true;
        }
        for (final key in keys) {
          final inst = _instances[key];
          if (inst != null &&
              !inst.isBackground &&
              inst.runtime != null &&
              (viewId == null ||
                  (inst.viewId ?? PluginRuntimeDispatcher.mainViewId) ==
                      viewId) &&
              (!inst.eventsPaused || viewId != null)) {
            return true;
          }
        }
        return false;
      },
    );
  }

  /// מסירת אירוע שידור לתוסף בודד — מבודדת כך שכשל/timeout באחד לא יחסום
  /// את השאר (הקוראת עוטפת ב-Future.wait).
  Future<void> _broadcastEventToPlugin(
    String pluginId,
    String topic,
    String? Function({required bool raw}) json, {
    required String? queueKey,
    int? viewId,
    bool Function()? isCurrent,
  }) async {
    try {
      // בחירה לפני ה-await, סינון אחריו: כך מופע שנרשם בינתיים לא גונב את
      // האירוע (הוא עדיין דף ריק), ומופע שבוטל רישומו לא מקבל אותו.
      final selection = _selectEventTargets(
        pluginId,
        topic: topic,
        isState: queueKey != null,
        viewId: viewId,
      );
      if (selection.now.isEmpty && selection.queue.isEmpty) return;
      if (!await _canReceiveEvent(pluginId, topic)) return;
      if (!(isCurrent?.call() ?? true)) return;
      final targets = <(PluginRuntime, String)>[];
      for (final target in [...selection.now, ...selection.queue]) {
        if (!ownsRuntime(
          pluginId,
          target.runtime,
          instanceId: target.instanceId,
        )) {
          continue;
        }
        final instance = _instances[_keyOf(pluginId, target.instanceId)]!;
        if (viewId != null &&
            !instance.isBackground &&
            (instance.viewId ?? PluginRuntimeDispatcher.mainViewId) != viewId) {
          continue;
        }
        final encoded = json(
          raw: instance.rawDivineNamesTopics.contains(topic),
        );
        if (encoded == null) continue;
        if (instance.eventsPaused && !instance.isBackground) {
          _enqueue(instance, queueKey, topic, encoded, isCurrent: isCurrent);
        } else {
          targets.add((target.runtime, encoded));
        }
      }
      if (targets.isEmpty) return;
      _notifyBackgroundActivity(pluginId, [
        for (final (runtime, _) in targets) runtime,
      ]);
      await Future.wait([
        for (final (runtime, encoded) in targets)
          _evalEvent(runtime, pluginId, topic, encoded),
      ]);
    } catch (e) {
      debugPrint('Failed to dispatch $topic to plugin $pluginId: $e');
    }
  }

  /// משגר CustomEvent ל-WebView בודד עם timeout — WebView תקוע לא מקפיא את
  /// הקוראת (ראו _dispatchLifecycleEvent).
  Future<void> _evalEvent(
    PluginRuntime runtime,
    String pluginId,
    String topic,
    String jsonPayload,
  ) async {
    try {
      await runtime
          .evaluate(
            "window.dispatchEvent(new CustomEvent('$topic', { detail: $jsonPayload }));",
          )
          .timeout(const Duration(seconds: 3));
    } on TimeoutException catch (e) {
      // בלי הסימון כל שידור הבא היה משלם שוב 3 שניות על אותו מופע תקוע,
      // וזרם אירועי הקריאה היה נחנק לאירוע אחד ל-3 שניות.
      _eventTimedOutRuntimes.add(runtime);
      debugPrint('Timed out dispatching $topic to plugin $pluginId: $e');
    } catch (e) {
      debugPrint('Failed to dispatch $topic to plugin $pluginId: $e');
    }
  }

  /// מסירה למופע מפורש בלבד — בלי fallback לרקע ובלי תור הערה עצלה,
  /// כדי שאירוע שמיועד לטאב מסוים לא ידלוף למופע אחר.
  Future<void> _dispatchEventToInstance(
    String pluginId,
    PluginInstanceId instanceId,
    String topic,
    Map<String, dynamic> payload, {
    bool Function()? isCurrent,
  }) async {
    final key = _keyOf(pluginId, instanceId);
    final instance = _instances[key];
    final runtime = instance?.runtime;
    final queueKey = PluginRuntimeDispatcher.queueKeyFor(topic, payload);
    if (instance != null && instance.released) {
      // אירוע מצב מתיישן — ה-boot של הדף המשוחזר מקבל את המצב העדכני.
      if (queueKey == null) {
        _addRedelivery(instance, topic, payload);
      }
      return;
    }
    if (instance == null || runtime == null) {
      debugPrint(
        'PluginRuntimeDispatcher: $topic → dropped '
        '(instance $instanceId not registered)',
      );
      return;
    }
    try {
      final isEnabled =
          _enabledCache[pluginId] ?? await _repository.getIsEnabled(pluginId);
      if (isCurrent != null && !isCurrent()) return;
      if (!identical(_instances[key], instance) ||
          !identical(instance.runtime, runtime)) {
        return;
      }
      _enabledCache[pluginId] = isEnabled;
      if (!isEnabled) return;
      if (instance.eventsPaused && queueKey == null) {
        await _dispatchToSuspendedForeground(key, topic, payload);
        return;
      }
      final jsonPayload = _encodeFor(key, topic, payload);
      if (jsonPayload == null) return;
      if (instance.eventsPaused) {
        // מצב (ניווט בכרטיסיית ספר מוסתרת) אינו מצדיק להעיר את הטאב.
        _enqueue(instance, queueKey, topic, jsonPayload, targeted: true);
        return;
      }
      _notifyBackgroundActivity(pluginId, [runtime]);
      await runtime
          .evaluate(
            "window.dispatchEvent(new CustomEvent('$topic', { detail: $jsonPayload }));",
          )
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('Failed to dispatch $topic to plugin $pluginId: $e');
    }
  }

  void _addRedelivery(
    PluginRuntimeInstance instance,
    String topic,
    Map<String, dynamic> payload,
  ) {
    final pending = instance.pendingRedeliveries;
    if (pending.length >= _maxPendingRedeliveries) pending.removeAt(0);
    pending.add((topic: topic, payload: payload, at: clock()));
  }

  Future<void> _dispatchToSuspendedForeground(
    PluginInstanceKey key,
    String topic,
    Map<String, dynamic> payload,
  ) {
    final pluginId = key.pluginId;
    return _serializeInstanceLifecycle(key, () async {
      final instance = _instances[key];
      final runtime = instance?.runtime;
      if (instance == null || runtime == null) return;
      final generation = instance.eventOptionsGeneration;
      final jsonPayload = _encodeFor(key, topic, payload);
      if (jsonPayload == null) return;
      // ההזרקה שלהלן אובדת אם ההחייאה גוררת טעינת-דף מחדש — האירוע נרשם
      // למסירה חוזרת כשה-boot של הדף יסתיים (onForegroundInstanceReady).
      _addRedelivery(instance, topic, payload);
      try {
        if (!await _resumeForeground(key) ||
            !_ownsLifecycle(key, instance, runtime, generation)) {
          return;
        }
        // דף שלא הוקפא אינו יכול להיות "זומבי" — מסלול ה-eval הרגיל מספיק.
        if (!runtime.freezesWhenSuspended) {
          await runtime
              .evaluate(
                "window.dispatchEvent(new CustomEvent('$topic', "
                "{ detail: $jsonPayload }));",
              )
              .timeout(const Duration(seconds: 3));
          return;
        }
        // האימות והמסירה משתמשים באותו עולם JS. אובדן ack אחרי dispatch
        // אינו מוכיח שהפקודה לא טופלה או שאין במסמך מידע חי.
        Object? outcome;
        try {
          outcome = await runtime
              .dispatchEventWithAck(topic, jsonPayload)
              .timeout(const Duration(seconds: 3));
        } catch (_) {
          outcome = null;
        }
        if (!_ownsLifecycle(key, instance, runtime, generation)) return;
        if (outcome != true) {
          final restoreStates = PluginRestoreStateStore.instance;
          if ((outcome != 'no-bridge' && outcome != 'no-page-world') ||
              !restoreStates.canDiscard(key) ||
              PluginUnsavedChangesRegistry.instance.hasUnsavedChanges(key)) {
            debugPrint(
              'PluginRuntimeDispatcher: $topic delivery to $pluginId not '
              'confirmed ($outcome) — preserving the live document',
            );
            return;
          }
          instance.restoreRetentionToken = restoreStates.retain(key);
          debugPrint(
            'PluginRuntimeDispatcher: $topic delivery to $pluginId not '
            'confirmed ($outcome) — reloading',
          );
          // הדף בדרך ל-reload: מחזירים את דגל ההשעיה כדי שגם ניסיון חוזר
          // של השירות (retry אחרי 8 שניות) יעבור דרך המסלול המאומת הזה
          // ויירשם למסירה חוזרת — ולא ייבלע ב-eval רגיל על דף באמצע טעינה.
          instance.suspensionState = PluginSuspensionState.hidden;
          instance.ready = false;
          instance.nextBootReason = PluginBootRestoreReason(
            PluginRestoreReason.reloaded,
          );
          try {
            await runtime.reload().timeout(const Duration(seconds: 3));
          } catch (e) {
            debugPrint('PluginRuntimeDispatcher: reload failed: $e');
          }
        }
      } catch (e) {
        debugPrint('Failed to dispatch $topic to plugin $pluginId: $e');
      } finally {
        if (_ownsLifecycle(key, instance, runtime, generation) &&
            !instance.eventsPaused) {
          if (_desiredForegroundKeys.contains(key)) {
            _runningForegroundKeys = {..._runningForegroundKeys, key};
          } else {
            // חלון חסד מאפשר לבקשה אסינכרונית להשלים לפני הקפאת ה-JS.
            _scheduleSuspendAfterGrace(key, runtime);
          }
        }
      }
    });
  }

  /// אירוע שנמסר למופע הרקע נחשב פעילות — מאפס את שעון הכיבוי העצל שלו.
  void _notifyBackgroundActivity(
    String pluginId,
    List<PluginRuntime> targets,
  ) {
    final background = _backgroundRuntimeOf(pluginId);
    if (background != null && targets.contains(background)) {
      PluginLazyActivationService.instance.notifyActivity(pluginId);
    }
  }

  /// בוחר את יעדי ה-broadcast של [pluginId].
  ///
  /// `now`: כל המופעים הקדמיים החיים והלא-מושהים — ולא הרקע (שידור גורף
  /// לרקע היה מאפס את שעון הכיבוי העצל שלו ומחזיק אותו חי לנצח). הרקע נבחר
  /// רק כשהנושא מועדף-רקע ([preferBackground]) או כשאין שום מופע קדמי שמיש.
  ///
  /// `queue`: מופעים מושהים — תמיד לאירוע מצב ([isState]), כי כל מופע קדמי
  /// מצייר UI; ולאירוע חד-פעמי רק כשאין יעד אחר.
  ({List<_EventTarget> now, List<_EventTarget> queue}) _selectEventTargets(
    String pluginId, {
    required String topic,
    required bool isState,
    int? viewId,
  }) {
    final keys = _instancesByPlugin[pluginId] ?? const <PluginInstanceKey>{};
    _EventTarget? background;
    final active = <_EventTarget>[];
    final suspended = <_EventTarget>[];
    for (final key in keys) {
      final instance = _instances[key];
      final runtime = instance?.runtime;
      if (instance == null || runtime == null) continue;
      if (instance.isBackground && _isWindowUiEvent(topic, viewId)) continue;
      if (viewId != null &&
          (instance.isBackground
              ? PluginLazyActivationService.instance.isBootPending(pluginId)
              : (instance.viewId ?? PluginRuntimeDispatcher.mainViewId) !=
                    viewId)) {
        continue;
      }
      if (instance.eventsPaused && !instance.isBackground) {
        suspended.add(_EventTarget(key.instanceId, runtime));
        continue;
      }
      // מופע שאירוע קודם פג לו הזמן — כל שידור אליו עולה 3 שניות, ולכן הוא
      // מודר עד לרישום/החייאה הבאים.
      if (_eventTimedOutRuntimes.contains(runtime)) continue;
      final target = _EventTarget(key.instanceId, runtime);
      if (instance.isBackground) {
        background = target;
      } else {
        active.add(target);
      }
    }
    final now = _backgroundEventTopics.contains(topic) && background != null
        ? [background]
        : active.isNotEmpty
        ? active
        : background != null
        ? [background]
        : <_EventTarget>[];
    return (
      now: now,
      queue: isState || now.isEmpty ? suspended : const <_EventTarget>[],
    );
  }
}

/// יעד מסירה בודד — ה-instanceId נשמר כדי לאמת אחרי await שהמופע עדיין
/// מחזיק באותו runtime.
class _EventTarget {
  const _EventTarget(this.instanceId, this.runtime);
  final PluginInstanceId instanceId;
  final PluginRuntime runtime;
}

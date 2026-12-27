import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/adapters/plugin_calendar_adapter.dart';
import 'package:otzaria/tools/calendar/models/calendar_event.dart';
import 'package:otzaria/tools/calendar/models/calendar_location.dart';
import 'package:otzaria/tools/calendar/models/zman_alert_preference.dart';
import 'package:otzaria/tools/calendar/services/calendar_alert_planner.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_store.dart';
import 'package:otzaria/tools/calendar/services/calendar_google_outbox.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

part 'calendar_alerts_codec.dart';
part 'calendar_alerts_plugin_commands.dart';
part 'calendar_alerts_reconcile.dart';

typedef ZmanAlertPlanner = Future<List<PlannedAlert>> Function({
  required Map<String, ZmanAlertPreference> alerts,
  required String city,
  required DateTime now,
  required bool twelveHourClock,
});

typedef EventReminderPlanner = Future<List<PlannedAlert>> Function({
  required List<CustomEvent> events,
  required bool enabled,
  required int defaultMinutes,
  required bool soundEnabled,
  required DateTime now,
});

/// מצב שהבעלים פרסם: [values] בתוקף מ-[revision] של ההפעלה [epoch].
@immutable
class CalendarAlertsUpdate {
  const CalendarAlertsUpdate({
    required this.epoch,
    required this.revision,
    required this.values,
    this.pluginEventsChanged = false,
  });

  final String epoch;
  final int revision;
  final Map<String, Object?> values;

  /// אירועי התוספים במסד השתנו, ויש לטעון אותם מחדש.
  final bool pluginEventsChanged;

  /// האם העדכון חדש מ-[epoch]/[revision] שכבר הוחלו.
  bool isNewerThan(String? epoch, int revision) =>
      epoch != this.epoch || this.revision > revision;

  static CalendarAlertsUpdate? fromJson(Object? json) {
    if (json is! Map) return null;
    final epoch = json['epoch'];
    final revision = json['revision'];
    final values = json['values'];
    if (epoch is! String || revision is! int || values is! Map) return null;
    return CalendarAlertsUpdate(
      epoch: epoch,
      revision: revision,
      values: Map<String, Object?>.from(values),
      pluginEventsChanged: json['pluginEventsChanged'] == true,
    );
  }

  // עותק רגיל: SendPort בין חלונות (isolate groups שונים) דוחה מפה בלתי ניתנת לשינוי.
  Map<String, Object?> toJson() => {
    'epoch': epoch,
    'revision': revision,
    'values': {...values},
    if (pluginEventsChanged) 'pluginEventsChanged': true,
  };
}

/// תוצאת ריצת תזמון. נפרדת מאישור הפקודה, שחוזר לפני התזמון.
@immutable
class CalendarScheduleStatus {
  const CalendarScheduleStatus({
    required this.epoch,
    required this.revision,
    required this.ok,
    this.failures = 0,
  });

  final String epoch;
  final int revision;
  final bool ok;
  final int failures;
}

/// הבעלים היחיד של התראות לוח השנה והתוספים בתהליך: שינויים עוברים בתור
/// סדרתי אחד, והתזמון בעובד יחיד שקורא את המצב מחדש בכל ריצה.
class CalendarAlertsOwner {
  CalendarAlertsOwner({
    this._store = const SettingsCalendarAlertsStore(),
    NotificationService? notifications,
    PluginNotificationIdStore? pluginIds,
    Future<List<CustomEvent>> Function()? pluginEvents,
    DateTime Function()? now,
    ZmanAlertPlanner? zmanPlanner,
    EventReminderPlanner? eventPlanner,
    bool? dedupeDuplicates,
    this.pluginEventsDelay = const Duration(milliseconds: 50),
  }) : _notificationsOverride = notifications,
       _pluginIdsOverride = pluginIds,
       _pluginEvents =
           pluginEvents ??
           (() => const PluginCalendarAdapter().loadAllPluginEvents()),
       _now = now ?? DateTime.now,
       _zmanPlanner =
           zmanPlanner ?? CalendarAlertPlanner.planZmanAlertsInBackground,
       _eventPlanner =
           eventPlanner ?? CalendarAlertPlanner.planEventRemindersInBackground,
       _dedupeDuplicates =
           dedupeDuplicates ?? defaultTargetPlatform == TargetPlatform.windows;

  static CalendarAlertsOwner? _instance;

  /// הבעלים של ה-isolate. נבנה בזול ואינו נוגע בתוסף הנייטיבי.
  static CalendarAlertsOwner get instance =>
      _instance ??= CalendarAlertsOwner();

  final CalendarAlertsStore _store;
  final NotificationService? _notificationsOverride;
  final PluginNotificationIdStore? _pluginIdsOverride;
  final Future<List<CustomEvent>> Function() _pluginEvents;
  final DateTime Function() _now;
  final ZmanAlertPlanner _zmanPlanner;
  final EventReminderPlanner _eventPlanner;
  final bool _dedupeDuplicates;

  /// חלון האיחוד של שינויי אירועי תוספים לשידור אחד.
  final Duration pluginEventsDelay;
  Timer? _pluginEventsTimer;
  Completer<void>? _pluginEventsPublished;

  NotificationService get _notifications =>
      _notificationsOverride ?? NotificationService();

  late final PluginNotificationIdStore _pluginIds =
      _pluginIdsOverride ?? RegistryPluginNotificationIdStore();

  /// מזהה ההפעלה. יחד עם [revision] מאפשר לחלון לזרוק הודעה ישנה.
  final String epoch = _newEpoch();
  int _revision = 0;
  int get revision => _revision;

  final _SerialLane _stateLane = _SerialLane();

  /// פעולות התוספים בסדר ההגעה. נפרד מתור המצב, כי הוא ממתין לאתחול.
  final _SerialLane _pluginLane = _SerialLane();
  bool _cleanedStoredEvents = false;
  bool _dedupedPending = false;

  Set<int>? _ledger;
  final Map<int, PlannedAlert> _appliedAlerts = {};
  (DateTime, String, Object?, bool)? _zmanPlanKey;
  List<PlannedAlert> _zmanPlan = const [];
  bool _reconcileRunning = false;
  bool _reconcileRequested = false;
  Completer<void>? _idle;
  Timer? _dailyTimer;

  final StreamController<CalendarAlertsUpdate> _updates =
      StreamController<CalendarAlertsUpdate>.broadcast();
  final StreamController<CalendarScheduleStatus> _statuses =
      StreamController<CalendarScheduleStatus>.broadcast();

  /// עדכוני מצב, לחלון של הבעלים עצמו.
  Stream<CalendarAlertsUpdate> get updates => _updates.stream;

  Stream<CalendarScheduleStatus> get scheduleStatuses => _statuses.stream;

  /// מסתיים כשאין שידור ממתין של אירועי תוספים ואין ריצת תזמון.
  @visibleForTesting
  Future<void> get idle async {
    await _pluginEventsPublished?.future;
    await _idle?.future;
  }

  final _googleOutbox = CalendarGoogleOutbox();

  static String _newEpoch() {
    final random = Random();
    return '${DateTime.now().microsecondsSinceEpoch}-${random.nextInt(1 << 32)}';
  }

  /// טוען את הרישום לזיכרון, כדי שאיפוס הגדרות לא ימחק אותו לפני הביטול.
  void primeLedger() => _ledger ??= _store.readLedger().toSet();

  /// משחזר את התזמון אחרי עלייה. נקרא אחרי חשיפת החלון, ורק כשיש מה לשחזר.
  Future<void> restoreIfNeeded() async {
    primeLedger();
    await _inLane(_cleanupStoredPluginEvents);
    _requestReconcile();
    await idle;
  }

  /// ההגדרות נמחקו או שוחזרו: החלונות מתיישרים, והתזמון מבטל מול הרישום
  /// שבזיכרון.
  Future<void> handleSettingsReset() => _inLane(() async {
    _publish(await _store.readValues());
    _requestReconcile();
  });

  /// מבצע פקודה ומחזיר אישור.
  ///
  /// האישור של פקודת מצב חוזר אחרי השמירה ולפני התזמון.
  Future<Map<String, Object?>> execute(
    String op,
    Map<String, Object?> args,
  ) async {
    try {
      switch (op) {
        case 'claimGoogleWrite':
          return await _inLane(
            () async => _valueAck(
              _googleOutbox.claim(
                await _store.readValues(),
                _stringArg(args, 'id'),
              ),
            ),
          );
        case 'ensurePermission':
          return _valueAck(await _ensurePermission());
        case 'sendTest':
          return _valueAck(
            await _ensurePermission() &&
                await _notifications.sendTestNotification(),
          );
        case 'pluginShow':
          return await _pluginShow(args);
        case 'pluginSchedule':
          return await _pluginSchedule(args);
        case 'pluginCancel':
          return await _pluginCancel(args);
        case 'pluginCancelAll':
          return await _cancelPluginIds(_stringArg(args, 'pluginId'));
        case 'pluginEventsChanged':
          _schedulePluginEventsPublish();
          return _valueAck(true);
        case 'pluginPermissions':
          return _valueAck({
            'granted': _notifications.isInitialized
                ? _notifications.hasPermissions
                : NotificationService.grantsWithoutPrompt,
            'initialized': _notifications.isInitialized,
          });
      }
      final mutate = _stateCommands[op];
      if (mutate == null) return _errorAck('error.unknown_method: $op');
      primeLedger();
      return await _applyState((current) => mutate(this, current, args));
    } on _InvalidCommand catch (error) {
      return _errorAck('error.invalid_params: ${error.message}');
    } catch (error, stackTrace) {
      NotificationService.logFailure(
        'פקודת התראות "$op" נכשלה',
        error,
        stackTrace,
      );
      return _errorAck('$error');
    }
  }

  static final Map<
    String,
    Map<String, Object?>? Function(
      CalendarAlertsOwner owner,
      Map<String, Object?> current,
      Map<String, Object?> args,
    )
  >
  _stateCommands = {
    'snapshot': (_, _, _) => null,
    'upsertEvent': (_, current, args) {
      var event = _eventArg(args['event']);
      final stored = _decodeList(current[CalendarAlertsKeys.events])
          .where((e) => _idOf(e) == event['id'])
          .firstOrNull;
      if (stored is Map && stored['googleEventId'] != null) {
        event = {...event, 'googleEventId': stored['googleEventId']};
      }
      return {
        if (args['syncGoogle'] == true ||
            event['googleEventId'] != null ||
            CalendarGoogleOutbox.read(current).containsKey(event['id']))
          ...CalendarGoogleOutbox.stage(current, event),
        ...?_upsertEvents(current, [event]),
      };
    },
    'deleteEvent': (_, current, args) {
      final id = _stringArg(args, 'id');
      final stored = _decodeList(current[CalendarAlertsKeys.events])
          .where((e) => _idOf(e) == id)
          .firstOrNull;
      return {
        if (stored is Map &&
            (args['syncGoogle'] == true ||
                stored['googleEventId'] != null ||
                CalendarGoogleOutbox.read(current).containsKey(id)))
          ...CalendarGoogleOutbox.stage(
            current,
            Map<String, Object?>.from(stored),
            deleted: true,
          ),
        ...?_replaceEvents(
          current,
          (events) => events.removeWhere((e) => _idOf(e) == id),
        ),
      };
    },
    'queueGoogleEvent': (_, current, args) {
      if (!CalendarGoogleOutbox.isCurrentConnection(args)) return null;
      final id = _stringArg(args, 'id');
      if (CalendarGoogleOutbox.read(current).containsKey(id)) {
        return null;
      }
      final event = _decodeList(current[CalendarAlertsKeys.events])
          .where((e) => _idOf(e) == id)
          .firstOrNull;
      if (event is! Map ||
          (event['googleEventId'] as String?)?.isNotEmpty == true) {
        return null;
      }
      return CalendarGoogleOutbox.stage(
        current,
        Map<String, Object?>.from(event),
      );
    },
    'finishGoogleWrite': (owner, current, args) =>
        owner._googleOutbox.finish(current, args),
    'discardGoogleWrites': (owner, current, _) =>
        owner._googleOutbox.discard(current),
    'importGoogleEvents': (_, current, args) =>
        CalendarGoogleOutbox.isCurrentConnection(args)
        ? CalendarGoogleOutbox.importEvents(current, args)
        : null,
    'setEventGoogleId': (_, current, args) {
      final id = _stringArg(args, 'id');
      final googleId = _stringArg(args, 'googleId');
      return _replaceEvents(current, (events) {
        for (var i = 0; i < events.length; i++) {
          final event = events[i];
          if (_idOf(event) == id && event is Map) {
            events[i] = {...event, 'googleEventId': googleId};
          }
        }
      });
    },
    'replaceSourceEvents': (_, current, args) {
      final events = _eventsArg(args['events']);
      switch (args['kind']) {
        case 'ics':
          final sourceId = _stringArg(args, 'sourceId');
          final subscriptions = _decodeList(
            current[CalendarAlertsKeys.icsSubscriptions],
          );
          final index = subscriptions.indexWhere((s) => _idOf(s) == sourceId);
          // מנוי שהוסר בינתיים אינו חוזר עם אירועיו.
          if (index == -1) return null;
          final refreshed = args['lastRefresh'];
          if (refreshed is int && subscriptions[index] is Map) {
            subscriptions[index] = {
              ...subscriptions[index] as Map,
              'lastRefresh': refreshed,
            };
          }
          return {
            ...?_replaceEvents(current, (stored) {
              stored.removeWhere(
                (e) => e is Map && e['icsSourceId'] == sourceId,
              );
              stored.addAll(events);
            }),
            ..._changed(
              current,
              CalendarAlertsKeys.icsSubscriptions,
              jsonEncode(subscriptions),
            ),
          };
        case 'google' || 'file':
          return _upsertEvents(current, events);
        default:
          throw const _InvalidCommand('kind');
      }
    },
    'removeSourceEvents': (owner, current, args) {
      switch (args['kind']) {
        case 'google':
          // אירוע שנוצר באוצריא ונדחף לגוגל שומר id מקומי, ולכן נשאר.
          return {
            ...owner._googleOutbox.discard(current),
            ...?_replaceEvents(current, (events) {
              events.removeWhere(
                (e) =>
                    e is Map &&
                    e['googleEventId'] != null &&
                    e['googleEventId'] == e['id'],
              );
            }),
          };
        case 'ics':
          final sourceId = _stringArg(args, 'sourceId');
          return _replaceEvents(current, (events) {
            events.removeWhere((e) => e is Map && e['icsSourceId'] == sourceId);
          });
        default:
          throw const _InvalidCommand('kind');
      }
    },
    'addIcsSubscription': (_, current, args) {
      final subscription = args['subscription'];
      if (subscription is! Map || _idOf(subscription) == null) {
        throw const _InvalidCommand('subscription');
      }
      final sourceId = _idOf(subscription);
      final events = _eventsArg(args['events']);
      final subscriptions = _decodeList(
        current[CalendarAlertsKeys.icsSubscriptions],
      )..removeWhere((s) => _idOf(s) == sourceId);
      subscriptions.add(Map<String, Object?>.from(subscription));
      return {
        ...?_replaceEvents(current, (stored) {
          stored.removeWhere((e) => e is Map && e['icsSourceId'] == sourceId);
          stored.addAll(events);
        }),
        ..._changed(
          current,
          CalendarAlertsKeys.icsSubscriptions,
          jsonEncode(subscriptions),
        ),
      };
    },
    'removeIcsSubscription': (_, current, args) {
      final id = _stringArg(args, 'id');
      final subscriptions = _decodeList(
        current[CalendarAlertsKeys.icsSubscriptions],
      )..removeWhere((s) => _idOf(s) == id);
      return {
        ...?_replaceEvents(current, (events) {
          events.removeWhere((e) => e is Map && e['icsSourceId'] == id);
        }),
        ..._changed(
          current,
          CalendarAlertsKeys.icsSubscriptions,
          jsonEncode(subscriptions),
        ),
      };
    },
    'setNotificationPrefs': (_, current, args) {
      final enabled = args['enabled'];
      final time = args['time'];
      final sound = args['sound'];
      if ((enabled != null && enabled is! bool) ||
          (time != null && time is! int) ||
          (sound != null && sound is! bool)) {
        throw const _InvalidCommand('prefs');
      }
      return {
        if (enabled != null)
          ..._changed(current, CalendarAlertsKeys.enabled, enabled),
        if (time != null) ..._changed(current, CalendarAlertsKeys.time, time),
        if (sound != null)
          ..._changed(current, CalendarAlertsKeys.sound, sound),
      };
    },
    'setZmanAlert': (_, current, args) {
      final timeId = _stringArg(args, 'timeId');
      final pref = args['pref'];
      final alerts = _decodeMap(current[CalendarAlertsKeys.zmanAlerts]);
      if (pref == null) {
        alerts.remove(timeId);
      } else {
        if (ZmanAlertPreference.fromJson(pref, fallbackName: timeId) == null) {
          throw const _InvalidCommand('pref');
        }
        alerts[timeId] = pref;
      }
      return _changed(
        current,
        CalendarAlertsKeys.zmanAlerts,
        jsonEncode(alerts),
      );
    },
    'setCity': (_, current, args) =>
        _changed(current, CalendarAlertsKeys.city, _stringArg(args, 'city')),
    'setTwelveHourClock': (_, current, args) {
      final enabled = args['enabled'];
      if (enabled is! bool) throw const _InvalidCommand('enabled');
      return _changed(current, CalendarAlertsKeys.twelveHourClock, enabled);
    },
  };

  Future<Map<String, Object?>> _applyState(
    Map<String, Object?>? Function(Map<String, Object?> current) mutate,
  ) => _inLane(() async {
    await _cleanupStoredPluginEvents();
    final current = await _store.readValues();
    final changed = mutate(current) ?? const {};
    if (changed.isEmpty) {
      return {
        'ok': true,
        ...CalendarAlertsUpdate(
          epoch: epoch,
          revision: _revision,
          values: current,
        ).toJson(),
      };
    }
    await _store.writeValues(changed);
    current.addAll(changed);
    final update = _publish(current);
    _requestReconcile();
    return {'ok': true, ...update.toJson()};
  });

  Future<T> _inLane<T>(Future<T> Function() body) => _stateLane.run(body);

  CalendarAlertsUpdate _publish(
    Map<String, Object?> values, {
    bool pluginEventsChanged = false,
  }) {
    _revision++;
    final update = CalendarAlertsUpdate(
      epoch: epoch,
      revision: _revision,
      values: Map.unmodifiable(values),
      pluginEventsChanged: pluginEventsChanged,
    );
    _updates.add(update);
    return update;
  }

  /// לולאת פרסום של תוסף שולחת שינוי לכל רשומה; החלונות טוענים פעם אחת.
  void _schedulePluginEventsPublish() {
    if (_pluginEventsTimer != null) return;
    final published = _pluginEventsPublished ??= Completer<void>();
    _pluginEventsTimer = Timer(pluginEventsDelay, () {
      _pluginEventsTimer = null;
      _pluginEventsPublished = null;
      unawaited(
        _inLane(() async {
              _publish(await _store.readValues(), pluginEventsChanged: true);
              _requestReconcile();
            })
            .catchError((Object error, StackTrace stackTrace) {
              NotificationService.logFailure(
                'שידור אירועי תוספים נכשל',
                error,
                stackTrace,
              );
            })
            .whenComplete(published.complete),
      );
    });
  }

  /// אירועי תוספים נשמרו בעבר יחד עם אירועי המשתמש; הם נטענים מהמסד.
  Future<void> _cleanupStoredPluginEvents() async {
    if (_cleanedStoredEvents) return;
    _cleanedStoredEvents = true;
    final current = await _store.readValues();
    final changed = _replaceEvents(current, (_) {}) ?? <String, Object?>{};
    changed.addAll(CalendarGoogleOutbox.recover({...current, ...changed}));
    if (changed.isEmpty) return;
    await _store.writeValues(changed);
    current.addAll(changed);
    _publish(current);
  }

  Map<String, Object?> _valueAck(Object? value) => {
    'ok': true,
    'epoch': epoch,
    'revision': _revision,
    'value': value,
  };

  Map<String, Object?> _errorAck(String error) => {
    'ok': false,
    'epoch': epoch,
    'revision': _revision,
    'error': error,
  };

  // ---------------------------------------------------------------------
  // הרשאות ותוספים
  // ---------------------------------------------------------------------

  Future<bool> _ensurePermission() async {
    final notifications = _notifications;
    if (!await notifications.ensureInitialized()) return false;
    if (await notifications.checkPermissions()) return true;
    return Platform.isMacOS
        ? notifications.forceRequestPermissions()
        : notifications.requestPermissions();
  }

  // ---------------------------------------------------------------------
  // התזמון
  // ---------------------------------------------------------------------

  @visibleForTesting
  void dispose() {
    _dailyTimer?.cancel();
    _pluginEventsTimer?.cancel();
    _pluginEventsPublished?.complete();
    _pluginEventsPublished = null;
    unawaited(_updates.close());
    unawaited(_statuses.close());
  }

  // ---------------------------------------------------------------------
  // עזרי מצב
  // ---------------------------------------------------------------------
}

/// תור סדרתי: כל גוף מתחיל אחרי שהקודם הסתיים, גם אם נכשל.
class _SerialLane {
  Future<void>? _tail;
  int _depth = 0;

  Future<T> run<T>(Future<T> Function() body) {
    // תור ריק אינו מחזיק Future שהושלם: זה היה מקשר את ההמשך ל-zone ישן.
    final previous = _tail;
    final result = previous == null
        ? Future<T>.sync(body)
        : previous.then((_) => body());
    _depth++;
    _tail = result.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (--_depth == 0) _tail = null;
    });
    return result;
  }
}

class _InvalidCommand implements Exception {
  const _InvalidCommand(this.message);
  final String message;
}

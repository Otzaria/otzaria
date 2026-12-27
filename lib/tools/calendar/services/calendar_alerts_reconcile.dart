part of 'calendar_alerts_owner.dart';

extension _CalendarAlertsReconcile on CalendarAlertsOwner {
  void _requestReconcile() {
    _reconcileRequested = true;
    if (_reconcileRunning) return;
    _reconcileRunning = true;
    final idle = _idle = Completer<void>();
    unawaited(_runReconciler(idle));
  }

  Future<void> _runReconciler(Completer<void> idle) async {
    try {
      while (_reconcileRequested) {
        _reconcileRequested = false;
        final revision = _revision;
        try {
          await _reconcileOnce(revision);
        } catch (error, stackTrace) {
          NotificationService.logFailure(
            'תזמון התראות לוח השנה נכשל',
            error,
            stackTrace,
          );
          _reportStatus(revision, ok: false, failures: 1);
        }
        // שינוי שקרה תוך כדי הריצה מתוזמן בריצה נוספת על המצב החדש.
        if (_revision != revision) _reconcileRequested = true;
      }
    } finally {
      _reconcileRunning = false;
      idle.complete();
    }
  }

  Future<void> _reconcileOnce(int revision) async {
    final values = await _store.readValues();
    final plan = <int, PlannedAlert>{};
    final now = _now();
    final enabled = values[CalendarAlertsKeys.enabled] == true;
    // בלי תזכורות לאירועים אין צורך לקרוא את מסד התוספים.
    final events = enabled
        ? [
            ..._decodeEvents(values[CalendarAlertsKeys.events]),
            ...await _pluginEvents(),
          ]
        : const <CustomEvent>[];
    for (final alert in await _eventPlanner(
      events: events,
      enabled: enabled,
      defaultMinutes: values[CalendarAlertsKeys.time] as int? ?? 60,
      soundEnabled: values[CalendarAlertsKeys.sound] != false,
      now: now,
    )) {
      plan[alert.id] = alert;
    }
    final zmanAlerts = _decodeZmanAlerts(values[CalendarAlertsKeys.zmanAlerts]);
    // שומרים יום שלם; הסינון להלן מתחשב גם בחזרה בשעון באותו יום.
    final city = values[CalendarAlertsKeys.city] as String? ?? 'ירושלים';
    NotificationService.initializeTimeZones();
    final location = tz.getLocation(
      getCityData(city)?['timezone'] as String? ?? 'Asia/Jerusalem',
    );
    final nowInCity = tz.TZDateTime.from(now, location);
    final today = tz.TZDateTime(
      location,
      nowInCity.year,
      nowInCity.month,
      nowInCity.day,
    );
    final twelveHourClock = values[CalendarAlertsKeys.twelveHourClock] == true;
    final zmanPlanKey = (
      today,
      city,
      values[CalendarAlertsKeys.zmanAlerts],
      twelveHourClock,
    );
    if (_zmanPlanKey != zmanPlanKey) {
      _zmanPlan = await _zmanPlanner(
        alerts: zmanAlerts,
        city: city,
        now: today,
        twelveHourClock: twelveHourClock,
      );
      _zmanPlanKey = zmanPlanKey;
    }
    for (final alert in _zmanPlan) {
      if (NotificationService.resolveScheduleTime(
            eventDate: alert.eventDate,
            reminderMinutes: alert.reminderMinutes,
            now: now,
          ) !=
          null) {
        plan[alert.id] = alert;
      }
    }

    if (_revision != revision) return;

    final refreshDaily =
        plan.isNotEmpty ||
        zmanAlerts.isNotEmpty ||
        events.any((event) => event.recurring);
    primeLedger();
    final previous = _ledger!;
    _armDailyTimer(active: refreshDaily || previous.isNotEmpty);
    if (plan.isEmpty && previous.isEmpty) {
      _reportStatus(revision, ok: true);
      return;
    }

    final notifications = _notifications;
    if (!await notifications.ensureInitialized()) {
      _reportStatus(revision, ok: false, failures: plan.length);
      return;
    }
    // ההמתנה לאתחול עשויה להיות ארוכה; תוכנית שהתיישנה בינתיים נבנית מחדש.
    if (_revision != revision) return;
    await _removeDuplicatesOnce({...previous, ...plan.keys});

    // הרישום נכתב לפני כל פעולה: קריסה באמצע לא תשאיר התראה שאין לבטל.
    final ahead = {...previous, ...plan.keys};
    if (!setEquals(ahead, previous)) await _writeLedger(ahead);

    final present = <int>{};
    var failures = 0;
    for (final id in previous.difference(plan.keys.toSet())) {
      _appliedAlerts.remove(id);
      try {
        await notifications.cancelNotifications([id]);
      } catch (error, stackTrace) {
        present.add(id);
        failures++;
        NotificationService.logFailure('ביטול התראה נכשל', error, stackTrace);
      }
    }
    final permitted = notifications.hasPermissions;
    if (!permitted) failures += plan.length;
    for (final alert in plan.values) {
      if (permitted &&
          previous.contains(alert.id) &&
          _appliedAlerts[alert.id] == alert) {
        present.add(alert.id);
        continue;
      }
      _appliedAlerts.remove(alert.id);
      try {
        await notifications.cancelNotifications([alert.id]);
      } catch (error, stackTrace) {
        present.add(alert.id);
        failures++;
        NotificationService.logFailure('ביטול התראה נכשל', error, stackTrace);
        continue;
      }
      if (!permitted) continue;
      try {
        await notifications.scheduleNotification(
          id: alert.id,
          title: alert.title,
          body: alert.body,
          eventDate: alert.eventDate,
          reminderMinutes: alert.reminderMinutes,
          soundEnabled: alert.soundEnabled,
        );
        present.add(alert.id);
        _appliedAlerts[alert.id] = alert;
      } catch (error, stackTrace) {
        failures++;
        NotificationService.logFailure('תזמון התראה נכשל', error, stackTrace);
      }
    }
    await _writeLedger(present);
    _armDailyTimer(active: refreshDaily || present.isNotEmpty);
    _reportStatus(revision, ok: failures == 0, failures: failures);
  }

  Future<void> _writeLedger(Set<int> ids) async {
    _ledger = {...ids};
    await _store.writeLedger(ids.toList());
  }

  /// ב-Windows תזמון אינו דורס מופע קיים, ולכן גרסאות קודמות השאירו כפילויות.
  /// פעם אחת בהתקנה: השאילתה למערכת סינכרונית ותוקעת את ה-UI (#4027).
  Future<void> _removeDuplicatesOnce(Set<int> ours) async {
    if (!_dedupeDuplicates || _dedupedPending) return;
    _dedupedPending = true;
    try {
      if (_store.readDuplicatesCleaned()) return;
      await _store.markDuplicatesCleaned();
      final counts = <int, int>{};
      for (final id in await _notifications.pendingNotificationIds()) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
      for (final entry in counts.entries) {
        if (entry.value < 2 || !ours.contains(entry.key)) continue;
        for (var i = 0; i < entry.value; i++) {
          await _notifications.cancelNotifications([entry.key]);
        }
      }
    } catch (error, stackTrace) {
      NotificationService.logFailure(
        'ניקוי התראות כפולות נכשל',
        error,
        stackTrace,
      );
    }
  }

  /// מאריך את החלון המתגלגל פעם ביום, כל עוד יש מה לתזמן.
  void _armDailyTimer({required bool active}) {
    _dailyTimer?.cancel();
    _dailyTimer = null;
    if (!active) return;
    final now = _now();
    final next = DateTime(now.year, now.month, now.day + 1, 0, 5);
    _dailyTimer = Timer(next.difference(now), _requestReconcile);
  }

  void _reportStatus(int revision, {required bool ok, int failures = 0}) {
    final status = CalendarScheduleStatus(
      epoch: epoch,
      revision: revision,
      ok: ok,
      failures: failures,
    );
    _statuses.add(status);
  }
}

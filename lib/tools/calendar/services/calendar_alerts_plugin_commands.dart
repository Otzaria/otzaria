part of 'calendar_alerts_owner.dart';

extension _CalendarAlertsPluginCommands on CalendarAlertsOwner {
  // התור נכנס לפני כל await: ביטול שנשלח אחרי תזמון לא יעקוף אותו, ושני
  // תזמונים של אותו מזהה לא ישאירו שני מופעים ב-Windows.
  Future<Map<String, Object?>> _pluginShow(Map<String, Object?> args) {
    final pluginId = _stringArg(args, 'pluginId');
    final id = _intArg(args, 'id');
    final title = _stringArg(args, 'title');
    final body = _stringArg(args, 'body');
    return _pluginLane.run(() async {
      final refused = await _refusePluginId(pluginId, id);
      if (refused != null) return refused;
      await _notifications.showNotification(id: id, title: title, body: body);
      return _registerPluginId(pluginId, id);
    });
  }

  Future<Map<String, Object?>> _pluginSchedule(Map<String, Object?> args) {
    final pluginId = _stringArg(args, 'pluginId');
    final id = _intArg(args, 'id');
    final title = _stringArg(args, 'title');
    final body = _stringArg(args, 'body');
    final at = DateTime.tryParse(_stringArg(args, 'at'));
    if (at == null) throw const _InvalidCommand('at');
    return _pluginLane.run(() async {
      final refused = await _refusePluginId(pluginId, id);
      if (refused != null) return refused;
      // רק מופע של התוסף עצמו מוחלף; מזהה אחר אינו מבוטל, כמו קודם.
      if ((await _pluginIds.read(pluginId)).contains(id)) {
        await _notifications.cancelNotifications([id]);
      }
      await _notifications.scheduleNotification(
        id: id,
        title: title,
        body: body,
        eventDate: at,
        reminderMinutes: 0,
      );
      return _registerPluginId(pluginId, id);
    });
  }

  /// הרישום של תוסף שהוסר בינתיים אינו נשמר, ואיש לא היה מבטל את ההתראה.
  Future<Map<String, Object?>> _registerPluginId(
    String pluginId,
    int id,
  ) async {
    await _updatePluginIds(pluginId, add: {id});
    if ((await _pluginIds.read(pluginId)).contains(id)) {
      return _valueAck({'id': id});
    }
    await _notifications.cancelNotifications([id]);
    return _errorAck('error.forbidden: Plugin is not installed');
  }

  /// שגיאה כשאין שירות או הרשאה, או כשהמזהה של התראת לוח השנה.
  Future<Map<String, Object?>?> _refusePluginId(String pluginId, int id) async {
    if (!await _notifications.ensureInitialized()) {
      return _errorAck(
        'error.unavailable: Notification service not initialized',
      );
    }
    if (!_notifications.hasPermissions) {
      return _errorAck('error.forbidden: Notification permissions not granted');
    }
    primeLedger();
    // בלי זה התוסף היה רושם את המזהה ואחר כך מבטל דרכו את התראת הלוח.
    if (_ledger!.contains(id)) {
      return _errorAck('error.invalid_params: id is in use');
    }
    return null;
  }

  Future<Map<String, Object?>> _pluginCancel(Map<String, Object?> args) =>
      _cancelPluginIds(_stringArg(args, 'pluginId'), only: _intArg(args, 'id'));

  /// מבטל רק מזהים שברישום של התוסף: מזהה אחר שייך ללוח השנה או לתוסף אחר.
  Future<Map<String, Object?>> _cancelPluginIds(String pluginId, {int? only}) =>
      _pluginLane.run(() async {
        final ids = [
          for (final id in await _pluginIds.read(pluginId))
            if (only == null || id == only) id,
        ];
        if (ids.isEmpty) return _valueAck(true);
        if (!await _notifications.ensureReadyToCancel()) {
          return _errorAck(
            'error.unavailable: Notification service not initialized',
          );
        }
        // ביטול שנכשל משאיר את המזהים ברישום, כדי שאפשר יהיה לנסות שוב.
        await _notifications.cancelNotifications(ids);
        await _updatePluginIds(pluginId, remove: ids.toSet());
        return _valueAck(true);
      });

  /// read-modify-write של רישום התוסף. רק מתוך התור.
  Future<void> _updatePluginIds(
    String pluginId, {
    Set<int> add = const {},
    Set<int> remove = const {},
  }) async {
    final ids = [...await _pluginIds.read(pluginId)];
    final before = ids.length;
    ids.removeWhere(remove.contains);
    final removed = before != ids.length;
    var added = false;
    for (final id in add) {
      if (!ids.contains(id)) {
        ids.add(id);
        added = true;
      }
    }
    if (added || removed) await _pluginIds.write(pluginId, ids);
  }
}

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:otzaria/tools/calendar/models/calendar_event.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_store.dart';

/// שינויים מקומיים נשמרים לפני הכתיבה לרשת, כולל מחיקות בלי מזהה Google.
class CalendarGoogleOutbox {
  final Map<String, String> _claimed = {};

  static Map<String, dynamic> read(Map<String, Object?> values) =>
      jsonDecode(values[CalendarAlertsKeys.googleOutbox] as String? ?? '{}')
          as Map<String, dynamic>;

  static Map<String, Object?> stage(
    Map<String, Object?> values,
    Map<String, Object?> event, {
    bool deleted = false,
  }) {
    final id = event['id'] as String;
    if (id.contains(':') ||
        id.startsWith('ics_') ||
        event['icsSourceId'] != null) {
      return const {};
    }
    final pending = read(values);
    pending[id] = {
      'event': event,
      'deleted': deleted,
      'token': generateCalendarEventId(),
    };
    return {CalendarAlertsKeys.googleOutbox: jsonEncode(pending)};
  }

  /// התור נכתב ראשון: משחזר כוונה מקומית גם אם התהליך נעצר בין השמירות.
  static Map<String, Object?> recover(Map<String, Object?> values) {
    final pending = read(values);
    if (pending.isEmpty) return const {};
    final events = {for (final e in _events(values)) e['id']: e};
    for (final entry in pending.entries) {
      final change = entry.value as Map;
      if (change['deleted'] == true) {
        events.remove(entry.key);
      } else {
        events[entry.key] = Map<String, dynamic>.from(change['event'] as Map);
      }
    }
    final encoded = jsonEncode(events.values.toList());
    return encoded == values[CalendarAlertsKeys.events]
        ? const {}
        : {CalendarAlertsKeys.events: encoded};
  }

  Map<String, dynamic>? claim(Map<String, Object?> values, String id) {
    final pending = read(values)[id] as Map<String, dynamic>?;
    if (pending == null || _claimed.containsKey(id)) return null;
    _claimed[id] = pending['token'] as String;
    return pending;
  }

  Map<String, Object?>? finish(
    Map<String, Object?> values,
    Map<String, Object?> args,
  ) {
    final id = args['id'] as String;
    final token = args['token'] as String;
    if (_claimed[id] != token) return null;
    _claimed.remove(id);
    if (args['success'] != true) return null;
    final pending = read(values);
    final entry = pending[id] as Map<String, dynamic>?;
    final googleId = args['googleId'] as String?;
    final events = _events(values);
    if (googleId != null) {
      for (var i = 0; i < events.length; i++) {
        if (events[i]['id'] == id) {
          events[i] = {...events[i], 'googleEventId': googleId};
        }
      }
      if (entry != null) {
        entry['event'] = {...entry['event'] as Map, 'googleEventId': googleId};
      }
    }
    if (entry?['token'] == token) pending.remove(id);
    return {
      CalendarAlertsKeys.events: jsonEncode(events),
      CalendarAlertsKeys.googleOutbox: jsonEncode(pending),
    };
  }

  /// הייבוא מותנה גם בגרסה שקרא וגם בכך שאין שינוי מקומי ממתין.
  static Map<String, Object?> importEvents(
    Map<String, Object?> values,
    Map<String, Object?> args,
  ) {
    final pending = read(values);
    final before = {
      for (final e in args['before'] as List) (e as Map)['id']: e,
    };
    final incoming = {
      for (final e in args['events'] as List) (e as Map)['id']: e,
    };
    final current = _events(values);
    final currentById = {for (final e in current) e['id']: e};
    const equality = DeepCollectionEquality();
    bool unchanged(String id) {
      final local = currentById[id];
      return !pending.containsKey(id) &&
          (local == null ||
              (local['googleEventId'] as String?)?.isNotEmpty == true) &&
          equality.equals(local, before[id]);
    }

    final deleted = before.keys
        .where((id) => !incoming.containsKey(id) && unchanged(id as String))
        .toSet();
    final updates = {
      for (final e in incoming.entries)
        if (unchanged(e.key as String)) e.key: e.value,
    };
    return {
      CalendarAlertsKeys.events: jsonEncode([
        for (final e in current)
          if (!deleted.contains(e['id'])) updates.remove(e['id']) ?? e,
        ...updates.values,
      ]),
    };
  }

  static List<Map<String, dynamic>> _events(Map<String, Object?> values) => [
    for (final e in jsonDecode(
      values[CalendarAlertsKeys.events] as String? ?? '[]',
    ) as List)
      Map<String, dynamic>.from(e as Map),
  ];
}

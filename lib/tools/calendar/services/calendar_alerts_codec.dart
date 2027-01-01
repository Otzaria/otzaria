part of 'calendar_alerts_owner.dart';

Object? _idOf(Object? item) => item is Map ? item['id'] : null;

List<Object?> _decodeList(Object? json) {
  if (json is! String) return [];
  try {
    final decoded = jsonDecode(json);
    if (decoded is List) return [...decoded];
  } catch (_) {}
  return [];
}

Map<String, Object?> _decodeMap(Object? json) {
  if (json is! String) return {};
  try {
    final decoded = jsonDecode(json);
    if (decoded is Map) return Map<String, Object?>.from(decoded);
  } catch (_) {}
  return {};
}

List<CustomEvent> _decodeEvents(Object? json) => [
  for (final item in _decodeList(json))
    if (item is Map && !'${item['id']}'.contains(':')) ?_tryParseEvent(item),
];

CustomEvent? _tryParseEvent(Map item) {
  try {
    return CustomEvent.fromJson(Map<String, dynamic>.from(item));
  } catch (_) {
    return null;
  }
}

Map<String, ZmanAlertPreference> _decodeZmanAlerts(Object? json) => {
  for (final entry in _decodeMap(json).entries)
    entry.key: ?ZmanAlertPreference.fromJson(
      entry.value,
      fallbackName: entry.key,
    ),
};

/// מחיל [edit] על האירועים השמורים ומסיר אירועי תוספים. null = לא השתנה.
Map<String, Object?>? _replaceEvents(
  Map<String, Object?> current,
  void Function(List<Object?> events) edit,
) {
  final before = current[CalendarAlertsKeys.events];
  final events = _decodeList(before);
  edit(events);
  events.removeWhere((e) => e is Map && '${e['id']}'.contains(':'));
  final encoded = jsonEncode(events);
  return encoded == before || (before == null && events.isEmpty)
      ? null
      : {CalendarAlertsKeys.events: encoded};
}

Map<String, Object?>? _upsertEvents(
  Map<String, Object?> current,
  List<Map<String, Object?>> updates,
) => _replaceEvents(current, (events) {
  for (final update in updates) {
    final index = events.indexWhere((e) => _idOf(e) == update['id']);
    if (index == -1) {
      events.add(update);
    } else {
      events[index] = update;
    }
  }
});

Map<String, Object?> _changed(
  Map<String, Object?> current,
  String key,
  Object value,
) => current[key] == value ? const {} : {key: value};

Map<String, Object?> _eventArg(Object? json) {
  if (json is! Map) throw const _InvalidCommand('event');
  final event = Map<String, Object?>.from(json);
  final id = event['id'];
  if (id is! String || id.contains(':') || _tryParseEvent(event) == null) {
    throw const _InvalidCommand('event');
  }
  // הסבב ב-JSON מבטיח שמה שנשמר זהה למה שיישלח לחלונות.
  return Map<String, Object?>.from(jsonDecode(jsonEncode(event)) as Map);
}

List<Map<String, Object?>> _eventsArg(Object? json) {
  if (json is! List) throw const _InvalidCommand('events');
  return [for (final event in json) _eventArg(event)];
}

String _stringArg(Map<String, Object?> args, String name) {
  final value = args[name];
  if (value is! String) throw _InvalidCommand(name);
  return value;
}

int _intArg(Map<String, Object?> args, String name) {
  final value = args[name];
  if (value is! int) throw _InvalidCommand(name);
  return value;
}

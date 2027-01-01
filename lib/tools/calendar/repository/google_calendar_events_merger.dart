import 'package:googleapis/calendar/v3.dart' as cal;
import 'package:otzaria/tools/calendar/models/calendar_event.dart';

typedef GoogleEventMapper = CustomEvent? Function(
  cal.Event event, {
  int? inheritedColorIndex,
});

class GoogleEventsMerger {
  GoogleEventsMerger({
    required List<CustomEvent> existing,
    required this.mapper,
  }) : events = List<CustomEvent>.from(existing) {
    for (var index = 0; index < events.length; index++) {
      final event = events[index];
      _byLocalId[event.id] = index;
      final googleId = event.googleEventId;
      if (googleId != null && googleId.isNotEmpty) {
        _byGoogleId[googleId] = index;
      }
    }
  }

  final GoogleEventMapper mapper;
  final List<CustomEvent> events;
  final Map<String, int> _byGoogleId = {};
  final Map<String, int> _byLocalId = {};
  final Set<String> _cancelledGoogleIds = {};
  final Set<String> _activeGoogleIds = {};
  final Map<String, String> _seriesOfCancelled = {};
  final Map<String, String> _calendarOfCancelledSeries = {};
  final Set<String> _activeSeries = {};
  final Map<String, String> seriesToLoad = {};
  final Map<String, String> seriesLocalIds = {};

  /// סדרות שאירוע האב שלהן מבוטל בגוגל.
  final Set<String> deletedSeries = {};

  /// [events] בלי מה שנמחק בגוגל — אלא אם הוא עדיין קיים בלוח נבחר אחר.
  List<CustomEvent> get merged {
    final deleted = _cancelledGoogleIds.difference(_activeGoogleIds);
    if (deleted.isEmpty && deletedSeries.isEmpty) return events;
    return [
      for (final event in events)
        if (event.recurrenceType == RecurrenceType.none
            ? !deleted.contains(event.googleEventId)
            : !deletedSeries.contains(_cancelledSeriesOf(event)))
          event,
    ];
  }

  /// סדרה → לוח, לכל סדרה מקומית שכל מופעיה בטווח בוטלו: מופע מבוטל נראה
  /// אותו דבר כשנמחק מופע אחד וכשנמחקה הסדרה, ורק אירוע האב מכריע.
  Map<String, String> get seriesToCheck => {
    for (final series in events.map(_cancelledSeriesOf).nonNulls)
      series: _calendarOfCancelledSeries[series]!,
  };

  String? _cancelledSeriesOf(CustomEvent event) {
    if (event.recurrenceType == RecurrenceType.none) return null;
    final googleId = event.googleEventId;
    final series = _seriesOfCancelled[googleId] ?? googleId;
    if (series == null || _activeSeries.contains(series)) return null;
    return _calendarOfCancelledSeries.containsKey(series) ? series : null;
  }

  void mergePage(
    List<cal.Event> googleEvents, {
    required String calendarId,
    int? inheritedColorIndex,
  }) {
    for (final googleEvent in googleEvents) {
      final googleId = googleEvent.id ?? '';
      final series = googleEvent.recurringEventId;
      if (googleEvent.status == 'cancelled') {
        if (googleId.isNotEmpty) _cancelledGoogleIds.add(googleId);
        if (series != null) {
          _seriesOfCancelled[googleId] = series;
          _calendarOfCancelledSeries[series] = calendarId;
        }
        continue;
      }
      _activeGoogleIds.add(googleId);
      if (series != null) _activeSeries.add(series);

      final localId =
          googleEvent.extendedProperties?.private?['otzaria_event_id'];
      final seriesIndex = series == null
          ? null
          : _byGoogleId[series] ?? _byLocalId[localId];
      if (seriesIndex != null && events[seriesIndex].recurring) {
        seriesToLoad[series!] = calendarId;
        seriesLocalIds[series] = events[seriesIndex].id;
        continue;
      }
      final mapped = mapper(
        googleEvent,
        inheritedColorIndex: inheritedColorIndex,
      );
      if (mapped == null) continue;

      final matchedIndex =
          (googleId.isNotEmpty ? _byGoogleId[googleId] : null) ??
          (series == null ? _byLocalId[localId] : null);

      if (matchedIndex != null) {
        final existing = events[matchedIndex];
        events[matchedIndex] = existing.copyWith(
          title: mapped.title,
          description: mapped.description,
          baseGregorianDate: mapped.baseGregorianDate,
          baseJewishYear: mapped.baseJewishYear,
          baseJewishMonth: mapped.baseJewishMonth,
          baseJewishDay: mapped.baseJewishDay,
          googleEventId: googleId.isEmpty ? null : googleId,
          endGregorianDate: () => mapped.endGregorianDate,
          recurrenceEndDate: () => mapped.recurrenceEndDate,
          weeklyDays: googleEvent.recurrence == null
              ? null
              : () => mapped.weeklyDays,
          eventTime: () => mapped.eventTime,
          endTime: () => mapped.endTime,
          colorIndex: () => mapped.colorIndex,
          inheritedColorIndex: () => mapped.inheritedColorIndex,
          googleColorId: () => mapped.googleColorId,
        );
        if (googleId.isNotEmpty) _byGoogleId[googleId] = matchedIndex;
        continue;
      }

      events.add(mapped);
      final index = events.length - 1;
      _byLocalId[mapped.id] = index;
      if (googleId.isNotEmpty) _byGoogleId[googleId] = index;
    }
  }
}

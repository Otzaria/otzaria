import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:googleapis/calendar/v3.dart' as cal;
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/theme/calendar_event_colors.dart';
import 'package:otzaria/tools/calendar/models/calendar_event.dart';
import 'package:otzaria/tools/calendar/repository/google_calendar_events_merger.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_service.dart';
import 'package:timezone/timezone.dart' as tz;

/// Thrown when fetching events fails after an authorized client was obtained.
class GoogleCalendarSyncException implements Exception {
  GoogleCalendarSyncException(this.cause);

  final Object cause;

  @override
  String toString() => '$cause';
}

/// Thrown when an event could not be written to Google Calendar.
class GoogleCalendarWriteException implements Exception {
  GoogleCalendarWriteException(this.cause, {this.notConnected = false});

  final Object cause;

  /// אין טוקן שמור; הכתיבה לא נוסתה כלל.
  final bool notConnected;

  bool get isNotFound =>
      cause is cal.DetailedApiRequestError &&
      (cause as cal.DetailedApiRequestError).status == 404;

  @override
  String toString() => '$cause';
}

/// Result of [GoogleCalendarRepository.exportEvents], keyed by Otzaria id.
class GoogleCalendarExportResult {
  const GoogleCalendarExportResult({required this.ids, required this.failures});

  final Map<String, String> ids;
  final Map<String, Object> failures;
}

/// Google Calendar access for the calendar: the API calls, and the conversion
/// between Google events and [CustomEvent].
class GoogleCalendarRepository {
  GoogleCalendarRepository(this._service);

  final GoogleCalendarService _service;

  static const String _primaryGoogleCalendarId = 'primary';

  /// בלי חסם, חיבור תקוע ברשת מסוננת משאיר את הסנכרון "בתהליך" לעד.
  static const Duration _apiTimeout = Duration(seconds: 20);

  Future<bool> isSignedIn() => _service.isSignedIn();

  bool get replacesStoredAuthorization => _service.replacesStoredAuthorization;

  Future<void> signOut() => _service.signOut();

  /// Whether an authorized client is available. Errors while obtaining it
  /// propagate to the caller.
  Future<bool> canConnect({required bool interactive}) async {
    final apiClient = await _service.getApiClient(interactive: interactive);
    if (apiClient == null) return false;
    apiClient.close();
    return true;
  }

  Future<List<GoogleCalendarInfo>> listCalendars() async {
    final apiClient = await _service.getApiClient(interactive: true);
    if (apiClient == null) return [];

    try {
      final calendarList = await apiClient.api.calendarList.list().timeout(
        _apiTimeout,
      );
      final calendars = <GoogleCalendarInfo>[];

      for (final item in calendarList.items ?? []) {
        if (item.id != null && item.summary != null) {
          calendars.add(
            GoogleCalendarInfo(
              id: item.id!,
              name: item.summary!,
              isPrimary: item.primary ?? false,
            ),
          );
        }
      }

      return calendars;
    } catch (e) {
      // Failed to fetch calendars
      return [];
    } finally {
      apiClient.close();
    }
  }

  /// ממזג אירועים מהלוחות שנבחרו בטווח [timeMin]–[timeMax].
  /// הבחירה והאירועים המקומיים נקראים אחרי קבלת ההרשאה וטעינת צבעי הלוחות.
  Future<List<CustomEvent>?> fetchEvents({
    required List<CustomEvent> Function() existingEvents,
    required List<String> Function() calendarIds,
    required DateTime timeMin,
    required DateTime timeMax,
    required bool interactive,
    required bool Function() canContinue,
  }) async {
    final apiClient = await _service.getApiClient(interactive: interactive);
    if (apiClient == null) return null;

    try {
      if (!canContinue()) return null;
      final calendarColorIndices = await _loadGoogleCalendarColorIndices(
        apiClient.api,
        canContinue,
      );
      final merger = GoogleEventsMerger(
        existing: existingEvents(),
        mapper: fromGoogleEvent,
      );

      // Fetch events from all selected calendars with pagination.
      var allCalendarsLoaded = true;
      for (final calendarId in calendarIds()) {
        try {
          String? pageToken;
          do {
            if (!canContinue()) return null;
            final result = await apiClient.api.events
                .list(
                  calendarId,
                  singleEvents: true,
                  // בלעדיו אירוע שנמחק בגוגל פשוט חסר, והעותק המקומי נשאר.
                  showDeleted: true,
                  orderBy: 'startTime',
                  timeMin: timeMin.toUtc(),
                  timeMax: timeMax.toUtc(),
                  maxResults: 2500, // Google's max per request
                  pageToken: pageToken,
                )
                .timeout(_apiTimeout);
            merger.mergePage(
              result.items ?? const [],
              calendarId: calendarId,
              inheritedColorIndex: calendarColorIndices[calendarId],
            );
            pageToken = result.nextPageToken;
          } while (pageToken != null);
        } catch (e) {
          allCalendarsLoaded = false;
          // Continue with other calendars if one fails
          debugPrint('Failed to sync calendar $calendarId: $e');
        }
      }
      // עותק פעיל עשוי להיות בלוח או בדף שנכשל; דוחים רק את המחיקות.
      if (!allCalendarsLoaded) return merger.events;
      for (final MapEntry(key: series, value: calendarId)
          in merger.seriesToLoad.entries) {
        try {
          String? pageToken;
          do {
            if (!canContinue()) return null;
            final page = await apiClient.api.events
                .list(
                  calendarId,
                  singleEvents: false,
                  privateExtendedProperty: [
                    'otzaria_event_id=${merger.seriesLocalIds[series]}',
                  ],
                  maxResults: 2500,
                  pageToken: pageToken,
                )
                .timeout(_apiTimeout);
            merger.mergePage(
              [
                for (final master in page.items ?? <cal.Event>[])
                  if (master.id == series &&
                      master.recurringEventId == null &&
                      master.status != 'cancelled')
                    master,
              ],
              calendarId: calendarId,
              inheritedColorIndex: calendarColorIndices[calendarId],
            );
            pageToken = page.nextPageToken;
          } while (pageToken != null);
        } catch (error) {
          debugPrint('Failed to load Google series $series: $error');
        }
      }
      for (final MapEntry(key: series, value: calendarId)
          in merger.seriesToCheck.entries) {
        if (!canContinue()) return null;
        try {
          final master = await apiClient.api.events
              .get(calendarId, series)
              .timeout(_apiTimeout);
          if (master.status == 'cancelled') merger.deletedSeries.add(series);
        } catch (error) {
          debugPrint('Failed to check Google series $series: $error');
        }
      }
      return merger.merged;
    } catch (e) {
      throw GoogleCalendarSyncException(e);
    } finally {
      apiClient.close();
    }
  }

  /// Creates or updates [event] in the primary calendar and returns its
  /// Google id. Throws [GoogleCalendarWriteException] when it was not written.
  Future<String> upsertEvent(CustomEvent event, String timeZoneId) async {
    final apiClient = await _writeClient();
    try {
      final googleEvent = toGoogleEvent(event, timeZoneId);
      final known = event.googleEventId;
      if (known != null && known.isNotEmpty) {
        try {
          final updated = await apiClient.api.events
              .patch(
                _GoogleEventPatch(googleEvent),
                _primaryGoogleCalendarId,
                known,
              )
              .timeout(_apiTimeout);
          return updated.id ?? known;
        } on cal.DetailedApiRequestError catch (e) {
          // עותק שנמחק ב-Google או שייך לחשבון קודם: אירוע אוצריא נכתב מחדש.
          if (e.status != 404 || known == event.id) rethrow;
        }
      }
      return await _writeCopy(apiClient.api, googleEvent, event.id);
    } catch (e) {
      throw GoogleCalendarWriteException(e);
    } finally {
      apiClient.close();
    }
  }

  /// Writes events that have no Google id yet to the primary calendar.
  Future<GoogleCalendarExportResult> exportEvents(
    List<CustomEvent> events,
    String timeZoneId, {
    bool Function()? canContinue,
  }) async {
    final apiClient = await _writeClient();
    final ids = <String, String>{};
    final failures = <String, Object>{};
    try {
      for (final event in events) {
        if (canContinue != null && !canContinue()) break;
        try {
          ids[event.id] = await _writeCopy(
            apiClient.api,
            toGoogleEvent(event, timeZoneId),
            event.id,
          );
        } catch (e) {
          failures[event.id] = e;
        }
      }
    } finally {
      apiClient.close();
    }
    return GoogleCalendarExportResult(ids: ids, failures: failures);
  }

  /// מזהה קבוע מונע כפילות גם כשהחיפוש ריק בשתי כתיבות מקבילות.
  Future<String> _writeCopy(
    cal.CalendarApi api,
    cal.Event googleEvent,
    String otzariaId,
  ) async {
    final earlierId = await _findCopy(api, otzariaId);
    if (earlierId != null) {
      final updated = await api.events
          .patch(
            _GoogleEventPatch(googleEvent),
            _primaryGoogleCalendarId,
            earlierId,
          )
          .timeout(_apiTimeout);
      return updated.id ?? earlierId;
    }
    final id = _stableGoogleId(otzariaId);
    googleEvent.id = id;
    try {
      final inserted = await api.events
          .insert(googleEvent, _primaryGoogleCalendarId)
          .timeout(_apiTimeout);
      return inserted.id ?? id;
    } on cal.DetailedApiRequestError catch (error) {
      if (error.status != 409) rethrow;
      final existing = await api.events
          .get(_primaryGoogleCalendarId, id)
          .timeout(_apiTimeout);
      if (existing.status == 'cancelled' ||
          existing.extendedProperties?.private?['otzaria_event_id'] !=
              otzariaId) {
        rethrow;
      }
      final updated = await api.events
          .patch(_GoogleEventPatch(googleEvent), _primaryGoogleCalendarId, id)
          .timeout(_apiTimeout);
      return updated.id ?? id;
    }
  }

  static String _stableGoogleId(String id) =>
      'a${sha256.convert(utf8.encode(id))}';

  /// עותק שניסיון קודם (או חלון אחר) כבר יצר ביומן הראשי, לפי מזהה אוצריא.
  Future<String?> _findCopy(cal.CalendarApi api, String otzariaId) async {
    final found = await api.events
        .list(
          _primaryGoogleCalendarId,
          privateExtendedProperty: ['otzaria_event_id=$otzariaId'],
          maxResults: 1,
        )
        .timeout(_apiTimeout);
    return found.items?.firstOrNull?.id;
  }

  Future<GoogleCalendarApiClient> _writeClient() async {
    final GoogleCalendarApiClient? apiClient;
    try {
      apiClient = await _service.getApiClient(interactive: false);
    } catch (e) {
      throw GoogleCalendarWriteException(e);
    }
    if (apiClient == null) {
      throw GoogleCalendarWriteException(
        'אין חיבור פעיל לחשבון Google',
        notConnected: true,
      );
    }
    return apiClient;
  }

  /// Returns whether the Google copy is gone; failures never block a local
  /// delete.
  Future<bool> deleteEvent(CustomEvent event) async {
    final apiClient = await _writeClient();
    try {
      final known = event.googleEventId;
      final id = known != null && known.isNotEmpty
          ? known
          : await _findCopy(apiClient.api, event.id) ??
                _stableGoogleId(event.id);
      await apiClient.api.events
          .delete(_primaryGoogleCalendarId, id)
          .timeout(_apiTimeout);
      return true;
    } on cal.DetailedApiRequestError catch (error) {
      if (error.status == 404 || error.status == 410) return true;
      debugPrint('Failed to delete Google event: $error');
      return false;
    } catch (error) {
      debugPrint('Failed to delete Google event: $error');
      return false;
    } finally {
      apiClient.close();
    }
  }

  Future<Map<String, int>> _loadGoogleCalendarColorIndices(
    cal.CalendarApi api,
    bool Function() canContinue,
  ) async {
    final colors = <String, int>{};
    try {
      String? pageToken;
      do {
        if (!canContinue()) break;
        final page = await api.calendarList
            .list(pageToken: pageToken)
            .timeout(_apiTimeout);
        for (final calendar in page.items ?? []) {
          final id = calendar.id;
          final color = CalendarEventColors.indexForGoogleColorHex(
            calendar.backgroundColor,
          );
          if (id != null && color != null) colors[id] = color;
        }
        pageToken = page.nextPageToken;
      } while (pageToken != null);
    } catch (error) {
      debugPrint('Failed to load Google calendar colors: $error');
    }
    return colors;
  }

  @visibleForTesting
  List<CustomEvent> mergeGoogleEventPages(
    List<CustomEvent> existing,
    Iterable<List<cal.Event>> pages, {
    int? inheritedColorIndex,
  }) {
    final merger = GoogleEventsMerger(
      existing: existing,
      mapper: fromGoogleEvent,
    );
    for (final page in pages) {
      merger.mergePage(
        page,
        calendarId: _primaryGoogleCalendarId,
        inheritedColorIndex: inheritedColorIndex,
      );
    }
    return merger.merged;
  }

  @visibleForTesting
  CustomEvent? fromGoogleEvent(
    cal.Event gEvent, {
    int? inheritedColorIndex,
  }) {
    final start = gEvent.start?.dateTime ?? gEvent.start?.date;
    if (start == null) return null;

    final date = DateTime(start.year, start.month, start.day);
    final jewishDate = JewishDate.fromDateTime(date);
    final otzariaId = gEvent.extendedProperties?.private?['otzaria_event_id'];

    final isAllDay =
        gEvent.start?.date != null && gEvent.start?.dateTime == null;
    DateTime? endDate;
    final rawEnd = gEvent.end?.dateTime ?? gEvent.end?.date;
    if (rawEnd != null) {
      // באירוע יום-שלם ה-end של גוגל בלעדי (day after).
      final inclusiveEnd = isAllDay
          ? DateTime(rawEnd.year, rawEnd.month, rawEnd.day - 1)
          : DateTime(rawEnd.year, rawEnd.month, rawEnd.day);
      if (inclusiveEnd.isAfter(date)) {
        endDate = inclusiveEnd;
      }
    }

    RecurrenceType recurrenceType = RecurrenceType.none;
    final recurrenceRule = gEvent.recurrence?.isNotEmpty == true
        ? gEvent.recurrence!.first
        : null;

    if (recurrenceRule != null) {
      if (recurrenceRule.contains('FREQ=WEEKLY')) {
        recurrenceType = RecurrenceType.weekly;
      } else if (recurrenceRule.contains('FREQ=MONTHLY')) {
        // Check for Hebrew monthly marker
        if (recurrenceRule.contains('X-OTZARIA-TYPE=otzaria_hebrew_monthly')) {
          recurrenceType = RecurrenceType.monthlyHebrew;
        } else {
          recurrenceType = RecurrenceType.monthlyGregorian;
        }
      } else if (recurrenceRule.contains('FREQ=YEARLY')) {
        // Check for Hebrew yearly marker
        if (recurrenceRule.contains('X-OTZARIA-TYPE=otzaria_hebrew_yearly')) {
          recurrenceType = RecurrenceType.annualHebrew;
        } else {
          recurrenceType = RecurrenceType.annualGregorian;
        }
      }
    }

    final weeklyDays = recurrenceType == RecurrenceType.weekly
        ? parseCalendarWeekdays(
            RegExp(
              r'(?:^|;)BYDAY=([^;]+)',
            ).firstMatch(recurrenceRule ?? '')?.group(1),
          )
        : null;

    return CustomEvent(
      id:
          (gEvent.recurringEventId == null ? otzariaId : null) ??
          gEvent.id ??
          generateCalendarEventId(),
      title: gEvent.summary ?? 'אירוע ללא כותרת',
      description: gEvent.description ?? '',
      createdAt: gEvent.created ?? DateTime.now(),
      baseGregorianDate: DateTime(date.year, date.month, date.day),
      baseJewishYear: jewishDate.getJewishYear(),
      baseJewishMonth: jewishDate.getJewishMonth(),
      baseJewishDay: jewishDate.getJewishDayOfMonth(),
      recurrenceType: recurrenceType,
      weeklyDays: weeklyDays,
      recurringYears: null, // Not used in current implementation
      googleEventId: gEvent.id,
      eventTime: isAllDay
          ? null
          : TimeOfDay(hour: start.hour, minute: start.minute),
      endGregorianDate: endDate,
      recurrenceEndDate: recurrenceType == RecurrenceType.none
          ? null
          : _parseGoogleRecurrenceEnd(recurrenceRule),
      endTime: isAllDay || rawEnd == null
          ? null
          : TimeOfDay(hour: rawEnd.hour, minute: rawEnd.minute),
      colorIndex: CalendarEventColors.indexForGoogleColorId(gEvent.colorId),
      inheritedColorIndex: gEvent.colorId == null ? inheritedColorIndex : null,
      googleColorId: gEvent.colorId,
    );
  }

  DateTime? _parseGoogleRecurrenceEnd(String? recurrenceRule) {
    final match = RegExp(
      r'(?:^|;)UNTIL=(\d{8})',
    ).firstMatch(recurrenceRule ?? '');
    if (match == null) return null;
    final date = match.group(1)!;
    return DateTime(
      int.parse(date.substring(0, 4)),
      int.parse(date.substring(4, 6)),
      int.parse(date.substring(6, 8)),
    );
  }

  @visibleForTesting
  cal.Event toGoogleEvent(CustomEvent event, String timeZoneId) {
    final baseDate = event.baseGregorianDate;
    final startDate = DateTime(baseDate.year, baseDate.month, baseDate.day);
    final isTimed = event.eventTime != null;
    final lastDay = event.endGregorianDate != null
        ? DateTime(
            event.endGregorianDate!.year,
            event.endGregorianDate!.month,
            event.endGregorianDate!.day,
          )
        : startDate;

    final extendedProps = {
      'otzaria_event_id': event.id,
      'otzaria_recurrence_type': event.recurrenceType.index.toString(),
    };

    // Store recurring years if set
    if (event.recurringYears != null) {
      extendedProps['recurring_years'] = event.recurringYears.toString();
    }

    final googleEvent = cal.Event()
      ..summary = event.title
      ..description = event.description
      ..start = _googleEventDateTime(
        date: startDate,
        time: event.eventTime,
        timeZoneId: timeZoneId,
      )
      ..end = _googleEventDateTime(
        date: isTimed
            ? lastDay
            : DateTime(lastDay.year, lastDay.month, lastDay.day + 1),
        time: event.endTime,
        timeZoneId: timeZoneId,
        fallbackStartTime: event.eventTime,
        moveToNextDayWhenEarlier:
            isTimed && DateUtils.isSameDay(lastDay, startDate),
      )
      ..extendedProperties = (cal.EventExtendedProperties()
        ..private = extendedProps);

    googleEvent.colorId =
        event.googleColorId ??
        CalendarEventColors.googleColorIdForIndex(event.colorIndex);

    final recurrence = _googleRecurrenceRule(event);
    if (recurrence != null) {
      googleEvent.recurrence = [recurrence];
    }

    return googleEvent;
  }

  cal.EventDateTime _googleEventDateTime({
    required DateTime date,
    required String timeZoneId,
    TimeOfDay? time,
    TimeOfDay? fallbackStartTime,
    bool moveToNextDayWhenEarlier = false,
  }) {
    final value = cal.EventDateTime()..timeZone = timeZoneId;
    if (time == null && fallbackStartTime == null) {
      value.date = date;
      return value;
    }

    final resolvedTime =
        time ??
        TimeOfDay(
          hour: (fallbackStartTime!.hour + 1) % 24,
          minute: fallbackStartTime.minute,
        );
    final location = tz.getLocation(timeZoneId);
    final movesToNextDay =
        moveToNextDayWhenEarlier &&
        (resolvedTime.hour * 60 + resolvedTime.minute) <=
            (fallbackStartTime!.hour * 60 + fallbackStartTime.minute);
    value.dateTime = tz.TZDateTime(
      location,
      date.year,
      date.month,
      date.day + (movesToNextDay ? 1 : 0),
      resolvedTime.hour,
      resolvedTime.minute,
    );
    return value;
  }

  String? _googleRecurrenceRule(CustomEvent event) {
    String? freq;
    String? marker; // Marker to identify Hebrew recurrences

    switch (event.recurrenceType) {
      case RecurrenceType.weekly:
        freq = 'WEEKLY';
        break;
      case RecurrenceType.monthlyGregorian:
        freq = 'MONTHLY';
        break;
      case RecurrenceType.monthlyHebrew:
        // Store as monthly with a marker in extended properties
        freq = 'MONTHLY';
        marker = 'otzaria_hebrew_monthly';
        break;
      case RecurrenceType.annualGregorian:
        freq = 'YEARLY';
        break;
      case RecurrenceType.annualHebrew:
        // Store as yearly with a marker in extended properties
        freq = 'YEARLY';
        marker = 'otzaria_hebrew_yearly';
        break;
      case RecurrenceType.none:
        return null;
    }

    final buffer = StringBuffer('RRULE:FREQ=$freq');
    if (event.recurrenceType == RecurrenceType.weekly &&
        event.weeklyDays != null &&
        event.weeklyDays!.isNotEmpty) {
      buffer.write(';BYDAY=${formatCalendarWeekdays(event.weeklyDays!)}');
    }

    // Add marker for Hebrew recurrences as a comment
    if (marker != null) {
      buffer.write(';X-OTZARIA-TYPE=$marker');
    }

    final recurrenceEnd =
        event.recurrenceEndDate ??
        (event.recurringYears != null && event.recurringYears! > 0
            ? DateTime(
                event.baseGregorianDate.year + event.recurringYears!,
                event.baseGregorianDate.month,
                event.baseGregorianDate.day,
              )
            : null);
    if (recurrenceEnd != null) {
      final until = DateTime(
        recurrenceEnd.year,
        recurrenceEnd.month,
        recurrenceEnd.day,
        23,
        59,
        59,
      ).toUtc();
      buffer.write(';UNTIL=${_formatRRuleUntil(until)}');
    }

    return buffer.toString();
  }

  String _formatRRuleUntil(DateTime dateUtc) {
    final y = dateUtc.year.toString().padLeft(4, '0');
    final m = dateUtc.month.toString().padLeft(2, '0');
    final d = dateUtc.day.toString().padLeft(2, '0');
    final h = dateUtc.hour.toString().padLeft(2, '0');
    final min = dateUtc.minute.toString().padLeft(2, '0');
    final s = dateUtc.second.toString().padLeft(2, '0');
    return '$y$m${d}T$h$min${s}Z';
  }
}

/// הלקוח שנוצר מה-API משמיט null, הדרוש כדי לאפס שדות שאוצריא מנהלת.
class _GoogleEventPatch extends cal.Event {
  _GoogleEventPatch(this.event);

  final cal.Event event;

  @override
  Map<String, dynamic> toJson() => {
    'summary': event.summary,
    'description': event.description,
    'start': _datePatch(event.start!),
    'end': _datePatch(event.end!),
    'colorId': event.colorId,
    'recurrence': event.recurrence,
    'extendedProperties': {
      'private': {
        'recurring_years': null,
        ...?event.extendedProperties?.private,
      },
    },
  };

  static Map<String, dynamic> _datePatch(cal.EventDateTime date) => {
    'date': null,
    'dateTime': null,
    ...date.toJson(),
  };
}

// Google Calendar Info
class GoogleCalendarInfo {
  final String id;
  final String name;
  final bool isPrimary;

  GoogleCalendarInfo({
    required this.id,
    required this.name,
    required this.isPrimary,
  });
}

import 'dart:isolate';
import 'dart:math' show max, min;

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:collection/collection.dart' show mergeSort;
import 'package:flutter/services.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:opentype_shaper/opentype_shaper.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/printing/print_layout_queue.dart';
import 'package:otzaria/printing/shaped_text/pdf_shaped_font.dart';
import 'package:otzaria/printing/shaped_text/shaper_font_scope.dart';
import 'package:otzaria/printing/shaped_text/shaped_text_layout.dart';
import 'package:otzaria/printing/shaped_text/shaped_text_widget.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_marks.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_options.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';

part 'calendar_print_day.dart';
part 'calendar_print_month.dart';
part 'calendar_print_page.dart';
part 'calendar_print_text.dart';
part 'calendar_print_week.dart';
part 'calendar_print_year.dart';

/// האירועים האישיים של [date] שמודפסים: ריק כשהמשתמש כיבה את הדפסת האירועים.
List<CustomEvent> _eventsForDate(
  DateTime date,
  CalendarState state,
  bool includeEvents,
) {
  if (!includeEvents) return const [];
  return state.events.where((event) => event.occursOn(date)).toList()
    ..sort(compareCalendarEventsByTime);
}

/// יוצר PDF של לוח השנה עם האירועים.
///
/// [view] התצוגה להדפסה; בלי ערך - התצוגה של [state]. [includeEvents] קובע אם
/// האירועים האישיים מודפסים (חגים ופרשיות מודפסים תמיד).
///
/// [printedZmanim] הם זמני היום שהמשתמש בחר להדפיס (מזהי `kZmanimRegistry`).
/// בלי ערך נקראת הבחירה השמורה ([CalendarPrintZmanimStore]); בלי בחירה שמורה
/// משתמשים בברירת המחדל של התצוגה. סט ריק מדפיס בלי זמני יום. מעבר לתקרה של
/// התצוגה ([CalendarPrintView.maxZmanim], שהדיאלוג אוכף) מודפסים הראשונים.
Future<Uint8List> createCalendarPdf(
  CalendarState state,
  PdfPageFormat format, {
  int count = 1,
  Set<String>? printedZmanim,
  CalendarPrintView? view,
  bool includeEvents = true,
  PdfExportCancellationToken? cancellation,
}) {
  final printView =
      view ?? CalendarPrintView.fromCalendarView(state.calendarView);
  final zmanim = _withinLimit(
    printedZmanim ?? CalendarPrintZmanimStore.load(),
    printView.maxZmanim,
  );
  return PrintLayoutQueue.run(() async {
    final primaryBytes = await _loadFont(
      'fonts/NotoSerifHebrew-VariableFont_wdth,wght.ttf',
    );
    final fallbackBytes = await _loadFont('fonts/Tinos-Regular.ttf');
    final lease = cancellation?.acquire();
    try {
      return await _renderCalendarInWorker(
        includeEvents ? state : state.copyWith(events: const []),
        format,
        printView,
        count,
        zmanim,
        includeEvents,
        primaryBytes,
        fallbackBytes,
        lease?.address ?? 0,
      );
    } finally {
      lease?.dispose();
    }
  }, isCancelled: () => cancellation?.isCancelled ?? false);
}

Set<String>? _withinLimit(Set<String>? ids, int? limit) =>
    ids == null || limit == null || ids.length <= limit
    ? ids
    : kZmanimRegistry
          .map((def) => def.id)
          .where(ids.contains)
          .take(limit)
          .toSet();

Future<Uint8List> _renderCalendarInWorker(
  CalendarState state,
  PdfPageFormat format,
  CalendarPrintView printView,
  int count,
  Set<String>? zmanim,
  bool includeEvents,
  Uint8List primaryBytes,
  Uint8List fallbackBytes,
  int cancellationAddress,
) => Isolate.run(() {
  void checkActive() =>
      PdfExportCancellationToken.throwIfCancelledAt(cancellationAddress);
  checkActive();

  final needsTimes = switch (printView) {
    CalendarPrintView.year => false,
    CalendarPrintView.month => zmanim?.isNotEmpty ?? false,
    CalendarPrintView.week => zmanim?.isNotEmpty ?? true,
    CalendarPrintView.day => (zmanim ?? state.enabledZmanim).isNotEmpty,
  };
  if (needsTimes) NotificationService.initializeTimeZones();
  return withShaperFontPair(
    createPrimary: () => ShaperFont.register(primaryBytes),
    createFallback: () => ShaperFont.register(fallbackBytes),
    action: (primaryShaper, fallbackShaper) async {
      final pdf = pw.Document();
      final font = _CalendarText([
        PdfShapedFont(
          pdf.document,
          shaper: primaryShaper,
          fontBytes: primaryBytes,
        ),
        PdfShapedFont(
          pdf.document,
          shaper: fallbackShaper,
          fontBytes: fallbackBytes,
        ),
      ]);

      switch (printView) {
        case CalendarPrintView.month:
          _addMonthPages(
            pdf,
            state,
            font,
            format,
            count,
            zmanim,
            includeEvents,
            checkActive,
          );
        case CalendarPrintView.week:
          _addWeekPages(
            pdf,
            state,
            font,
            format,
            count,
            zmanim,
            includeEvents,
            checkActive,
          );
        case CalendarPrintView.day:
          _addDayPages(
            pdf,
            state,
            font,
            format,
            count,
            zmanim,
            includeEvents,
            checkActive,
          );
        case CalendarPrintView.year:
          _addYearPages(
            pdf,
            state,
            font,
            format,
            count,
            includeEvents,
            checkActive,
          );
      }

      final bytes = await pdf.save();
      checkActive();
      return bytes;
    },
  );
}, debugName: 'CalendarPrint');

Future<Uint8List> _loadFont(String path) async {
  final data = await rootBundle.load(path);
  return Uint8List.sublistView(data);
}

/// הזמנים שהמסך מציג ליום — שהמשתמש הפעיל ושרלוונטיים לו — בשמם העברי.
@visibleForTesting
List<(String, String)> calendarPrintedZmanim(CalendarState state) =>
    _orderedZmanim(
      date: state.selectedGregorianDate,
      inIsrael: state.inIsrael,
      ids: state.enabledZmanim,
      times: state.dailyTimes,
      twelveHourClock: state.twelveHourClock,
    );

/// זמני היום [ids] ב-[date] — אלה שהמשתמש בחר להדפיס — בשמם העברי, באותו סדר
/// של [calendarPrintedZmanim]. הזמנים מחושבים לעיר שבמצב, ורק למזהים שנבחרו.
@visibleForTesting
List<(String, String)> calendarPrintedZmanimFor(
  CalendarState state,
  DateTime date,
  Set<String> ids,
) {
  if (ids.isEmpty) return const [];
  return _orderedZmanim(
    date: date,
    inIsrael: state.inIsrael,
    ids: ids,
    times: calculateDailyTimes(date, state.selectedCity, only: ids),
    twelveHourClock: state.twelveHourClock,
  );
}

List<(String, String)> _orderedZmanim({
  required DateTime date,
  required bool inIsrael,
  required Set<String> ids,
  required Map<String, String> times,
  required bool twelveHourClock,
}) {
  final jewishCalendar = JewishCalendar.fromDateTime(date)..inIsrael = inIsrael;
  final zmanim = [
    for (final def in kZmanimRegistry)
      if (ids.contains(def.id) &&
          (def.isRelevant?.call(jewishCalendar) ?? true))
        if (times[def.id] case final time? when time.isNotEmpty)
          (
            name: def.fullName,
            time: time,
            afterDayTimes: def.displayAfterDayTimes,
          ),
  ];
  // אותו סדר כמו במסך ובטבלת הזמנים, לרבות שורות הלילה שאחרי היום הנבחר.
  mergeSort(
    zmanim,
    compare: (a, b) => compareZmanDisplayTimes(
      a.time,
      b.time,
      aAfterDayTimes: a.afterDayTimes,
      bAfterDayTimes: b.afterDayTimes,
    ),
  );
  return [
    for (final z in zmanim)
      (z.name, zmanTimeForDisplay(z.time, twelveHourClock: twelveHourClock)),
  ];
}

// ─── State helpers ─────────────────────────────────────────────────────────

// בניווט יומי ושבועי רק התאריך הנבחר מתקדם.
DateTime _gregorianMonthAnchor(CalendarState state) =>
    state.calendarView == CalendarView.month
    ? state.currentGregorianDate
    : state.selectedGregorianDate;

JewishDate _hebrewMonthAnchor(CalendarState state) =>
    state.calendarView == CalendarView.month
    ? state.currentJewishDate
    : state.selectedJewishDate;

CalendarState _getStateForMonthOffset(CalendarState state, int offset) {
  if (state.calendarType == CalendarType.gregorian) {
    final current = _gregorianMonthAnchor(state);
    final newDate = DateTime(current.year, current.month + offset, 1);
    return state.copyWith(
      currentGregorianDate: newDate,
      selectedGregorianDate: newDate,
      selectedJewishDate: JewishDate.fromDateTime(newDate),
      currentJewishDate: JewishDate.fromDateTime(newDate),
    );
  } else {
    final current = _hebrewMonthAnchor(state);
    final jewishDate = JewishDate()
      ..setJewishDate(current.getJewishYear(), current.getJewishMonth(), 1);
    for (int i = 0; i < offset; i++) {
      final daysInMonth = jewishDate.getDaysInJewishMonth();
      jewishDate.setJewishDate(
        jewishDate.getJewishYear(),
        jewishDate.getJewishMonth(),
        daysInMonth,
      );
      jewishDate.forward();
    }
    final gregorian = jewishDate.getGregorianCalendar();
    return state.copyWith(
      currentJewishDate: jewishDate,
      currentGregorianDate: gregorian,
      selectedGregorianDate: gregorian,
      selectedJewishDate: jewishDate,
    );
  }
}

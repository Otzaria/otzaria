import 'dart:isolate';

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

enum CalendarPrintLayout { month, week, day, year }

CalendarPrintLayout resolveCalendarPrintLayout(CalendarView view) {
  return switch (view) {
    CalendarView.month => CalendarPrintLayout.month,
    CalendarView.week => CalendarPrintLayout.week,
    CalendarView.day => CalendarPrintLayout.day,
  };
}

CalendarPrintLayout _layoutOf(CalendarPrintView view) => switch (view) {
  CalendarPrintView.day => CalendarPrintLayout.day,
  CalendarPrintView.week => CalendarPrintLayout.week,
  CalendarPrintView.month => CalendarPrintLayout.month,
  CalendarPrintView.year => CalendarPrintLayout.year,
};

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
/// משתמשים בברירת המחדל של התצוגה. סט ריק מדפיס בלי זמני יום.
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
  final zmanim = printedZmanim ?? CalendarPrintZmanimStore.load();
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

      switch (_layoutOf(printView)) {
        case CalendarPrintLayout.month:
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
        case CalendarPrintLayout.week:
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
        case CalendarPrintLayout.day:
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
        case CalendarPrintLayout.year:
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

/// טקסט מעוצב (OpenType) — ניקוד, גרשיים וספרות יוצאים במקומם ובטקסט וקטורי.
class _CalendarText {
  _CalendarText(this.fonts);

  final List<PdfShapedFont> fonts;

  /// גובה שורה בגודל [fontSize], לחישוב מה נכנס בתא.
  double lineHeight(double fontSize) => ShapedTextLayout(
    fonts: [for (final font in fonts) font.shaper],
    fontSize: fontSize,
  ).lineHeight;

  /// [singleLine] חותך לשורה אחת, כמו `maxLines: 1` בתאים הצרים; [maxLines]
  /// חותך למספר שורות אחר.
  pw.Widget call(
    String text,
    double fontSize, {
    PdfColor color = PdfColors.black,
    ShapedTextAlign align = ShapedTextAlign.start,
    bool singleLine = false,
    int? maxLines,
  }) {
    // מנוע ה-bidi של ההדפסה מכיר embedding אך לא isolate.
    text = text.replaceAll('\u2066', '\u202a').replaceAll('\u2069', '\u202c');
    final widget = ShapedText(
      text,
      fonts: fonts,
      fontSize: fontSize,
      color: color,
      align: align,
    );
    final lines = singleLine ? 1 : maxLines;
    if (lines == null) return widget;
    return pw.ConstrainedBox(
      constraints: pw.BoxConstraints(maxHeight: lineHeight(fontSize) * lines),
      child: widget,
    );
  }
}

const double _pageMargin = 20;

// ─── Page chrome ───────────────────────────────────────────────────────────

/// כותרת הדף: שם התקופה, שורת משנה עדינה וקו שחור דק.
pw.Widget _pageHeader(
  _CalendarText font,
  String title,
  String? subtitle, {
  double titleSize = 24,
}) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
  children: [
    font(title, titleSize, align: ShapedTextAlign.center),
    if (subtitle != null && subtitle.isNotEmpty)
      pw.Padding(
        padding: const pw.EdgeInsets.only(top: 2),
        child: font(
          subtitle,
          10,
          color: CalendarPrintPalette.muted,
          align: ShapedTextAlign.center,
        ),
      ),
    pw.SizedBox(height: 5),
    pw.Container(height: 1, color: CalendarPrintPalette.ink),
    pw.SizedBox(height: 5),
  ],
);

pw.Widget _pageFooter(_CalendarText font) => pw.Padding(
  padding: const pw.EdgeInsets.only(top: 3),
  child: font(
    'אוצריא • לוח שנה',
    7,
    color: CalendarPrintPalette.muted,
    align: ShapedTextAlign.center,
  ),
);

/// עמוד RTL: [header] מעל [body] (שנמתח לכל הגובה הפנוי) ופס תחתון.
pw.Page _rtlPage(
  PdfPageFormat format,
  _CalendarText font, {
  required ({pw.Widget header, pw.Widget body}) Function() build,
  required void Function() checkActive,
}) => pw.Page(
  pageFormat: format,
  margin: const pw.EdgeInsets.all(_pageMargin),
  textDirection: pw.TextDirection.rtl,
  build: (context) {
    checkActive();
    final page = build();
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        page.header,
        pw.Expanded(child: page.body),
        _pageFooter(font),
      ],
    );
  },
);

/// שורת אירוע אישי: פס בצבע האירוע מימין, ושעת האירוע לפני הכותרת.
pw.Widget _eventLine(
  _CalendarText font,
  CustomEvent event,
  double size, {
  bool singleLine = true,
  bool withTime = false,
}) {
  final time = withTime && event.eventTime != null
      ? '${event.eventTime!.hour.toString().padLeft(2, '0')}:'
            '${event.eventTime!.minute.toString().padLeft(2, '0')} '
      : '';
  final text = font(
    '$time${event.title}',
    size,
    singleLine: singleLine,
    maxLines: singleLine ? null : 2,
  );
  return pw.Padding(
    padding: const pw.EdgeInsets.only(top: 1),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Container(
          width: 1.6,
          height: font.lineHeight(size),
          color: CalendarPrintPalette.eventColor(event.displayColorIndex),
        ),
        pw.SizedBox(width: 4),
        pw.Expanded(child: text),
      ],
    ),
  );
}

/// שורת חג, ראש חודש או פרשה, בצבע הסוג שלהם.
pw.Widget _markLine(_CalendarText font, PrintMark mark, double size) => font(
  mark.text,
  size,
  color: CalendarPrintPalette.markColor(mark.kind),
  singleLine: true,
);

/// קופסת יום: מסגרת דקה אחידה, גוון לשבת ולחג, ופס צבע עליון לחג או תענית.
/// [expand] - הקופסה בתוך תא שגובהו נקבע מבחוץ ולא לפי התוכן.
pw.Widget _dayBox({
  required PrintMarkKind? kind,
  required bool isShabbat,
  required double padding,
  required List<pw.Widget> children,
  bool expand = true,
  pw.EdgeInsets? margin,
}) {
  final accent = kind == null ? null : CalendarPrintPalette.markColor(kind);
  final fill = kind == PrintMarkKind.yomTov
      ? CalendarPrintPalette.yomTovTint
      : isShabbat
      ? CalendarPrintPalette.shabbatTint
      : null;
  // הגוון נצבע מעט פנימה מהמסגרת: כך מסגרת התא נשארת מלבן יחיד בגודל התא.
  final content = pw.Container(
    margin: const pw.EdgeInsets.all(0.3),
    padding: pw.EdgeInsets.all(padding),
    color: fill,
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: children,
    ),
  );
  return pw.Container(
    margin: margin,
    decoration: pw.BoxDecoration(
      border: pw.Border.all(
        color: CalendarPrintPalette.grid,
        width: AppTokens.borderHairline,
      ),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (accent != null) pw.Container(height: _accentHeight, color: accent),
        if (expand) pw.Expanded(child: content) else content,
      ],
    ),
  );
}

const double _accentHeight = 1.6;

// ─── Month ─────────────────────────────────────────────────────────────────

void _addMonthPages(
  pw.Document pdf,
  CalendarState state,
  _CalendarText font,
  PdfPageFormat format,
  int count,
  Set<String>? zmanim,
  bool includeEvents,
  void Function() checkActive,
) {
  for (int i = 0; i < count; i++) {
    final monthState = _getStateForMonthOffset(state, i);
    pdf.addPage(
      _rtlPage(
        format,
        font,
        checkActive: checkActive,
        build: () => (
          header: _pageHeader(
            font,
            _getMonthYearText(monthState),
            _monthSubtitle(monthState),
          ),
          body: _buildCalendarGrid(monthState, font, zmanim, includeEvents),
        ),
      ),
    );
  }
}

// ─── Week ──────────────────────────────────────────────────────────────────

void _addWeekPages(
  pw.Document pdf,
  CalendarState state,
  _CalendarText font,
  PdfPageFormat format,
  int count,
  Set<String>? zmanim,
  bool includeEvents,
  void Function() checkActive,
) {
  for (int i = 0; i < count; i++) {
    final weekState = _getStateForWeekOffset(state, i);
    pdf.addPage(
      _rtlPage(
        format,
        font,
        checkActive: checkActive,
        build: () => (
          header: _pageHeader(
            font,
            _getWeekRangeText(weekState),
            null,
            titleSize: 17,
          ),
          body: _buildWeekGrid(weekState, font, zmanim, includeEvents),
        ),
      ),
    );
  }
}

// ─── Day ───────────────────────────────────────────────────────────────────

void _addDayPages(
  pw.Document pdf,
  CalendarState state,
  _CalendarText font,
  PdfPageFormat format,
  int count,
  Set<String>? zmanim,
  bool includeEvents,
  void Function() checkActive,
) {
  for (int i = 0; i < count; i++) {
    checkActive();
    final date = addCalendarDays(state.selectedGregorianDate, i);
    final jewishDate = JewishDate.fromDateTime(date);
    final events = _eventsForDate(date, state, includeEvents);
    final marks = printMarksForDate(date, inIsrael: state.inIsrael);
    final kind = strongestMarkKind(marks);
    final isShabbat = date.weekday == DateTime.saturday;
    final dayTimes = zmanim == null && i == 0
        ? calendarPrintedZmanim(state)
        : calendarPrintedZmanimFor(state, date, zmanim ?? state.enabledZmanim);

    // MultiPage: רשימת זמנים ארוכה ממשיכה לעמוד הבא; ב-Page היא חרגה והעמוד יצא ריק.
    pdf.addPage(
      pw.MultiPage(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(_pageMargin),
        textDirection: pw.TextDirection.rtl,
        footer: (context) {
          checkActive();
          return _pageFooter(font);
        },
        build: (context) => [
          _pageHeader(
            font,
            kHebrewDays[date.weekday % 7],
            _getDayText(date, jewishDate),
            titleSize: 28,
          ),
          if (marks.isNotEmpty)
            _dayBox(
              kind: kind,
              isShabbat: isShabbat,
              padding: 6,
              expand: false,
              margin: const pw.EdgeInsets.only(bottom: 12),
              children: [
                for (final mark in marks)
                  font(
                    mark.text,
                    13,
                    color: CalendarPrintPalette.markColor(mark.kind),
                    align: ShapedTextAlign.center,
                  ),
              ],
            ),
          if (dayTimes.isNotEmpty) ...[
            _sectionTitle(font, 'זמני היום', 'עיר: ${state.selectedCity}'),
            pw.Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (name, time) in dayTimes)
                  pw.Container(
                    width: 150,
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(
                        color: CalendarPrintPalette.grid,
                        width: AppTokens.borderHairline,
                      ),
                    ),
                    child: pw.Column(
                      children: [
                        font(
                          name,
                          8.5,
                          color: CalendarPrintPalette.muted,
                          align: ShapedTextAlign.center,
                        ),
                        pw.SizedBox(height: 2),
                        font(
                          time,
                          12,
                          color: CalendarPrintPalette.zman,
                          align: ShapedTextAlign.center,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            pw.SizedBox(height: 18),
          ],
          if (includeEvents) ...[
            _sectionTitle(font, 'אירועים', null),
            if (events.isEmpty)
              font(
                'אין אירועים ליום זה',
                11,
                color: CalendarPrintPalette.muted,
              )
            else
              ...events.map(
                (event) => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 5),
                  child: _eventLine(
                    font,
                    event,
                    12,
                    singleLine: false,
                    withTime: true,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// כותרת קטע בדף יום: טקסט מימין, הערה אפורה משמאל וקו דק מתחת.
pw.Widget _sectionTitle(_CalendarText font, String title, String? note) =>
    pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.only(bottom: 3),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(
            color: CalendarPrintPalette.grid,
            width: AppTokens.borderHairline,
          ),
        ),
      ),
      child: pw.Row(
        children: [
          pw.Expanded(child: font(title, 13)),
          if (note != null)
            pw.Expanded(
              child: font(
                note,
                9,
                color: CalendarPrintPalette.muted,
                align: ShapedTextAlign.end,
              ),
            ),
        ],
      ),
    );

// ─── Year ──────────────────────────────────────────────────────────────────

void _addYearPages(
  pw.Document pdf,
  CalendarState state,
  _CalendarText font,
  PdfPageFormat format,
  int count,
  bool includeEvents,
  void Function() checkActive,
) {
  final gregorian = state.calendarType == CalendarType.gregorian;
  final startYear = gregorian
      ? _gregorianMonthAnchor(state).year
      : _hebrewMonthAnchor(state).getJewishYear();
  for (int i = 0; i < count; i++) {
    final List<_YearMonth> months;
    final String title;
    final String subtitle;
    final year = startYear + i;
    if (gregorian) {
      months = [
        for (int m = 1; m <= 12; m++) _YearMonth.gregorian(year, m),
      ];
      title = '$year';
      subtitle = _hebrewYearSpan(months);
    } else {
      final leap = (JewishDate()..setJewishDate(year, 1, 1)).isJewishLeapYear();
      months = [
        for (final m in [7, 8, 9, 10, 11, 12, if (leap) 13, 1, 2, 3, 4, 5, 6])
          _YearMonth.hebrew(JewishDate()..setJewishDate(year, m, 1)),
      ];
      title = formatHebrewYear(year);
      subtitle = _gregorianYearSpan(months);
    }

    final sizes = _YearSizes.forPage(format, font, monthCount: months.length);
    pdf.addPage(
      _rtlPage(
        format,
        font,
        checkActive: checkActive,
        build: () => (
          header: _pageHeader(font, title, subtitle, titleSize: sizes.title),
          body: _buildYearGrid(months, state, font, includeEvents, sizes),
        ),
      ),
    );
  }
}

/// מידות דף השנה, לפי גודל הדף וכמות החודשים. הגופן של מספר היום מחושב כך
/// שתא היום (שגובהו נקבע מהדף) יכיל שורה שלמה, כדי שלא ייחתך בדפים קטנים.
class _YearSizes {
  const _YearSizes({
    required this.columns,
    required this.title,
    required this.day,
  });

  /// גובה גופן מקסימלי למספר יום.
  static const double _maxDay = 7;

  /// מרווח אנכי בין שורות חודשים ב[_buildYearGrid].
  static const double _rowGap = 8;
  static const double _monthName = 10;
  static const double _weekdayHeader = 6;

  final int columns;
  final double title;
  final double day;

  factory _YearSizes.forPage(
    PdfPageFormat format,
    _CalendarText font, {
    required int monthCount,
  }) {
    final usableHeight = format.height - 2 * _pageMargin;
    final landscape = format.width > format.height;
    // בעמוד לרוחב יש מקום לארבע עמודות, וכך 12 או 13 החודשים נכנסים בשלוש
    // או ארבע שורות במקום בארבע או חמש.
    final columns = landscape ? 4 : 3;
    final rows = (monthCount / columns).ceil();
    final title = usableHeight < 450 ? 20.0 : 28.0;
    final header = font.lineHeight(title) + 2 + font.lineHeight(10) + 12;
    final footer = 3 + font.lineHeight(7);
    final legend = 2 + font.lineHeight(7.5);
    final block = (usableHeight - header - footer - legend) / rows - _rowGap;
    final chrome =
        font.lineHeight(_monthName) + 4.6 + font.lineHeight(_weekdayHeader);
    // כל חודש מכיל עד שש שורות שבועות, ולכל תא שוליים של 0.5 מכל צד.
    final cell = (block - chrome) / 6 - 1;
    final day = (cell / font.lineHeight(1)).clamp(3.0, _maxDay).toDouble();
    return _YearSizes(columns: columns, title: title, day: day);
  }
}

pw.Widget _buildYearGrid(
  List<_YearMonth> months,
  CalendarState state,
  _CalendarText font,
  bool includeEvents,
  _YearSizes sizes,
) {
  final columns = sizes.columns;
  final rows = (months.length / columns).ceil();
  final blocks = [
    for (final month in months)
      _buildYearMonth(month, state, font, includeEvents, sizes),
  ];
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      for (int r = 0; r < rows; r++)
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 8),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                for (int c = 0; c < columns; c++) ...[
                  if (c > 0) pw.SizedBox(width: 10),
                  pw.Expanded(
                    child: r * columns + c < blocks.length
                        ? blocks[r * columns + c]
                        : pw.Container(),
                  ),
                ],
              ],
            ),
          ),
        ),
      _yearLegend(font, includeEvents),
    ],
  );
}

/// חודש אחד בדף השנה: חודש עברי ([hebrewMonth]) או לועזי.
class _YearMonth {
  _YearMonth.gregorian(int year, int month)
    : first = DateTime(year, month, 1),
      days = DateTime(year, month + 1, 0).day,
      hebrew = false,
      name = getGregorianMonthName(month);

  _YearMonth.hebrew(JewishDate start)
    : first = start.getGregorianCalendar(),
      days = start.getDaysInJewishMonth(),
      hebrew = true,
      name = getHebrewMonthNameFor(start);

  final DateTime first;
  final int days;
  final bool hebrew;
  final String name;
}

pw.Widget _buildYearMonth(
  _YearMonth month,
  CalendarState state,
  _CalendarText font,
  bool includeEvents,
  _YearSizes sizes,
) {
  final startOffset = month.first.weekday % 7;
  final cells = <pw.Widget>[
    for (int i = 0; i < startOffset; i++) pw.Container(),
    for (int day = 1; day <= month.days; day++)
      _yearDayCell(
        addCalendarDays(month.first, day - 1),
        month.hebrew ? formatHebrewDay(day) : '$day',
        state,
        font,
        includeEvents,
        sizes.day,
      ),
  ];
  while (cells.length % 7 != 0) {
    cells.add(pw.Container());
  }
  final rowCount = cells.length ~/ 7;
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      font(month.name, _YearSizes._monthName, align: ShapedTextAlign.center),
      pw.Container(
        margin: const pw.EdgeInsets.symmetric(vertical: 2),
        height: 0.6,
        color: CalendarPrintPalette.ink,
      ),
      pw.Row(
        children: [
          for (final day in const ['א', 'ב', 'ג', 'ד', 'ה', 'ו', 'ש'])
            pw.Expanded(
              child: font(
                day,
                _YearSizes._weekdayHeader,
                color: CalendarPrintPalette.muted,
                align: ShapedTextAlign.center,
              ),
            ),
        ],
      ),
      for (int r = 0; r < rowCount; r++)
        pw.Expanded(
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              for (int c = 0; c < 7; c++) pw.Expanded(child: cells[r * 7 + c]),
            ],
          ),
        ),
    ],
  );
}

/// יום בודד בדף השנה: מספר קטן, צבוע לפי סוג היום, ופס תחתון כשיש אירוע.
pw.Widget _yearDayCell(
  DateTime date,
  String label,
  CalendarState state,
  _CalendarText font,
  bool includeEvents,
  double size,
) {
  final marks = printMarksForDate(date, inIsrael: state.inIsrael);
  final kind = strongestMarkKind(marks);
  final isShabbat = date.weekday == DateTime.saturday;
  final events = _eventsForDate(date, state, includeEvents);
  return pw.Container(
    alignment: pw.Alignment.center,
    margin: const pw.EdgeInsets.all(0.5),
    decoration: pw.BoxDecoration(
      color: kind == PrintMarkKind.yomTov
          ? CalendarPrintPalette.yomTovTint
          : isShabbat
          ? CalendarPrintPalette.shabbatTint
          : null,
      border: events.isEmpty
          ? null
          : pw.Border(
              bottom: pw.BorderSide(
                color: CalendarPrintPalette.eventColor(
                  events.first.displayColorIndex,
                ),
                width: 1.2,
              ),
            ),
    ),
    child: font(
      label,
      size,
      color: kind == null
          ? CalendarPrintPalette.ink
          : CalendarPrintPalette.markColor(kind),
      align: ShapedTextAlign.center,
    ),
  );
}

pw.Widget _yearLegend(_CalendarText font, bool includeEvents) {
  pw.Widget item(String text, PdfColor color) => pw.Expanded(
    child: pw.Row(
      children: [
        pw.Container(width: 6, height: 6, color: color),
        pw.SizedBox(width: 4),
        pw.Expanded(
          child: font(text, 7.5, color: CalendarPrintPalette.muted),
        ),
      ],
    ),
  );
  return pw.Padding(
    padding: const pw.EdgeInsets.only(top: 2),
    child: pw.Row(
      children: [
        item('חג', CalendarPrintPalette.yomTov),
        item('תענית', CalendarPrintPalette.fast),
        item('חול המועד ומועדים', CalendarPrintPalette.holiday),
        item('ראש חודש', CalendarPrintPalette.roshChodesh),
        item('שבת', CalendarPrintPalette.shabbatTint),
        if (includeEvents) item('יום עם אירוע', CalendarPrintPalette.zman),
      ],
    ),
  );
}

String _gregorianYearSpan(List<_YearMonth> months) {
  final first = months.first.first.year;
  final last = months.last.first.year;
  return first == last ? '$first' : '$first–$last';
}

String _hebrewYearSpan(List<_YearMonth> months) {
  final first = JewishDate.fromDateTime(months.first.first).getJewishYear();
  final last = JewishDate.fromDateTime(
    addCalendarDays(months.last.first, months.last.days - 1),
  ).getJewishYear();
  return first == last
      ? formatHebrewYear(first)
      : '${formatHebrewYear(first)}–${formatHebrewYear(last)}';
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

String _getDayText(DateTime date, JewishDate jewishDate) {
  return '${formatHebrewDay(jewishDate.getJewishDayOfMonth())} '
      '${getHebrewMonthNameFor(jewishDate)} '
      '${formatHebrewYear(jewishDate.getJewishYear())}'
      ' • ${date.day}/${date.month}/${date.year}';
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

CalendarState _getStateForWeekOffset(CalendarState state, int offset) {
  final weekStart = addCalendarDays(
    state.selectedGregorianDate,
    -(state.selectedGregorianDate.weekday % 7),
  );
  final newDate = addCalendarDays(weekStart, offset * 7);
  final newJewishDate = JewishDate.fromDateTime(newDate);
  return state.copyWith(
    selectedGregorianDate: newDate,
    selectedJewishDate: newJewishDate,
    currentGregorianDate: newDate,
    currentJewishDate: newJewishDate,
  );
}

// ─── Text helpers ──────────────────────────────────────────────────────────

String _getMonthYearText(CalendarState state) {
  if (state.calendarType == CalendarType.gregorian) {
    return '${getGregorianMonthName(state.currentGregorianDate.month)} ${state.currentGregorianDate.year}';
  }
  final monthName = getHebrewMonthNameFor(state.currentJewishDate);
  final yearStr = formatHebrewYear(state.currentJewishDate.getJewishYear());
  return '$monthName $yearStr';
}

/// שורת המשנה של דף חודש: התקופה בלוח השני (לועזי מתחת לחודש עברי ולהפך).
String _monthSubtitle(CalendarState state) {
  if (state.calendarType == CalendarType.gregorian) {
    final current = state.currentGregorianDate;
    final first = JewishDate.fromDateTime(
      DateTime(current.year, current.month, 1),
    );
    final last = JewishDate.fromDateTime(
      DateTime(current.year, current.month + 1, 0),
    );
    final a =
        '${getHebrewMonthNameFor(first)} ${formatHebrewYear(first.getJewishYear())}';
    final b =
        '${getHebrewMonthNameFor(last)} ${formatHebrewYear(last.getJewishYear())}';
    return a == b ? a : '$a – $b';
  }
  final jd = state.currentJewishDate;
  final first =
      (JewishDate()..setJewishDate(jd.getJewishYear(), jd.getJewishMonth(), 1))
          .getGregorianCalendar();
  final last = addCalendarDays(first, jd.getDaysInJewishMonth() - 1);
  final a = '${getGregorianMonthName(first.month)} ${first.year}';
  final b = '${getGregorianMonthName(last.month)} ${last.year}';
  return a == b ? a : '$a – $b';
}

String _getWeekRangeText(CalendarState state) {
  final startDate = addCalendarDays(
    state.selectedGregorianDate,
    -(state.selectedGregorianDate.weekday % 7),
  );
  final endDate = addCalendarDays(startDate, 6);
  final startJewish = JewishDate.fromDateTime(startDate);
  final endJewish = JewishDate.fromDateTime(endDate);

  final sameHebrewMonth =
      startJewish.getJewishMonth() == endJewish.getJewishMonth() &&
      startJewish.getJewishYear() == endJewish.getJewishYear();

  final hebrewRange = sameHebrewMonth
      ? '${formatHebrewDay(startJewish.getJewishDayOfMonth())}-${formatHebrewDay(endJewish.getJewishDayOfMonth())} '
            '${getHebrewMonthNameFor(startJewish)} '
            '${formatHebrewYear(startJewish.getJewishYear())}'
      : '${formatHebrewDay(startJewish.getJewishDayOfMonth())} ${getHebrewMonthNameFor(startJewish)} '
            '${formatHebrewYear(startJewish.getJewishYear())}'
            ' - '
            '${formatHebrewDay(endJewish.getJewishDayOfMonth())} ${getHebrewMonthNameFor(endJewish)} '
            '${formatHebrewYear(endJewish.getJewishYear())}';

  final gregorianRange =
      '${startDate.day}/${startDate.month}/${startDate.year} - ${endDate.day}/${endDate.month}/${endDate.year}';

  return '$hebrewRange • $gregorianRange';
}

// ─── Grid builders ─────────────────────────────────────────────────────────

pw.Widget _buildCalendarGrid(
  CalendarState state,
  _CalendarText font,
  Set<String>? zmanim,
  bool includeEvents,
) {
  final days = kHebrewDays;

  if (state.calendarType == CalendarType.gregorian) {
    return _buildGregorianCalendarGrid(
      state,
      font,
      days,
      zmanim,
      includeEvents,
    );
  } else {
    return _buildHebrewCalendarGrid(state, font, days, zmanim, includeEvents);
  }
}

pw.Widget _buildGregorianCalendarGrid(
  CalendarState state,
  _CalendarText font,
  List<String> days,
  Set<String>? zmanim,
  bool includeEvents,
) {
  final current = state.currentGregorianDate;
  final firstDay = DateTime(current.year, current.month, 1);
  final daysInMonth = DateTime(current.year, current.month + 1, 0).day;
  final startingWeekday = firstDay.weekday % 7;

  List<pw.Widget> cells = [];
  for (int i = 0; i < startingWeekday; i++) {
    cells.add(pw.Container());
  }
  for (int day = 1; day <= daysInMonth; day++) {
    final date = DateTime(current.year, current.month, day);
    final jd = JewishDate.fromDateTime(date);
    cells.add(
      _buildDayCellPdf(
        date: date,
        hebrewLabel: formatHebrewDay(jd.getJewishDayOfMonth()),
        gregorianLabel: '$day',
        hebrewIsPrimary: false,
        events: _eventsForDate(date, state, includeEvents),
        font: font,
        marks: printMarksForDate(date, inIsrael: state.inIsrael),
        zmanim: _cellZmanim(state, date, zmanim),
      ),
    );
  }

  return _buildGridFromCells(cells, days, font);
}

pw.Widget _buildHebrewCalendarGrid(
  CalendarState state,
  _CalendarText font,
  List<String> days,
  Set<String>? zmanim,
  bool includeEvents,
) {
  final currentJd = state.currentJewishDate;
  final daysInMonth = currentJd.getDaysInJewishMonth();
  final firstDay = JewishDate()
    ..setJewishDate(currentJd.getJewishYear(), currentJd.getJewishMonth(), 1);
  final startingWeekday = firstDay.getGregorianCalendar().weekday % 7;

  List<pw.Widget> cells = [];
  for (int i = 0; i < startingWeekday; i++) {
    cells.add(pw.Container());
  }
  for (int day = 1; day <= daysInMonth; day++) {
    final jd = JewishDate()
      ..setJewishDate(
        currentJd.getJewishYear(),
        currentJd.getJewishMonth(),
        day,
      );
    final date = jd.getGregorianCalendar();
    cells.add(
      _buildDayCellPdf(
        date: date,
        hebrewLabel: formatHebrewDay(day),
        gregorianLabel: '${date.day}',
        hebrewIsPrimary: true,
        events: _eventsForDate(date, state, includeEvents),
        font: font,
        marks: printMarksForDate(date, inIsrael: state.inIsrael),
        zmanim: _cellZmanim(state, date, zmanim),
      ),
    );
  }

  return _buildGridFromCells(cells, days, font);
}

/// הזמנים שנבחרו ליום, לתא בחודש; ריק כשלא נבחר דבר.
List<(String, String)> _cellZmanim(
  CalendarState state,
  DateTime date,
  Set<String>? ids,
) => ids == null ? const [] : calendarPrintedZmanimFor(state, date, ids);

pw.Widget _buildGridFromCells(
  List<pw.Widget> cells,
  List<String> days,
  _CalendarText font,
) {
  final totalCells = ((cells.length / 7).ceil()) * 7;
  while (cells.length < totalCells) {
    cells.add(pw.Container());
  }

  return pw.Column(
    children: [
      pw.Row(
        children: days
            .map(
              (day) => pw.Expanded(
                child: pw.Container(
                  padding: const pw.EdgeInsets.symmetric(vertical: 4),
                  alignment: pw.Alignment.center,
                  child: font(
                    day,
                    10,
                    color: CalendarPrintPalette.muted,
                    align: ShapedTextAlign.center,
                  ),
                ),
              ),
            )
            .toList(),
      ),
      pw.Container(height: 1, color: CalendarPrintPalette.ink),
      pw.SizedBox(height: 3),
      // שורות בגובה קבוע גלשו מהעמוד לרוחב, ו-Column של pdf מוחק ילד שגלש.
      for (int i = 0; i < cells.length; i += 7)
        pw.Expanded(
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: cells
                .sublist(i, i + 7)
                .map((cell) => pw.Expanded(child: cell))
                .toList(),
          ),
        ),
    ],
  );
}

/// התאריך העברי תמיד בימין התא והלועזי בשמאלו (העמוד RTL); ההגדרה קובעת
/// רק איזה מהם גדול ([hebrewIsPrimary]).
pw.Widget _buildDayCellPdf({
  required DateTime date,
  required String hebrewLabel,
  required String gregorianLabel,
  required bool hebrewIsPrimary,
  required List<CustomEvent> events,
  required _CalendarText font,
  List<PrintMark> marks = const [],
  List<(String, String)> zmanim = const [],
}) {
  const padding = 4.0;
  const shownEvents = 2;
  final kind = strongestMarkKind(marks);
  final isShabbat = date.weekday == DateTime.saturday;
  pw.Widget label(String text, bool primary, ShapedTextAlign align) => primary
      ? font(text, 11, align: align)
      : font(
          text,
          8,
          color: CalendarPrintPalette.muted,
          align: align,
        );
  pw.Widget header() => pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Expanded(
        child: label(hebrewLabel, hebrewIsPrimary, ShapedTextAlign.start),
      ),
      pw.Expanded(
        child: label(gregorianLabel, !hebrewIsPrimary, ShapedTextAlign.end),
      ),
    ],
  );
  final hidden = events.length - shownEvents;
  List<pw.Widget> fixedLines() => [
    for (final mark in marks) _markLine(font, mark, 7),
    for (final event in events.take(shownEvents)) _eventLine(font, event, 7),
    if (hidden > 0) font('+$hidden', 6.5, color: CalendarPrintPalette.muted),
  ];
  pw.Widget frame(List<pw.Widget> children) => _dayBox(
    kind: kind,
    isShabbat: isShabbat,
    padding: padding,
    children: children,
  );

  if (zmanim.isEmpty) return frame([header(), ...fixedLines()]);

  // הזמנים באים אחרי החגים והאירועים, ורק כמה שנכנס בתא: בעמוד לרוחב התאים
  // נמוכים, ושעה שנחתכת באמצע שורה גרועה משעה שלא הודפסה.
  return pw.LayoutBuilder(
    builder: (context, constraints) {
      final height = constraints?.maxHeight ?? double.infinity;
      var left =
          height -
          2 * padding -
          (kind == null ? 0 : _accentHeight) -
          font.lineHeight(11) -
          font.lineHeight(7) *
              (marks.length + events.take(shownEvents).length) -
          (hidden > 0 ? font.lineHeight(6.5) : 0);
      final zmanHeight = font.lineHeight(6.5) * 2 + font.lineHeight(7.5);
      final lines = <pw.Widget>[];
      for (final (name, time) in zmanim) {
        if (left < zmanHeight) break;
        left -= zmanHeight;
        lines.add(_zmanCellLines(font, name, time, maxNameLines: 2));
      }
      return frame([header(), ...fixedLines(), ...lines]);
    },
  );
}

/// זמן יום בתא: השם בשורה או שתיים, והשעה מתחתיו.
pw.Widget _zmanCellLines(
  _CalendarText font,
  String name,
  String time, {
  int? maxNameLines,
}) => pw.Padding(
  padding: const pw.EdgeInsets.only(top: 1),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      font(
        name,
        6.5,
        color: CalendarPrintPalette.muted,
        maxLines: maxNameLines,
      ),
      font(time, 7.5, color: CalendarPrintPalette.zman),
    ],
  ),
);

pw.Widget _buildWeekGrid(
  CalendarState state,
  _CalendarText font,
  Set<String>? zmanim,
  bool includeEvents,
) {
  final startDate = addCalendarDays(
    state.selectedGregorianDate,
    -(state.selectedGregorianDate.weekday % 7),
  );
  final days = List.generate(7, (i) => addCalendarDays(startDate, i));

  return pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: days.map((date) {
      final jd = JewishDate.fromDateTime(date);
      final dailyTimes = zmanim == null
          ? calculateDailyTimes(
              date,
              state.selectedCity,
              only: const {'sunrise', 'sunset'},
            )
          : const <String, String>{};
      final chosen = zmanim == null
          ? const <(String, String)>[]
          : calendarPrintedZmanimFor(state, date, zmanim);
      String display(String time) =>
          zmanTimeForDisplay(time, twelveHourClock: state.twelveHourClock);
      final events = _eventsForDate(date, state, includeEvents);
      final marks = printMarksForDate(date, inIsrael: state.inIsrael);
      final kind = strongestMarkKind(marks);
      final isShabbat = date.weekday == DateTime.saturday;
      return pw.Expanded(
        child: _dayBox(
          kind: kind,
          isShabbat: isShabbat,
          padding: 4,
          children: [
            font(
              kHebrewDays[date.weekday % 7],
              9,
              color: CalendarPrintPalette.muted,
            ),
            font(formatHebrewDay(jd.getJewishDayOfMonth()), 15),
            font(
              '${date.day}/${date.month}',
              8,
              color: CalendarPrintPalette.muted,
            ),
            pw.Container(
              margin: const pw.EdgeInsets.symmetric(vertical: 4),
              height: AppTokens.borderHairline,
              color: CalendarPrintPalette.grid,
            ),
            for (final mark in marks) _markLine(font, mark, 7.5),
            if (marks.isNotEmpty) pw.SizedBox(height: 3),
            if (dailyTimes['sunrise'] case final sunrise?)
              font(
                'זריחה ${display(sunrise)}',
                7,
                color: CalendarPrintPalette.zman,
              ),
            if (dailyTimes['sunset'] case final sunset?)
              font(
                'שקיעה ${display(sunset)}',
                7,
                color: CalendarPrintPalette.zman,
              ),
            if (dailyTimes['sunrise'] != null || dailyTimes['sunset'] != null)
              pw.SizedBox(height: 4),
            for (final (name, time) in chosen) _zmanCellLines(font, name, time),
            if (chosen.isNotEmpty) pw.SizedBox(height: 4),
            for (final event in events.take(4))
              _eventLine(font, event, 7.5, singleLine: false),
          ],
        ),
      );
    }).toList(),
  );
}

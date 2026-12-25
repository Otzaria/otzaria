part of 'calendar_print_helpers.dart';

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

// הזמנים בטבלה מתחת לימים (השם פעם אחת), והשורה גבוהה כמו הערך הארוך שבה: גם
// קידוש לבנה ("ליל שני ט״ו לחודש 20:02") מודפס במלואו בכל יום. בעמוד קטן כל
// הגדלים קטנים יחד. אירועים שאין להם מקום מסוכמים ב-"+N", כמו בתא החודש.

/// הזמנים של יום אחד (שם, שעה), בסדר של אותו יום.
typedef DayZmanim = List<(String, String)>;

/// כל שם זמן פעם אחת. שם של חלק מהימים (הדלקת נרות) נכנס אחרי השם שקדם לו
/// באותו יום, כך שסדר השעות של כל יום נשמר.
@visibleForTesting
List<String> zmanRows(List<DayZmanim> days) {
  final rows = <String>[];
  for (final day in days) {
    var insertAt = 0;
    for (final (name, _) in day) {
      final existing = rows.indexOf(name);
      if (existing >= 0) {
        insertAt = existing + 1;
        continue;
      }
      rows.insert(insertAt++, name);
    }
  }
  return rows;
}

/// עמוד השבוע בקנה מידה [scale]: גדלי הגופן, וגובה הטבלה והימים.
class _WeekLayout {
  _WeekLayout({
    required this.font,
    required this.scale,
    required this.width,
    required this.rows,
    required this.zmanim,
    required this.marks,
    required this.events,
  });

  /// עד כאן מקטינים כדי שכל האירועים ייכנסו במלואם; מעבר לזה "…" ו-"+N".
  static const double _fullEventsScale = 0.7;

  /// עד כאן מקטינים כדי שמילה רחבה מהעמודה לא תישבר.
  static const double _wholeWordScale = 0.75;

  /// התקרה של הזמנים ([maxPrintedZmanim]) נכנסת מעל הגבול הזה בכל גודל דף.
  static const double _minScale = 0.5;

  /// הפריסה הגדולה ביותר שבה התוכן נכנס בגובה [height].
  factory _WeekLayout.fit({
    required _CalendarText font,
    required double width,
    required double height,
    required List<DayZmanim> zmanim,
    required List<List<PrintMark>> marks,
    required List<List<CustomEvent>> events,
  }) {
    final rows = zmanRows(zmanim);
    _WeekLayout layout(double scale) => _WeekLayout(
      font: font,
      scale: scale,
      width: width,
      rows: rows,
      zmanim: zmanim,
      marks: marks,
      events: events,
    );
    var start = 1.0;
    while (start > _wholeWordScale && !layout(start)._wordsFit) {
      start -= 0.05;
    }
    if (!layout(start)._wordsFit) start = 1;
    for (var scale = start; scale > _fullEventsScale - 0.01; scale -= 0.05) {
      final candidate = layout(scale);
      if (candidate._height(full: true) <= height) return candidate;
    }
    // לא הכול נכנס: ממשיכים מהגודל הקטן, כדי שיודפסו כמה שיותר אירועים.
    for (var scale = _fullEventsScale; scale > _minScale; scale -= 0.05) {
      final candidate = layout(scale);
      if (candidate._height(full: false) <= height) return candidate;
    }
    return layout(_minScale);
  }

  final _CalendarText font;
  final double scale;
  final double width;
  final List<String> rows;
  final List<DayZmanim> zmanim;
  final List<List<PrintMark>> marks;
  final List<List<CustomEvent>> events;

  double get dayName => 9 * scale;
  double get dayNumber => 15 * scale;
  double get gregorian => 8 * scale;
  double get divider => 8 * scale;
  double get marksGap => 3 * scale;
  double get zmanName => 6.5 * scale;
  double get zmanTime => 7.5 * scale;
  double get cellPadding => 1.5 * scale;
  double get tableGap => 4 * scale;
  double get padding => 3 * scale;

  /// עמודת השמות: רחבה כמו השם הארוך, ולא יותר מרבע העמוד.
  late final double gutter = rows.isEmpty
      ? 0
      : (rows.map((name) => font.textWidth(name, zmanName)).reduce(max) +
                2 * cellPadding +
                1)
            .clamp(0.0, width / 4);
  late final double dayWidth = (width - gutter) / 7;
  double get _zmanWidth =>
      dayWidth - 2 * cellPadding - AppTokens.borderHairline;

  late final _DayLines lines = _DayLines(
    font,
    size: 7.5 * scale,
    width: dayWidth - 2 * (padding + _tintInset + AppTokens.borderHairline),
  );

  bool get _wordsFit {
    for (var day = 0; day < marks.length; day++) {
      if (lines.widestWord(marks[day], events[day]) > lines.width) return false;
      for (final (_, time) in zmanim[day]) {
        if (font.widestWord(time, zmanTime) > _zmanWidth) return false;
      }
    }
    return true;
  }

  late final List<double> rowHeights = [
    for (final name in rows)
      [
            font.textHeight(name, zmanName, gutter - 2 * cellPadding),
            for (final day in zmanim)
              for (final (dayName, time) in day)
                if (dayName == name)
                  font.textHeight(time, zmanTime, _zmanWidth),
          ].reduce(max) +
          2 * cellPadding,
  ];

  /// גובה הטבלה כולה, כולל הרווח מעליה; 0 בלי זמנים.
  late final double tableHeight = rows.isEmpty
      ? 0
      : tableGap + rowHeights.reduce((a, b) => a + b) + 1;

  /// מה שקבוע בקופסת היום: מסגרת, ריפוד, כותרת וחגים, ונקודה לעיגולים.
  double fixedHeight(int day) =>
      _dayBoxFrame(strongestMarkKind(marks[day])) +
      2 * padding +
      font.lineHeight(dayName) +
      font.lineHeight(dayNumber) +
      font.lineHeight(gregorian) +
      divider +
      AppTokens.borderHairline +
      (marks[day].isEmpty ? 0 : lines.marksHeight(marks[day]) + marksGap) +
      1;

  double _height({required bool full}) =>
      tableHeight +
      [
        for (var day = 0; day < marks.length; day++)
          fixedHeight(day) +
              (full
                  ? lines.eventsHeight(events[day])
                  : lines.minEventsHeight(events[day])),
      ].reduce(max);
}

/// הזמנים כשאין בחירה שמורה: זריחה ושקיעה, בשמות של הלוח השבועי.
DayZmanim _sunriseSunset(CalendarState state, DateTime date) {
  final times = calculateDailyTimes(
    date,
    state.selectedCity,
    only: const {'sunrise', 'sunset'},
  );
  return [
    for (final (id, name) in const [('sunrise', 'זריחה'), ('sunset', 'שקיעה')])
      if (times[id] case final time? when time.isNotEmpty)
        (
          name,
          zmanTimeForDisplay(time, twelveHourClock: state.twelveHourClock),
        ),
  ];
}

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
  final dayZmanim = [
    for (final date in days)
      zmanim == null
          ? _sunriseSunset(state, date)
          : calendarPrintedZmanimFor(state, date, zmanim),
  ];
  final marks = [
    for (final date in days) printMarksForDate(date, inIsrael: state.inIsrael),
  ];
  final events = [
    for (final date in days) _eventsForDate(date, state, includeEvents),
  ];

  return pw.LayoutBuilder(
    builder: (context, constraints) {
      final height = constraints!.maxHeight;
      final m = _WeekLayout.fit(
        font: font,
        width: constraints.maxWidth,
        height: height,
        zmanim: dayZmanim,
        marks: marks,
        events: events,
      );
      final boxHeight = height - m.tableHeight;

      pw.Widget dayBox(int index) {
        final date = days[index];
        final jd = JewishDate.fromDateTime(date);
        return _dayBox(
          kind: strongestMarkKind(marks[index]),
          isShabbat: date.weekday == DateTime.saturday,
          padding: m.padding,
          children: [
            font(
              kHebrewDays[date.weekday % 7],
              m.dayName,
              color: CalendarPrintPalette.muted,
            ),
            font(formatHebrewDay(jd.getJewishDayOfMonth()), m.dayNumber),
            font(
              '${date.day}/${date.month}',
              m.gregorian,
              color: CalendarPrintPalette.muted,
            ),
            pw.Container(
              margin: pw.EdgeInsets.symmetric(vertical: m.divider / 2),
              height: AppTokens.borderHairline,
              color: CalendarPrintPalette.grid,
            ),
            ...m.lines.marks(marks[index]),
            if (marks[index].isNotEmpty) pw.SizedBox(height: m.marksGap),
            ...m.lines.events(events[index], boxHeight - m.fixedHeight(index)),
          ],
        );
      }

      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.SizedBox(
            height: boxHeight,
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                if (m.gutter > 0) pw.SizedBox(width: m.gutter),
                for (var i = 0; i < 7; i++) pw.Expanded(child: dayBox(i)),
              ],
            ),
          ),
          if (m.rows.isNotEmpty) ...[
            pw.SizedBox(height: m.tableGap),
            _weekZmanTable(font, m, days),
          ],
        ],
      );
    },
  );
}

/// טבלת הזמנים של השבוע: שם בימין, והשעה של כל יום מתחת לעמודת היום.
pw.Widget _weekZmanTable(
  _CalendarText font,
  _WeekLayout m,
  List<DateTime> days,
) {
  const line = pw.BorderSide(
    color: CalendarPrintPalette.grid,
    width: AppTokens.borderHairline,
  );

  pw.Widget timeCell(int day, String name, double height) {
    final time = {for (final (name, time) in m.zmanim[day]) name: time}[name];
    final tint = strongestMarkKind(m.marks[day]) == PrintMarkKind.yomTov
        ? CalendarPrintPalette.yomTovTint
        : days[day].weekday == DateTime.saturday
        ? CalendarPrintPalette.shabbatTint
        : null;
    return pw.Container(
      height: height,
      padding: pw.EdgeInsets.symmetric(horizontal: m.cellPadding),
      alignment: pw.Alignment.center,
      decoration: pw.BoxDecoration(
        color: tint,
        border: const pw.Border(right: line),
      ),
      child: time == null
          ? null
          : font(
              time,
              m.zmanTime,
              color: CalendarPrintPalette.zman,
              align: ShapedTextAlign.center,
            ),
    );
  }

  return pw.Container(
    decoration: const pw.BoxDecoration(
      border: pw.Border(top: line, left: line, right: line),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        for (final (r, name) in m.rows.indexed)
          pw.Container(
            decoration: const pw.BoxDecoration(border: pw.Border(bottom: line)),
            child: pw.Row(
              children: [
                pw.Container(
                  width: m.gutter,
                  height: m.rowHeights[r],
                  padding: pw.EdgeInsets.symmetric(horizontal: m.cellPadding),
                  alignment: pw.Alignment.centerRight,
                  child: font(
                    name,
                    m.zmanName,
                    color: CalendarPrintPalette.muted,
                  ),
                ),
                for (var day = 0; day < 7; day++)
                  pw.Expanded(child: timeCell(day, name, m.rowHeights[r])),
              ],
            ),
          ),
      ],
    ),
  );
}

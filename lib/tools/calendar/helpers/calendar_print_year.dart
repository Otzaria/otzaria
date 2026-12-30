part of 'calendar_print_helpers.dart';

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
    final title = _shortPage(format) ? 20.0 : 28.0;
    final header = font.lineHeight(title) + 2 + font.lineHeight(10) + 12;
    final footer = 3 + font.lineHeight(7);
    final legend = _yearLegendHeight(font, format.width - 2 * _pageMargin);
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
                width: _yearEventLine,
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

const double _yearEventLine = 1.2;

const _yearLegendItems = [
  ('חג', CalendarPrintPalette.yomTov),
  ('תענית', CalendarPrintPalette.fast),
  ('חול המועד ומועדים', CalendarPrintPalette.holiday),
  ('ראש חודש', CalendarPrintPalette.roshChodesh),
  ('שבת', CalendarPrintPalette.shabbatTint),
];
const double _yearLegendSize = 7.5;
const double _yearLegendSwatch = 6;

/// גובה המקרא ברוחב דף [width]: בדף צר השם הארוך יורד לשתי שורות.
double _yearLegendHeight(_CalendarText font, double width) {
  final textWidth =
      width / (_yearLegendItems.length + 1) - _yearLegendSwatch - 4;
  return 2 +
      [
        for (final (text, _) in _yearLegendItems)
          font.textHeight(text, _yearLegendSize, textWidth),
      ].reduce(max);
}

pw.Widget _yearLegend(_CalendarText font, bool includeEvents) {
  pw.Widget item(
    String text,
    PdfColor color, {
    double height = _yearLegendSwatch,
  }) => pw.Expanded(
    child: pw.Row(
      children: [
        pw.Container(width: _yearLegendSwatch, height: height, color: color),
        pw.SizedBox(width: 4),
        pw.Expanded(
          child: font(text, _yearLegendSize, color: CalendarPrintPalette.muted),
        ),
      ],
    ),
  );
  return pw.Padding(
    padding: const pw.EdgeInsets.only(top: 2),
    child: pw.Row(
      children: [
        for (final (text, color) in _yearLegendItems) item(text, color),
        // פס כמו מתחת ליום עצמו; הצבע שם הוא של האירוע.
        if (includeEvents)
          item(
            'יום עם אירוע',
            CalendarPrintPalette.muted,
            height: _yearEventLine,
          ),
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

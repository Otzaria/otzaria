part of 'calendar_print_helpers.dart';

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
    final weekday = kHebrewDays[date.weekday % 7];
    final events = _eventsForDate(date, state, includeEvents);
    final marks = printMarksForDate(date, inIsrael: state.inIsrael);
    final kind = strongestMarkKind(marks);
    final isShabbat = date.weekday == DateTime.saturday;
    final dayTimes = zmanim == null && i == 0
        ? calendarPrintedZmanim(state)
        : calendarPrintedZmanimFor(state, date, zmanim ?? state.enabledZmanim);
    final pageWidth = format.width - 2 * _pageMargin;
    final cardsPerRow =
        (pageWidth + _zmanCardGap) ~/ (_minZmanCardWidth + _zmanCardGap);
    // נקודת עיגול: Wrap יורד שורה כשהסכום גדול מהרוחב ולו בשבריר.
    final cardWidth =
        (pageWidth - 0.1 + _zmanCardGap) / cardsPerRow - _zmanCardGap;
    // אירוע הוא יחידה שאינה נשברת בין עמודים, ולכן אינו גבוה מחצי עמוד.
    final maxEventLines = (format.height / 2) ~/ font.lineHeight(_dayEventSize);

    int? firstPage;

    // MultiPage: רשימת זמנים ארוכה ממשיכה לעמוד הבא; ב-Page היא חרגה והעמוד יצא ריק.
    pdf.addPage(
      pw.MultiPage(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(_pageMargin),
        textDirection: pw.TextDirection.rtl,
        // בעמוד המשך חוזר התאריך, כדי שדף בודד לא יישאר בלי היום שלו.
        header: (context) {
          firstPage ??= context.pageNumber;
          if (context.pageNumber == firstPage) return pw.SizedBox();
          return pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 8),
            child: font(
              'המשך: $weekday • ${_getDayText(date, jewishDate)}',
              10,
              color: CalendarPrintPalette.muted,
            ),
          );
        },
        footer: (context) {
          checkActive();
          return _pageFooter(font);
        },
        build: (context) => [
          _pageHeader(
            font,
            weekday,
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
              spacing: _zmanCardGap,
              runSpacing: _zmanCardGap,
              children: [
                for (final (name, time) in dayTimes)
                  _zmanCard(font, name, time, cardWidth),
              ],
            ),
            pw.SizedBox(height: 18),
          ],
          if (includeEvents && events.isEmpty)
            pw.Inseparable(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  _sectionTitle(font, 'אירועים', null),
                  font(
                    'אין אירועים ליום זה',
                    _dayEventSize,
                    color: CalendarPrintPalette.muted,
                  ),
                ],
              ),
            ),
          for (final (index, event) in events.indexed)
            // הכותרת והאירוע הראשון יחד, כדי שהכותרת לא תישאר לבדה בתחתית עמוד.
            pw.Inseparable(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  if (index == 0) _sectionTitle(font, 'אירועים', null),
                  _eventLine(
                    font,
                    event,
                    _dayEventSize,
                    text: _titleWithTime(event, state.twelveHourClock),
                    maxLines: maxEventLines,
                  ),
                  pw.SizedBox(height: 5),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

const double _dayEventSize = 12;
const double _zmanCardGap = 10;
const double _minZmanCardWidth = 150;

/// שעת האירוע לפני הכותרת, באותו שעון של זמני היום.
String _titleWithTime(CustomEvent event, bool twelveHourClock) {
  final time = event.eventTime;
  if (time == null) return event.title;
  String twoDigits(int n) => n.toString().padLeft(2, '0');
  final clock = zmanTimeForDisplay(
    '\u2066${twoDigits(time.hour)}:${twoDigits(time.minute)}\u2069',
    twelveHourClock: twelveHourClock,
  );
  return '$clock ${event.title}';
}

/// זמן אחד בדף היום: השם, ומתחתיו השעה.
pw.Widget _zmanCard(
  _CalendarText font,
  String name,
  String time,
  double width,
) => pw.Container(
  width: width,
  padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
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
);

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

String _getDayText(DateTime date, JewishDate jewishDate) {
  return '${formatHebrewDay(jewishDate.getJewishDayOfMonth())} '
      '${getHebrewMonthNameFor(jewishDate)} '
      '${formatHebrewYear(jewishDate.getJewishYear())}'
      ' • ${date.day}/${date.month}/${date.year}';
}

part of 'calendar_print_helpers.dart';

const double _pageMargin = 20;

/// דף נמוך (A5 לרוחב): כותרת קטנה יותר, כדי שיישאר גובה ללוח.
bool _shortPage(PdfPageFormat format) => format.height - 2 * _pageMargin < 450;

// ─── Page chrome ───────────────────────────────────────────────────────────

/// כותרת הדף: שם התקופה, שורת משנה עדינה וקו שחור דק.
pw.Widget _pageHeader(
  _CalendarText font,
  String title,
  String? subtitle, {
  required double titleSize,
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

/// פס הצבע של אירוע והרווח שאחריו.
const double _eventBar = 1.6;
const double _eventIndent = _eventBar + 2.8;

/// שורת אירוע אישי: פס בצבע האירוע מימין, ואחריו [text] (כותרת האירוע).
pw.Widget _eventLine(
  _CalendarText font,
  CustomEvent event,
  double size, {
  String? text,
  int? maxLines,
}) => pw.Padding(
  padding: const pw.EdgeInsets.only(top: _DayLines.eventGap),
  child: pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Container(
        width: _eventBar,
        height: font.lineHeight(size),
        color: CalendarPrintPalette.eventColor(event.displayColorIndex),
      ),
      pw.SizedBox(width: _eventIndent - _eventBar),
      pw.Expanded(
        child: font(text ?? event.title, size, maxLines: maxLines),
      ),
    ],
  ),
);

/// החגים, הפרשה והאירועים בתא יום (חודש ושבוע): כמה גובה הם צריכים ברוחב
/// [width], ומה מודפס כשאין מקום להכול. חגים מודפסים תמיד במלואם; אירוע שאין
/// לו מקום מסתיים ב-"…", ואירועים שלא הודפסו מסוכמים ב-"+N".
class _DayLines {
  const _DayLines(this.font, {required this.size, required this.width});

  final _CalendarText font;

  /// גודל הגופן של החגים והאירועים.
  final double size;
  final double width;

  static const double eventGap = 1;

  double get _moreSize => size * 0.9;
  double get _lineHeight => font.lineHeight(size);
  double get _eventWidth => width - _eventIndent;
  double get moreHeight => font.lineHeight(_moreSize);

  double marksHeight(List<PrintMark> marks) => marks.fold(
    0,
    (sum, mark) => sum + font.textHeight(mark.text, size, width),
  );

  int _eventLines(CustomEvent event) =>
      font.lineCount(event.title, size, _eventWidth);

  /// הגובה של כל האירועים בכותרות מלאות.
  double eventsHeight(List<CustomEvent> events) => events.fold(
    0,
    (sum, event) => sum + eventGap + _eventLines(event) * _lineHeight,
  );

  /// הגובה של שורה אחת מהאירוע הראשון, ו-"+N" לשאר.
  double minEventsHeight(List<CustomEvent> events) => events.isEmpty
      ? 0
      : eventGap + _lineHeight + (events.length == 1 ? 0 : moreHeight);

  /// המילה הרחבה ביותר בחגים, ובאירועים אחרי ההזחה שלהם.
  double widestWord(List<PrintMark> marks, List<CustomEvent> events) => [
    0.0,
    for (final mark in marks) font.widestWord(mark.text, size),
    for (final event in events)
      _eventIndent + font.widestWord(event.title, size),
  ].reduce(max);

  /// מספר השורות של כל אירוע שנכנס בגובה [height]; השאר מסוכמים ב-"+N".
  List<int> _shownEventLines(List<CustomEvent> events, double height) {
    var left = height;
    final shown = <int>[];
    for (final (i, event) in events.indexed) {
      final room = left - eventGap - (i == events.length - 1 ? 0 : moreHeight);
      final lines = min(_eventLines(event), (room / _lineHeight).floor());
      if (lines < 1) break;
      shown.add(lines);
      left -= eventGap + lines * _lineHeight;
      if (lines < _eventLines(event)) break;
    }
    return shown;
  }

  List<pw.Widget> marks(List<PrintMark> marks) => [
    for (final mark in marks)
      font(mark.text, size, color: CalendarPrintPalette.markColor(mark.kind)),
  ];

  List<pw.Widget> events(List<CustomEvent> events, double height) {
    final shown = _shownEventLines(events, height);
    final hidden = events.length - shown.length;
    return [
      for (final (i, lines) in shown.indexed)
        _eventLine(font, events[i], size, maxLines: lines),
      if (hidden > 0)
        font('+$hidden', _moreSize, color: CalendarPrintPalette.muted),
    ];
  }
}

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
    margin: const pw.EdgeInsets.all(_tintInset),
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
const double _tintInset = 0.3;

/// הגובה והרוחב שהמסגרת והגוון של [_dayBox] לוקחים מהתא, בלי הריפוד.
double _dayBoxFrame(PrintMarkKind? kind) =>
    2 * _tintInset +
    2 * AppTokens.borderHairline +
    (kind == null ? 0 : _accentHeight);

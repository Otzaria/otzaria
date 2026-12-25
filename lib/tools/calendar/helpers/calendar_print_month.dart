part of 'calendar_print_helpers.dart';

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
            titleSize: _shortPage(format) ? 18 : 24,
          ),
          body: _buildCalendarGrid(monthState, font, zmanim, includeEvents),
        ),
      ),
    );
  }
}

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

// שום זמן שנבחר לא נשמט: כשאין בתאים מקום לשמות הזמנים, מודפסים בתא אות ושעה
// ("א׳ 07:32"), והשמות במקרא שמתחת ללוח. קידוש לבנה הוא זמן של החודש ולא של
// היום, ולכן הוא תמיד במקרא.

/// יום בדף החודש.
class _MonthDay {
  _MonthDay(this.date, this.state, Set<String> dailyIds, bool includeEvents)
    : jewishDate = JewishDate.fromDateTime(date),
      marks = printMarksForDate(date, inIsrael: state.inIsrael),
      events = _eventsForDate(date, state, includeEvents),
      zmanim = calendarPrintedZmanimFor(state, date, dailyIds);

  final DateTime date;
  final CalendarState state;
  final JewishDate jewishDate;
  final List<PrintMark> marks;
  final List<CustomEvent> events;
  final DayZmanim zmanim;
}

pw.Widget _buildCalendarGrid(
  CalendarState state,
  _CalendarText font,
  Set<String>? zmanim,
  bool includeEvents,
) {
  final hebrewIsPrimary = state.calendarType != CalendarType.gregorian;
  final current = state.currentGregorianDate;
  final month = hebrewIsPrimary
      ? _YearMonth.hebrew(
          JewishDate()..setJewishDate(
            state.currentJewishDate.getJewishYear(),
            state.currentJewishDate.getJewishMonth(),
            1,
          ),
        )
      : _YearMonth.gregorian(current.year, current.month);
  final monthlyIds = {
    for (final def in kZmanimRegistry)
      if (def.showHebrewDate && (zmanim?.contains(def.id) ?? false)) def.id,
  };
  final dailyIds = {...?zmanim}.difference(monthlyIds);
  final days = [
    for (int i = 0; i < month.days; i++)
      _MonthDay(
        addCalendarDays(month.first, i),
        state,
        dailyIds,
        includeEvents,
      ),
  ];
  final monthlyZmanim = _monthlyZmanim(state, days, monthlyIds);

  return pw.LayoutBuilder(
    builder: (context, constraints) {
      final layout = _MonthLayout.fit(
        font: font,
        days: days,
        leadingCells: month.first.weekday % 7,
        monthlyZmanim: monthlyZmanim,
        width: constraints!.maxWidth,
        height: constraints.maxHeight,
      );
      final cells = [
        for (int i = 0; i < layout.leadingCells; i++) pw.Container(),
        for (final day in days) layout.dayCell(day, hebrewIsPrimary),
      ];
      while (cells.length % 7 != 0) {
        cells.add(pw.Container());
      }
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Row(
            children: [
              for (final day in kHebrewDays)
                pw.Expanded(
                  child: pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(
                      vertical: _MonthLayout.weekdayPadding,
                    ),
                    child: font(
                      day,
                      _MonthLayout.weekdaySize,
                      color: CalendarPrintPalette.muted,
                      align: ShapedTextAlign.center,
                    ),
                  ),
                ),
            ],
          ),
          pw.Container(height: 1, color: CalendarPrintPalette.ink),
          pw.SizedBox(height: _MonthLayout.gridGap),
          // שורות בגובה קבוע גלשו מהעמוד לרוחב, ו-Column של pdf מוחק ילד שגלש.
          for (int i = 0; i < cells.length; i += 7)
            pw.Expanded(
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  for (final cell in cells.sublist(i, i + 7))
                    pw.Expanded(child: cell),
                ],
              ),
            ),
          if (layout.key.isNotEmpty) ...[
            pw.SizedBox(height: _MonthLayout.gridGap),
            for (final line in layout.key)
              font(
                line,
                _MonthLayout.keySize,
                color: CalendarPrintPalette.muted,
                align: ShapedTextAlign.center,
              ),
          ],
        ],
      );
    },
  );
}

/// זמני קידוש לבנה לשורות המקרא, פעם לכל חודש עברי שמופיע בעמוד.
List<String> _monthlyZmanim(
  CalendarState state,
  List<_MonthDay> days,
  Set<String> ids,
) {
  if (ids.isEmpty) return const [];
  final values = <String, Map<String, String>>{};
  final months = <(int, int)>{};
  for (final day in days) {
    final jd = day.jewishDate;
    if (!months.add((jd.getJewishYear(), jd.getJewishMonth()))) continue;
    for (final (name, time) in calendarPrintedZmanimFor(state, day.date, ids)) {
      (values[name] ??= {}).putIfAbsent(
        time,
        () => getHebrewMonthNameFor(day.jewishDate),
      );
    }
  }
  String line(String name, Map<String, String> times) => times.length == 1
      ? '$name: ${times.keys.single}'
      : '$name: ${times.entries.map((e) => '${e.value} – ${e.key}').join('  •  ')}';
  return [
    for (final MapEntry(key: name, value: times) in values.entries)
      line(name, times),
  ];
}

/// פריסת דף החודש: קנה המידה של התאים, ואם שמות הזמנים בתאים או במקרא.
class _MonthLayout {
  _MonthLayout._({
    required this.font,
    required this.leadingCells,
    required this.letters,
    required this.key,
    required this.scale,
    required this.cellWidth,
    required this.cellHeight,
  });

  static const double weekdaySize = 10;
  static const double weekdayPadding = 4;
  static const double gridGap = 3;
  static const double keySize = 7.5;

  final _CalendarText font;

  /// תאים ריקים לפני היום הראשון.
  final int leadingCells;

  /// האות של כל זמן במקרא; `null` - השמות מודפסים בתאים.
  final Map<String, String>? letters;

  /// שורות המקרא.
  final List<String> key;
  final double scale;
  final double cellWidth;
  final double cellHeight;

  double get _padding => 3.5 * scale;
  double get _primaryLabel => 11 * scale;
  double get _secondaryLabel => 8 * scale;
  double get _zmanName => 6.5 * scale;
  double get _zmanTime => 7.5 * scale;
  double get _textWidth =>
      cellWidth - 2 * (_padding + _tintInset + AppTokens.borderHairline);
  late final _DayLines _lines = _DayLines(
    font,
    size: 7 * scale,
    width: _textWidth,
  );

  /// הפריסה הקריאה ביותר שבה כל התאים נכנסים: קודם עם שמות הזמנים בתאים, אחר
  /// כך עם מקרא ובגופן קטן יותר, ורק אחר כך קיצור אירועים.
  factory _MonthLayout.fit({
    required _CalendarText font,
    required List<_MonthDay> days,
    required int leadingCells,
    required List<String> monthlyZmanim,
    required double width,
    required double height,
  }) {
    final names = zmanRows([for (final day in days) day.zmanim]);
    final letters = {
      for (final (i, name) in names.indexed) name: '${formatHebrewDay(i + 1)}׳',
    };
    final fullKey = [
      if (names.isNotEmpty)
        [
          for (final MapEntry(key: name, value: letter) in letters.entries)
            '$letter $name',
        ].join('  •  '),
      ...monthlyZmanim,
    ];
    final rows = ((leadingCells + days.length) / 7).ceil();
    final gridHeader =
        font.lineHeight(weekdaySize) + 2 * weekdayPadding + 1 + gridGap;

    _MonthLayout layout({required bool withKey, required double scale}) {
      final key = withKey ? fullKey : monthlyZmanim;
      final keyHeight = key.isEmpty
          ? 0.0
          : gridGap +
                key.fold<double>(
                  0,
                  (sum, line) => sum + font.textHeight(line, keySize, width),
                );
      return _MonthLayout._(
        font: font,
        leadingCells: leadingCells,
        letters: withKey ? letters : null,
        key: key,
        scale: scale,
        cellWidth: width / 7,
        cellHeight: (height - gridHeader - keyHeight) / rows,
      );
    }

    for (final (withKey, events, minScale) in [
      (false, _EventsRoom.full, 0.9),
      (true, _EventsRoom.full, 0.7),
      (true, _EventsRoom.line, 0.6),
      (true, _EventsRoom.count, 0.5),
    ]) {
      // כשלא הכול נכנס מתחילים מהגודל הקטן: כך אירוע אחד נוסף לא מגדיל את
      // הגופן בכל הדף ומקצר גם את הימים האחרים.
      final maxScale = events == _EventsRoom.full ? 1.0 : 0.7;
      for (var scale = maxScale; scale > minScale - 0.01; scale -= 0.05) {
        final candidate = layout(withKey: withKey, scale: scale);
        if (days.every((day) => candidate._fits(day, events))) return candidate;
      }
    }
    return layout(withKey: true, scale: 0.5);
  }

  bool _fits(_MonthDay day, _EventsRoom room) =>
      _fixedHeight(day) +
          switch (room) {
            _EventsRoom.full => _lines.eventsHeight(day.events),
            _EventsRoom.line => _lines.minEventsHeight(day.events),
            _EventsRoom.count => day.events.isEmpty ? 0 : _lines.moreHeight,
          } <=
      cellHeight;

  /// כל מה שמודפס ביום חוץ מהאירועים, ונקודה לעיגולים.
  double _fixedHeight(_MonthDay day) =>
      _dayBoxFrame(strongestMarkKind(day.marks)) +
      2 * _padding +
      font.lineHeight(_primaryLabel) +
      _lines.marksHeight(day.marks) +
      _zmanimHeight(day.zmanim) +
      1;

  String _lettered((String, String) zman) => '${letters![zman.$1]} ${zman.$2}';

  /// כמה זמנים עם אות נכנסים בשורה אחת של התא.
  int _perLine(DayZmanim zmanim) {
    final widest = zmanim
        .map((zman) => font.textWidth(_lettered(zman), _zmanTime))
        .reduce(max);
    return max(1, _textWidth ~/ (widest + 2));
  }

  double _zmanimHeight(DayZmanim zmanim) {
    if (zmanim.isEmpty) return 0;
    if (letters == null) {
      return zmanim.fold(
        0,
        (sum, zman) =>
            sum +
            1 +
            font.textHeight(zman.$1, _zmanName, _textWidth) +
            font.textHeight(zman.$2, _zmanTime, _textWidth),
      );
    }
    return 1 +
        (zmanim.length / _perLine(zmanim)).ceil() * font.lineHeight(_zmanTime);
  }

  List<pw.Widget> _zmanimLines(DayZmanim zmanim) {
    if (zmanim.isEmpty) return const [];
    if (letters == null) {
      return [
        for (final (name, time) in zmanim) ...[
          pw.SizedBox(height: 1),
          font(name, _zmanName, color: CalendarPrintPalette.muted),
          font(time, _zmanTime, color: CalendarPrintPalette.zman),
        ],
      ];
    }
    final perLine = _perLine(zmanim);
    return [
      pw.SizedBox(height: 1),
      for (int i = 0; i < zmanim.length; i += perLine)
        pw.Row(
          children: [
            for (int j = i; j < i + perLine; j++)
              pw.Expanded(
                child: j < zmanim.length
                    ? font(
                        _lettered(zmanim[j]),
                        _zmanTime,
                        color: CalendarPrintPalette.zman,
                      )
                    : pw.Container(),
              ),
          ],
        ),
    ];
  }

  /// התאריך העברי תמיד בימין התא והלועזי בשמאלו (העמוד RTL); ההגדרה קובעת
  /// רק איזה מהם גדול ([hebrewIsPrimary]).
  pw.Widget dayCell(_MonthDay day, bool hebrewIsPrimary) {
    pw.Widget label(String text, bool primary, ShapedTextAlign align) =>
        pw.Expanded(
          child: font(
            text,
            primary ? _primaryLabel : _secondaryLabel,
            color: primary ? PdfColors.black : CalendarPrintPalette.muted,
            align: align,
          ),
        );
    return _dayBox(
      kind: strongestMarkKind(day.marks),
      isShabbat: day.date.weekday == DateTime.saturday,
      padding: _padding,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            label(
              formatHebrewDay(day.jewishDate.getJewishDayOfMonth()),
              hebrewIsPrimary,
              ShapedTextAlign.start,
            ),
            label('${day.date.day}', !hebrewIsPrimary, ShapedTextAlign.end),
          ],
        ),
        ..._lines.marks(day.marks),
        ..._lines.events(day.events, cellHeight - _fixedHeight(day)),
        ..._zmanimLines(day.zmanim),
      ],
    );
  }
}

/// כמה מקום שומרים לאירועי היום: לכותרות מלאות, לשורה ו-"+N", או ל-"+N" בלבד.
enum _EventsRoom { full, line, count }

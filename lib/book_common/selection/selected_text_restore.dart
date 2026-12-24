import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

/// מעבד שורת מקור לטקסט הפשוט שהמשתמש רואה במסך. הרווחים מכווצים כמו
/// בתצוגת ה-HTML, אחרת רווח כפול מהמקור או מ-`removePunctuation` יכשיל את ההתאמה.
String renderSelectionLine({
  required String rawText,
  required RenderSettings settings,
}) {
  final processed = TextRendererService.processText(rawText, settings);
  // <br> מוצג כמעבר שורה (תו רווח) — המרה לרווח לפני הסרת התגים, אחרת
  // stripHtml מוחק אותו ומבנה הרווחים לא יתאם את הבחירה בבדיקת העקביות.
  final withBreakGaps = processed.replaceAll(
    RegExp(r'<br\s*/?>', caseSensitive: false),
    ' ',
  );
  final stripped = TextRendererService.stripHtml(withBreakGaps);
  return stripped.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// שורת בחירה: ציוני קישורים בנפרד מתוספות מבניות שאינן במקור. [notes] —
/// ציוני הערות שוליים: הם במקור, אך נשמטים מההעתקה כשהציונים מוסתרים בה.
typedef SelectionLine = ({
  String text,
  int blockPrefixLength,
  List<(int, int)> markers,
  List<(int, int)> structural,
  List<(int, int)> notes,
});

const _markerOpen = 0xE000;
const _markerClose = 0xE001;
const _structuralOpen = 0xE002;
const _structuralClose = 0xE003;
const _noteOpen = 0xE004;
const _noteClose = 0xE005;
final _structuralMarkerElement = RegExp(
  r'(<b class="section-marker">)([^<]*)(</b>)',
);
final _anchorMarkerElement = RegExp(
  r'(<(a|span) class="link-anchor [^>]*>)([^<]*)(</\2>)',
);

/// תחילית בלוקים מרונדרת; מעבר שורה מפריד בין הכותרת לגוף השורה.
String renderSelectionBlockPrefix(
  List<String> headings,
  RenderSettings settings,
) {
  if (headings.isEmpty) return '';
  final text = headings
      .map(
        (heading) => renderSelectionLine(rawText: heading, settings: settings),
      )
      .where((heading) => heading.isNotEmpty)
      .join('\n');
  return text.isEmpty ? '' : '$text\n';
}

/// מרנדר את שורת הבחירה ומאתר את מיקומי הסמנים אחרי העיבוד.
/// [structuralMarkerPattern] לוכד תג פתיחה, תווית ותג סגירה.
SelectionLine renderSelectionLineWithMarkers({
  required String rawText,
  required RenderSettings settings,
  List<String> blockHeadings = const [],
  RegExp? structuralMarkerPattern,
}) {
  final prefix = renderSelectionBlockPrefix(blockHeadings, settings);
  SelectionLine withPrefix(
    String text,
    List<(int, int)> markers,
    List<(int, int)> structural, [
    List<(int, int)> notes = const [],
  ]) => (
    text: prefix.isEmpty ? text : '$prefix$text',
    blockPrefixLength: prefix.length,
    markers: prefix.isEmpty
        ? markers
        : [
            for (final (start, end) in markers)
              (start + prefix.length, end + prefix.length),
          ],
    structural: prefix.isEmpty
        ? structural
        : [
            (0, prefix.length),
            for (final (start, end) in structural)
              (start + prefix.length, end + prefix.length),
          ],
    notes: [
      for (final (start, end) in notes)
        (start + prefix.length, end + prefix.length),
    ],
  );
  final open = String.fromCharCode(_markerOpen);
  final close = String.fromCharCode(_markerClose);
  // כשהתצוגה מסתירה את ציוני ההערות אין מה לתייג — תג ריק היה משאיר רווח כפול.
  final tagged =
      (settings.hideNoteMarkers
              ? rawText
              : tagFootnoteMarkers(
                  rawText,
                  String.fromCharCode(_noteOpen),
                  String.fromCharCode(_noteClose),
                ))
          .replaceAllMapped(
            _anchorMarkerElement,
            (m) => '${m[1]}$open${m[3]}$close${m[4]}',
          )
          .replaceAllMapped(
            structuralMarkerPattern ?? _structuralMarkerElement,
            (m) =>
                '${m[1]}${String.fromCharCode(_structuralOpen)}${m[2]}'
                '${String.fromCharCode(_structuralClose)}${m[3]}',
          );
  final rendered = renderSelectionLine(rawText: tagged, settings: settings);
  if (!rendered.contains(open) &&
      !rendered.contains(String.fromCharCode(_structuralOpen)) &&
      !rendered.contains(String.fromCharCode(_noteOpen))) {
    return withPrefix(rendered, const [], const []);
  }

  final text = StringBuffer();
  final markers = <(int, int)>[];
  final structural = <(int, int)>[];
  final notes = <(int, int)>[];
  var markerStart = 0;
  var structuralStart = 0;
  var noteStart = 0;
  for (final unit in rendered.codeUnits) {
    if (unit == _markerOpen) {
      markerStart = text.length;
    } else if (unit == _markerClose) {
      markers.add((markerStart, text.length));
    } else if (unit == _structuralOpen) {
      structuralStart = text.length;
    } else if (unit == _structuralClose) {
      structural.add((structuralStart, text.length));
    } else if (unit == _noteOpen) {
      noteStart = text.length;
    } else if (unit == _noteClose) {
      notes.add((noteStart, text.length));
    } else {
      text.writeCharCode(unit);
    }
  }
  final plain = text.toString();
  bool spaceAt(int i) =>
      i >= 0 && i < plain.length && _isWhitespace(plain.codeUnitAt(i));
  return withPrefix(
    plain,
    markers,
    [
      for (final (start, end) in structural)
        (
          start,
          end < plain.length && _isWhitespace(plain.codeUnitAt(end))
              ? end + 1
              : end,
        ),
    ],
    [
      // ציון בין שני רווחים נשמט עם אחד מהם, כדי שלא יישאר רווח כפול.
      for (final (start, end) in notes)
        (
          spaceAt(start - 1) && end == plain.length ? start - 1 : start,
          spaceAt(start - 1) && spaceAt(end) ? end + 1 : end,
        ),
    ],
  );
}

/// ממפה בחירה למקור בלי תוספות תצוגה; בהעתקה נשמר תוכן מבני.
class SourceSelection {
  SourceSelection._(
    this._shown,
    this._text,
    this._copyText,
    this._markerGapOffsets,
    this._copyRemovedNote,
    this._startLineMarkers,
    this._blockLines,
    this._startColumn,
  );

  final String _shown;
  final String _text;
  final String _copyText;
  final List<int>? _markerGapOffsets;
  late final String _copyKeepingMarkers = _withMarkerGapsAsSpaces();
  final bool _copyRemovedNote;
  final List<SelectionLine> _blockLines;
  final int _startColumn;
  late final _paragraphRanges = _blockLines.isEmpty
      ? null
      : locateSelectionRangesPerLine(
          selectedText: _shown,
          visibleLines: [for (final line in _blockLines) line.text],
          startColumnHint: _startColumn,
        );
  final List<(int, int)> _startLineMarkers;

  /// [lines] — שורות הבחירה החל משורת ההתחלה, ו-[startColumn] בראשונה.
  /// null כשאין מה להמיר, או כשהבחירה אינה תואמת לשורות.
  static SourceSelection? strip({
    required String shownText,
    required List<SelectionLine> lines,
    required int startColumn,
  }) {
    if (lines.every(
      (line) =>
          line.markers.isEmpty && line.structural.isEmpty && line.notes.isEmpty,
    )) {
      return null;
    }
    final text = StringBuffer();
    final copyText =
        lines.any((line) => line.markers.isNotEmpty || line.notes.isNotEmpty)
        ? StringBuffer()
        : null;
    List<int>? markerGapOffsets;
    bool inside(List<(int, int)> ranges, int at) =>
        ranges.any((m) => at >= m.$1 && at < m.$2);
    var removed = false;
    var copyRemoved = false;
    var line = 0;
    var column = startColumn;
    for (var i = 0; i < shownText.length; i++) {
      final unit = shownText.codeUnitAt(i);
      if (_isWhitespace(unit)) {
        final matched =
            line < lines.length &&
            column < lines[line].text.length &&
            _isWhitespace(lines[line].text.codeUnitAt(column));
        final anchor = matched && inside(lines[line].markers, column);
        final structural = matched && inside(lines[line].structural, column);
        final note = matched && inside(lines[line].notes, column);
        if (!anchor && !structural) text.writeCharCode(unit);
        if (!anchor && !note) copyText?.writeCharCode(unit);
        if (anchor) (markerGapOffsets ??= []).add(i);
        copyRemoved |= note;
        removed |= anchor || structural;
        if (matched) column++;
        continue;
      }
      while (line < lines.length &&
          (column >= lines[line].text.length ||
              _isWhitespace(lines[line].text.codeUnitAt(column)))) {
        if (column >= lines[line].text.length) {
          line++;
          column = 0;
        } else {
          column++;
        }
      }
      if (line >= lines.length || lines[line].text.codeUnitAt(column) != unit) {
        return null;
      }
      final at = column++;
      final anchor = inside(lines[line].markers, at);
      final note = inside(lines[line].notes, at);
      if (!anchor && !note) copyText?.writeCharCode(unit);
      copyRemoved |= note;
      if (anchor || inside(lines[line].structural, at)) {
        removed = true;
      } else {
        text.writeCharCode(unit);
      }
    }
    // גם בלי ציון בבחירה, ציון לפניה בשורה מסיט את עמודת ההתחלה.
    final ranges = [...lines.first.markers, ...lines.first.structural];
    if (!removed && !copyRemoved && !ranges.any((m) => m.$1 < startColumn)) {
      return null;
    }
    return SourceSelection._(
      shownText,
      text.toString(),
      copyText?.toString() ?? shownText,
      markerGapOffsets,
      copyRemoved,
      ranges,
      lines.any((line) => line.blockPrefixLength > 0) ? lines : const [],
      startColumn,
    );
  }

  /// קטע נבחר בפסקה המצוירת: גוף השורה, או [blockRange] מתוך בלוק הכותרות.
  static ({String text, int column})? paragraphForLine(
    SourceSelection? selection,
    String shownText,
    int line, {
    (int, int)? blockRange,
  }) {
    if (selection == null || selection._shown != shownText) return null;
    for (final range
        in selection._paragraphRanges ??
            const <({int line, int start, int end})>[]) {
      if (range.line != line) continue;
      final shownLine = selection._blockLines[line];
      final base = blockRange?.$1 ?? shownLine.blockPrefixLength;
      final limit = blockRange?.$2 ?? shownLine.text.length;
      if (range.end <= base || range.start >= limit) {
        return (text: '', column: 0);
      }
      final start = range.start.clamp(base, limit);
      final end = range.end.clamp(start, limit);
      return (text: shownLine.text.substring(start, end), column: start - base);
    }
    return null;
  }

  /// מסיר ציוני קישורים והערות שהפרופיל מסתיר, ומשאיר סמני חלוקה.
  static String forCopy(SourceSelection? selection, String shownText) =>
      selection != null && shownText == selection._shown
      ? selection._copyText
      : shownText;

  /// הרווח שהתצוגה מוסיפה סביב ציון מפריד בינו לבין המילה, ולכן מועתק כרווח
  /// רגיל ("ח לכתחלה", #7960). נשמט רק בקצה הבחירה או ליד רווח אחר.
  String _withMarkerGapsAsSpaces() {
    final gaps = _markerGapOffsets?.toSet();
    if (gaps == null) return _shown;
    final text = StringBuffer();
    var afterSpace = true;
    for (var i = 0; i < _shown.length; i++) {
      final unit = _shown.codeUnitAt(i);
      if (!gaps.contains(i)) {
        text.writeCharCode(unit);
        afterSpace = _isWhitespace(unit);
        continue;
      }
      final beforeSpace =
          i + 1 == _shown.length ||
          (!gaps.contains(i + 1) && _isWhitespace(_shown.codeUnitAt(i + 1)));
      if (afterSpace || beforeSpace) continue;
      text.write(' ');
      afterSpace = true;
    }
    return text.toString();
  }

  /// הבחירה עם הציונים, ורווח רגיל אחד במקום הרווח שהתצוגה מוסיפה סביבם.
  static String forCopyKeepingMarkers(
    SourceSelection? selection,
    String shownText,
  ) => selection != null && shownText == selection._shown
      ? selection._copyKeepingMarkers
      : shownText;

  /// טקסט המקור עם ציוני ההערות שנבחרו, להבחנה בין מופעים חוזרים.
  static String? withNotesForCopy(
    SourceSelection? selection,
    String shownText,
  ) =>
      selection != null &&
          selection._shown == shownText &&
          selection._copyRemovedNote
      ? selection._text
      : null;

  /// הטקסט ועמודת שורת ההתחלה כפי שהם במקור. בחירה שאינה זו שממנה נוצר
  /// [selection] (או null) מוחזרת כמות שהיא.
  static ({T text, int? column}) resolve<T extends String?>(
    SourceSelection? selection,
    T shownText,
    int? column,
  ) {
    if (selection == null || shownText != selection._shown) {
      return (text: shownText, column: column);
    }
    final text = selection._text as T;
    if (column == null) return (text: text, column: null);
    var shift = 0;
    for (final (start, end) in selection._startLineMarkers) {
      if (start < column) shift += (end < column ? end : column) - start;
    }
    return (text: text, column: column - shift);
  }

  /// עמודת העכבר במקור; עכבר בשורה אחרת אינו רמז לשורת תחילת הבחירה.
  static int? resolvePointerColumn(
    SourceSelection? selection,
    String? shownText,
    int? column, {
    required int? lineStart,
    required int? pointerLineIndex,
  }) => lineStart != null && pointerLineIndex == lineStart
      ? resolve(selection, shownText, column).column
      : null;
}

/// שורות רצופות ומרונדרות לשחזור, כשהראשונה היא שורת המקור [baseIndex].
typedef SelectionWindow = ({int baseIndex, List<String> lines});

/// השורות הנראות + שוליים: הבחירה נמשכת גם מעבר למסך (גלילה תוך כדי סימון),
/// ובלעדיהם ההתאמה המדויקת נכשלת וההעתקה יוצאת שטוחה.
///
/// מכסת התווים ([selectionLength] לכל כיוון) היא החסם היחיד — היא מבטיחה
/// כיסוי של כל הבחירה, וחסם נוסף לפי מספר שורות היה חותך בחירות ארוכות.
SelectionWindow buildSelectionWindow({
  required List<int> visibleIndices,
  required int totalLines,
  required int selectionLength,
  required String Function(int index) renderLine,
}) {
  if (visibleIndices.isEmpty || totalLines <= 0) {
    return (baseIndex: 0, lines: const <String>[]);
  }
  final first = visibleIndices.first.clamp(0, totalLines - 1);
  final last = visibleIndices.last.clamp(first, totalLines - 1);

  final leading = <String>[];
  var budget = selectionLength;
  for (var i = first - 1; i >= 0 && budget > 0; i--) {
    final line = renderLine(i);
    leading.add(line);
    budget -= line.length;
  }

  final lines = leading.reversed.toList();
  for (var i = first; i <= last; i++) {
    lines.add(renderLine(i));
  }

  budget = selectionLength;
  for (var i = last + 1; i < totalLines && budget > 0; i++) {
    final line = renderLine(i);
    lines.add(line);
    budget -= line.length;
  }

  return (baseIndex: first - leading.length, lines: lines);
}

/// הטקסט המשוחזר, ומיקומו ב-visibleLines כשההתאמה המדויקת הצליחה.
/// [ambiguous] — כמה מופעים תואמים; אסור אז ליפול לאינדקס ישן או לברירת מחדל.
/// [maxMatchingLineCount] — הטווח הרחב ביותר בין ההתאמות המדויקות.
typedef RestoredSelection = ({
  String text,
  int? startLine,
  int? endLine,
  int? startColumn,
  bool ambiguous,
  int maxMatchingLineCount,
});

/// מיקום ידוע → יחסית ל-[baseIndex]; עמימות → null (אינדקס ישן היה משייך
/// הערה/תפריט/plugin לשורה שגויה); אחרת [fallbackIndex].
({int? selectedIndex, int? lineStart, int? lineEnd, int? startColumn})
resolveSelectionLocation({
  required RestoredSelection restored,
  required int baseIndex,
  required int? fallbackIndex,
}) {
  if (restored.startLine != null) {
    final selectedIndex = baseIndex + restored.startLine!;
    return (
      selectedIndex: selectedIndex,
      lineStart: selectedIndex,
      lineEnd: baseIndex + restored.endLine!,
      startColumn: restored.startColumn,
    );
  }
  return (
    selectedIndex: restored.ambiguous ? null : fallbackIndex,
    lineStart: null,
    lineEnd: null,
    startColumn: null,
  );
}

/// האינדקס השמור תקף כרמז ו-fallback רק בסשן הבחירה הנוכחי: בלי טקסט שמור
/// הוא שייך לבחירה קודמת, ושיוך לפיו היה מפנה לשורה של הבחירה הישנה.
int? sessionSelectionIndex({
  required String? savedSelectedText,
  required int? savedSelectedIndex,
}) => savedSelectedText == null ? null : savedSelectedIndex;

/// משחזר מעברי שורה בבחירה השטוחה שפלאטר מחזיר: תחילה התאמה מדויקת, ואם
/// נכשלה — שחזור סלחני שעומד גם בשורת אמצע שרונדרה שונה או חסרה מהתצוגה.
String restoreSelectedTextLineBreaks({
  required String selectedText,
  required List<String> visibleLines,
}) {
  return restoreSelectedTextLineBreaksDetailed(
    selectedText: selectedText,
    visibleLines: visibleLines,
  ).text;
}

/// פסקאות ממוזגות בחלון הבחירה: [joinsNext] — השורה מחוברת לבאה ברווח, כמו
/// בתצוגה; [headingAt] — כותרת בזרימה לפני השורה, שאינה חלק מטקסט הבחירה.
typedef SelectionParagraphs = ({
  bool Function(int windowLine) joinsNext,
  String? Function(int windowLine) headingAt,
});

/// כמו [restoreSelectedTextLineBreaks] + מיקום ההתאמה — חייב להיחשב כאן, כי
/// indexOf נשבר על NBSP/רווח-דק שבבחירה ואינם בשורות המרונדרות.
/// [preferredLine] — השורה מהעדכון הקודם, מכריעה בין כמה מופעים תואמים.
RestoredSelection restoreSelectedTextLineBreaksDetailed({
  required String selectedText,
  required List<String> visibleLines,
  int? preferredLine,
  SelectionParagraphs? paragraphs,
}) {
  RestoredSelection withoutLocation(String text) => (
    text: text,
    startLine: null,
    endLine: null,
    startColumn: null,
    ambiguous: false,
    maxMatchingLineCount: 0,
  );

  if (selectedText.isEmpty || visibleLines.isEmpty) {
    return withoutLocation(selectedText);
  }

  final exact =
      _restoreExact(selectedText, visibleLines, preferredLine, paragraphs) ??
      _restoreExact(
        selectedText,
        visibleLines,
        preferredLine,
        paragraphs,
        isIgnored: _isWhitespaceOrMark,
      );
  if (exact != null) {
    return exact;
  }
  if (selectedText.contains('\n')) {
    return withoutLocation(selectedText);
  }
  return withoutLocation(_restoreGreedy(selectedText, visibleLines));
}

/// טווחי הבחירה פר-שורה בבחירה חוצת-שורות: לכל שורה שנכללת בבחירה — טווח
/// ה-utf16 המסומן בטקסט המרונדר שלה. [visibleLines] הן שורות הבחירה עצמן
/// (הראשונה = שורת ההתחלה), ולכן עדיפות למופע שפרוש מהשורה הראשונה עד
/// האחרונה. `null` — אין התאמה, או ב-[requireUnique] כמה מופעים בלי רמז.
List<({int line, int start, int end})>? locateSelectionRangesPerLine({
  required String selectedText,
  required List<String> visibleLines,
  int? startColumnHint,
  bool requireUnique = false,
}) {
  if (selectedText.isEmpty || visibleLines.isEmpty) return null;

  final selectedBuffer = StringBuffer();
  for (var i = 0; i < selectedText.length; i++) {
    if (!_isWhitespace(selectedText.codeUnitAt(i))) {
      selectedBuffer.write(selectedText[i]);
    }
  }
  final selectedCompact = selectedBuffer.toString();
  if (selectedCompact.isEmpty) return null;

  final lineOfChar = <int>[];
  final columnOfChar = <int>[];
  final visibleBuffer = StringBuffer();
  for (var lineIndex = 0; lineIndex < visibleLines.length; lineIndex++) {
    final line = visibleLines[lineIndex];
    for (var i = 0; i < line.length; i++) {
      if (!_isWhitespace(line.codeUnitAt(i))) {
        visibleBuffer.write(line[i]);
        lineOfChar.add(lineIndex);
        columnOfChar.add(i);
      }
    }
  }
  final visibleCompact = visibleBuffer.toString();

  final candidates = <int>[];
  for (
    var from = 0, found = 0;
    (found = visibleCompact.indexOf(selectedCompact, from)) >= 0;
    from = found + 1
  ) {
    candidates.add(found);
  }
  if (candidates.isEmpty) return null;

  final lastChar = selectedCompact.length - 1;
  final spanning = candidates
      .where(
        (start) =>
            lineOfChar[start] == 0 &&
            lineOfChar[start + lastChar] == visibleLines.length - 1,
      )
      .toList();
  final pool = spanning.isNotEmpty ? spanning : candidates;
  if (requireUnique && startColumnHint == null && pool.length > 1) return null;
  final start = startColumnHint == null
      ? pool.first
      : pool.reduce(
          (a, b) =>
              (columnOfChar[a] - startColumnHint).abs() <=
                  (columnOfChar[b] - startColumnHint).abs()
              ? a
              : b,
        );

  final result = <({int line, int start, int end})>[];
  var currentLine = -1;
  var rangeStart = 0;
  var rangeEnd = 0;
  for (var k = 0; k <= lastChar; k++) {
    final line = lineOfChar[start + k];
    final column = columnOfChar[start + k];
    if (line != currentLine) {
      if (currentLine >= 0) {
        result.add((line: currentLine, start: rangeStart, end: rangeEnd));
      }
      currentLine = line;
      rangeStart = column;
    }
    rangeEnd = column + 1;
  }
  result.add((line: currentLine, start: rangeStart, end: rangeEnd));
  return result;
}

/// תואם את קבוצת `\s` של Dart RegExp (כולל NBSP ורווח-דק) — חייב להישאר
/// עקבי עם כיווץ הרווחים ב-[renderSelectionLine].
bool _isWhitespace(int codeUnit) =>
    codeUnit == 0x20 ||
    (codeUnit >= 0x09 && codeUnit <= 0x0D) ||
    codeUnit == 0xA0 ||
    codeUnit == 0x1680 ||
    (codeUnit >= 0x2000 && codeUnit <= 0x200A) ||
    codeUnit == 0x2028 ||
    codeUnit == 0x2029 ||
    codeUnit == 0x202F ||
    codeUnit == 0x205F ||
    codeUnit == 0x3000 ||
    codeUnit == 0xFEFF;

/// ניקוד וטעמים אינם משתתפים בהתאמה: פלאטר משמיט לעתים סימן בסוף שורה.
/// מקף, פסק, סוף פסוק ונון הפוכה הם פיסוק נראה ונשארים בהתאמה.
bool _isWhitespaceOrMark(int codeUnit) =>
    _isWhitespace(codeUnit) ||
    (codeUnit >= 0x0591 &&
        codeUnit <= 0x05C7 &&
        !const {0x05BE, 0x05C0, 0x05C3, 0x05C6}.contains(codeUnit));

bool _hasWhitespaceBetween(String text, int from, int to) =>
    text.substring(from + 1, to).codeUnits.any(_isWhitespace);

/// התאמה על התווים שאינם [isIgnored]; ברירת המחדל מתעלמת רק מרווחים,
/// כולל NBSP, רווח-דק ומעברי שורה שהשורות המרונדרות מכווצות.
RestoredSelection? _restoreExact(
  String selectedText,
  List<String> visibleLines,
  int? preferredLine,
  SelectionParagraphs? paragraphs, {
  bool Function(int) isIgnored = _isWhitespace,
}) {
  // הבחירה ללא תווי רווח + מיפוי כל תו לאינדקסו במחרוזת המקורית.
  final selectedIndexMap = <int>[];
  final selectedBuffer = StringBuffer();
  for (var i = 0; i < selectedText.length; i++) {
    final unit = selectedText.codeUnitAt(i);
    if (!isIgnored(unit)) {
      selectedBuffer.writeCharCode(unit);
      selectedIndexMap.add(i);
    }
  }
  final selectedCompact = selectedBuffer.toString();
  if (selectedCompact.isEmpty) {
    return (
      text: selectedText,
      startLine: null,
      endLine: null,
      startColumn: null,
      ambiguous: false,
      maxMatchingLineCount: 0,
    );
  }

  // איחוד השורות ללא תווי רווח + מספר השורה והעמודה של כל תו.
  final lineOfChar = <int>[];
  final columnOfChar = <int>[];
  // תו של כותרת בזרימה: משויך לשורה שהיא פותחת, ועמודתו בתוך הכותרת.
  final headingChar = <bool>[];
  Set<int>? blockBoundaries;
  final visibleBuffer = StringBuffer();
  void addChars(String text, int lineIndex, bool isHeading) {
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit == 0x0A) (blockBoundaries ??= <int>{}).add(lineOfChar.length);
      if (!isIgnored(unit)) {
        visibleBuffer.writeCharCode(unit);
        lineOfChar.add(lineIndex);
        columnOfChar.add(i);
        headingChar.add(isHeading);
      }
    }
  }

  for (var lineIndex = 0; lineIndex < visibleLines.length; lineIndex++) {
    final heading = paragraphs?.headingAt(lineIndex);
    if (heading != null) addChars(heading, lineIndex, true);
    addChars(visibleLines[lineIndex], lineIndex, false);
  }
  final visibleCompact = visibleBuffer.toString();

  // מאמת שקיום רווח בין תווים סמוכים זהה בבחירה ובתצוגה, כדי לא לשייך למופע
  // עם פיזור רווחים אחר. גבול שורות וכותרות הוא wildcard.
  bool selectedHasGap(int k) => _hasWhitespaceBetween(
    selectedText,
    selectedIndexMap[k - 1],
    selectedIndexMap[k],
  );
  bool visibleHasGap(int pos) => _hasWhitespaceBetween(
    headingChar[pos]
        ? paragraphs!.headingAt(lineOfChar[pos])!
        : visibleLines[lineOfChar[pos]],
    columnOfChar[pos - 1],
    columnOfChar[pos],
  );

  bool isConsistentAt(int start) {
    for (var k = 1; k < selectedCompact.length; k++) {
      final pos = start + k;
      if (lineOfChar[pos] != lineOfChar[pos - 1] ||
          headingChar[pos] != headingChar[pos - 1]) {
        continue;
      }
      if (blockBoundaries?.contains(pos) ?? false) continue;
      if (selectedHasGap(k) != visibleHasGap(pos)) {
        return false;
      }
    }
    return true;
  }

  bool joins(int fromLine, int toLine) {
    final joinsNext = paragraphs?.joinsNext;
    if (joinsNext == null) return false;
    for (var line = fromLine; line < toLine; line++) {
      if (!joinsNext(line)) return false;
    }
    return true;
  }

  // התווים שאינם כותרת, עם הרווחים שביניהם. גבול שורות: באותה פסקה ממוזגת —
  // רווח יחיד; אחרת \n, אלא אם הרווחים בבחירה כבר מכילים \n (למשל מ-<br>).
  String restoreAt(int start) {
    final result = StringBuffer();
    int? previous;
    var headingAt = -1;
    for (var k = 0; k < selectedCompact.length; k++) {
      if (headingChar[start + k]) {
        if (headingAt < 0) headingAt = selectedIndexMap[k];
        continue;
      }
      final at = selectedIndexMap[k];
      final gapStart = previous == null ? 0 : selectedIndexMap[previous] + 1;
      final gap = selectedText.substring(
        gapStart,
        headingAt < 0 ? at : headingAt,
      );
      final line = lineOfChar[start + k];
      final previousLine = previous == null
          ? line
          : lineOfChar[start + previous];
      if (line == previousLine) {
        final crossesBlock = blockBoundaries?.contains(start + k) ?? false;
        result.write(crossesBlock ? '\n' : gap);
      } else if (joins(previousLine, line)) {
        for (final unit in gap.codeUnits.where(
          (unit) => !_isWhitespace(unit),
        )) {
          result.writeCharCode(unit);
        }
        result.write(' ');
      } else {
        result.write(gap);
        if (!gap.contains('\n')) result.write('\n');
      }
      result.write(selectedText[at]);
      previous = k;
      headingAt = -1;
    }
    if (previous == null) return '';
    result.write(
      selectedText.substring(
        selectedIndexMap[previous] + 1,
        headingAt < 0 ? null : headingAt,
      ),
    );
    return result.toString();
  }

  final candidateStarts = <int>[];
  var maxMatchingLineCount = 0;
  var found = -1;
  for (
    var from = 0;
    (found = visibleCompact.indexOf(selectedCompact, from)) >= 0;
    from = found + 1
  ) {
    if (isConsistentAt(found)) {
      candidateStarts.add(found);
      final lineCount =
          lineOfChar[found + selectedCompact.length - 1] -
          lineOfChar[found] +
          1;
      if (lineCount > maxMatchingLineCount) maxMatchingLineCount = lineCount;
    }
  }
  if (candidateStarts.isEmpty) {
    return null;
  }

  RestoredSelection resultAt(int start) {
    var first = start;
    var last = start + selectedCompact.length - 1;
    while (first <= last && headingChar[first]) {
      first++;
    }
    while (last >= first && headingChar[last]) {
      last--;
    }
    final inText = first <= last;
    return (
      text: restoreAt(start),
      startLine: inText ? lineOfChar[first] : null,
      endLine: inText ? lineOfChar[last] : null,
      startColumn: inText ? columnOfChar[first] : null,
      ambiguous: false,
      maxMatchingLineCount: maxMatchingLineCount,
    );
  }

  // מועמד יחיד — תוצאה מלאה כולל מיקום.
  if (candidateStarts.length == 1) {
    return resultAt(candidateStarts.first);
  }

  // כמה מועמדים: אם בדיוק אחד מהם מכיל את השורה הידועה מהעדכון הקודם —
  // הוא המופע שנבחר.
  if (preferredLine != null) {
    final preferred = candidateStarts
        .where(
          (start) =>
              lineOfChar[start] <= preferredLine &&
              preferredLine <= lineOfChar[start + selectedCompact.length - 1],
        )
        .toList();
    if (preferred.length == 1) {
      return resultAt(preferred.single);
    }
  }

  // עמימות: אם כל המופעים משחזרים אותו טקסט מחזירים אותו; אם השחזורים שונים
  // עדיף להחזיר את הבחירה כמות שהיא מאשר לנחש מעברים. בשני המצבים אין מיקום.
  final restoredText = restoreAt(candidateStarts.first);
  final allSameText = candidateStarts
      .skip(1)
      .every((start) => restoreAt(start) == restoredText);
  return (
    text: allSameText ? restoredText : selectedText,
    startLine: null,
    endLine: null,
    startColumn: null,
    ambiguous: true,
    maxMatchingLineCount: maxMatchingLineCount,
  );
}

/// שחזור סלחני: מזריק `\n` לתוך הבחירה השטוחה בלבד — לעולם אינו משנה תווים.
/// אם ההזרקה מייצרת טקסט שאינו זהה לבחירה המקורית (מלבד ה-`\n`), חוזר לבחירה.
String _restoreGreedy(String selectedText, List<String> visibleLines) {
  final start = _findSelectionStart(selectedText, visibleLines);
  if (start == null) {
    return selectedText;
  }

  final (startLine, startOffset) = start;
  final result = StringBuffer();

  // צריכת החלק שנבחר מהשורה הראשונה (הבחירה עשויה להתחיל באמצע שורה).
  final firstLine = visibleLines[startLine];
  final firstContribution = (firstLine.length - startOffset).clamp(
    0,
    selectedText.length,
  );
  result.write(selectedText.substring(0, firstContribution));
  var pos = firstContribution;

  var lineIndex = startLine + 1;
  while (pos < selectedText.length && lineIndex < visibleLines.length) {
    final line = visibleLines[lineIndex];
    lineIndex++;
    if (line.isEmpty) {
      continue;
    }
    final remaining = selectedText.substring(pos);
    if (remaining.startsWith(line)) {
      result.write('\n');
      result.write(line);
      pos += line.length;
    } else if (line.startsWith(remaining)) {
      // הבחירה מסתיימת באמצע השורה הנוכחית.
      result.write('\n');
      result.write(remaining);
      pos = selectedText.length;
    } else {
      final found = remaining.indexOf(line);
      if (found > 0) {
        // מקטע לא-תואם לפני השורה (שורה שנגללה/רונדרה שונה) — שורה נפרדת.
        result.write('\n');
        result.write(remaining.substring(0, found));
        result.write('\n');
        result.write(line);
        pos += found + line.length;
      }
      // אחרת: השורה אינה בבחירה כאן — מדלגים עליה בלי לצרוך תווים.
    }
  }

  if (pos < selectedText.length) {
    result.write(selectedText.substring(pos));
  }

  final restored = result.toString();
  if (restored.replaceAll('\n', '') != selectedText) {
    return selectedText;
  }
  return restored;
}

/// מאתר את השורה והעמודה שבהן מתחילה הבחירה בתוך השורות המרונדרות.
(int, int)? _findSelectionStart(
  String selectedText,
  List<String> visibleLines,
) {
  final selectionLength = selectedText.length;
  late final prefix = _selectionPrefixLengths(selectedText, visibleLines);
  for (var lineIndex = 0; lineIndex < visibleLines.length; lineIndex++) {
    final line = visibleLines[lineIndex];
    if (line.isEmpty) continue;

    final firstOffset = line.length > selectionLength
        ? line.length - selectionLength
        : 0;
    if (line.length - firstOffset <= 64) {
      for (var offset = firstOffset; offset < line.length; offset++) {
        if (line.codeUnitAt(offset) == selectedText.codeUnitAt(0) &&
            selectedText.startsWith(line.substring(offset))) {
          return (lineIndex, offset);
        }
      }
    } else {
      // בסוף הסריקה, הקידומת הארוכה ביותר שהתאימה היא סיומת השורה.
      var matched = 0;
      for (var offset = firstOffset; offset < line.length; offset++) {
        final unit = line.codeUnitAt(offset);
        while (matched > 0 && selectedText.codeUnitAt(matched) != unit) {
          matched = prefix[matched - 1];
        }
        if (selectedText.codeUnitAt(matched) == unit) matched++;
      }
      if (matched > 0) return (lineIndex, line.length - matched);
    }

    final inside = line.indexOf(selectedText);
    if (inside >= 0) return (lineIndex, inside);
  }
  return null;
}

List<int> _selectionPrefixLengths(
  String selectedText,
  List<String> visibleLines,
) {
  var longestLine = 0;
  for (final line in visibleLines) {
    if (line.length > longestLine) longestLine = line.length;
  }
  final limit = longestLine < selectedText.length
      ? longestLine
      : selectedText.length;
  final prefix = List<int>.filled(limit, 0);
  for (var i = 1, matched = 0; i < limit; i++) {
    final unit = selectedText.codeUnitAt(i);
    while (matched > 0 && selectedText.codeUnitAt(matched) != unit) {
      matched = prefix[matched - 1];
    }
    if (selectedText.codeUnitAt(matched) == unit) matched++;
    prefix[i] = matched;
  }
  return prefix;
}

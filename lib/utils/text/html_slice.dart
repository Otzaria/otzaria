import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;
import 'package:otzaria/utils/text/otzaria_markup.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart' as notes;

/// חותך מתוך [html] את החלק שמכוסה ע"י [selectedText], עם התגיות שעוטפות
/// אותו, ומחזיר null כשאין התאמה חד-משמעית.
///
/// הטקסט נלקח מ-[selectedText] והמבנה מ-[html], ולכן התוצאה תואמת תמיד
/// למה שנבחר על המסך — גם כשהתצוגה מסתירה ניקוד, טעמים או פיסוק.
/// כשאותו טקסט חוזר בשורה ביותר ממקום אחד ועיצובו שונה, מוחזר null:
/// אי אפשר לדעת איזה מופע נבחר, ועדיף טקסט פשוט על עיצוב שגוי.
String? sliceHtmlBySelection({
  required String html,
  required String selectedText,
  bool preferLiteral = false,
}) => sliceHtmlLinesBySelection(
  lines: [html],
  selectedText: selectedText,
  preferLiteral: preferLiteral,
);

/// חיתוך מתוך השורות שזוהו בבחירה. ההתאמה חייבת להגיע לשתי שורות הקצה.
/// כל שורה מפוענחת בנפרד, כפי שהיא מוצגת בקורא.
String? sliceHtmlLinesBySelection({
  required List<String> lines,
  required String selectedText,
  bool preferLiteral = false,
}) {
  if (lines.isEmpty || selectedText.trim().isEmpty) return null;

  dom.DocumentFragment parseLine(String html) => html_parser.parseFragment(
    text_utils.stripNonAcronymQuotes(notes.stripInlineNotes(html)),
  );

  final fragment = parseLine(lines.first);
  final slots = <_Slot>[];
  final rawText = StringBuffer();
  _collectSlots(fragment.nodes, slots, rawText);
  final firstLineEnd = rawText.length;
  var lastLineStart = 0;
  final rowGaps = <int>{};
  for (final html in lines.skip(1)) {
    rowGaps.add(rawText.length);
    final gap = dom.Text(' ');
    _collectSlots([gap], slots, rawText);
    fragment.nodes.add(gap);
    lastLineStart = rawText.length;
    final row = parseLine(html);
    _collectSlots(row.nodes, slots, rawText);
    fragment.nodes.addAll(row.nodes.toList());
  }
  if (slots.isEmpty) {
    return null;
  }
  if (lines.length > 1) {
    for (final link in fragment.querySelectorAll('a[href]')) {
      if (safeLinkTarget(link.attributes['href']!, allowBookLinks: true) ==
          null) {
        link.attributes.remove('href');
      }
    }
  }

  final sourceText = rawText.toString();
  // פיסוק גלוי יכול להיות כל הטקסט המסומן בשורת קצה.
  for (final literal in [if (preferLiteral || lines.length > 1) true, false]) {
    String? sliced;
    final ranges = <(int, int)>{};
    final sources = literal
        ? [_MatchKey.from(sourceText, literal: true, rowGaps: rowGaps)]
        : _matchKeys(sourceText, removedQuotes: const {}, rowGaps: rowGaps);
    final selections = literal
        ? [_MatchKey.from(selectedText, literal: true)]
        : _matchKeys(selectedText);
    for (final source in sources) {
      for (final selection in selections) {
        if (selection.key.isEmpty) return null;
        var start = source.key.indexOf(selection.key);
        while (start >= 0) {
          final range = (
            source.offsets[start],
            source.offsets[start + selection.key.length - 1],
          );
          if (range.$1 >= firstLineEnd) break;
          if (range.$2 >= lastLineStart && ranges.add(range)) {
            if (ranges.length > _maxOccurrences) return null;
            final candidate = _buildSlice(
              fragment: fragment,
              slots: slots,
              source: source,
              selection: selection,
              matchStart: start,
              selectedText: selectedText,
            );
            if (candidate == null || (sliced != null && sliced != candidate)) {
              return null;
            }
            sliced = candidate;
          }
          start = source.key.indexOf(selection.key, start + 1);
        }
      }
    }
    if (sliced != null) return sliced;
  }

  return null;
}

List<_MatchKey> _matchKeys(
  String text, {
  Set<int>? removedQuotes,
  Set<int> rowGaps = const {},
}) {
  final current = _MatchKey.from(
    text,
    removedQuotes: removedQuotes,
    rowGaps: rowGaps,
  );
  if (!text.codeUnits.any(text_utils.isRemovablePunctuationUnit)) {
    return [current];
  }
  final joined = _MatchKey.from(
    text,
    joinAtPunctuation: true,
    rowGaps: rowGaps,
  );
  return [current, if (joined.key != current.key) joined];
}

/// כל מופע נחתך מחדש כדי להשוות בין התוצאות, ולכן שורה ארוכה שבה הבחירה
/// חוזרת עשרות פעמים הופכת יקרה. מעבר לתקרה ההתאמה ממילא אינה חד-משמעית.
const _maxOccurrences = 12;

String? _buildSlice({
  required dom.DocumentFragment fragment,
  required List<_Slot> slots,
  required _MatchKey source,
  required _MatchKey selection,
  required int matchStart,
  required String selectedText,
}) {
  final ranges = _mapSelectionToSlots(
    slots: slots,
    source: source,
    selection: selection,
    matchStart: matchStart,
    selectionLength: selectedText.length,
  );
  if (ranges.isEmpty) {
    return null;
  }

  final container = dom.Element.tag('div');
  for (final node in fragment.nodes) {
    final pruned = _prune(node, ranges, selectedText);
    if (pruned != null) {
      container.nodes.add(pruned);
    }
  }

  final sliced = container.innerHtml;
  return sliced.isEmpty ? null : sliced;
}

/// קטע טקסט רציף במסמך, עם מיקומו במחרוזת הטקסט המצטברת.
class _Slot {
  const _Slot(this.node, this.start, this.end);

  final dom.Node node;
  final int start;
  final int end;
}

/// אוסף את קטעי הטקסט לפי סדר המסמך. `<br>` נספר כמעבר שורה, וגוף הערת
/// שוליים מדולג — הקורא מסיר אותו מהתצוגה, ולכן אסור להתאים אליו.
void _collectSlots(
  List<dom.Node> nodes,
  List<_Slot> slots,
  StringBuffer rawText,
) {
  for (final node in nodes) {
    if (node is dom.Text) {
      final data = node.data;
      if (data.isEmpty) continue;
      slots.add(_Slot(node, rawText.length, rawText.length + data.length));
      rawText.write(data);
      continue;
    }

    if (node is! dom.Element) continue;

    if (node.localName == 'br') {
      slots.add(_Slot(node, rawText.length, rawText.length + 1));
      rawText.write('\n');
      continue;
    }

    if (_isFootnoteBody(node)) continue;

    _collectSlots(node.nodes, slots, rawText);
  }
}

bool _isFootnoteBody(dom.Element element) =>
    element.localName == 'i' &&
    (element.attributes['class'] ?? '').contains('footnote');

/// מפתח השוואה שמדמה את מה שהקורא מציג — בלי ניקוד, טעמים ופיסוק, עם
/// רווחים מכווצים ועם שם הוי"ה מוחלף — לצד המיקום המקורי של כל תו.
class _MatchKey {
  const _MatchKey(this.key, this.offsets);

  final String key;
  final List<int> offsets;

  factory _MatchKey.from(
    String text, {
    bool literal = false,
    bool joinAtPunctuation = false,
    Set<int>? removedQuotes,
    Set<int> rowGaps = const {},
  }) {
    // ההחלפה מוחלת על שני צדי ההשוואה, כדי שההתאמה תעבוד בלי תלות בהגדרת
    // "החלפת שמות קדושים". היא שומרת על האורך, ולכן המיקומים נשארים תקפים.
    final replaced = literal ? text : text_utils.replaceHolyNames(text);
    final normalized = replaced.length == text.length ? replaced : text;
    final omittedQuotes =
        removedQuotes ??
        (literal || joinAtPunctuation
            ? const <int>{}
            : text_utils.removedQuoteOffsets(normalized));

    final key = StringBuffer();
    final offsets = <int>[];
    int? pendingSpaceAt;
    int? punctuationAt;
    var previous = 0;

    for (var i = 0; i < normalized.length; i++) {
      final codeUnit = normalized.codeUnitAt(i);
      if (omittedQuotes.contains(i)) continue;
      // פיסוק בין מילים מוצג כרווח כשהפיסוק מוסתר, ולכן גם כאן.
      if (!literal &&
          !joinAtPunctuation &&
          text_utils.isRemovablePunctuationUnit(codeUnit)) {
        punctuationAt ??= i;
        continue;
      }
      if (punctuationAt != null &&
          text_utils.punctuationSeparatesWords(previous, codeUnit)) {
        pendingSpaceAt ??= punctuationAt;
      }
      punctuationAt = null;
      previous = codeUnit;

      if (!literal && _isIgnored(codeUnit)) continue;

      if (literal ? _isWhitespace(codeUnit) : _isSpacing(codeUnit)) {
        // מעבר שורה בבחירה שייך לרווח בין רכיבי השורות, גם כשבקישור
        // שלפניו יש רווח סופי. כך התג נסגר לפני ש-CopyUtils עוטף כל שורה.
        if (pendingSpaceAt == null || rowGaps.contains(i)) pendingSpaceAt = i;
        continue;
      }

      if (pendingSpaceAt != null) {
        if (key.isNotEmpty) {
          key.write(' ');
          offsets.add(pendingSpaceAt);
        }
        pendingSpaceAt = null;
      }

      key.write(normalized[i]);
      offsets.add(i);
    }

    return _MatchKey(key.toString(), offsets);
  }
}

/// תווים שהקורא עשוי להציג כרווח: רווחים ממש, ומפרידי הטקסט המקראי
/// שגם [text_utils.removeVolwels] הופך לרווח.
bool _isSpacing(int codeUnit) =>
    _isWhitespace(codeUnit) ||
    codeUnit == 0x05BE || // מקף
    codeUnit == 0x05C0 || // פסק
    codeUnit == 0x7C; // קו אנכי

bool _isWhitespace(int codeUnit) =>
    codeUnit == 0x20 || // רווח
    codeUnit == 0x09 || // טאב
    codeUnit == 0x0A || // מעבר שורה
    codeUnit == 0x0D || // גרירת שורה
    codeUnit == 0xA0 || // רווח קשיח
    codeUnit == 0x2009; // רווח דק: removeVolwels בולע אותו סביב פסק

/// תווים שהקורא עשוי להשמיט לגמרי: ניקוד וטעמים, וסימני הפיסוק
/// ש-[text_utils.removePunctuation] מסיר.
bool _isIgnored(int codeUnit) {
  if (codeUnit >= 0x0591 && codeUnit <= 0x05C7) {
    return !_isSpacing(codeUnit);
  }

  return codeUnit == 0x21 || // !
      codeUnit == 0x22 || // "
      codeUnit == 0x27 || // '
      codeUnit == 0x2C || // ,
      codeUnit == 0x2D || // -
      codeUnit == 0x2E || // .
      codeUnit == 0x3A || // :
      codeUnit == 0x3B || // ;
      codeUnit == 0x3F || // ?
      codeUnit == 0x05F3 || // ׳
      codeUnit == 0x05F4 || // ״
      codeUnit == 0x2013 || // –
      codeUnit == 0x2014 || // —
      codeUnit == 0x2060; // מחבר מילים (אחרי המקף בצורות שמות הקודש)
}

/// משייך לכל קטע טקסט את הטווח שלו בתוך הבחירה. הטווח נמתח מקצה לקצה
/// הבחירה, כך שפיסוק, ניקוד ורווחים שנשמטו מהמפתח בקצוות אינם נבלעים.
Map<dom.Node, ({int start, int end})> _mapSelectionToSlots({
  required List<_Slot> slots,
  required _MatchKey source,
  required _MatchKey selection,
  required int matchStart,
  required int selectionLength,
}) {
  final ranges = <dom.Node, ({int start, int end})>{};
  final length = selection.key.length;
  var slotIndex = 0;

  for (var i = 0; i < length; i++) {
    final sourceOffset = source.offsets[matchStart + i];
    while (slotIndex < slots.length && sourceOffset >= slots[slotIndex].end) {
      slotIndex++;
    }
    if (slotIndex >= slots.length) break;

    final slot = slots[slotIndex];
    final start = i == 0 ? 0 : selection.offsets[i];
    final end = i + 1 < length ? selection.offsets[i + 1] : selectionLength;
    final existing = ranges[slot.node];
    ranges[slot.node] = (start: existing?.start ?? start, end: end);
  }

  return ranges;
}

dom.Node? _prune(
  dom.Node node,
  Map<dom.Node, ({int start, int end})> ranges,
  String selectedText,
) {
  if (node is dom.Text) {
    final range = ranges[node];
    if (range == null) return null;
    final text = selectedText.substring(range.start, range.end);
    return text.isEmpty ? null : dom.Text(text);
  }

  if (node is! dom.Element) return null;

  if (node.localName == 'br') {
    return ranges.containsKey(node) ? node.clone(false) : null;
  }

  if (_isFootnoteBody(node)) return null;

  final children = <dom.Node>[];
  for (final child in node.nodes) {
    final pruned = _prune(child, ranges, selectedText);
    if (pruned != null) children.add(pruned);
  }
  if (children.isEmpty) return null;

  final clone = node.clone(false);
  clone.nodes.addAll(children);
  return clone;
}

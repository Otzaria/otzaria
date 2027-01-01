import 'dart:typed_data';

import 'package:otzaria_search/otzaria_text.dart' as engine;

import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

final RegExp _whitespaceRun = RegExp(r'\s+');
final RegExp _htmlContextTokens = RegExp(
  r'<[^>]*>|&(?:#x?[0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);',
);

/// תבנית ליטרלית: מקור המחרוזת (לשליחה ל-isolate worker) והרגקס המקומפל
/// (לשימוש ב-isolate הראשי).
class LiteralSearchPattern {
  const LiteralSearchPattern(this.source, this.regExp);

  /// מחרוזת התבנית כפי שבנה אותה המנוע — ניתנת לשליחה בין isolate-ים.
  final String source;

  /// הרגקס המקומפל מ-[source].
  final RegExp regExp;
}

/// מנרמל ניקוד, מפרידים ורווחים בדיוק כמו ניקוי התוכן לחיפוש.
String normalizeLiteralQuery(String query) => _collapse(query).trim();

String _collapse(String query) => utils
    .removeVolwels(utils.removeSearchInvisibles(query))
    .replaceAll(_whitespaceRun, ' ');

/// רווח בתחילת/בסוף [query]: בהתאמה חלקית הוא מעגן את ההתאמה לתחילת/סוף מילה.
({bool start, bool end}) literalQueryWordEdges(String query) {
  final collapsed = _collapse(query);
  if (collapsed.trim().isEmpty) return (start: false, end: false);
  return (start: collapsed.startsWith(' '), end: collapsed.endsWith(' '));
}

/// בודקת שהתאמה בטווח `[start, end)` של `text` עומדת בגבול המילה שהרווח
/// בקצה דורש, ובשאילתה עם פיסוק — שהיא בתוך התאמה ליטרלית.
typedef LiteralEdgeCheck = bool Function(String text, int start, int end);

(String, bool)? _edgeCheckKey;
LiteralEdgeCheck? _edgeCheck;

/// גבולות המילה של המנוע בקצוות של [query] שיש בהם רווח — אותם גבולות של
/// [buildLiteralPattern]; בשאילתה עם פיסוק — הכלה בהתאמת [buildLiteralPattern].
/// `null` כשאין קצה מעוגן ואין פיסוק. [punctuationHidden]: הטקסט המוצג בלי
/// פיסוק, ולכן הפיסוק שבשאילתה אינו יכול להתאים בו.
LiteralEdgeCheck? literalEdgeCheck(
  String query, {
  bool punctuationHidden = false,
}) {
  final key = (query, punctuationHidden);
  if (key == _edgeCheckKey) return _edgeCheck;
  final check = _buildEdgeCheck(query, punctuationHidden);
  _edgeCheckKey = key;
  return _edgeCheck = check;
}

LiteralEdgeCheck? _buildEdgeCheck(String query, bool punctuationHidden) {
  if (!punctuationHidden &&
      _punctuation.hasMatch(normalizeLiteralQuery(query))) {
    return _insideLiteralMatchCheck(query);
  }
  final edges = literalQueryWordEdges(query);
  if (!edges.start && !edges.end) return null;
  final source = _literalSource(normalizeLiteralQuery(query));
  final parts = source == null ? null : _splitWordBoundaryWrapper(source);
  if (parts == null) return null;
  final before = edges.start ? compileLiteralPattern(parts.before) : null;
  final after = edges.end ? compileLiteralPattern(parts.after) : null;
  String? previousText;
  var context = (text: '', offsets: const <int>[]);
  return (text, start, end) {
    if (previousText != text) {
      context = _visibleEdgeContext(text);
      previousText = text;
    }
    final offsets = context.offsets;
    return (before == null ||
            before.matchAsPrefix(
                  context.text,
                  offsets.isEmpty ? start : offsets[start],
                ) !=
                null) &&
        (after == null ||
            after.matchAsPrefix(
                  context.text,
                  offsets.isEmpty ? end : offsets[end],
                ) !=
                null);
  };
}

final RegExp _punctuation = RegExp(
  '[^\\p{L}\\p{M}\\p{N}\\s\'"׳״‘’“”]',
  unicode: true,
);

// תבנית ההדגשה מדלגת על פיסוק כמו `[א*]` ומתאימה לכל "א"; החיפוש דורש אותו.
LiteralEdgeCheck? _insideLiteralMatchCheck(String query) {
  final literal = buildLiteralPattern(query, wholeWord: false)?.regExp;
  if (literal == null) return null;
  String? previousText;
  var context = (text: '', offsets: const <int>[]);
  var found = const <RegExpMatch>[];
  return (text, start, end) {
    if (previousText != text) {
      context = _visibleEdgeContext(text);
      found = literal.allMatches(context.text).toList();
      previousText = text;
    }
    final offsets = context.offsets;
    final from = offsets.isEmpty ? start : offsets[start];
    final to = offsets.isEmpty ? end : offsets[end];
    // ההתאמות אינן חופפות ולכן ממוינות גם לפי סופן.
    var low = 0;
    var high = found.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (found[mid].end < to) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low < found.length && found[low].start <= from;
  };
}

// גבולות נבדקים בטקסט הגלוי; ההדגשה עדיין צריכה offsets של ה-HTML המקורי.
({String text, List<int> offsets}) _visibleEdgeContext(String text) {
  if (!text.contains('<') &&
      !text.contains('&') &&
      utils.removeSearchInvisibles(text) == text) {
    return (text: text, offsets: const []);
  }
  final out = StringBuffer();
  final offsets = Int32List(text.length + 1);
  var raw = 0;
  var visible = 0;
  void copyUntil(int end) {
    while (raw < end) {
      offsets[raw] = visible;
      final c = text.codeUnitAt(raw++);
      if (!utils.isSearchInvisibleUnit(c)) {
        out.writeCharCode(c);
        visible++;
      }
    }
  }

  for (final token in _htmlContextTokens.allMatches(text)) {
    copyUntil(token.start);
    final replacement = token.group(0)!.startsWith('<')
        ? (utils.isSearchBreakingTag(text, token.start) ? ' ' : '')
        : utils.removeSearchInvisibles(
            utils.decodeHtmlEntities(token.group(0)!),
          );
    offsets.fillRange(token.start, token.end, visible);
    out.write(replacement);
    visible += replacement.length;
    raw = token.end;
  }
  copyUntil(text.length);
  offsets[text.length] = visible;
  return (text: out.toString(), offsets: offsets);
}

/// עטיפת גבול-המילה שהמנוע מוסיף סביב הביטוי:
/// `(?<!גבול לפני)(?:ביטוי)(?!גבול אחרי)`. מחזירה את הביטוי בלבד, או `null`
/// אם המבנה אינו מזוהה — ואז החיפוש נשאר בהתאמת מילה שלמה במקום לסרוק
/// בתבנית חתוכה שגויה.
String? stripWordBoundaryWrapper(String source) =>
    _splitWordBoundaryWrapper(source)?.phrase;

({String before, String phrase, String after})? _splitWordBoundaryWrapper(
  String source,
) {
  if (!source.startsWith('(?<!')) return null;

  // מחלקות התווים שבעטיפה אינן מכילות סוגריים, ולכן הסוגר המאזן את הפותח
  // נמצא בספירת עומק פשוטה.
  var depth = 0;
  var lookbehindEnd = -1;
  for (var i = 0; i < source.length; i++) {
    final ch = source[i];
    if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      depth--;
      if (depth == 0) {
        lookbehindEnd = i;
        break;
      }
    }
  }
  if (lookbehindEnd < 0) return null;

  // הגבול הסוגר הוא ה-`(?!` האחרון: `(?!` נוסף מופיע בתוך תבנית תג ה-HTML
  // שבמפריד בין מילות השאילתה, והוא תמיד לפניו.
  final lookaheadStart = source.lastIndexOf('(?!');
  if (lookaheadStart <= lookbehindEnd) return null;

  final phrase = source.substring(lookbehindEnd + 1, lookaheadStart);
  if (phrase.isEmpty) return null;
  return (
    before: source.substring(0, lookbehindEnd + 1),
    phrase: phrase,
    after: source.substring(lookaheadStart),
  );
}

/// [source] שבודקת את הביטוי לפני גבול-המילה שלפניו. ה-lookbehind באורך משתנה
/// יקר בכל מיקום, והביטוי נכשל מהר ברובם; ההתאמות זהות.
String _phraseFirst(String source) {
  final phrase = stripWordBoundaryWrapper(source);
  return phrase == null ? source : '(?=$phrase)$source';
}

final Map<String, LiteralSearchPattern?> _cache = {};

/// אורך השאילתה המינימלי להתאמה בתוך מילה.
const int _minPartialMatchChars = 2;

/// שאילתה ארוכה מזה אינה נחפשת: RegExp מקמפל את התבנית ברקורסיה לפי אורכה,
/// ומ-~2000 תווים ההתאמה הראשונה זורקת FormatException: Stack overflow.
const int _maxQueryChars = 1000;

String? _lastOverlongQuery;
bool _lastOverlongResult = false;

/// שאילתה שהחיפוש בספר דוחה בגלל אורכה. ההדגשה והספירה מדלגות עליה כדי
/// למנוע נרמול מיותר של טקסט ארוך בכל שורת גוף.
bool isOverlongSearchQuery(String query) {
  if (identical(query, _lastOverlongQuery)) return _lastOverlongResult;
  if (query.length <= _maxQueryChars) {
    _lastOverlongQuery = null;
    _lastOverlongResult = false;
    return false;
  }

  final result = normalizeLiteralQuery(query).length > _maxQueryChars;
  _lastOverlongQuery = query;
  _lastOverlongResult = result;
  return result;
}

/// האם החיפוש הליטרלי ל-[query] מתאים גם בתוך מילה. ההדגשה בגוף הספר חייבת
/// לקבל אותו ערך, אחרת אות בודדת מודגשת בתוך מילים שהחיפוש לא מצא.
bool literalPartialWordMatch(String query, {required bool wholeWord}) =>
    !wholeWord && normalizeLiteralQuery(query).length >= _minPartialMatchChars;

const Map<String, String> _finalToRegularLetter = {
  'ך': 'כ',
  'ם': 'מ',
  'ן': 'נ',
  'ף': 'פ',
  'ץ': 'צ',
};

/// הצורה הרגילה של האות הסופית שבסוף [query], כשההתאמה החלקית מתאימה גם לה
/// (ראו [_partialPhrase]); אחרת `null`. ההדגשה בגוף הספר משתמשת באותו כלל,
/// אחרת שורה שברשימת התוצאות אינה מודגשת בספר (#8552).
String? literalPartialRegularLetter(String query) {
  if (literalQueryWordEdges(query).end) return null;
  final q = normalizeLiteralQuery(query);
  return q.isEmpty ? null : _finalToRegularLetter[q[q.length - 1]];
}

/// הביטוי בלי גבולות המילה, חוץ מהקצוות שב-[edges]. אות סופית בסוף שאילתה
/// שסופה פתוח מתאימה גם לצורה הרגילה: "מלך" מוצא את "המלכים".
String? _partialPhrase(
  String q,
  String source,
  ({bool start, bool end}) edges,
) {
  final parts = _splitWordBoundaryWrapper(source);
  if (parts == null) return null;
  var phrase = parts.phrase;
  final regular = edges.end ? null : _finalToRegularLetter[q[q.length - 1]];
  if (regular != null) {
    final altSource = _literalSource('${q.substring(0, q.length - 1)}$regular');
    final altPhrase = altSource == null
        ? null
        : stripWordBoundaryWrapper(altSource);
    if (altPhrase != null) phrase = '(?:$phrase|$altPhrase)';
  }
  if (!edges.start) return edges.end ? '$phrase${parts.after}' : phrase;
  return '(?=$phrase)${parts.before}$phrase${edges.end ? parts.after : ''}';
}

/// תבנית המנוע ל-[query], שבה כל כינוי נתמך מתאים גם לכתיב המקורי — כל מופע
/// בנפרד, לפי אותו זיהוי של החיפוש הכללי.
String? _literalSource(String query) {
  var source = engine.generateLiteralHighlightPattern(query);
  for (final placeholderWord in utils.holyNamePlaceholders) {
    if (source == null) return null;
    source = _withHolyNameFor(query, source, placeholderWord);
  }
  return source;
}

/// [source] שבה כל מופע של [placeholderWord] שהוא מילה בפני עצמה מתאים גם
/// לכתיב המקורי שלו.
String _withHolyNameFor(String query, String source, String placeholderWord) {
  if (!query.contains(placeholderWord)) return source;
  // מיקומי המקור משמרים את המיפוי גם כשהטוקנייזר משמיט כתיב שבסוגריים.
  final expandableOffsets = {
    for (final span in engine.queryWordSpans(query))
      if (utils.holyNameForPlaceholderWord(span.word) != null)
        for (final match in placeholderWord.allMatches(
          query.substring(span.start, span.end),
        ))
          span.start + match.start,
  };
  final isPlaceholderWord = [
    for (final match in placeholderWord.allMatches(query))
      expandableOffsets.contains(match.start),
  ];
  final placeholder = _wordPhrase(placeholderWord);
  final name = _wordPhrase(utils.holyNameForPlaceholderWord(placeholderWord)!);
  final parts = placeholder == null
      ? const <String>[]
      : source.split(placeholder);
  if (name == null || parts.length - 1 != isPlaceholderWord.length) {
    return source;
  }
  final buffer = StringBuffer(parts.first);
  for (var i = 0; i < isPlaceholderWord.length; i++) {
    buffer.write(isPlaceholderWord[i] ? '(?:$placeholder|$name)' : placeholder);
    buffer.write(parts[i + 1]);
  }
  return buffer.toString();
}

/// תבנית המילה בלי גבולות ובלי עטיפת `(?:…)` של הביטוי — כפי שהיא מופיעה
/// בתוך תבנית של שאילתה ארוכה יותר.
String? _wordPhrase(String word) {
  final source = engine.generateLiteralHighlightPattern(word);
  final phrase = source == null ? null : stripWordBoundaryWrapper(source);
  if (phrase == null || !phrase.startsWith('(?:') || !phrase.endsWith(')')) {
    return null;
  }
  return phrase.substring(3, phrase.length - 1);
}

/// בונה (עם קאש) תבנית ליטרלית לשאילתה, לאחר נרמול.
/// מחזיר `null` לשאילתה ריקה/רק-רווחים, או ארוכה מ-[_maxQueryChars].
///
/// [wholeWord] `false` מסיר את גבולות המילה, כך ש"שמים" מתאים גם בתוך "השמים";
/// רווח בקצה השאילתה משאיר את הגבול שבאותו צד (ראו [literalQueryWordEdges]).
/// שאילתה של תו אחד נשארת במילים שלמות: בתוך מילה היא מתאימה כמעט לכל דבר.
LiteralSearchPattern? buildLiteralPattern(
  String query, {
  bool wholeWord = true,
}) {
  final q = normalizeLiteralQuery(query);
  final partial = literalPartialWordMatch(query, wholeWord: wholeWord);
  final edges = partial
      ? literalQueryWordEdges(query)
      : (start: false, end: false);
  final cacheKey =
      '${partial ? 'p' : 'w'}${edges.start ? '<' : ''}${edges.end ? '>' : ''}|$q';
  if (_cache.containsKey(cacheKey)) return _cache[cacheKey];

  // בונים לפני עדכון ה-cache: אם המנוע זורק, ה-cache נשאר עקבי ולא מקבל
  // רשומה חלקית לשאילתה החדשה.
  LiteralSearchPattern? result;
  if (q.isNotEmpty && q.length <= _maxQueryChars) {
    final source = _literalSource(q);
    if (source != null) {
      final effective = partial
          ? (_partialPhrase(q, source, edges) ?? source)
          : _phraseFirst(source);
      try {
        result = LiteralSearchPattern(
          effective,
          compileLiteralPattern(effective),
        );
      } on FormatException {
        // תבנית חתוכה שאינה מתקמפלת — נסיגה לתבנית המלאה של המנוע.
        result = LiteralSearchPattern(source, compileLiteralPattern(source));
      }
    }
  }

  if (_cache.length >= 16) _cache.clear();
  _cache[cacheKey] = result;
  return result;
}

/// מקמפל תבנית ליטרלית ממקור מחרוזת. בטוח ל-isolate worker — אינו קורא למנוע.
RegExp compileLiteralPattern(String source) =>
    RegExp(source, caseSensitive: false, unicode: true);

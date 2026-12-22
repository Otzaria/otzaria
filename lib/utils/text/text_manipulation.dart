import 'dart:collection';
import 'package:otzaria/search/models/search_engine_types.dart'
    show HighlightPattern;
import 'package:seforim_search/seforim_search.dart'
    show
        UserRegexKind,
        HighlightMatcher,
        HighlightMatch,
        generateHighlightPattern,
        generateSmartHighlightPattern,
        splitQueryWords;
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/utils/many_listener_value_notifier.dart';
import 'package:otzaria/search/models/search_match_policy.dart';
import 'package:otzaria/theme/search_highlight_css.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart'
    show LiteralEdgeCheck, literalEdgeCheck;
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/search/seforim/seforim_highlight.dart';

/// תגי שבירה — מוצגים כמעבר שורה/גבול בלוק ולכן הופכים לרווח ולא נמחקים,
/// אחרת מילים משני צדי `<br>` נדבקות (כמו strip_html_for_indexing במנוע).
/// sup/sub (קבוצה 1) שוברים רק דרך [_breakingTagAt].
final RegExp _breakingTagStripper = RegExp(
  r'</?(?:address|article|aside|blockquote|br|caption|center|dd|div|dl|dt'
  r'|figcaption|figure|footer|h[1-6]|header|hr|li|main|nav|ol|p|pre|section'
  r'|table|tbody|td|tfoot|th|thead|tr|ul|(su[bp]))(?:[^>a-zA-Z0-9][^>]*)?>',
  caseSensitive: false,
);

final RegExp _footnoteMarkerWord = RegExp(
  r'\bfootnote-marker\b',
  caseSensitive: false,
);

/// sup/sub מפרידים, חוץ מאות תלויה במילה; ההקשר נבדק במקור המלא.
Match? _breakingTagAt(String text, int lt) {
  final tag = _breakingTagStripper.matchAsPrefix(text, lt);
  if (tag == null || tag[1] == null) return tag;
  var openLt = lt;
  var openGt = tag.end - 1;
  if (text.codeUnitAt(lt + 1) == 0x2F) {
    var i = _scriptContextEnd(text, lt);
    if (i == 0 || !_isScriptLetter(text.codeUnitAt(i - 1))) return tag;
    i = _scriptFormattingEnd(text, i - 1);
    if (i == 0 || text.codeUnitAt(i - 1) != 0x3E) return tag;
    openGt = i - 1;
    openLt = text.lastIndexOf('<', openGt);
    if (openLt < 0 || text.indexOf('>', openLt) != openGt) return tag;
  }
  return _isHangingLetterTag(text, openLt, openGt) ? null : tag;
}

Match? _displayBreakingTagAt(String text, int lt) {
  final tag = _breakingTagStripper.matchAsPrefix(text, lt);
  return tag?[1] == null ? tag : null;
}

/// גבול מילה לוגי לחיפוש, בלי לשנות את טקסט התצוגה או עוגני המקור.
bool isSearchBreakingTag(String text, int lt) =>
    _breakingTagAt(text, lt) != null;

int _scriptFormattingStart(String text, int i) {
  while (i < text.length) {
    if (isSearchInvisibleUnit(text.codeUnitAt(i))) {
      i++;
      continue;
    }
    if (text.codeUnitAt(i) != 0x3C) break;
    final gt = text.indexOf('>', i + 1);
    if (gt < 0 || _breakingTagStripper.matchAsPrefix(text, i) != null) break;
    i = gt + 1;
  }
  return i;
}

int _scriptFormattingEnd(String text, int i) {
  while (i > 0) {
    if (isSearchInvisibleUnit(text.codeUnitAt(i - 1))) {
      i--;
      continue;
    }
    if (text.codeUnitAt(i - 1) != 0x3E) break;
    final lt = text.lastIndexOf('<', i - 1);
    if (lt < 0 ||
        text.indexOf('>', lt) != i - 1 ||
        _breakingTagStripper.matchAsPrefix(text, lt) != null) {
      break;
    }
    i = lt;
  }
  return i;
}

int _scriptContextStart(String text, int i) {
  while (true) {
    final before = i;
    i = _scriptFormattingStart(text, i);
    while (i < text.length && _isWordMark(text.codeUnitAt(i))) {
      i++;
    }
    if (before == i) return i;
  }
}

int _scriptContextEnd(String text, int i) {
  while (true) {
    final before = i;
    i = _scriptFormattingEnd(text, i);
    while (i > 0 && _isWordMark(text.codeUnitAt(i - 1))) {
      i--;
    }
    if (before == i) return i;
  }
}

bool _isHangingLetterTag(String text, int lt, int gt) {
  if (text.codeUnitAt(lt + 1) == 0x2F) return false;
  final nameEnd = _tagNameEnd(text, lt + 1, gt);
  if (nameEnd < 0 || _footnoteMarkerWord.hasMatch(text.substring(lt + 1, gt))) {
    return false;
  }
  final before = _scriptContextEnd(text, lt);
  if (before == 0 || !_isScriptLetter(text.codeUnitAt(before - 1))) {
    return false;
  }
  var i = _scriptFormattingStart(text, gt + 1);
  if (i == text.length || !_isScriptLetter(text.codeUnitAt(i))) return false;
  i = _scriptContextStart(text, i + 1);
  if (!text.startsWith('</', i)) return false;
  final closeGt = text.indexOf('>', i + 2);
  if (closeGt < 0) return false;
  final closeNameEnd = _tagNameEnd(text, i + 2, closeGt);
  if (closeNameEnd < 0 ||
      text.substring(i + 2, closeNameEnd).toLowerCase() !=
          text.substring(lt + 1, nameEnd).toLowerCase()) {
    return false;
  }
  final after = _scriptContextStart(text, closeGt + 1);
  return after < text.length && _isScriptLetter(text.codeUnitAt(after));
}

/// סוף שם תג ASCII, באותו תחביר של סורק המנוע.
int _tagNameEnd(String text, int start, int gt) {
  var i = start;
  while (i < gt) {
    final c = text.codeUnitAt(i);
    final lower = c | 0x20;
    if (!((c >= 0x30 && c <= 0x39) || (lower >= 0x61 && lower <= 0x7A))) break;
    i++;
  }
  return i > start && i - start <= 10 ? i : -1;
}

bool _isWordMark(int c) =>
    _isAttachedMark(c) || (c >= 0x0300 && c <= 0x036F) || c == 0xFB1E;

/// תווים שקופים שהטוקנייזר משמיט משני שדות הטקסט.
bool isSearchInvisibleUnit(int c) =>
    (c >= 0x200B && c <= 0x200F) ||
    (c >= 0x202A && c <= 0x202E) ||
    (c >= 0x2066 && c <= 0x2069) ||
    c == 0xFEFF ||
    c == 0x034F ||
    c == 0xFB1E;

final RegExp _searchInvisibles = RegExp(
  r'[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF\u034F\uFB1E]',
);

String removeSearchInvisibles(String text) =>
    text.replaceAll(_searchInvisibles, '');

/// ניקוד וטעמים, בלי מקף, פסק, סוף פסוק ונון הפוכה.
bool _isAttachedMark(int c) =>
    c >= 0x0591 &&
    c <= 0x05C7 &&
    c != 0x05BE &&
    c != 0x05C0 &&
    c != 0x05C3 &&
    c != 0x05C6;

/// אות עברית, או presentation form שמתקפלת לאות אחת עם סימנים.
bool _isScriptLetter(int c) =>
    (c >= 0x05D0 && c <= 0x05EA) ||
    c == 0xFB1D ||
    (c >= 0xFB20 && c <= 0xFB28) ||
    (c >= 0xFB2A &&
        c <= 0xFB4E &&
        c != 0xFB37 &&
        c != 0xFB3D &&
        c != 0xFB3F &&
        c != 0xFB42 &&
        c != 0xFB45);

/// ישות HTML — שמית או מספרית (עשרונית/הקסדצימלית).
final RegExp _htmlEntity = RegExp(r'&(#x?[0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);');

/// ישויות רווח מפוענחות לרווח רגיל ולא ל-NBSP, כדי שיכווצו ככל רווח אחר.
const Map<String, String> _namedEntities = {
  'nbsp': ' ',
  'thinsp': ' ',
  'ensp': ' ',
  'emsp': ' ',
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'hellip': '…',
  'ndash': '–',
  'mdash': '—',
  'laquo': '«',
  'raquo': '»',
  'middot': '·',
};

/// מפענח ישויות HTML כפי שמנוע ה-HTML מציג אותן; ישות לא מוכרת נמחקת.
String decodeHtmlEntities(String text) {
  if (!text.contains('&')) return text;
  return text.replaceAllMapped(_htmlEntity, (match) {
    final body = match[1]!;
    if (body.startsWith('#')) {
      final isHex = body[1] == 'x' || body[1] == 'X';
      final code = int.tryParse(
        body.substring(isHex ? 2 : 1),
        radix: isHex ? 16 : 10,
      );
      if (code == null || code < 0x20 || code > 0x10FFFF) return '';
      return String.fromCharCode(code);
    }
    return _namedEntities[body.toLowerCase()] ?? '';
  });
}

final RegExp _htmlWhitespaceEntities = RegExp(
  r'&(nbsp|thinsp|ensp|emsp);',
  caseSensitive: false,
);

/// ממיר ישויות רווח לצורה שההדגשה מזהה, בלי לשנות תגיות או ישויות תוכן.
String normalizeHtmlWhitespaceEntities(String text) {
  return text.replaceAll(_htmlWhitespaceEntities, ' ');
}

/// רגקס להסרת ניקוד וטעמים.
final RegExp _vowelsAndCantillation = RegExp(r'[֑-ׇ]');

/// רגקס בסיסי לזיהוי שם הקודש (יהוה) עם ניקוד.
///
/// הסינון של מקרים כמו "ויגביהוהו" מתבצע בקוד, כדי שנוכל להתעלם מסימני
/// ניקוד וטעמים שלפני השם בלי לפספס מקרים כמו "לַֽיהֹוָֽה".
final RegExp _holyName = RegExp(
  r"י([\p{Mn}]*)ה([\p{Mn}]*)ו([\p{Mn}]*)ה([\p{Mn}]*)",
  unicode: true,
);

/// הפענוח אחרי הסרת התגים — אחרת `&lt;b&gt;` היה הופך ל-`<b>` ונמחק כתגית.
/// תגי שבירה הופכים לרווח; תגי inline נמחקים נטו (`מי<b>לה` — מילה אחת).
String stripHtmlIfNeeded(String text) {
  if (!text.contains('<')) return decodeHtmlEntities(text);
  return decodeHtmlEntities(
    removeHtmlTags(_replaceBreakingTags(text, _displayBreakingTagAt)),
  );
}

/// מסיר HTML לפי גבולות המילים של המנוע; תווי כיווניות אינם תוכן לחיפוש.
String stripHtmlForSearch(String text) => removeSearchInvisibles(
  decodeHtmlEntities(
    text.contains('<')
        ? removeHtmlTags(_replaceBreakingTags(text, _breakingTagAt))
        : text,
  ),
);

/// מחליף ברווח את תגי השבירה ([_breakingTagAt]), ובודק רק במקומות `<`.
String _replaceBreakingTags(String text, Match? Function(String, int) tagAt) {
  StringBuffer? out;
  var copied = 0;
  var i = text.indexOf('<');
  while (i >= 0) {
    final tag = tagAt(text, i);
    if (tag == null) {
      i = text.indexOf('<', i + 1);
      continue;
    }
    (out ??= StringBuffer())
      ..write(text.substring(copied, i))
      ..write(' ');
    copied = tag.end;
    i = text.indexOf('<', copied);
  }
  return out == null ? text : (out..write(text.substring(copied))).toString();
}

/// כמו `replaceAll(RegExp(r'<[^>]*>'), '')`: כל `<` נמחק עד ה-`>` הקרוב.
String removeHtmlTags(String text) {
  final out = StringBuffer();
  var copied = 0;
  var i = text.indexOf('<');
  while (i >= 0) {
    final close = text.indexOf('>', i + 1);
    if (close < 0) break;
    out.write(text.substring(copied, i));
    copied = close + 1;
    i = text.indexOf('<', copied);
  }
  return (out..write(text.substring(copied))).toString();
}

/// כמו [stripHtmlIfNeeded], אך ממיר תגי <br> למעבר שורה אמיתי לפני הסרת התגים,
/// כדי שטקסט המוצג ב-Text רגיל ישמור על מבנה השורות במקום להידחס לרצף.
String stripHtmlPreservingBreaks(String text) {
  final withBreaks = text.replaceAll(
    RegExp(r'<br\s*/?>', caseSensitive: false),
    '\n',
  );
  return stripHtmlIfNeeded(withBreaks);
}

/// כמו `replaceAll(RegExp(r'\s+'), ' ')` בלי regex, ובלי העתקה כשאין מה
/// לכווץ — רץ על כל שורות הספר בחיפוש הראשון ועל כל קטע מוצג.
String collapseWhitespace(String s) {
  StringBuffer? out;
  var copied = 0;
  for (var i = 0; i < s.length; i++) {
    if (!_isRegExpSpace(s.codeUnitAt(i))) continue;
    var end = i + 1;
    while (end < s.length && _isRegExpSpace(s.codeUnitAt(end))) {
      end++;
    }
    if (end - i > 1 || s.codeUnitAt(i) != 0x20) {
      (out ??= StringBuffer())
        ..write(s.substring(copied, i))
        ..write(' ');
      copied = end;
    }
    i = end - 1;
  }
  if (out == null) return s;
  out.write(s.substring(copied));
  return out.toString();
}

/// התווים ש-`\s` של RegExp מתאים להם.
bool _isRegExpSpace(int c) => c <= 0x20
    ? c == 0x20 || (c >= 0x09 && c <= 0x0D)
    : c == 0xA0 ||
          (c >= 0x1680 &&
              (c == 0x1680 ||
                  (c >= 0x2000 && c <= 0x200A) ||
                  c == 0x2028 ||
                  c == 0x2029 ||
                  c == 0x202F ||
                  c == 0x205F ||
                  c == 0x3000 ||
                  c == 0xFEFF));

final RegExp _nonLatin1 = RegExp(r'[\u0100-\uFFFF]');

/// מקף, פסק ו-| הופכים לרווח; ניקוד וטעמים (U+0591–U+05C7) נמחקים.
/// קלט נקי מוחזר ללא העתקה; ניקוי נעשה על יחידות הקוד בלי מחרוזות ביניים.
String removeVolwels(String s) {
  // ב-Latin1 אין ניקוד עברי; החלפה מובנית חוסכת סריקה והעתקה ב-Dart.
  if (!_nonLatin1.hasMatch(s)) return s.replaceAll('|', ' ');

  var firstChange = 0;
  while (firstChange < s.length) {
    final c = s.codeUnitAt(firstChange);
    if (c == 0x7C || (c >= 0x0591 && c <= 0x05C7)) break;
    firstChange++;
  }
  if (firstChange == s.length) return s;

  final units = Uint16List(s.length);
  var n = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x05BE || c == 0x05C0 || c == 0x7C) {
      units[n++] = 0x20;
    } else if (c < 0x0591 || c > 0x05C7) {
      units[n++] = c;
    }
  }
  return String.fromCharCodes(units, 0, n);
}

bool _isNikudMark(int c) =>
    (c >= 0x05B0 && c <= 0x05BC) ||
    c == 0x05BF ||
    c == 0x05C1 ||
    c == 0x05C2 ||
    c == 0x05C4 ||
    c == 0x05C5 ||
    c == 0x05C7;

/// מסיר ניקוד בלבד ומשאיר את הטעמים במקומם: נקודות התנועה, דגש, רפה, נקודות
/// שי"ן/שי"ן ו-U+05C7. מקף, פסק, מתג וסוף פסוק נשארים — הם שייכים לטעמים.
String removeNikudOnly(String s) {
  if (!_nonLatin1.hasMatch(s)) return s;
  var firstChange = 0;
  while (firstChange < s.length && !_isNikudMark(s.codeUnitAt(firstChange))) {
    firstChange++;
  }
  if (firstChange == s.length) return s;

  final units = Uint16List(s.length);
  var n = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (_isNikudMark(c)) continue;
    units[n++] = c;
  }
  return String.fromCharCodes(units, 0, n);
}

/// מסיר את מה שהמנוע מסיר מהטקסט הרגיל: ניקוד וטעמים, בלי מקף, פסק, סוף פסוק ונ' הפוכה.
String removeAttachedMarks(String s) => s.replaceAll(_attachedMarks, '');

final RegExp _attachedMarks = RegExp(
  r'[\u0591-\u05BD\u05BF\u05C1\u05C2\u05C4\u05C5\u05C7]',
);

/// מסיר ניקוד ו/או טעמים לפי שני הדגלים — הכניסה האחידה של כל המסלולים
/// (תצוגה, העתקה, ייצוא). שניהם יחד = [removeVolwels], כדי לשמור על
/// ההתנהגות המוכרת של "הסר הכול".
String removeMarks(String s, {required bool nikud, required bool teamim}) {
  if (nikud && teamim) return removeVolwels(s);
  if (teamim) return removeTeamim(s);
  if (nikud) return removeNikudOnly(s);
  return s;
}

final RegExp _htmlBreak = RegExp(r'<br\s*/?>', caseSensitive: false);

final RegExp _carriageReturn = RegExp(r'\r\n?');

/// מקום ה-`.` או ה-`:` שאחריהם רק רווחים עד סוף [s] — כמו `[.:](\s*)$`,
/// אבל נבדק מהסוף במקום לסרוק את כל השורה.
int? _trailingAllowedPunctuation(String s) {
  var i = s.length - 1;
  while (i >= 0 && _isRegExpSpace(s.codeUnitAt(i))) {
    i--;
  }
  if (i < 0) return null;
  final c = s.codeUnitAt(i);
  return c == 0x2E || c == 0x3A ? i : null;
}

/// `!:;.,?-—–` — הפיסוק ש-[removePunctuation] מסיר, בלי הגרשיים.
bool isRemovablePunctuationUnit(int c) =>
    c == 0x21 ||
    c == 0x3A ||
    c == 0x3B ||
    c == 0x2E ||
    c == 0x2C ||
    c == 0x3F ||
    c == 0x2D ||
    c == 0x2014 ||
    c == 0x2013;

bool _isWordLetterUnit(int c) =>
    (c >= 0x05D0 && c <= 0x05F2) ||
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x41 && c <= 0x5A);

/// האם פיסוק שהוסר בין [before] ל-[after] (התווים הגלויים שמשני צדיו) מפריד
/// בין מילים — אז הוא מוצג כרווח, אחרת "אסירי-חשק" נדבק ל"אסיריחשק".
/// המיפוי של בחירה למקור (html_slice, עיגון הערות) חייב להכריע באותו כלל.
bool punctuationSeparatesWords(int before, int after) =>
    (_isWordLetterUnit(after) || after == 0x28 || after == 0x5B) &&
    (_isWordLetterUnit(before) ||
        (before >= 0x0591 && before <= 0x05C7 && !_isSpacingMark(before)) ||
        before == 0x27 ||
        before == 0x05F3 ||
        before == 0x29 ||
        before == 0x5D);

bool _isSpacingMark(int c) =>
    c == 0x05BE || c == 0x05C0 || c == 0x05C3 || c == 0x05C6;

/// התו הגלוי הראשון מ-[from] והאינדקס שלו, בדילוג על תגים ופיסוק; 0 בסוף.
(int, int) _nextVisibleUnit(String s, int from) {
  for (var i = from; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (isRemovablePunctuationUnit(c)) continue;
    if (c == 0x3C) {
      final close = s.indexOf('>', i);
      if (close < 0) return (0, s.length);
      i = close;
      continue;
    }
    if (c == 0x26) {
      final entity = _htmlEntity.matchAsPrefix(s, i);
      if (entity != null) {
        final decoded = decodeHtmlEntities(entity.group(0)!);
        return (decoded.isEmpty ? 0 : decoded.codeUnitAt(0), i);
      }
    }
    return (c, i);
  }
  return (0, s.length);
}

/// הסרת סימני פיסוק מטקסט
/// מסיר !:;.,?-— חוץ מ . או : בסוף הקטע; פיסוק שבין שתי מילים הופך לרווח
/// מסיר " ״ אלא כשזה ראשי תיבות (אות אחת אחרי הגרשיים עד גבול מילה)
/// מסיר מעבר שורה אם אין . או : בסוף השורה המקורית
String removePunctuation(String text) {
  if (text.isEmpty) return text;

  final hadHtmlBreaks = _htmlBreak.hasMatch(text);
  // סריקת RegExp של \r איטית גם כשאין התאמה, ורוב הטקסט בלי \r.
  var normalizedText = text.contains('\r')
      ? text.replaceAll(_carriageReturn, '\n')
      : text;
  if (hadHtmlBreaks) {
    normalizedText = normalizedText.replaceAll(_htmlBreak, '\n');
  }

  final lines = normalizedText.split('\n');
  final processedLines = <String>[];
  final originalEndsWithAllowed = <bool>[];

  for (final line in lines) {
    if (line.trim().isEmpty) {
      processedLines.add(line);
      originalEndsWithAllowed.add(true);
      continue;
    }

    final endsWithAllowed = _trailingAllowedPunctuation(line) != null;
    originalEndsWithAllowed.add(endsWithAllowed);

    if (isHeadingLine(line.trim())) {
      processedLines.add(line);
      continue;
    }

    // הגרשיים מוכרעים לפני הסרת הפיסוק — אחרת ב-'רש"י,ובגמ' הפסיק נמחק,
    // ראשי התיבות נדבקים למילה הבאה ונראים כמירכאות ציטוט.
    String processed = stripNonAcronymQuotes(line);

    final lastAllowedPunctuationIndex = _trailingAllowedPunctuation(processed);

    // תגי HTML נשמרים בשלמותם כדי שפיסוק בתוך href לא ישבור קישורים.
    final buffer = StringBuffer();
    var parenDepth = 0;
    var inTag = false;
    var previous = 0; // התו הגלוי האחרון שנכתב
    var previousWasLiteralSpace = false;
    // רצף פיסוק חולק תוצאת מבט קדימה, גם כשלא נוסף רווח.
    var nextVisible = (0, -1);
    var skipSpaceAt = -1;
    // יחידות קוד ולא processed[i]: אחרת כל תו מקצה מחרוזת חדשה.
    for (var i = 0; i < processed.length; i++) {
      final ch = processed.codeUnitAt(i);

      if (inTag) {
        buffer.writeCharCode(ch);
        if (ch == 0x3E) inTag = false; // >
        continue;
      }

      if (ch == 0x3C) {
        // <
        inTag = true;
        buffer.writeCharCode(ch);
        continue;
      }

      if (i == skipSpaceAt && previousWasLiteralSpace) continue;

      // ישות HTML עוברת כמכלול - אחרת ה-";" שלה נמחק כפיסוק והישות מוצגת
      // כטקסט גלוי (למשל "&thinsp" סביב פסק בתנ"ך).
      if (ch == 0x26) {
        final entity = _htmlEntity.matchAsPrefix(processed, i);
        if (entity != null) {
          final decoded = decodeHtmlEntities(entity.group(0)!);
          if (decoded.isNotEmpty) {
            previous = decoded.codeUnitAt(decoded.length - 1);
          }
          previousWasLiteralSpace = false;
          buffer.write(entity.group(0));
          i = entity.end - 1;
          continue;
        }
      }

      if (ch == 0x28) {
        // (
        parenDepth++;
        buffer.writeCharCode(ch);
        previous = ch;
        previousWasLiteralSpace = false;
        continue;
      }

      if (ch == 0x29) {
        // )
        if (parenDepth > 0) {
          parenDepth--;
        }
        buffer.writeCharCode(ch);
        previous = ch;
        previousWasLiteralSpace = false;
        continue;
      }

      final isAllowedAtEnd = ch == 0x2E || ch == 0x3A; // . :

      if ((parenDepth > 0 && isAllowedAtEnd) ||
          (isAllowedAtEnd &&
              lastAllowedPunctuationIndex != null &&
              i >= lastAllowedPunctuationIndex)) {
        buffer.writeCharCode(ch);
        previous = ch;
        previousWasLiteralSpace = false;
        continue;
      }

      if (isRemovablePunctuationUnit(ch)) {
        if (i >= nextVisible.$2) {
          nextVisible = _nextVisibleUnit(processed, i + 1);
        }
        if (punctuationSeparatesWords(previous, nextVisible.$1)) {
          buffer.writeCharCode(0x20);
          previous = 0x20;
          previousWasLiteralSpace = true;
        } else if (previousWasLiteralSpace &&
            nextVisible.$2 < processed.length &&
            processed.codeUnitAt(nextVisible.$2) == 0x20) {
          // מכווצים רק רווחים רגילים; ישויות ורווחים מיוחדים עשויים לשנות פריסה.
          skipSpaceAt = nextVisible.$2;
        }
        continue;
      }

      buffer.writeCharCode(ch);
      previous = ch;
      previousWasLiteralSpace = ch == 0x20;
    }
    processed = buffer.toString();

    processedLines.add(processed);
  }

  final finalResult = StringBuffer();
  bool lastCharWasNewline = false;
  bool lastCharWasSpace = false;

  for (int i = 0; i < processedLines.length; i++) {
    final line = processedLines[i];
    final shouldKeepNewline =
        originalEndsWithAllowed[i] ||
        isHeadingLine(line) ||
        (i < processedLines.length - 1 && isHeadingLine(processedLines[i + 1]));

    if (line.trim().isEmpty) {
      if (finalResult.isNotEmpty) {
        finalResult.write('\n');
        lastCharWasNewline = true;
        lastCharWasSpace = false;
      }
      finalResult.write(line);
      if (i < processedLines.length - 1) {
        finalResult.write('\n');
        lastCharWasNewline = true;
        lastCharWasSpace = false;
      }
      continue;
    }

    if (finalResult.isNotEmpty && !lastCharWasNewline && !lastCharWasSpace) {
      finalResult.write(' ');
      lastCharWasSpace = true;
      lastCharWasNewline = false;
    }

    finalResult.write(line);
    lastCharWasNewline = false;
    lastCharWasSpace = false;

    if (shouldKeepNewline && i < processedLines.length - 1) {
      finalResult.write('\n');
      lastCharWasNewline = true;
    }
  }

  final result = finalResult.toString();
  if (!hadHtmlBreaks) {
    return result;
  }
  return result.replaceAll('\n', '<br>');
}

final RegExp _quoteContextTokens = RegExp(
  r"""<(?:[^'">]|"[^"]*"|'[^']*')*>"""
  '|${_htmlEntity.pattern}|["״]',
);

/// `[א-תa-zA-Z]` על יחידת קוד: נבדק לכל גרשיים, בלי מחרוזת ו-RegExp לתו.
@visibleForTesting
bool isAcronymLetterUnit(int c) =>
    (c >= 0x05D0 && c <= 0x05EA) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x41 && c <= 0x5A);

/// `[!:;.,?\-—–\x00]` על יחידת קוד.
@visibleForTesting
bool isQuoteAdjacentPunctuationUnit(int c) =>
    c == 0x21 ||
    c == 0x3A ||
    c == 0x3B ||
    c == 0x2E ||
    c == 0x2C ||
    c == 0x3F ||
    c == 0x2D ||
    c == 0x2014 ||
    c == 0x2013 ||
    c == 0x00;

final RegExp _htmlTagName = RegExp(r'^<\s*(/?)\s*([a-zA-Z][a-zA-Z0-9:-]*)');
const Set<String> _voidHtmlTags = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};

/// מסיר מירכאות ציטוט לפי הטקסט הגלוי, תוך שימור תגים וישויות.
String stripNonAcronymQuotes(String text) {
  final removed = removedQuoteOffsets(text);
  if (removed.isEmpty) return text;
  final result = StringBuffer();
  var lastEnd = 0;
  for (final offset in removed) {
    result.write(text.substring(lastEnd, offset));
    lastEnd = offset + 1;
  }
  return (result..write(text.substring(lastEnd))).toString();
}

/// מיקומי מירכאות שהסתרת הפיסוק משמיטה, לשימור המיפוי אל הטקסט הגולמי.
Set<int> removedQuoteOffsets(String text) {
  if (!text.contains('"') && !text.contains('״')) return const {};

  final contextBuffer = StringBuffer();
  final quotes = <({int source, int context})>[];
  final openTags = <String>[];
  final quoteCountsByTagDepth = <int>[0];
  var deepestQuoteTagDepth = 0;
  var lastEnd = 0;
  for (final match in _quoteContextTokens.allMatches(text)) {
    contextBuffer.write(removeVolwels(text.substring(lastEnd, match.start)));
    final token = match.group(0)!;
    if (token.startsWith('<')) {
      final isBreakingTag = _breakingTagAt(text, match.start) != null;
      final tag = _htmlTagName.firstMatch(token);
      if (tag != null) {
        final name = tag.group(2)!.toLowerCase();
        if (tag.group(1) == '/') {
          final openTagIndex = openTags.lastIndexOf(name);
          if (openTagIndex >= 0) {
            openTags.removeRange(openTagIndex, openTags.length);
            final newDepth = openTags.length;
            if (deepestQuoteTagDepth > newDepth) {
              if (!isBreakingTag) contextBuffer.write('\x00');
              for (
                var depth = newDepth + 1;
                depth < quoteCountsByTagDepth.length;
                depth++
              ) {
                quoteCountsByTagDepth[depth] = 0;
              }
              deepestQuoteTagDepth = newDepth;
              while (deepestQuoteTagDepth > 0 &&
                  quoteCountsByTagDepth[deepestQuoteTagDepth] == 0) {
                deepestQuoteTagDepth--;
              }
            }
          }
        } else if (!_voidHtmlTags.contains(name) && !token.endsWith('/>')) {
          openTags.add(name);
          while (quoteCountsByTagDepth.length <= openTags.length) {
            quoteCountsByTagDepth.add(0);
          }
        }
      }
      if (isBreakingTag) {
        contextBuffer.write(' ');
      }
    } else if (token.startsWith('&')) {
      contextBuffer.write(removeVolwels(decodeHtmlEntities(token)));
    } else {
      quotes.add((source: match.start, context: contextBuffer.length));
      contextBuffer.write(token);
      final depth = openTags.length;
      quoteCountsByTagDepth[depth]++;
      if (depth > deepestQuoteTagDepth) deepestQuoteTagDepth = depth;
    }
    lastEnd = match.end;
  }
  if (quotes.isEmpty) return const {};
  contextBuffer.write(removeVolwels(text.substring(lastEnd)));
  final context = contextBuffer.toString();

  final result = <int>{};
  for (final quote in quotes) {
    var before = quote.context - 1;
    var after = quote.context + 1;
    // תג שסוגר מעטפת שנפתחה לפני הגרשיים מסמן גבול, גם עם תגים מקוננים.
    // כל רצף נסרק לכל היותר משני צדדיו, בלי להעתיק את השורה לכל גרשיים.
    while (before >= 0 &&
        isQuoteAdjacentPunctuationUnit(context.codeUnitAt(before))) {
      before--;
    }
    while (after < context.length &&
        isQuoteAdjacentPunctuationUnit(context.codeUnitAt(after))) {
      after++;
    }
    final isAcronym =
        before >= 0 &&
        isAcronymLetterUnit(context.codeUnitAt(before)) &&
        after < context.length &&
        isAcronymLetterUnit(context.codeUnitAt(after)) &&
        (after + 1 == context.length ||
            !isAcronymLetterUnit(context.codeUnitAt(after + 1)));
    if (!isAcronym) {
      result.add(quote.source);
    }
  }
  return result;
}

final RegExp _htmlHeadingLine = RegExp(
  r'^<h[1-6][^>]*>.*?</h[1-6]>$',
  caseSensitive: false,
);
final RegExp _markdownHeadingLine = RegExp(r'^#{1,6}\s');

bool isHeadingLine(String line) {
  final trimmedLine = line.trim();
  if (trimmedLine.isEmpty) return false;
  // שני הדפוסים מתחילים ב-`<` או ב-`#`; כך רוב השורות נדחות בלי RegExp.
  final first = trimmedLine.codeUnitAt(0);
  if (first != 0x3C && first != 0x23) return false;
  return _htmlHeadingLine.hasMatch(trimmedLine) ||
      _markdownHeadingLine.hasMatch(trimmedLine);
}

/// בדיקה אם טקסט מכיל ניקוד או טעמים
bool hasNikud(String text) {
  return _vowelsAndCantillation.hasMatch(text);
}

/// תוכנית התאמה מוכנה מהמנוע, הנשמרת פעם אחת לכל פרמטרי חיפוש.
class _CompiledHighlightPattern {
  final HighlightMatcher? matcher;

  /// תאימות לתבניות ידניות ישנות; תבניות מהמנוע משתמשות במתאם המוכן.
  final RegExp? combined;
  final List<RegExp> words;
  final List<bool> boundaryEligible;
  final bool allowsCrossLine;

  /// שאילתת `/…/`: ההתאמות כולן מהמתאם של המנוע, בלי פרמטרי החיפוש.
  final HighlightMatcher? userRegex;

  /// רצף מילים של `/…/` יכול להימשך לשורה הבאה, כמו בחיפוש בספרייה.
  final bool userRegexCrossesLines;

  const _CompiledHighlightPattern(
    this.matcher,
    this.combined,
    this.words,
    this.boundaryEligible, {
    this.allowsCrossLine = true,
    this.userRegex,
    this.userRegexCrossesLines = false,
  });
}

/// ההדגשה רצה פר-פסקה ברינדור, עם אותם פרמטרי חיפוש — לכן התבנית נבנית
/// פעם אחת לכל שינוי פרמטרים ונשמרת. `_highlightCacheValid` נדרש כי גם
/// `null` (שאילתה ללא מילים ברות-הדגשה) הוא תוצאה שנשמרת.
String? _highlightCacheKey;
_CompiledHighlightPattern? _highlightCacheValue;
bool _highlightCacheValid = false;

/// תבניות הדגשה מבוססות-אינדקס שהוזנו מראש, לפי מפתח פרמטרי החיפוש.
///
/// המנוע נסרק אסינכרונית בזמן ריצת החיפוש (ראה `search_engine_gateway`) —
/// שניות לפני שספר נפתח מהתוצאות — כך שהרינדור הסינכרוני מוצא כאן תבנית
/// שמדגישה את הווריאנטים שהחיפוש באמת התאים באינדקס (שגיאות כתיב, קידומות,
/// חלק ממילה), בזהות מלאה להדגשת ה-snippets. נשמרות רק תבניות שקומפלו
/// בהצלחה — fetch שהחזיר null אינו נכנס, אחרת היה גובר על ה-fallback
/// וחוסם גם ניסיון הזנה חוזר.
///
/// כשאין רשומה (חיפוש שלא עבר דרך ה-gateway, או שההזנה נכשלה/החזירה
/// null/טרם הסתיימה) ממשיכים ל-fallback הסינכרוני שמכיר רק את צורת
/// השאילתה — ההתנהגות הקודמת.
final LinkedHashMap<String, _CompiledHighlightPattern> _primedHighlightCache =
    LinkedHashMap();
const int _maxPrimedHighlightEntries = 8;
final Set<String> _primedHighlightInFlight = <String>{};
final Map<String, int> _retainedHighlightPatterns = <String, int>{};

void _trimPrimedHighlightCache() {
  for (final key in _primedHighlightCache.keys.toList()) {
    if (_primedHighlightCache.length <= _maxPrimedHighlightEntries) break;
    if (!_retainedHighlightPatterns.containsKey(key)) {
      _primedHighlightCache.remove(key);
    }
  }
}

/// Keeps a visible reader's index pattern available across unrelated searches.
/// The caller releases it when the query changes, the tab hides, or it closes.
/// Only retained patterns may exceed the normal cache bound.
VoidCallback retainHighlightPattern({
  required String searchQuery,
  required Map<String, Map<String, bool>> searchOptions,
  required Map<int, List<String>> alternativeWords,
  required Map<String, String> spacingValues,
  required int searchDistance,
  required bool isFuzzy,
  bool anyOrder = false,
  SearchQuerySemantics querySemantics = SearchQuerySemantics.regular,
}) {
  if (!isFuzzy) querySemantics = SearchQuerySemantics.regular;
  if (querySemantics == SearchQuerySemantics.smart) {
    alternativeWords = withHolyNameAlternatives(searchQuery, alternativeWords);
  }
  final key = _highlightRequestKey(
    searchQuery,
    searchOptions,
    alternativeWords,
    spacingValues,
    searchDistance,
    isFuzzy,
    anyOrder,
    querySemantics,
  );
  _retainedHighlightPatterns.update(
    key,
    (count) => count + 1,
    ifAbsent: () => 1,
  );
  var released = false;
  return () {
    if (released) return;
    released = true;
    final count = _retainedHighlightPatterns[key]!;
    if (count == 1) {
      _retainedHighlightPatterns.remove(key);
      _trimPrimedHighlightCache();
    } else {
      _retainedHighlightPatterns[key] = count - 1;
    }
  };
}

// כל שורה עם חיפוש מאזינה לזה; ראו [ManyListenerValueNotifier].
final ManyListenerValueNotifier<int> _highlightPatternRevision =
    ManyListenerValueNotifier<int>(0);

/// מתעדכן כשתבנית הדגשה מבוססת-אינדקס חדשה נכנסת למטמון. הרינדור שכבר צויר
/// עם ה-fallback (צורת-השאילתה בלבד) מאזין לזה ומתרנדר מחדש עם התבנית
/// המדויקת — אחרת התאמות קידומת/וריאנט נשארות ללא הדגשה עד גלילה.
ValueListenable<int> get highlightPatternRevision => _highlightPatternRevision;

/// שומר את המתאם המוכן בלי לקמפל מחדש בכל פסקה.
_CompiledHighlightPattern? _compileHighlightPattern(HighlightPattern? pattern) {
  if (pattern == null) return null;
  final matcher = pattern.matcher;
  return _CompiledHighlightPattern(
    matcher,
    matcher == null
        ? RegExp(pattern.combinedPattern, caseSensitive: false)
        : null,
    matcher == null
        ? [
            for (final wordPattern in pattern.wordPatterns)
              RegExp(wordPattern, caseSensitive: false),
          ]
        : const [],
    pattern.wordBoundaryEligible,
    allowsCrossLine: matcher?.allowsCrossLine() ?? true,
  );
}

/// מזין מראש תבנית הדגשה מבוססת-אינדקס לפרמטרי חיפוש נתונים.
///
/// `fetch` מביא את התבנית מהמנוע (סריקת FST של מילון האינדקס עם אוטומטי
/// החיפוש עצמם). שגיאה בהבאה נבלעת בכוונה — מסלול ה-fallback ממשיך לשרת.
Future<void> primeHighlightPattern({
  required String searchQuery,
  required Map<String, Map<String, bool>> searchOptions,
  required Map<int, List<String>> alternativeWords,
  required Map<String, String> spacingValues,
  required int searchDistance,
  required bool isFuzzy,
  bool anyOrder = false,
  SearchQuerySemantics querySemantics = SearchQuerySemantics.regular,
  required Future<HighlightPattern?> Function() fetch,
}) async {
  if (!isFuzzy) querySemantics = SearchQuerySemantics.regular;
  if (querySemantics == SearchQuerySemantics.smart) {
    alternativeWords = withHolyNameAlternatives(searchQuery, alternativeWords);
  }
  final key = _highlightRequestKey(
    searchQuery,
    searchOptions,
    alternativeWords,
    spacingValues,
    searchDistance,
    isFuzzy,
    anyOrder,
    querySemantics,
  );
  if (_primedHighlightCache.containsKey(key) ||
      !_primedHighlightInFlight.add(key)) {
    return;
  }
  try {
    final pattern = await fetch();
    final compiled = _compileHighlightPattern(pattern);
    // null אינו נשמר: רשומת null הייתה גוברת על ה-fallback (containsKey)
    // וחוסמת גם ניסיון הזנה חוזר — לשאילתה לא הייתה נשארת שום הדגשה.
    if (compiled != null) {
      _primedHighlightCache[key] = compiled;
      _trimPrimedHighlightCache();
      // תבנית מדויקת חדשה זמינה — מאותת לרינדור להתרנן מחדש.
      _highlightPatternRevision.value++;
    }
  } catch (error) {
    debugPrint('primeHighlightPattern failed: $error');
  } finally {
    _primedHighlightInFlight.remove(key);
  }
}

String _highlightRequestKey(
  String searchQuery,
  Map<String, Map<String, bool>> searchOptions,
  Map<int, List<String>> alternativeWords,
  Map<String, String> spacingValues,
  int searchDistance,
  bool isFuzzy,
  bool anyOrder,
  SearchQuerySemantics querySemantics,
) {
  // מצב fuzzy מפיק תבנית שונה מהותית (וריאנטי מרחק-עריכה וצורות מילון) גם
  // עבור אותם query/distance — בלעדי הסמן, חיפוש advanced ו-fuzzy עם אותם
  // פרמטרים היו חולקים רשומת מטמון בטעות.
  final buffer = StringBuffer()
    ..write(isFuzzy ? 'f' : 'a')
    ..write(anyOrder ? 'u' : 'o')
    ..write(querySemantics == SearchQuerySemantics.smart ? 's' : 'r')
    ..write(' ')
    ..write(searchDistance)
    ..write(' ')
    ..write(searchQuery)
    ..write(' ');
  for (final key in searchOptions.keys.toList()..sort()) {
    buffer
      ..write(key)
      ..write(':');
    final options = searchOptions[key]!;
    for (final option in options.keys.toList()..sort()) {
      if (options[option] == true) {
        buffer
          ..write(option)
          ..write(',');
      }
    }
    buffer.write(';');
  }
  buffer.write(' ');
  for (final key in alternativeWords.keys.toList()..sort()) {
    buffer
      ..write(key)
      ..write(':')
      ..write(alternativeWords[key]!.join(','))
      ..write(';');
  }
  buffer.write(' ');
  for (final key in spacingValues.keys.toList()..sort()) {
    buffer
      ..write(key)
      ..write(':')
      ..write(spacingValues[key])
      ..write(';');
  }
  return buffer.toString();
}

_CompiledHighlightPattern? _resolveHighlightPattern(
  String searchQuery,
  Map<String, Map<String, bool>> searchOptions,
  Map<int, List<String>> alternativeWords,
  Map<String, String> spacingValues,
  int searchDistance,
  bool isFuzzy, {
  bool anyOrder = false,
  SearchQuerySemantics querySemantics = SearchQuerySemantics.regular,
}) {
  if (!isFuzzy) querySemantics = SearchQuerySemantics.regular;
  final userRegex = UserRegexQuery.matcher(searchQuery);
  if (userRegex != null) {
    return _CompiledHighlightPattern(
      null,
      null,
      const [],
      const [],
      userRegex: userRegex,
      userRegexCrossesLines:
          UserRegexQuery.plan(searchQuery)?.kind == UserRegexKind.wordSequence,
    );
  }
  if (!isFuzzy || querySemantics == SearchQuerySemantics.smart) {
    alternativeWords = withHolyNameAlternatives(searchQuery, alternativeWords);
  }
  final key = _highlightRequestKey(
    searchQuery,
    searchOptions,
    alternativeWords,
    spacingValues,
    searchDistance,
    isFuzzy,
    anyOrder,
    querySemantics,
  );
  // תבנית מבוססת-אינדקס שהוזנה מראש קודמת ל-fallback: היא מדגישה את
  // הווריאנטים שהחיפוש באמת התאים, לא רק את צורת השאילתה.
  final primed = _primedHighlightCache[key];
  if (primed != null) {
    return primed;
  }
  if (_highlightCacheValid && key == _highlightCacheKey) {
    return _highlightCacheValue;
  }

  final compiled = _compileHighlightPattern(
    HighlightPattern.of(
      querySemantics == SearchQuerySemantics.smart
          ? generateSmartHighlightPattern(
              query: searchQuery,
              exact: false,
            )
          : generateHighlightPattern(
              query: searchQuery,
              distance: searchDistance < 0 ? 0 : searchDistance,
              customSpacing: spacingValues,
              alternativeWords: alternativeWords,
              searchOptions: searchOptions,
              anyOrder: anyOrder,
            ),
    ),
  );

  _highlightCacheKey = key;
  _highlightCacheValue = compiled;
  _highlightCacheValid = true;
  return compiled;
}

class _HighlightMatch {
  final int start;
  final int end;
  final List<_HighlightRange> ranges;

  const _HighlightMatch(this.start, this.end, this.ranges);

  factory _HighlightMatch.fromNative(HighlightMatch match) => _HighlightMatch(
    match.start,
    match.end,
    [
      for (final range in match.wordRanges)
        _HighlightRange(range.start, range.end),
    ],
  );
}

class _HighlightRange {
  final int start;
  final int end;

  const _HighlightRange(this.start, this.end);
}

/// ניקוד/טעמים הצמודים לאות; מפרידי מילים שבטווח נשארים מחוץ לסט כדי
/// שבדיקת גבולות לא תדלג מעל מקף, פסק, סוף-פסוק או נו"ן הפוכה.
bool _isHebrewMark(String char) {
  if (char.isEmpty) return false;
  final code = char.codeUnitAt(0);
  return (code >= 0x0591 && code <= 0x05BD) ||
      code == 0x05BF ||
      code == 0x05C1 ||
      code == 0x05C2 ||
      code == 0x05C4 ||
      code == 0x05C5 ||
      code == 0x05C7;
}

/// תו שנחשב חלק ממילת חיפוש, כולל ליגטורות יידיש וצורות תצוגה עבריות.
bool _isSearchTokenChar(String char) {
  if (char.isEmpty) return false;
  final code = char.codeUnitAt(0);
  return (code >= 0x05D0 && code <= 0x05EA) ||
      (code >= 0x05F0 && code <= 0x05F2) ||
      (code >= 0xFB1D && code <= 0xFB4F) ||
      (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A) ||
      (code >= 0x30 && code <= 0x39);
}

bool _hasTokenBoundaryBefore(String text, int start) {
  var index = start - 1;
  while (index >= 0 && _isHebrewMark(text[index])) {
    index--;
  }

  return index < 0 || !_isSearchTokenChar(text[index]);
}

bool _hasTokenBoundaryAfter(String text, int end) {
  var index = end;
  while (index < text.length && _isHebrewMark(text[index])) {
    index++;
  }

  return index >= text.length || !_isSearchTokenChar(text[index]);
}

List<_HighlightRange>? _collectMatchedSearchWordRanges(
  String fullText,
  String matchedText,
  int matchStart,
  List<RegExp> wordRegexes,
  List<bool> requireTokenBoundaries,
) {
  final ranges = <_HighlightRange>[];
  var searchOffset = 0;

  for (var i = 0; i < wordRegexes.length; i++) {
    final wordRegex = wordRegexes[i];
    final searchText = matchedText.substring(searchOffset);
    final wordMatch = wordRegex.firstMatch(searchText);
    if (wordMatch == null) {
      return null;
    }

    final wordStart = searchOffset + wordMatch.start;
    final wordEnd = searchOffset + wordMatch.end;

    // הגבול נבדק בקצוות ההתאמה כולה, לא בקצה טווח-המילה: קידומת/סיומת שבתוך
    // ההתאמה (כמו "ב" ב"במיעוט") היא חלק מהטוקן ואומתה בתבנית המנוע — אין
    // לפסול בגללה. גבולות פנימיים בין מילים מאומתים אף הם בתבנית.
    final isFirst = i == 0;
    final isLast = i == wordRegexes.length - 1;
    if (requireTokenBoundaries[i] &&
        ((isFirst && !_hasTokenBoundaryBefore(fullText, matchStart)) ||
            (isLast &&
                !_hasTokenBoundaryAfter(
                  fullText,
                  matchStart + matchedText.length,
                )))) {
      return null;
    }

    ranges.add(_HighlightRange(wordStart, wordEnd));
    searchOffset = wordEnd;
  }

  return ranges;
}

/// עוטף טקסט גלוי ושומר תגים, בסריקה אחת גם כשאין תג סוגר.
String _highlightTextOutsideTags(String text, String style) {
  final result = StringBuffer();
  var position = 0;
  void writeText(String part) {
    if (part.isNotEmpty) result.write('<span style="$style">$part</span>');
  }

  while (position < text.length) {
    final tagStart = text.indexOf('<', position);
    if (tagStart < 0) break;
    final tagEnd = text.indexOf('>', tagStart + 1);
    if (tagEnd < 0) break;
    writeText(text.substring(position, tagStart));
    result.write(text.substring(tagStart, tagEnd + 1));
    position = tagEnd + 1;
  }
  writeText(text.substring(position));
  return result.toString();
}

/// מדגיש את כל הטווח מהמילה הראשונה עד האחרונה ברצף (כולל רווחים ופיסוק).
/// תגי HTML פנימיים נשארים מחוץ ל-span כדי לא לשבור קינון תגים.
String _highlightContinuousMatch(
  String matchedText,
  List<_HighlightRange> ranges,
  String style,
) {
  final start = ranges.first.start;
  final end = ranges.last.end;
  final highlighted = _highlightTextOutsideTags(
    matchedText.substring(start, end),
    style,
  );
  return matchedText.substring(0, start) +
      highlighted +
      matchedText.substring(end);
}

String _highlightMatchedSearchWords(
  String matchedText,
  List<_HighlightRange> ranges,
  String style,
) {
  final result = StringBuffer();
  var currentPosition = 0;

  for (final range in ranges) {
    if (range.start > currentPosition) {
      result.write(matchedText.substring(currentPosition, range.start));
    }
    result.write(
      _highlightTextOutsideTags(
        matchedText.substring(range.start, range.end),
        style,
      ),
    );

    currentPosition = range.end;
  }

  if (currentPosition < matchedText.length) {
    result.write(matchedText.substring(currentPosition));
  }

  return result.toString();
}

/// מאתר התאמות של הביטוי באמצעות המתאם המוכן וגבולות המילה פר-מילה. משותף ל-[highLight] ול-[countMatches], כך
/// שהמונה סופר בדיוק את מה שמודגש בפועל.
///
/// [matchPolicy] שאינה ברירת המחדל (טווח פסקה/כותרת, או התאמה חלקית של מילות
/// השאילתה) מתירה תוצאות שהמילים בהן מפוזרות או חסרות, ולכן ההתאמה המשולבת
/// פוסלת דווקא את מה שהמנוע מחזיר: במצב כזה מדגישים כל מילת שאילתה בנפרד,
/// ורק ב-[isSearchResultLine] — שורה שהמנוע החזיר. ב-[isFuzzy] המנוע מחפש כל
/// מילה בנפרד (AND), ולכן בשורת תוצאה בלי הביטוי הרציף מדגישים מילה-מילה.
///
/// אין לשחזר כאן את החלטת המנוע (למשל סף מילים פר-שורה): הסף שלו מחושב על
/// הסעיף בטווח "תחת אותה כותרת", והוא סופר מילים ייחודיות.
List<_HighlightMatch> _findHighlightMatches(
  String data,
  _CompiledHighlightPattern compiled,
  List<bool> requireTokenBoundaries, {
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  bool isSearchResultLine = false,
  bool isFuzzy = false,
}) {
  final userRegex = compiled.userRegex;
  if (userRegex != null) {
    return userRegex.findMatches(data).map(_HighlightMatch.fromNative).toList();
  }
  if (!matchPolicy.hasStandardWordMatching) {
    if (!isSearchResultLine) return const [];
    return _findPerWordHighlightMatches(
      data,
      compiled,
      requireTokenBoundaries,
    );
  }
  final matcher = compiled.matcher;
  final phraseMatches = matcher != null
      ? matcher
            .findMatches(
              data,
              requireTokenBoundaries: requireTokenBoundaries,
            )
            .map(_HighlightMatch.fromNative)
            .toList()
      : compiled.combined!
            .allMatches(data)
            .map((match) {
              final matchedText = match.group(0)!;
              final ranges = _collectMatchedSearchWordRanges(
                data,
                matchedText,
                match.start,
                compiled.words,
                requireTokenBoundaries,
              );
              return ranges == null
                  ? null
                  : _HighlightMatch(match.start, match.end, ranges);
            })
            .whereType<_HighlightMatch>()
            .toList();
  if (!isFuzzy || phraseMatches.isNotEmpty || !isSearchResultLine) {
    return phraseMatches;
  }
  return _findPerWordHighlightMatches(data, compiled, requireTokenBoundaries);
}

/// התאמות של כל מילת שאילתה בנפרד בשורה שהמנוע החזיר, ממוינות ובלי חפיפות —
/// [highLight] משכתב את הטקסט לפי סדר ההתאמות ולכן חפיפה הייתה משבשת את
/// ההיסטים.
List<_HighlightMatch> _findPerWordHighlightMatches(
  String data,
  _CompiledHighlightPattern compiled,
  List<bool> requireTokenBoundaries,
) {
  final matcher = compiled.matcher;
  if (matcher != null) {
    return matcher
        .findWordMatches(
          data,
          requireTokenBoundaries: requireTokenBoundaries,
        )
        .map(_HighlightMatch.fromNative)
        .toList();
  }
  final matches = <_HighlightMatch>[];
  for (var i = 0; i < compiled.words.length; i++) {
    final requireBoundary =
        i < requireTokenBoundaries.length && requireTokenBoundaries[i];
    for (final match in compiled.words[i].allMatches(data)) {
      if (match.end <= match.start) continue;
      if (requireBoundary &&
          (!_hasTokenBoundaryBefore(data, match.start) ||
              !_hasTokenBoundaryAfter(data, match.end))) {
        continue;
      }
      matches.add(
        _HighlightMatch(match.start, match.end, [
          _HighlightRange(0, match.end - match.start),
        ]),
      );
    }
  }

  matches.sort((a, b) => a.start.compareTo(b.start));
  final result = <_HighlightMatch>[];
  var lastEnd = -1;
  for (final match in matches) {
    if (match.start < lastEnd) continue;
    result.add(match);
    lastEnd = match.end;
  }
  return result;
}

bool _isCrossLineMarkerChar(int code) =>
    (code >= 0x05D0 && code <= 0x05EA) ||
    (code >= 0x30 && code <= 0x39) ||
    code == 0x27 ||
    code == 0x22 ||
    code == 0x05F3 ||
    code == 0x05F4 ||
    code == 0x2A;

const _crossLineBrackets = {0x28: 0x29, 0x5B: 0x5D, 0x7B: 0x7D};

/// גבולות התוכן של שורה לביטוי שנמשך לשורה הסמוכה: בלי סימון ממוספר כמו
/// `(ג)` בתחילתה או `{פ}` בסופה — אותו כלל כמו במנוע.
({int start, int end}) crossLineContentRange(String html) {
  int skipTagsAndSpaces(int i) {
    while (i < html.length) {
      if (html.codeUnitAt(i) == 0x3C) {
        final close = html.indexOf('>', i);
        if (close < 0) return i;
        i = close + 1;
      } else if (html[i].trim().isEmpty) {
        i++;
      } else {
        return i;
      }
    }
    return i;
  }

  var start = 0;
  final open = skipTagsAndSpaces(0);
  final closeCode = open < html.length
      ? _crossLineBrackets[html.codeUnitAt(open)]
      : null;
  if (closeCode != null) {
    var i = open + 1;
    while (i < html.length && _isCrossLineMarkerChar(html.codeUnitAt(i))) {
      i++;
    }
    final count = i - open - 1;
    if (i < html.length &&
        html.codeUnitAt(i) == closeCode &&
        count >= 1 &&
        count <= 5) {
      start = skipTagsAndSpaces(i + 1);
    }
  }

  var end = html.length;
  while (end > start) {
    final last = html.codeUnitAt(end - 1);
    if (last == 0x3E) {
      final tag = html.lastIndexOf('<', end - 1);
      if (tag < start) break;
      end = tag;
    } else if (html[end - 1].trim().isEmpty || ':.,׃'.contains(html[end - 1])) {
      end--;
    } else {
      break;
    }
  }
  var contentEnd = html.length;
  final openCode = end > start
      ? _crossLineBrackets.entries
            .where((e) => e.value == html.codeUnitAt(end - 1))
            .map((e) => e.key)
            .firstOrNull
      : null;
  if (openCode != null) {
    var i = end - 2;
    while (i >= start && _isCrossLineMarkerChar(html.codeUnitAt(i))) {
      i--;
    }
    final count = end - 2 - i;
    if (i >= start &&
        html.codeUnitAt(i) == openCode &&
        count >= 1 &&
        count <= 5) {
      contentEnd = html.substring(0, i).trimRight().length;
    }
  }
  return (start: start, end: contentEnd.clamp(start, html.length));
}

/// התאמות ביטוי שמתחיל בסוף שורה ונמשך בתחילת השורה הבאה (או להפך), מוגבלות
/// למילים שבשורה [line] עצמה. [lineFirst]: [line] היא השורה הראשונה מהשתיים.
List<_HighlightMatch> _crossLineMatches(
  String line,
  String neighbour, {
  required bool lineFirst,
  required _CompiledHighlightPattern compiled,
  required List<bool> requireTokenBoundaries,
  LiteralEdgeCheck? edgeCheck,
}) {
  final matcher = compiled.matcher;
  final userRegex = compiled.userRegexCrossesLines ? compiled.userRegex : null;
  if (matcher == null && userRegex == null) return const [];
  final left = lineFirst ? line : neighbour;
  final right = lineFirst ? neighbour : line;
  final leftEnd = crossLineContentRange(left).end;
  final rightStart = crossLineContentRange(right).start;
  final joined = '${left.substring(0, leftEnd)} ${right.substring(rightStart)}';
  final rightOffset = leftEnd + 1 - rightStart;
  final result = <_HighlightMatch>[];
  final found =
      userRegex?.findMatches(joined) ??
      matcher!.findMatches(
        joined,
        requireTokenBoundaries: requireTokenBoundaries,
      );
  for (final match in found) {
    if (match.start >= leftEnd || match.end <= leftEnd + 1) continue;
    if (edgeCheck != null && !edgeCheck(joined, match.start, match.end)) {
      continue;
    }
    final words = <(int, int)>[
      for (final range in match.wordRanges)
        if (lineFirst && match.start + range.end <= leftEnd)
          (match.start + range.start, match.start + range.end)
        else if (!lineFirst && match.start + range.start > leftEnd)
          (
            match.start + range.start - rightOffset,
            match.start + range.end - rightOffset,
          ),
    ];
    if (words.isEmpty) continue;
    final start = words.first.$1;
    result.add(
      _HighlightMatch(start, words.last.$2, [
        for (final (s, e) in words) _HighlightRange(s - start, e - start),
      ]),
    );
  }
  return result;
}

/// ממיין ומשמיט התאמות חופפות — [highLight] משכתב את הטקסט לפי סדר ההתאמות.
List<_HighlightMatch> _withoutOverlaps(List<_HighlightMatch> matches) {
  matches.sort((a, b) => a.start.compareTo(b.start));
  final result = <_HighlightMatch>[];
  var lastEnd = -1;
  for (final match in matches) {
    if (match.start < lastEnd) continue;
    result.add(match);
    lastEnd = match.end;
  }
  return result;
}

// צבעי ההדגשה נפתרים לפי ערכת הנושא בזמן הרינדור ([SearchHighlightCss]).
const _searchHitStyle = 'color: ${SearchHighlightCss.hit}';
const _searchCurrentStyle =
    'color: ${SearchHighlightCss.current}; '
    'background-color: ${SearchHighlightCss.currentBackground}';
const _markStyle =
    'background-color: ${SearchHighlightCss.mark}; '
    'color: ${SearchHighlightCss.onMark}';

String highLight(
  String data,
  String searchQuery, {
  int currentIndex = -1,
  Map<String, Map<String, bool>> searchOptions = const {},
  Map<int, List<String>> alternativeWords = const {},
  Map<String, String> spacingValues = const {},
  bool isFuzzy = false,
  int searchDistance = 0,
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  bool isSearchResultLine = false,
  bool yellowBackground = false,
  bool partialWordMatch = false,
  bool punctuationHidden = false,
  String? previousLine,
  String? nextLine,
}) {
  if (searchQuery.isEmpty) return data;

  // בניית תבניות ההדגשה מתבצעת כולה במנוע החיפוש (Rust) — כולל וריאציות
  // כתיב, מילים חילופיות, סובלנות ניקוד ומרווחים בין מילים. המתאם המוכן
  // נשמר במטמון ומחזיר טווחים ישירות, בלי חיפוש רגקס משולב ב-Dart.
  final compiled = _resolveHighlightPattern(
    searchQuery,
    searchOptions,
    alternativeWords,
    spacingValues,
    searchDistance,
    isFuzzy,
    anyOrder: matchPolicy.anyOrder && !isFuzzy,
    querySemantics: matchPolicy.querySemantics,
  );
  if (compiled == null) return data;

  // בהדגשת ציטוט (רקע צהוב) הטקסט הועתק מהמקטע עצמו ועשוי להיקטע
  // באמצע מילה — דרישת גבולות מילה תפסול אז את כל ההדגשה.
  final requireTokenBoundaries = [
    for (final eligible in compiled.boundaryEligible)
      eligible && !yellowBackground && !partialWordMatch,
  ];
  final edgeCheck = partialWordMatch && !yellowBackground
      ? _edgeCheckFor(searchQuery, compiled, punctuationHidden)
      : null;

  var matches = _findHighlightMatches(
    data,
    compiled,
    requireTokenBoundaries,
    matchPolicy: matchPolicy,
    isSearchResultLine: isSearchResultLine,
    isFuzzy: isFuzzy,
  );
  matches = _anchoredToQueryEdges(matches, data, edgeCheck);
  // מילה בודדת מותאמת בתוך טוקן אחד ולא יכולה לחצות את המעבר בין השורות.
  if (currentIndex == -1 &&
      !yellowBackground &&
      compiled.allowsCrossLine &&
      (compiled.userRegexCrossesLines ||
          (matchPolicy.hasStandardWordMatching &&
              compiled.boundaryEligible.length > 1))) {
    final crossing = [
      if (nextLine != null)
        ..._crossLineMatches(
          data,
          nextLine,
          lineFirst: true,
          compiled: compiled,
          requireTokenBoundaries: requireTokenBoundaries,
          edgeCheck: edgeCheck,
        ),
      if (previousLine != null)
        ..._crossLineMatches(
          data,
          previousLine,
          lineFirst: false,
          compiled: compiled,
          requireTokenBoundaries: requireTokenBoundaries,
          edgeCheck: edgeCheck,
        ),
    ];
    if (crossing.isNotEmpty) {
      matches = _withoutOverlaps([...matches, ...crossing]);
    }
  }

  if (matches.isEmpty) return data;

  // מעבר אחד עם buffer: שרשור substring לכל התאמה מעתיק את כל השורה בכל פעם,
  // ושורה ארוכה עם התאמות רבות חורגת מתקציב הפריים.
  final buffer = StringBuffer();
  var position = 0;

  for (int i = 0; i < matches.length; i++) {
    final highlightMatch = matches[i];
    final match = highlightMatch;
    final matchedText = data.substring(match.start, match.end);

    final String replacement;
    if (currentIndex == -1) {
      final style = yellowBackground ? _markStyle : _searchHitStyle;
      // הדגשת קטע מקושר (רקע צהוב) צריכה להיות רציפה כמו מרקר,
      // בניגוד להדגשת חיפוש שמסמנת רק את מילות החיפוש עצמן.
      replacement = yellowBackground
          ? _highlightContinuousMatch(matchedText, highlightMatch.ranges, style)
          : _highlightMatchedSearchWords(
              matchedText,
              highlightMatch.ranges,
              style,
            );
    } else {
      replacement = _highlightMatchedSearchWords(
        matchedText,
        highlightMatch.ranges,
        i == currentIndex ? _searchCurrentStyle : _searchHitStyle,
      );
    }

    buffer.write(data.substring(position, match.start));
    buffer.write(replacement);
    position = match.end;
  }

  buffer.write(data.substring(position));
  return buffer.toString();
}

/// מחזיר את טווחי ההדגשה (offsets גולמיים) של מילות החיפוש ב-[data], באותה
/// התאמה בדיוק כמו [highLight] — לבניית InlineSpans (סרגל תוצאות) בעקביות
/// מלאה עם הדגשת פאנל הקריאה. כל טווח הוא זוג [start, end].
List<List<int>> computeHighlightRanges(
  String data,
  String searchQuery, {
  Map<String, Map<String, bool>> searchOptions = const {},
  Map<int, List<String>> alternativeWords = const {},
  Map<String, String> spacingValues = const {},
  bool isFuzzy = false,
  int searchDistance = 0,
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  bool isSearchResultLine = false,
  bool partialWordMatch = false,
}) {
  // seforim-engine branch: the words the engine matched (phase 2)
  final engine = SeforimHighlight.rangesFor(data, searchQuery);
  if (engine != null) return engine;
  final matches = _computeHighlightMatches(
    data,
    searchQuery,
    searchOptions: searchOptions,
    alternativeWords: alternativeWords,
    spacingValues: spacingValues,
    isFuzzy: isFuzzy,
    searchDistance: searchDistance,
    matchPolicy: matchPolicy,
    isSearchResultLine: isSearchResultLine,
    partialWordMatch: partialWordMatch,
  );
  final ranges = <List<int>>[];
  for (final highlightMatch in matches) {
    final base = highlightMatch.start;
    for (final range in highlightMatch.ranges) {
      ranges.add([base + range.start, base + range.end]);
    }
  }
  return ranges;
}

/// כמו [computeHighlightRanges], אבל טווח אחד לכל התאמה: מתחילת המילה
/// המותאמת הראשונה ועד סוף האחרונה, כולל מה שביניהן.
List<List<int>> computeHighlightSpans(
  String data,
  String searchQuery, {
  Map<String, Map<String, bool>> searchOptions = const {},
  Map<int, List<String>> alternativeWords = const {},
  Map<String, String> spacingValues = const {},
  bool isFuzzy = false,
  int searchDistance = 0,
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  bool isSearchResultLine = false,
}) {
  // seforim-engine branch: the words the engine matched (phase 2)
  final engine = SeforimHighlight.rangesFor(data, searchQuery);
  if (engine != null) return engine;
  // שורת תוצאה ב"בכל סדר" מודגשת מילה-מילה; כאן נדרש הרצף שהמתאם מצא.
  final anyOrderPhrase =
      matchPolicy.anyOrder &&
      SearchMatchPolicy(
        proximityScope: matchPolicy.proximityScope,
        wordMatchMode: matchPolicy.wordMatchMode,
      ).hasStandardWordMatching;
  final matches = _computeHighlightMatches(
    data,
    searchQuery,
    searchOptions: searchOptions,
    alternativeWords: alternativeWords,
    spacingValues: spacingValues,
    isFuzzy: isFuzzy,
    searchDistance: searchDistance,
    matchPolicy: anyOrderPhrase ? SearchMatchPolicy.standard : matchPolicy,
    isSearchResultLine: isSearchResultLine,
    anyOrder: matchPolicy.anyOrder,
  );
  return [
    for (final match in matches)
      if (match.ranges.isEmpty)
        [match.start, match.end]
      else
        [
          match.start + match.ranges.map((r) => r.start).reduce(min),
          match.start + match.ranges.map((r) => r.end).reduce(max),
        ],
  ];
}

List<_HighlightMatch> _computeHighlightMatches(
  String data,
  String searchQuery, {
  required Map<String, Map<String, bool>> searchOptions,
  required Map<int, List<String>> alternativeWords,
  required Map<String, String> spacingValues,
  required bool isFuzzy,
  required int searchDistance,
  required SearchMatchPolicy matchPolicy,
  required bool isSearchResultLine,
  bool partialWordMatch = false,
  bool? anyOrder,
}) {
  if (searchQuery.isEmpty || data.isEmpty) return const [];
  final compiled = _resolveHighlightPattern(
    searchQuery,
    searchOptions,
    alternativeWords,
    spacingValues,
    searchDistance,
    isFuzzy,
    anyOrder: (anyOrder ?? matchPolicy.anyOrder) && !isFuzzy,
    querySemantics: matchPolicy.querySemantics,
  );
  if (compiled == null) return const [];
  final requireTokenBoundaries = [
    for (final eligible in compiled.boundaryEligible)
      eligible && !partialWordMatch,
  ];
  final matches = _findHighlightMatches(
    data,
    compiled,
    requireTokenBoundaries,
    matchPolicy: matchPolicy,
    isSearchResultLine: isSearchResultLine,
    isFuzzy: isFuzzy,
  );
  if (!partialWordMatch) return matches;
  return _anchoredToQueryEdges(
    matches,
    data,
    _edgeCheckFor(searchQuery, compiled, false),
  );
}

/// שם הקובץ שאחרי `/` או `\` האחרון, בלי הסיומת שאחרי הנקודה האחרונה.
String getTitleFromPath(String path) {
  final start = max(path.lastIndexOf('/'), path.lastIndexOf('\\')) + 1;
  final dot = path.lastIndexOf('.');
  return dot < start ? path.substring(start) : path.substring(start, dot);
}

/// קידומת המזהה ספר "הערות על XX" — הערות הכתובות על ספר אחר.
const String kNotesOnBookPrefix = 'הערות על ';

/// אם [title] הוא "הערות על XX" מחזיר את שם הבסיס "XX", אחרת null.
/// משמש לעיגון ספרי-הערות מיד אחרי הספר שעליו נכתבו במיון המפרשים.
String? notesBookBaseTitle(String title) {
  if (!title.startsWith(kNotesOnBookPrefix)) return null;
  final base = title.substring(kNotesOnBookPrefix.length).trim();
  return base.isEmpty ? null : base;
}

// Cache for the CSV data to avoid reading the file multiple times
Map<String, String>? _csvCache;
// טעינת ה-cache שעדיין מתבצעת — מבטיח שקריאות מקבילות ימתינו לאותה טעינה
// במקום לראות cache ריק באמצע ה-await ולסווג מפרשים כ"שאר מפרשים".
Future<void>? _csvCacheLoading;
bool _csvCacheUnavailable = false;

// אחרי כשל טעינה מנסים שוב רק כשה-DB חזר להיות זמין. בלי התנאי הזה כל קריאה
// בנתיב תצוגה חם הייתה ממתינה מחדש ל-gate של עדכון ספרייה (עד 30 שניות).
bool _shouldLoadCsvCache() =>
    _csvCache == null &&
    (!_csvCacheUnavailable || SqliteDataProvider.instance.isInitialized);

// Era categories constant - used across multiple functions
const List<String> _eraCategories = [
  'תורה שבכתב',
  'חז"ל',
  'ראשונים',
  'אחרונים',
  'מחברי זמננו',
];
const String _defaultCategory = 'מפרשים נוספים';

/// סופר את הופעות השאילתה בטקסט — באותה התאמה בדיוק כמו [highLight]:
/// תבנית מהמנוע, סובלנות ניקוד, וגבולות מילה לפי [partialWordMatch] —
/// שחייב לקבל את אותו ערך שמגיע להדגשה, אחרת המונה סוטה מהצביעה בפועל.
int countMatches(
  String text,
  String searchQuery, {
  bool partialWordMatch = false,
  bool punctuationHidden = false,
}) => _queryMatches(
  text,
  searchQuery,
  partialWordMatch,
  punctuationHidden,
).length;

/// טווח ההתאמה ה-[index], באותה ספירה כמו [countMatches].
({int start, int end, int totalCount})? searchMatchRangeAt(
  String text,
  String query,
  int index, {
  bool partialWordMatch = false,
  bool punctuationHidden = false,
}) {
  if (index < 0) return null;
  final matches = _queryMatches(
    text,
    query,
    partialWordMatch,
    punctuationHidden,
  );
  if (index >= matches.length) return null;
  final match = matches[index];
  return (start: match.start, end: match.end, totalCount: matches.length);
}

List<_HighlightMatch> _queryMatches(
  String text,
  String searchQuery,
  bool partialWordMatch,
  bool punctuationHidden,
) {
  if (searchQuery.isEmpty) return const [];
  final compiled = _resolveHighlightPattern(
    searchQuery,
    const {},
    const {},
    const {},
    0,
    false,
  );
  if (compiled == null) return const [];
  final requireTokenBoundaries = [
    for (final eligible in compiled.boundaryEligible)
      eligible && !partialWordMatch,
  ];
  final matches = _findHighlightMatches(text, compiled, requireTokenBoundaries);
  return partialWordMatch
      ? _anchoredToQueryEdges(
          matches,
          text,
          _edgeCheckFor(searchQuery, compiled, punctuationHidden),
        )
      : matches;
}

/// בהתאמה חלקית רווח בקצה השאילתה דורש את גבול המילה של החיפוש הליטרלי.
LiteralEdgeCheck? _edgeCheckFor(
  String searchQuery,
  _CompiledHighlightPattern compiled,
  bool punctuationHidden,
) => compiled.userRegex == null
    ? literalEdgeCheck(searchQuery, punctuationHidden: punctuationHidden)
    : null;

List<_HighlightMatch> _anchoredToQueryEdges(
  List<_HighlightMatch> matches,
  String data,
  LiteralEdgeCheck? edgeCheck,
) => edgeCheck == null
    ? matches
    : [
        for (final match in matches)
          if (edgeCheck(data, match.start, match.end)) match,
      ];

Future<bool> hasTopic(
  String title,
  String topic, {
  BookSource source = BookSource.official,
}) async {
  // Load CSV data once and cache it (קריאות מקבילות חולקות את אותה טעינה)
  if (_shouldLoadCsvCache()) {
    await (_csvCacheLoading ??= _loadCsvCache());
  }
  final overlay = await _eraOverlayFor(source);

  // For non-era topics (like 'על ברכות'), check if the commentator title contains the topic.
  // e.g. "רש"י על ברכות".contains("על ברכות") == true
  if (!_eraCategories.contains(topic) && topic != _defaultCategory) {
    return title.contains(topic);
  }

  // הטבלה עשויה להיות null אם הטעינה נכשלה; אז אין סיווג ידוע.
  final generationRaw = overlay[title] ?? _csvCache?[title];
  if (generationRaw != null) {
    return generationRaw
        .split(',')
        .any((g) => _mapGenerationToCategory(g.trim()) == topic);
  }

  // ספר שאינו מתויג ב-DB משויך ל"מפרשים נוספים" בלבד
  return topic == _defaultCategory;
}

/// טוען את ה-cache של תקופות מפרשים מה-DB
Future<void> _loadCsvCache() async {
  // _csvCache מקבל ערך רק בהצלחה. קריאה מקבילה שתבדוק `_csvCache == null`
  // באמצע ה-await תמתין לאותה טעינה ולא תראה מפה ריקה.
  try {
    final provider = SqliteDataProvider.instance;
    if (!provider.isInitialized) {
      await provider.initialize();
    }
    final db = provider.repository?.database;
    if (db == null) {
      debugPrint('⚠️ SqliteDataProvider repository is null');
      _csvCacheUnavailable = true;
      _csvCacheLoading = null;
      return;
    }
    final map = await db.authorDao.getAllBookTitleToGeneration();
    // מיזוג דורות ספרי-משתמש (אם user_books.db פתוח) — כדי שמפרש-משתמש
    // ימוין לפי דורו. בהתנגשות כותרת נשמר הערך הרשמי.
    final userRepo = UserBooksDatabaseHolder.instance.repositoryIfInitialized;
    if (userRepo != null) {
      try {
        final userMap = await userRepo.database.authorDao
            .getAllBookTitleToGeneration();
        userMap.forEach((k, v) => map.putIfAbsent(k, () => v));
      } catch (e) {
        debugPrint('⚠️ user_books era cache skipped: $e');
      }
    }
    _csvCache = map;
    _csvCacheUnavailable = false;
  } catch (e) {
    debugPrint('⚠️ Failed to load era cache from DB: $e');
    // כשל זמני (DB נעול, עדכון ספרייה) — משאירים null כדי שניסיון חוזר יתאפשר
    // כשה-DB יחזור, במקום לקבע את כל הספרייה כ"מפרשים נוספים" עד הפעלה מחדש.
    _csvCacheUnavailable = true;
    _csvCacheLoading = null;
  }
}

/// דורות הספרים של מסד מצורף, לפי כותרת — נטען פעם אחת לכל מסד.
final Map<String, Future<Map<String, String>>> _attachedEraMaps = {};

/// מפת הדורות של המסד של [source] שגוברת על הרשמית: ספר ממסד מצורף מסווג
/// קודם לפי book_generation של המסד שלו. לספר רשמי/אישי — ריקה.
Future<Map<String, String>> _eraOverlayFor(BookSource source) {
  if (source is! AttachedBookSource) return Future.value(const {});
  return _attachedEraMaps[source.slug] ??= () async {
    try {
      final repo = await AttachedLibraryRegistry.instance.repositoryFor(
        source.slug,
      );
      if (repo == null) return const <String, String>{};
      return await repo.database.authorDao.getAllBookTitleToGeneration();
    } catch (e) {
      debugPrint('⚠️ attached era cache skipped (${source.slug}): $e');
      return const <String, String>{};
    }
  }();
}

/// האם טבלת הדורות נטענה מה-DB.
///
/// כשלא — כל סיווג דור יוצא "מפרשים נוספים", ואין לשמור אותו במטמון.
bool get isEraTableLoaded => _csvCache != null;

/// מנקה את ה-cache של תקופות כדי לאלץ טעינה מחדש
void clearCommentatorOrderCache() {
  _attachedEraMaps.clear();
  _csvCache = null;
  _csvCacheLoading = null;
  _csvCacheUnavailable = false;
}

// ממפה שם תקופה מה-DB לקטגוריה (השמות זהים, רק fallback)
String _mapGenerationToCategory(String generation) {
  if (_eraCategories.contains(generation)) {
    return generation;
  }
  return _defaultCategory;
}

/// מקטין טקסט בתוך סוגריים עגולים
/// תנאים:
/// 1. אם יש סוגר פותח נוסף בפנים - מתעלם מהסוגר החיצוני ומקטין רק את הפנימיים
/// 2. אם אין סוגר סוגר עד סוף המקטע - לא מקטין כלום
String formatTextWithParentheses(String text) {
  if (!text.contains('(') || !text.contains(')')) return text;

  final result = StringBuffer();
  var written = 0;
  // התנאים שלמעלה שקולים לכך: פותח נעטף רק כשהסוגר הבא אחריו (מחוץ לתגים) הוא סוגר.
  var pendingOpen = -1;
  var i = 0;
  while (i < text.length) {
    final char = text.codeUnitAt(i);
    // תגי HTML עוברים כמכלול - אחרת סוגריים בתוך attribute (למשל
    // style="color:rgb(0,0,0)") נעטפים ב-<small> וההגדרה נהרסת.
    if (char == 0x3C) {
      final anchorEnd = _linkAnchorElementEnd(text, i);
      if (anchorEnd != -1) {
        i = anchorEnd;
        continue;
      }
      final tagEnd = _htmlTagEnd(text, i);
      if (tagEnd != -1) {
        i = tagEnd + 1;
        continue;
      }
    } else if (char == 0x28) {
      pendingOpen = i;
    } else if (char == 0x29) {
      if (pendingOpen != -1) {
        result
          ..write(text.substring(written, pendingOpen))
          ..write('<small>')
          ..write(text.substring(pendingOpen, i + 1))
          ..write('</small>');
        written = i + 1;
      }
      pendingOpen = -1;
    }
    i++;
  }
  if (written == 0) return text;
  result.write(text.substring(written));
  return result.toString();
}

final RegExp _whitespaceRun = RegExp(r'\s+');
final RegExp _linkAnchorOpeningTag = RegExp(r'^<([a-zA-Z][a-zA-Z0-9:-]*)\b');
final RegExp _linkAnchorClasses = RegExp(
  r'''(?:^|\s)class\s*=\s*(["'])(.*?)\1''',
  caseSensitive: false,
);

int _linkAnchorElementEnd(String text, int start) {
  final tagEnd = _htmlTagEnd(text, start);
  if (tagEnd == -1) return -1;
  final opening = text.substring(start, tagEnd + 1);
  if (!opening.contains('link-anchor')) return -1;
  final tag = _linkAnchorOpeningTag.firstMatch(opening);
  final classes = _linkAnchorClasses.firstMatch(opening)?.group(2);
  if (tag == null ||
      classes == null ||
      !classes.split(_whitespaceRun).contains('link-anchor')) {
    return -1;
  }
  final close = RegExp(
    '</${RegExp.escape(tag.group(1)!)}\\s*>',
    caseSensitive: false,
  ).allMatches(text, tagEnd + 1).firstOrNull;
  return close?.end ?? -1;
}

int _htmlTagEnd(String text, int start) {
  if (text.startsWith('<!--', start)) {
    final commentEnd = text.indexOf('-->', start + 4);
    return commentEnd == -1 ? -1 : commentEnd + 2;
  }

  if (start + 1 >= text.length) return -1;
  final first = text[start + 1];
  final firstCode = first.codeUnitAt(0);
  final startsWithLetter =
      (firstCode >= 65 && firstCode <= 90) ||
      (firstCode >= 97 && firstCode <= 122);
  if (!startsWithLetter && first != '!' && first != '/' && first != '?') {
    return -1;
  }

  String? quote;
  for (var i = start + 1; i < text.length; i++) {
    final char = text[i];
    if (quote != null) {
      if (char == quote) quote = null;
    } else if (char == '"' || char == "'") {
      quote = char;
    } else if (char == '>') {
      return i;
    }
  }
  return -1;
}

/// מילת "יקוק" או "ידוד" (כך מוצג שם הוי"ה) עם עד שתי אותיות שימוש, כל אות
/// עם הניקוד שלה. הכלל היחיד לזיהוי — בחיפוש הכללי ובחיפוש בתוך ספר.
final RegExp _holyNamePlaceholderWord = RegExp(
  r'^((?:[\u05D5\u05D1\u05DB\u05DC\u05DE\u05E9\u05D4]\p{Mn}*){0,2})'
  r'\u05D9(\p{Mn}*)([\u05E7\u05D3])(\p{Mn}*)\u05D5(\p{Mn}*)\3(\p{Mn}*)$',
  unicode: true,
);
const String holyNamePlaceholder = '\u05D9\u05E7\u05D5\u05E7';

/// "ידוד" — צורת התצוגה החלופית של שם הוי"ה ([HolyNameStyle.daletDalet]).
const String holyNameDaletPlaceholder = '\u05D9\u05D3\u05D5\u05D3';

/// כל צורות התצוגה של שם הוי"ה שמשתמש עשוי להקליד בחיפוש.
const List<String> holyNamePlaceholders = [
  holyNamePlaceholder,
  holyNameDaletPlaceholder,
];

/// [token] — מילה אחת של [splitQueryWords] — עם שם הוי"ה במקום "יקוק" ועם
/// הניקוד שהוקלד, או `null` כשאינה מילת "יקוק".
String? holyNameForPlaceholderWord(String token) {
  final m = _holyNamePlaceholderWord.firstMatch(token);
  if (m == null) return null;
  return '${m[1]}\u05D9${m[2]}\u05D4${m[4]}\u05D5${m[5]}\u05D4${m[6]}';
}

/// מוסיף לכל מילת "יקוק" ב-[query] את שם הוי"ה כמילה חלופית: החיפוש וההדגשה
/// רצים על הטקסט המקורי, לא על התצוגה. קריאה חוזרת אינה משנה דבר.
Map<int, List<String>> withHolyNameAlternatives(
  String query,
  Map<int, List<String>> alternativeWords,
) {
  final mentioned = [query, ...alternativeWords.values.expand((w) => w)].any(
    (text) => holyNamePlaceholders.any(removeVolwels(text).contains),
  );
  if (!mentioned) return alternativeWords;
  Map<int, List<String>>? result;
  final words = splitQueryWords(query);
  for (var i = 0; i < words.length; i++) {
    final existing = alternativeWords[i] ?? const <String>[];
    final added = <String>{
      for (final word in [words[i], ...existing])
        if (holyNameForPlaceholderWord(word) case final name?
            when !existing.contains(name))
          name,
    };
    if (added.isEmpty) continue;
    result ??= Map<int, List<String>>.of(alternativeWords);
    result[i] = [...existing, ...added];
  }
  return result ?? alternativeWords;
}

/// סגנון החלפת שם הקודש בתצוגה.
enum HolyNameStyle {
  /// החלפת ה' ב-ק' (יקוק) תוך שמירת הניקוד.
  kufKuf('kuf'),

  /// החלפה ב"ה'" — הניקוד והטעמים של השם עצמו מושמטים.
  hehApostrophe('heh'),

  /// החלפה ב"יי": ניקוד ה-ו וה-ה האחרונה עובר ל-י השנייה (יְיָ).
  doubleYod('yy'),

  /// החלפת ה' ב-ד' (ידוד) תוך שמירת הניקוד והטעמים, כמו [kufKuf].
  daletDalet('dalet');

  final String storageKey;
  const HolyNameStyle(this.storageKey);

  static HolyNameStyle fromStorage(String? key) => HolyNameStyle.values
      .firstWhere((s) => s.storageKey == key, orElse: () => kufKuf);
}

String replaceHolyNames(
  String s, {
  HolyNameStyle style = HolyNameStyle.kufKuf,
}) {
  final matches = findReplaceableHolyNames(s);
  if (matches.isEmpty) return s;

  final out = StringBuffer();
  var copied = 0;
  for (final match in matches) {
    out
      ..write(s.substring(copied, match.start))
      ..write(switch (style) {
        HolyNameStyle.kufKuf =>
          'י${match[1]}ק${match[2]}ו${match[3]}ק${match[4]}',
        HolyNameStyle.hehApostrophe => "ה'",
        HolyNameStyle.doubleYod => 'י${match[1]}י${match[3]}${match[4]}',
        HolyNameStyle.daletDalet =>
          'י${match[1]}ד${match[2]}ו${match[3]}ד${match[4]}',
      });
    copied = match.end;
  }
  return (out..write(s.substring(copied))).toString();
}

/// שמות הקודש ש-[replaceHolyNames] תחליף, בטווחי התווים המקוריים.
List<Match> findReplaceableHolyNames(String s) {
  List<Match>? matches;
  // סריקת RegExp על כל השורה יקרה בשורות ארוכות, לכן מנסים
  // התאמה רק כשאחרי ה-י באות "הוה", בדילוג על כל מה שעשוי להיות Mn.
  for (var i = s.indexOf('י'); i >= 0; i = s.indexOf('י', i + 1)) {
    if (!_mayBeHolyName(s, i)) continue;
    final match = _holyName.matchAsPrefix(s, i);
    if (match == null) continue;
    i = match.end - 1;
    if (_hasThreeContiguousHebrewLettersBeforeMatch(s, match.start)) continue;
    (matches ??= <Match>[]).add(match);
  }
  return matches ?? const <Match>[];
}

/// מסנן מקדים ל-[_holyName]: "הוה" אחרי ה-י, בדילוג על כל יחידה שעשויה להיות
/// Mn (כולן ≥ U+0300; אות עברית אינה Mn). ההתאמה עצמה נבדקת ב-RegExp.
bool _mayBeHolyName(String s, int yod) {
  var j = yod + 1;
  for (final letter in const [0x05D4, 0x05D5, 0x05D4]) {
    while (j < s.length) {
      final c = s.codeUnitAt(j);
      if (c < 0x0300 || (c >= 0x05D0 && c <= 0x05EA)) break;
      j++;
    }
    if (j >= s.length || s.codeUnitAt(j) != letter) return false;
    j++;
  }
  return true;
}

final RegExp _nonspacingMark = RegExp(r'[\p{Mn}]', unicode: true);

bool _hasThreeContiguousHebrewLettersBeforeMatch(String text, int matchStart) {
  var contiguousLetters = 0;

  for (var index = matchStart - 1; index >= 0; index--) {
    final c = text.codeUnitAt(index);

    if (c >= 0x05D0 && c <= 0x05EA) {
      contiguousLetters++;
      if (contiguousLetters >= 3) {
        return true;
      }
      continue;
    }

    // אין Mn מתחת ל-U+0300 — חוסך הקצאת מחרוזת ובדיקת RegExp לרוב התווים.
    if (c >= 0x0300 && _nonspacingMark.hasMatch(text[index])) {
      continue;
    }

    break;
  }

  return false;
}

bool _isTeamimMark(int c) =>
    (c >= 0x0591 && c <= 0x05AF) || c == 0x05BD || c == 0x05BE || c == 0x05C0;

/// מקף הופך לרווח; פסק (ורווח או מקף שצמודים לפניו), מתג וטעמים נמחקים.
String removeTeamim(String s) {
  if (!_nonLatin1.hasMatch(s)) return s;
  var firstChange = 0;
  while (firstChange < s.length && !_isTeamimMark(s.codeUnitAt(firstChange))) {
    firstChange++;
  }
  if (firstChange == s.length) return s;

  final units = Uint16List(s.length);
  var n = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x05BE) {
      units[n++] = 0x20;
    } else if (c == 0x05C0) {
      final prev = i > 0 ? s.codeUnitAt(i - 1) : 0;
      if (prev == 0x20 || prev == 0x05BE) n--;
    } else if (c != 0x05BD && (c < 0x0591 || c > 0x05AF)) {
      units[n++] = c;
    }
  }
  return String.fromCharCodes(units, 0, n);
}

/// נורמליזציה להתאמת מקור: בלי ניקוד, טעמים, גרשיים ופיסוק; "שו"ע" → "שוע".
/// "ב." → "ב א", "ב:" → "ב ב" לרצף 1–3 אותיות שלפניו אין גרש ("פ"א." = קיצור).
String normalizeForFindRefMatch(String input) {
  // שלב 1: כמו removeVolwels — מקף, פסק ו-| לרווח; ניקוד וטעמים נמחקים.
  final units = Uint16List(input.length);
  var n = 0;
  for (var i = 0; i < input.length; i++) {
    final c = input.codeUnitAt(i);
    if (c == 0x05BE || c == 0x05C0 || c == 0x7C) {
      units[n++] = 0x20;
    } else if (c < 0x0591 || c > 0x05C7) {
      units[n++] = c;
    }
  }

  // שלב 2: ציון עמוד, מחיקת גרשיים, החלפת תווים אסורים ואיחוד רווחים.
  final out = Uint16List(n + (n >> 1) + 1);
  var m = 0;
  var pendingSpace = false;
  void emit(int c) {
    if (_isFindRefQuote(c)) return;
    if (c >= 0x41 && c <= 0x5A) {
      c += 0x20;
    } else if (!((c >= 0x61 && c <= 0x7A) ||
        (c >= 0x30 && c <= 0x39) ||
        (c >= 0x0590 && c <= 0x05FF))) {
      pendingSpace = true;
      return;
    }
    if (pendingSpace) {
      if (m > 0) out[m++] = 0x20;
      pendingSpace = false;
    }
    out[m++] = c;
  }

  var i = 0;
  while (i < n) {
    final c = units[i];
    if (!_isHebrewLetter(c)) {
      emit(c);
      i++;
      continue;
    }
    // תמיד תחילת רצף אותיות: אות שקודמת לה אות כבר נצרכה בתוך הרצף.
    var end = i + 1;
    while (end < n && _isHebrewLetter(units[end])) {
      end++;
    }
    for (var k = i; k < end; k++) {
      emit(units[k]);
    }
    if (end - i <= 3 &&
        end < n &&
        (units[end] == 0x2E || units[end] == 0x3A) &&
        (end + 1 == n || _isRegExpWhitespace(units[end + 1])) &&
        (i == 0 || !_isFindRefQuote(units[i - 1]))) {
      pendingSpace = true;
      emit(units[end] == 0x2E ? 0x05D0 : 0x05D1);
      end++;
    }
    i = end;
  }
  return String.fromCharCodes(out, 0, m);
}

bool _isHebrewLetter(int c) => c >= 0x05D0 && c <= 0x05EA;

bool _isFindRefQuote(int c) =>
    c == 0x22 || c == 0x27 || c == 0x05F3 || c == 0x05F4;

/// התווים ש-`\s` תופס ב-RegExp של Dart (תקן JS), לא ה-White_Space של trim.
bool _isRegExpWhitespace(int c) {
  if (c <= 0x20) return c == 0x20 || (c >= 0x09 && c <= 0x0D);
  if (c < 0xA0) return false;
  return c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000 ||
      c == 0xFEFF;
}

/// מחזיר את [titleToken] בלי אות-חיבור פותחת שהמשתמש עשוי לא להקליד —
/// ה' הידיעה ("הטור" → "טור") או ו' החיבור ("וברכת" → "ברכת") — או null
/// אם אין כזו.
///
/// הדרישה לאורך >= 3 מותירה שארית באורך >= 2, כדי שטוקן מיקום של אות בודדת
/// ("עמוד א") לא ייבלע. [allowVav] כבוי בטוקן הפותח את הכותרת: שם ו' היא
/// חלק מהשם ("ויקרא", "וזה לשונו", "וביום השבת") ולא אות חיבור.
String? titleTokenWithoutConjunction(
  String titleToken, {
  required bool allowVav,
}) {
  if (titleToken.length < 3) return null;
  final first = titleToken[0];
  if (first == 'ה' || (allowVav && first == 'ו')) {
    return titleToken.substring(1);
  }
  return null;
}

/// טוקני [normalizedTitle] בתוספת הגרסאות בלי אות-חיבור פותחת — לשאלה "האם
/// המילה הזו היא מילה מכותרת הספר". ראו [titleTokenWithoutConjunction].
Set<String> titleMatchTokens(String normalizedTitle) =>
    titleMatchTokensOf(normalizedTitle.split(' '));

/// [titleMatchTokens] לכותרת שכבר פוצלה לטוקנים.
Set<String> titleMatchTokensOf(List<String> tokens) {
  final result = <String>{...tokens};
  for (var i = 0; i < tokens.length; i++) {
    final bare = titleTokenWithoutConjunction(tokens[i], allowVav: i > 0);
    if (bare != null) result.add(bare);
  }
  return result;
}

/// ציטוט דף מנותח: מספר הדף ועמוד אופציונלי ("א"/"ב").
typedef DafCitation = ({String number, String? amud});

/// בשו"ת היחידה שמצוטטת "סימן" נקראת בתוכן העניינים לעתים "שאלה"/"תשובה".
const List<String> responsaUnitWords = ['שאלה', 'תשובה'];

/// שמות שונים לאותה רמה ממוספרת ("כלל לה" מול "שער לה", ס"ק מול "סעיף").
/// "פרק", "משנה" ו"סימן" אינם כאן: בספרים רבים יש תחתם רמה ממוספרת נוספת.
const List<Set<String>> _structureWordGroups = [
  {'שער', 'כלל', 'מאמר'},
  {'סעיף', 'סק'},
  {'הלכה', 'דין', 'אות', 'פסקה'},
];

bool _isSiman(String token) => token == 'סימן' || token == 'סי';

/// מילת מבנה שיש לה שם חלופי בתוכן העניינים — ראו [matchesOtherStructureWord].
bool isStructureWord(String token) =>
    _isSiman(token) || _structureWordGroups.any((g) => g.contains(token));

/// האם כותרת הערך [ownTokens] נקראת בשם חלופי של מילת המבנה [token].
/// ל"סימן" החלופות הן [responsaUnitWords].
bool matchesOtherStructureWord(String token, List<String> ownTokens) {
  if (_isSiman(token)) return responsaUnitWords.any(ownTokens.contains);
  for (final group in _structureWordGroups) {
    if (group.contains(token)) {
      return ownTokens.any((t) => t != token && group.contains(t));
    }
  }
  return false;
}

/// מחזיר טוקן + גרסת טרנספוזיציה לאותיות עבריות דו-תווניות.
/// לדוגמה: "טל" → ["טל", "לט"] (שתי שיטות מניין עבריות ל-39).
List<String> hebrewTokenAlternatives(String token) {
  if (token == 'סי') return const ['סי', 'סימן'];
  // "סק" הפוך הוא "קס" (160) — מילת מבנה אינה מספר.
  if (isStructureWord(token)) return [token];
  if (token.length == 2) {
    final c0 = token.codeUnitAt(0);
    final c1 = token.codeUnitAt(1);
    // אותיות עבריות U+05D0–U+05EA
    if (c0 >= 0x05D0 &&
        c0 <= 0x05EA &&
        c1 >= 0x05D0 &&
        c1 <= 0x05EA &&
        c0 != c1) {
      return [token, '${token[1]}${token[0]}'];
    }
  }
  return [token];
}

/// האם [token] הוא ראשי-תיבות של [words] — כל מילה תורמת תחילית רצופה
/// והצירוף שווה בדיוק לטוקן ("יוד" ← "יורה דעה", "אהע" ← "אבן העזר").
/// הסף (3 תווים, שתי מילים לפחות) מונע מטוקן-מיקום קצר להיתפס ככותרת.
bool hebrewAbbreviationMatchesWords(String token, List<String> words) {
  if (token.length < 3 || words.length < 2) return false;

  bool walk(int wordIndex, int pos) {
    if (wordIndex == words.length) return pos == token.length;
    final word = words[wordIndex];
    final remaining = token.length - pos;
    if (remaining <= 0) return false;
    final maxLen = word.length < remaining ? word.length : remaining;
    for (var len = 1; len <= maxLen; len++) {
      if (word.codeUnitAt(len - 1) != token.codeUnitAt(pos + len - 1)) break;
      if (walk(wordIndex + 1, pos + len)) return true;
    }
    return false;
  }

  return walk(0, 0);
}

/// מנתח טוקני-מיקום כציטוט דף בפורמט "מספר ואחריו עמוד אופציונלי" (אחרי הפשטת
/// "דף"/"עמוד"). מחזיר null אם אינו ציטוט דף נקי — אז המתקשר משתמש בהתאמה
/// הרגילה. הבחנה זו מונעת ש-"ב" בודד (מספר דף) ייתפס ע"י סימון צד ע"ב
/// (הנקודתיים שבנרמול הופכות ל-"ב") של כל דף במסכת.
DafCitation? parseDafCitation(List<String> tokens) {
  final loc = tokens
      .where((t) => t != 'דף' && t != 'עמוד')
      .toList(growable: false);
  if (loc.isEmpty) return null;

  // מספר דף: 1–3 אותיות עבריות בלבד (כדי לא לתפוס מילות-הקשר כמו "ראשון").
  final number = loc.first;
  if (number.isEmpty ||
      number.length > 3 ||
      !number.codeUnits.every((c) => c >= 0x05D0 && c <= 0x05EA)) {
    return null;
  }

  String? amud;
  if (loc.length >= 2) {
    if (loc[1] == 'א' || loc[1] == 'ב') {
      amud = loc[1];
    } else {
      return null; // טוקן מיקום שני שאינו עמוד — אינו ציטוט דף פשוט
    }
  }
  if (loc.length > (amud != null ? 2 : 1)) return null;
  return (number: number, amud: amud);
}

/// ציטוט דף מהטוקן "דף" ואילך, גם כששם קודם לו ("מאימתי דף ב"), או null.
DafCitation? parseDafCitationFromDafToken(List<String> tokens) {
  final dafAt = tokens.indexOf('דף');
  return dafAt < 0 ? null : parseDafCitation(tokens.sublist(dafAt));
}

/// התאמה מיקומית של טוקני ערך בפורמט "דף מספר עמוד" לציטוט דף [cite].
/// מחזיר null אם הערך אינו בפורמט "דף ..." (אז המתקשר משתמש בהתאמה הרגילה),
/// אחרת bool האם המספר (וגם העמוד, אם צוין בשאילתה) תואמים.
///
/// [implicitDaf] מקבל גם כותרת בלי "דף" — "ב." או "תלמוד ב." — ומיועד רק
/// לשאילתה עם "דף" בספר שבנוי מדפים; אחרת "ב." הוא סעיף ממוספר.
bool? matchDafCitation(
  List<String> ownTokens,
  DafCitation cite, {
  bool implicitDaf = false,
}) {
  var heading = ownTokens;
  if (implicitDaf && _isBareDafHeading(heading)) {
    heading = ['דף', ...heading.sublist(heading.length - 2)];
  }
  if (heading.length < 2 || heading.first != 'דף') return null;
  if (!hebrewTokenAlternatives(cite.number).contains(heading[1])) {
    return false;
  }
  if (cite.amud != null) {
    // "דף מג עמוד א": העמוד אחרי המילה "עמוד".
    final amudAt = heading.length > 3 && heading[2] == 'עמוד' ? 3 : 2;
    final entryAmud = heading.length > amudAt
        ? _amudToken(heading[amudAt])
        : null;
    if (cite.amud != entryAmud) return false;
  }
  return true;
}

/// עמוד כטוקן מנורמל: "א"/"ב" (מ-"."/":" או "עמוד א") או "עא"/"עב" (ע"א/ע"ב).
String? _amudToken(String token) => switch (token) {
  'א' || 'עא' => 'א',
  'ב' || 'עב' => 'ב',
  _ => null,
};

/// "ב." / "תלמוד ב." אחרי נרמול: מספר דף ועמוד, בלי "דף".
bool _isBareDafHeading(List<String> tokens) {
  final start = tokens.length == 3 && tokens.first == 'תלמוד' ? 1 : 0;
  if (tokens.length - start != 2) return false;
  final number = tokens[start];
  return number.length <= 3 &&
      number.codeUnits.every((c) => c >= 0x05D0 && c <= 0x05EA) &&
      (tokens[start + 1] == 'א' || tokens[start + 1] == 'ב');
}

/// האם כותרת ה"דף" הקרובה בנתיב (הערך עצמו או האב הקרוב) תואמת ל-[cite].
/// "ב" של "דף יב" או של תת-כותרת תחתיו אינו דף ב.
bool nearestDafInPathMatches(List<String> pathTokens, DafCitation cite) {
  final dafAt = pathTokens.lastIndexOf('דף');
  return dafAt >= 0 &&
      matchDafCitation(pathTokens.sublist(dafAt), cite) == true;
}

/// בודק אם כותרת TOC תואמת להפניה חופשית של תוסף (למשל "ס\"ד ע\"ב" ↔ "דף סד:").
/// תחילה התאמה גולמית, ואז התאמת טוקנים מנורמלים — כדי לגשר על פערי
/// גרשיים, "דף"/"עמוד", וסימון העמוד ("ע\"א/ע\"ב" מול ".":/":") שבין התוסף ל-TOC.
bool tocTextMatchesRef(String tocText, String ref) {
  if (ref.isEmpty) return false;
  if (tocText.contains(ref)) return true;
  final refTokens = _refMatchTokens(ref);
  if (refTokens.isEmpty) return false;
  final tocTokens = _refMatchTokens(tocText);
  // תת-רצף מסודר — הסדר מבדיל בין מספר הדף לציון העמוד,
  // כך ש"ב ע\"א" (ב,א) לא יתאים ל"דף א:" (א,ב).
  var ti = 0;
  for (final token in refTokens) {
    while (ti < tocTokens.length && tocTokens[ti] != token) {
      ti++;
    }
    if (ti == tocTokens.length) return false;
    ti++;
  }
  return true;
}

List<String> _refMatchTokens(String s) => normalizeForFindRefMatch(s)
    .split(' ')
    .map((t) => t == 'עא' ? 'א' : (t == 'עב' ? 'ב' : t))
    .where((t) => t.isNotEmpty && t != 'דף' && t != 'עמוד')
    .toList();

//פונקציה לחלוקת מפרשים לפי תקופה
///
/// [source] — המקור של הספר הפתוח: מפרשי מסד מצורף מסווגים קודם לפי הדורות
/// של המסד שלו. [sourceByTitle] — מפרש ממסד אחר (קישור חוצה-מסדים).
Future<Map<String, List<String>>> splitByEra(
  List<String> titles, {
  BookSource source = BookSource.official,
  Map<String, BookSource> sourceByTitle = const {},
}) async {
  // טעינת ה-cache פעם אחת בהתחלה (אם עדיין לא נטען).
  // קריאות מקבילות חולקות את אותה טעינה ולא רואות מפה ריקה באמצע.
  if (_shouldLoadCsvCache()) {
    await (_csvCacheLoading ??= _loadCsvCache());
  }
  final overlays = <BookSource, Map<String, String>>{
    source: await _eraOverlayFor(source),
  };
  for (final other in sourceByTitle.values.toSet()) {
    if (!overlays.containsKey(other)) {
      overlays[other] = await _eraOverlayFor(other);
    }
  }

  // יוצרים מבנה נתונים ריק לכל הקטגוריות
  final Map<String, List<String>> byEra = {
    for (var category in _eraCategories) category: [],
    _defaultCategory: [],
  };

  // ממיינים כל פרשן לקטגוריה הראשונה שמתאימה לו (סינכרוני!)
  for (final t in titles) {
    final overlay = overlays[sourceByTitle[t] ?? source]!;
    final category = _getTopicSync(t, overlay);
    byEra[category]!.add(t);
  }

  // מחזירים את כל הקטגוריות, גם אם הן ריקות
  return byEra;
}

/// גרסה סינכרונית של hasTopic - משתמשת ב-cache שכבר נטען
String _getTopicSync(String title, [Map<String, String> overlay = const {}]) {
  // הדור נלקח מטבלת book_generation ב-DB; ספר שאינו מתויג -> "מפרשים נוספים"
  final generationRaw = overlay[title] ?? _csvCache?[title];
  if (generationRaw != null) {
    final parsedCategories = generationRaw
        .split(',')
        .map((e) => _mapGenerationToCategory(e.trim()))
        .toSet();

    // העדפת התקופה המוקדמת ביותר על פי סדר הקטגוריות
    for (final category in _eraCategories) {
      if (parsedCategories.contains(category)) {
        return category;
      }
    }
    return parsedCategories.first;
  }

  return _defaultCategory;
}

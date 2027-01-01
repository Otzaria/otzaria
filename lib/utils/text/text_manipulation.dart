import 'dart:async';
import 'dart:collection';

import 'package:otzaria/search/models/search_engine_types.dart'
    show HighlightPattern;
import 'package:otzaria_search/otzaria_text.dart'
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
import 'package:otzaria/migration/database/daos/author_dao.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/utils/many_listener_value_notifier.dart';
import 'package:otzaria/search/models/search_match_policy.dart';
import 'package:otzaria/theme/search_highlight_css.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart'
    show
        LiteralEdgeCheck,
        isOverlongSearchQuery,
        literalEdgeCheck,
        literalPartialRegularLetter;
import 'package:otzaria/search/utils/user_regex_query.dart';

export 'find_ref_text_matching.dart';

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

/// כמו `replaceAll` של מחלקת [isSearchInvisibleUnit], בלולאה: נקרא על כל שורה
/// שהחיפוש בספר מנקה, וב-RegExp זה היה כמחצית מזמן הניקוי.
String removeSearchInvisibles(String text) {
  var i = 0;
  while (i < text.length && !isSearchInvisibleUnit(text.codeUnitAt(i))) {
    i++;
  }
  if (i == text.length) return text;
  final out = StringBuffer(text.substring(0, i));
  for (; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (!isSearchInvisibleUnit(c)) out.writeCharCode(c);
  }
  return out.toString();
}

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
  'emsp13': ' ',
  'emsp14': ' ',
  'numsp': ' ',
  'puncsp': ' ',
  'hairsp': ' ',
  'newline': ' ',
  'tab': ' ',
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
/// הסינון של מקרים כמו "ויגביהוהו" או "ניהוה" מתבצע בקוד, כדי שנוכל להתעלם
/// מסימני ניקוד וטעמים שלפני השם בלי לפספס מקרים כמו "לַֽיהֹוָֽה".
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

/// מקף ו-| הופכים לרווח; ניקוד וטעמים (U+0591–U+05C7) נמחקים; פסק נבלע
/// ברווח שסביבו ([_removeMarksCollapsingPaseq]).
/// קלט נקי מוחזר ללא העתקה; ניקוי נעשה על יחידות הקוד בלי מחרוזות ביניים.
String removeVolwels(String s, {List<int>? sourceOffsets}) {
  // ב-Latin1 אין ניקוד עברי; החלפה מובנית חוסכת סריקה והעתקה ב-Dart.
  if (!_nonLatin1.hasMatch(s)) return s.replaceAll('|', ' ');

  var firstChange = 0;
  while (firstChange < s.length) {
    final c = s.codeUnitAt(firstChange);
    if (c == 0x7C || (c >= 0x0591 && c <= 0x05C7)) break;
    firstChange++;
  }
  if (firstChange == s.length) return s;
  // מיפוי ההיסטים נכתב במקום, ולכן מזהים פסק לפני כתיבה שעלולה לדרוס מקור.
  if (sourceOffsets != null && s.contains('\u05C0')) {
    return _removeMarksCollapsingPaseq(s, sourceOffsets, nikud: true);
  }

  final units = Uint16List(s.length);
  var n = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x05BE || c == 0x7C) {
      sourceOffsets?[n] = sourceOffsets[i];
      units[n++] = 0x20;
    } else if (c < 0x0591 || c > 0x05C7) {
      sourceOffsets?[n] = sourceOffsets[i];
      units[n++] = c;
    } else if (c == 0x05C0) {
      return _removeMarksCollapsingPaseq(s, null, nikud: true, buffer: units);
    }
  }
  if (sourceOffsets != null) sourceOffsets.length = n;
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
String removeNikudOnly(String s, {List<int>? sourceOffsets}) {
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
    sourceOffsets?[n] = sourceOffsets[i];
    units[n++] = c;
  }
  if (sourceOffsets != null) sourceOffsets.length = n;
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
String removeMarks(
  String s, {
  required bool nikud,
  required bool teamim,
  List<int>? sourceOffsets,
}) {
  if (nikud && teamim) return removeVolwels(s, sourceOffsets: sourceOffsets);
  if (teamim) return removeTeamim(s, sourceOffsets: sourceOffsets);
  if (nikud) return removeNikudOnly(s, sourceOffsets: sourceOffsets);
  return s;
}

final RegExp _htmlBreak = RegExp(r'<br\s*/?>', caseSensitive: false);

final RegExp _carriageReturn = RegExp(r'\r\n?');

String _replaceWithOffsets(
  String text,
  Pattern pattern,
  String replacement,
  List<int>? sourceOffsets,
) {
  if (sourceOffsets == null) return text.replaceAll(pattern, replacement);
  final previous = sourceOffsets.toList();
  sourceOffsets.clear();
  var start = 0;
  final result = text.replaceAllMapped(pattern, (match) {
    sourceOffsets
      ..addAll(previous.getRange(start, match.start))
      ..addAll(List.filled(replacement.length, previous[match.start]));
    start = match.end;
    return replacement;
  });
  sourceOffsets.addAll(previous.getRange(start, previous.length));
  return result;
}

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
String removePunctuation(String text, {List<int>? sourceOffsets}) {
  if (text.isEmpty) return text;

  final hadHtmlBreaks = _htmlBreak.hasMatch(text);
  // סריקת RegExp של \r איטית גם כשאין התאמה, ורוב הטקסט בלי \r.
  var normalizedText = text.contains('\r')
      ? _replaceWithOffsets(text, _carriageReturn, '\n', sourceOffsets)
      : text;
  if (hadHtmlBreaks) {
    normalizedText = _replaceWithOffsets(
      normalizedText,
      _htmlBreak,
      '\n',
      sourceOffsets,
    );
  }

  final lines = normalizedText.split('\n');
  final processedLines = <String>[];
  final originalEndsWithAllowed = <bool>[];

  final processedOffsets = sourceOffsets == null ? null : <List<int>>[];
  final lineBreaks = sourceOffsets == null ? null : <int>[];
  var start = 0;
  for (final line in lines) {
    final lineOffsets = sourceOffsets?.sublist(start, start + line.length);
    if (lineOffsets != null) {
      processedOffsets!.add(lineOffsets);
      start += line.length;
      lineBreaks!.add(
        start < sourceOffsets!.length ? sourceOffsets[start] : -1,
      );
      start++;
    }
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
    String processed = stripNonAcronymQuotes(line, sourceOffsets: lineOffsets);

    final lastAllowedPunctuationIndex = _trailingAllowedPunctuation(processed);

    // תגי HTML נשמרים בשלמותם כדי שפיסוק בתוך href לא ישבור קישורים.
    final buffer = StringBuffer();
    var written = 0;
    void writeUnit(int ch, int sourceIndex) {
      buffer.writeCharCode(ch);
      lineOffsets?[written++] = lineOffsets[sourceIndex];
    }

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
        writeUnit(ch, i);
        if (ch == 0x3E) inTag = false; // >
        continue;
      }

      if (ch == 0x3C) {
        // <
        inTag = true;
        writeUnit(ch, i);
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
          if (lineOffsets != null) {
            final length = entity.end - i;
            lineOffsets.setRange(written, written + length, lineOffsets, i);
            written += length;
          }
          i = entity.end - 1;
          continue;
        }
      }

      if (ch == 0x28) {
        // (
        parenDepth++;
        writeUnit(ch, i);
        previous = ch;
        previousWasLiteralSpace = false;
        continue;
      }

      if (ch == 0x29) {
        // )
        if (parenDepth > 0) {
          parenDepth--;
        }
        writeUnit(ch, i);
        previous = ch;
        previousWasLiteralSpace = false;
        continue;
      }

      final isAllowedAtEnd = ch == 0x2E || ch == 0x3A; // . :

      if ((parenDepth > 0 && isAllowedAtEnd) ||
          (isAllowedAtEnd &&
              lastAllowedPunctuationIndex != null &&
              i >= lastAllowedPunctuationIndex)) {
        writeUnit(ch, i);
        previous = ch;
        previousWasLiteralSpace = false;
        continue;
      }

      if (isRemovablePunctuationUnit(ch)) {
        if (i >= nextVisible.$2) {
          nextVisible = _nextVisibleUnit(processed, i + 1);
        }
        if (punctuationSeparatesWords(previous, nextVisible.$1)) {
          writeUnit(0x20, i);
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

      writeUnit(ch, i);
      previous = ch;
      previousWasLiteralSpace = ch == 0x20;
    }
    if (lineOffsets != null) lineOffsets.length = written;
    processed = buffer.toString();

    processedLines.add(processed);
  }

  final finalResult = StringBuffer();
  sourceOffsets?.clear();
  void writeBreak(String text, int index) {
    finalResult.write(text);
    if (sourceOffsets != null) {
      sourceOffsets.add(index < 0 ? -1 : lineBreaks![index]);
    }
  }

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
        writeBreak('\n', i - 1);
        lastCharWasNewline = true;
        lastCharWasSpace = false;
      }
      finalResult.write(line);
      if (sourceOffsets != null) sourceOffsets.addAll(processedOffsets![i]);
      if (i < processedLines.length - 1) {
        writeBreak('\n', i);
        lastCharWasNewline = true;
        lastCharWasSpace = false;
      }
      continue;
    }

    if (finalResult.isNotEmpty && !lastCharWasNewline && !lastCharWasSpace) {
      writeBreak(' ', i - 1);
      lastCharWasSpace = true;
      lastCharWasNewline = false;
    }

    finalResult.write(line);
    if (sourceOffsets != null) sourceOffsets.addAll(processedOffsets![i]);
    lastCharWasNewline = false;
    lastCharWasSpace = false;

    if (shouldKeepNewline && i < processedLines.length - 1) {
      writeBreak('\n', i);
      lastCharWasNewline = true;
    }
  }

  final result = finalResult.toString();
  if (!hadHtmlBreaks) {
    return result;
  }
  return _replaceWithOffsets(result, '\n', '<br>', sourceOffsets);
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
String stripNonAcronymQuotes(String text, {List<int>? sourceOffsets}) {
  final removed = removedQuoteOffsets(text);
  if (removed.isEmpty) return text;
  final result = StringBuffer();
  var lastEnd = 0;
  var written = 0;
  void copy(int end) {
    result.write(text.substring(lastEnd, end));
    sourceOffsets?.setRange(
      written,
      written + end - lastEnd,
      sourceOffsets,
      lastEnd,
    );
    written += end - lastEnd;
  }

  for (final offset in removed) {
    copy(offset);
    lastEnd = offset + 1;
  }
  copy(text.length);
  if (sourceOffsets != null) sourceOffsets.length = written;
  return result.toString();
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
final Map<String, Future<void>> _primedHighlightInFlight = {};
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
///
/// מחזיר `false` רק כשההבאה עצמה נכשלה; אחרת אין מה לנסות שוב (התבנית נשמרה,
/// המנוע לא החזיר תבנית, או שאין עוד קורא גלוי שממתין לה).
Future<bool> primeHighlightPattern({
  required String searchQuery,
  required Map<String, Map<String, bool>> searchOptions,
  required Map<int, List<String>> alternativeWords,
  required Map<String, String> spacingValues,
  required int searchDistance,
  required bool isFuzzy,
  bool anyOrder = false,
  SearchQuerySemantics querySemantics = SearchQuerySemantics.regular,
  // קורא גלוי שמצטרף להכנה של חיפוש אחר מנסה בעצמו אם הבעלים המקורי בוטל.
  bool Function()? retryIfWaiting,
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
  if (_primedHighlightCache.containsKey(key)) return true;
  var pending = _primedHighlightInFlight[key];
  while (pending != null) {
    if (retryIfWaiting == null) return true;
    await pending;
    if (_primedHighlightCache.containsKey(key) || !retryIfWaiting()) {
      return true;
    }
    pending = _primedHighlightInFlight[key];
  }
  final done = Completer<void>();
  _primedHighlightInFlight[key] = done.future;
  var fetched = false;
  try {
    final pattern = await fetch();
    fetched = true;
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
    done.complete();
  }
  return fetched;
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
  bool partialWordMatch = false,
  bool localLiteralSearch = false,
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
  String keyOf(Map<int, List<String>> alternatives) => _highlightRequestKey(
    searchQuery,
    searchOptions,
    alternatives,
    spacingValues,
    searchDistance,
    isFuzzy,
    anyOrder,
    querySemantics,
  );
  // תבנית מבוססת-אינדקס שהוזנה מראש קודמת ל-fallback: היא מדגישה את
  // הווריאנטים שהחיפוש באמת התאים, לא רק את צורת השאילתה. היא הוכנה בלי
  // החלופה של ההתאמה החלקית, ולכן נמצאת לפי המפתח שבלעדיה.
  var key = keyOf(alternativeWords);
  final primed = localLiteralSearch && partialWordMatch
      ? null
      : _primedHighlightCache[key];
  if (primed != null) {
    return primed;
  }
  if (partialWordMatch) {
    final extended = _withPartialRegularLetter(searchQuery, alternativeWords);
    if (!identical(extended, alternativeWords)) {
      alternativeWords = extended;
      key = keyOf(alternativeWords);
    }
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

/// בהתאמה חלקית המילה האחרונה מתאימה גם בצורה הרגילה של האות הסופית שבסופה,
/// כמו ברשימת התוצאות של החיפוש בספר ([literalPartialRegularLetter]): "יין"
/// נמצא בתוך "דהיינו" וצריך להיות מודגש שם.
Map<int, List<String>> _withPartialRegularLetter(
  String query,
  Map<int, List<String>> alternativeWords,
) {
  final regular = literalPartialRegularLetter(query);
  final words = regular == null ? const <String>[] : splitQueryWords(query);
  if (words.isEmpty) return alternativeWords;
  final last = words.length - 1;
  final word = removeVolwels(words[last]);
  if (literalPartialRegularLetter(word) != regular) return alternativeWords;
  final alternative = '${word.substring(0, word.length - 1)}$regular';
  final existing = alternativeWords[last] ?? const <String>[];
  if (existing.contains(alternative)) return alternativeWords;
  return {
    ...alternativeWords,
    last: [...existing, alternative],
  };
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

/// עובר על מקטעי הטקסט שהקורא צובע, בלי לעטוף תגיות או ציוני מפרשים.
void _visitHighlightText(
  String data,
  int start,
  int end,
  void Function(int start, int end) visit,
) {
  final text = data.substring(start, end);
  var position = 0;
  while (position < text.length) {
    final tagStart = text.indexOf('<', position);
    if (tagStart < 0) break;
    final htmlTagEnd = _htmlTagEnd(text, tagStart);
    final tagEnd = htmlTagEnd == -1
        ? text.indexOf('>', tagStart + 1)
        : htmlTagEnd;
    if (tagEnd < 0) break;
    final anchorEnd = _linkAnchorElementEnd(text, tagStart, htmlTagEnd);
    if (position < tagStart) visit(start + position, start + tagStart);
    position = anchorEnd == -1 ? tagEnd + 1 : anchorEnd;
  }
  if (start + position < end) visit(start + position, end);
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
/// למילים שבשורה [maskedLine]. [lineFirst] מציין שהיא הראשונה מהשתיים.
List<_HighlightMatch> _crossLineMatches(
  String maskedLine,
  String neighbour, {
  required bool lineFirst,
  required _CompiledHighlightPattern compiled,
  required List<bool> requireTokenBoundaries,
  LiteralEdgeCheck? edgeCheck,
}) {
  final matcher = compiled.matcher;
  final userRegex = compiled.userRegexCrossesLines ? compiled.userRegex : null;
  if (matcher == null && userRegex == null) return const [];
  final maskedNeighbour = _maskLinkAnchors(neighbour);
  final left = lineFirst ? maskedLine : maskedNeighbour;
  final right = lineFirst ? maskedNeighbour : maskedLine;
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
  bool localLiteralSearch = false,
  bool punctuationHidden = false,
  String? previousLine,
  String? nextLine,
  void Function(int start, int end, String style)? visit,
  void Function(int start, int end, String style, int matchIndex)? visitMatch,
}) {
  if (searchQuery.isEmpty) return data;
  StringBuffer? buffer;
  var position = 0;
  void write(int start, int end, String style, int _) {
    (buffer ??= StringBuffer())
      ..write(data.substring(position, start))
      ..write('<span style="$style">')
      ..write(data.substring(start, end))
      ..write('</span>');
    position = end;
  }

  _visitSearchHighlights(
    data,
    searchQuery,
    visitMatch ??
        (visit == null
            ? write
            : (start, end, style, _) => visit(start, end, style)),
    currentIndex: currentIndex,
    searchOptions: searchOptions,
    alternativeWords: alternativeWords,
    spacingValues: spacingValues,
    isFuzzy: isFuzzy,
    searchDistance: searchDistance,
    matchPolicy: matchPolicy,
    isSearchResultLine: isSearchResultLine,
    yellowBackground: yellowBackground,
    partialWordMatch: partialWordMatch,
    localLiteralSearch: localLiteralSearch,
    punctuationHidden: punctuationHidden,
    previousLine: previousLine,
    nextLine: nextLine,
  );
  return buffer == null
      ? data
      : (buffer!..write(data.substring(position))).toString();
}

/// מוסר את טווחי ה-HTML, סגנון ה-CSS ומספר ההתאמה של כל טווח.
void _visitSearchHighlights(
  String data,
  String searchQuery,
  void Function(int start, int end, String style, int matchIndex) visit, {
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
  bool localLiteralSearch = false,
  bool punctuationHidden = false,
  String? previousLine,
  String? nextLine,
}) {
  if (searchQuery.isEmpty) return;
  // ציטוט (רקע צהוב) מודגש בשורה אחת בלבד, ולכן אורכו לא תוקע את ה-UI.
  if (!yellowBackground && isOverlongSearchQuery(searchQuery)) return;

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
    partialWordMatch: partialWordMatch && !yellowBackground,
    localLiteralSearch: localLiteralSearch && !yellowBackground,
  );
  if (compiled == null) return;

  // בהדגשת ציטוט (רקע צהוב) הטקסט הועתק מהמקטע עצמו ועשוי להיקטע
  // באמצע מילה — דרישת גבולות מילה תפסול אז את כל ההדגשה.
  final requireTokenBoundaries = [
    for (final eligible in compiled.boundaryEligible)
      eligible && !yellowBackground && !partialWordMatch,
  ];
  final edgeCheck = partialWordMatch && !yellowBackground
      ? _edgeCheckFor(searchQuery, compiled, punctuationHidden)
      : null;

  final maskedData = _maskLinkAnchors(data);
  var matches = _findHighlightMatches(
    maskedData,
    compiled,
    requireTokenBoundaries,
    matchPolicy: matchPolicy,
    isSearchResultLine: isSearchResultLine,
    isFuzzy: isFuzzy,
  );
  matches = _anchoredToQueryEdges(matches, maskedData, edgeCheck);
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
          maskedData,
          nextLine,
          lineFirst: true,
          compiled: compiled,
          requireTokenBoundaries: requireTokenBoundaries,
          edgeCheck: edgeCheck,
        ),
      if (previousLine != null)
        ..._crossLineMatches(
          maskedData,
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

  for (var i = 0; i < matches.length; i++) {
    final match = matches[i];
    final continuous = currentIndex == -1 && yellowBackground;
    final style = continuous
        ? _markStyle
        : i == currentIndex
        ? _searchCurrentStyle
        : _searchHitStyle;
    void emit(int start, int end) => visit(start, end, style, i);
    if (continuous) {
      _visitHighlightText(
        data,
        match.start + match.ranges.first.start,
        match.start + match.ranges.last.end,
        emit,
      );
    } else {
      for (final range in match.ranges) {
        _visitHighlightText(
          data,
          match.start + range.start,
          match.start + range.end,
          emit,
        );
      }
    }
  }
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
  bool partialWordMatch = false,
}) {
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
    partialWordMatch: partialWordMatch,
    anyOrder: matchPolicy.anyOrder,
  );
  return _highlightSpans(matches);
}

/// מקבע תבנית חיפוש רגילה עם אפשרויות מילה לכל סריקת הגיבוי בספר.
List<List<int>> Function(String) prepareInBookHighlightSpanMatcher(
  String searchQuery, {
  required Map<String, Map<String, bool>> searchOptions,
  required int searchDistance,
}) {
  final compiled = _resolveHighlightPattern(
    searchQuery,
    searchOptions,
    const {},
    const {},
    searchDistance,
    false,
  );
  if (compiled == null) return (_) => [];
  return (line) => line.isEmpty
      ? []
      : _highlightSpans(
          _matchesWithHighlightPattern(line, searchQuery, compiled),
        );
}

List<List<int>> _highlightSpans(List<_HighlightMatch> matches) => [
  for (final match in matches)
    if (match.ranges.isEmpty)
      [match.start, match.end]
    else
      [
        match.start + match.ranges.map((r) => r.start).reduce(min),
        match.start + match.ranges.map((r) => r.end).reduce(max),
      ],
];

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
    partialWordMatch: partialWordMatch,
  );
  if (compiled == null) return const [];
  return _matchesWithHighlightPattern(
    data,
    searchQuery,
    compiled,
    matchPolicy: matchPolicy,
    isSearchResultLine: isSearchResultLine,
    partialWordMatch: partialWordMatch,
    isFuzzy: isFuzzy,
  );
}

List<_HighlightMatch> _matchesWithHighlightPattern(
  String data,
  String searchQuery,
  _CompiledHighlightPattern compiled, {
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  bool isSearchResultLine = false,
  bool partialWordMatch = false,
  bool isFuzzy = false,
}) {
  final requireTokenBoundaries = [
    for (final eligible in compiled.boundaryEligible)
      eligible && !partialWordMatch,
  ];
  final maskedData = _maskLinkAnchors(data);
  final matches = _findHighlightMatches(
    maskedData,
    compiled,
    requireTokenBoundaries,
    matchPolicy: matchPolicy,
    isSearchResultLine: isSearchResultLine,
    isFuzzy: isFuzzy,
  );
  if (!partialWordMatch) return matches;
  return _anchoredToQueryEdges(
    matches,
    maskedData,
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
Map<String, String>? _userEraCache;
WeakReference<SeforimRepository>? _userEraRepository;
DateTime? _userEraRetryAfter;
int _eraTableRevision = 0;

// אחרי כשל טעינה מנסים שוב רק כשה-DB חזר להיות זמין. בלי התנאי הזה כל קריאה
// בנתיב תצוגה חם הייתה ממתינה מחדש ל-gate של עדכון ספרייה (עד 30 שניות).
bool _shouldLoadCsvCache() {
  if (_csvCache == null) {
    return !_csvCacheUnavailable || SqliteDataProvider.instance.isInitialized;
  }
  final userRepo = UserBooksDatabaseHolder.instance.repositoryIfInitialized;
  if (userRepo == null) return false;
  if (!identical(userRepo, _userEraRepository?.target)) return true;
  final retryAfter = _userEraRetryAfter;
  return retryAfter != null && !DateTime.now().isBefore(retryAfter);
}

Future<void> _ensureEraTablesLoaded() async {
  final pending = _csvCacheLoading;
  if (pending != null) return pending;
  if (!_shouldLoadCsvCache()) return;
  final load = _loadCsvCache();
  _csvCacheLoading = load;
  try {
    await load;
  } finally {
    if (identical(_csvCacheLoading, load)) _csvCacheLoading = null;
  }
}

// Era categories constant - used across multiple functions
const List<String> _eraCategories = [
  'תורה שבכתב',
  'חז"ל',
  'גאונים',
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
  if (searchQuery.isEmpty || isOverlongSearchQuery(searchQuery)) {
    return const [];
  }
  final compiled = _resolveHighlightPattern(
    searchQuery,
    const {},
    const {},
    const {},
    0,
    false,
    partialWordMatch: partialWordMatch,
  );
  if (compiled == null) return const [];
  final requireTokenBoundaries = [
    for (final eligible in compiled.boundaryEligible)
      eligible && !partialWordMatch,
  ];
  final maskedText = _maskLinkAnchors(text);
  final matches = _findHighlightMatches(
    maskedText,
    compiled,
    requireTokenBoundaries,
  );
  return partialWordMatch
      ? _anchoredToQueryEdges(
          matches,
          maskedText,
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
  await _ensureEraTablesLoaded();
  final overlay = await _eraOverlayFor(source);

  // For non-era topics (like 'על ברכות'), check if the commentator title contains the topic.
  // e.g. "רש"י על ברכות".contains("על ברכות") == true
  if (!_eraCategories.contains(topic) && topic != _defaultCategory) {
    return title.contains(topic);
  }

  // הטבלה עשויה להיות null אם הטעינה נכשלה; אז אין סיווג ידוע.
  final generationRaw = _generationForTitle(title, overlay);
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
  final revision = _eraTableRevision;
  if (_csvCache == null) {
    try {
      final provider = SqliteDataProvider.instance;
      if (!provider.isInitialized) await provider.initialize();
      if (revision != _eraTableRevision) return;
      final db = provider.repository?.database;
      if (db == null) {
        _csvCacheUnavailable = true;
        return;
      }
      final map = await db.authorDao.getAllBookTitleToGeneration();
      if (revision != _eraTableRevision) return;
      _csvCache = map;
      _csvCacheUnavailable = false;
    } catch (e) {
      if (revision != _eraTableRevision) return;
      debugPrint('⚠️ Failed to load era cache from DB: $e');
      _csvCacheUnavailable = true;
      return;
    }
  }

  final userHolder = UserBooksDatabaseHolder.instance;
  final userRepo = userHolder.repositoryIfInitialized;
  if (userRepo == null ||
      (identical(userRepo, _userEraRepository?.target) &&
          _userEraCache != null)) {
    return;
  }

  // מסד המשתמש נטען בנפרד כדי שכשל זמני בו לא יגרור קריאה של המסד הרשמי.
  Map<String, String>? userMap;
  try {
    await userHolder.trackRead(() async {
      userMap = await userRepo.database.authorDao.getAllBookTitleToGeneration();
    });
  } catch (e) {
    debugPrint('⚠️ user_books era cache skipped: $e');
  }
  if (revision != _eraTableRevision) return;
  _userEraRepository = WeakReference(userRepo);
  _userEraCache = userMap;
  _userEraRetryAfter = userMap == null
      ? DateTime.now().add(const Duration(seconds: 1))
      : null;
}

final _attachedEraMaps = <String, Future<Map<String, String>?>>{};

Future<Map<String, String>?> _readAttachedEraOverlay(String slug) async {
  await AttachedLibraryRegistry.startupGate();
  await AttachedLibraryRegistry.waitForPortablePaths();
  final library = AttachedLibraryRegistry.instance.libraryFor(slug);
  if (library == null) return null;
  return AuthorDao.readTitleGenerations((
    path: library.path,
    untrusted: true,
    immutable: library.immutable,
  ));
}

/// null מציין טעינה שלא הושלמה, גם אם אפשר להציג סיווג זמני.
Future<Map<String, String>?> _eraOverlayFor(BookSource source) async {
  if (source is! AttachedBookSource) return const {};
  final slug = source.slug;
  final current = _attachedEraMaps[slug];
  final read = current ?? _readAttachedEraOverlay(slug);
  if (current == null) {
    _attachedEraMaps[slug] = read;
    void forget() {
      if (identical(_attachedEraMaps[slug], read)) {
        _attachedEraMaps.remove(slug);
      }
    }

    unawaited(
      read.then<void>((map) {
        if (map == null) forget();
      }, onError: (Object _) => forget()),
    );
  }
  try {
    // מועד ההמתנה אינו מבטל את הקריאה ואינו גורם לפתיחת isolate נוסף.
    return await read.timeout(AttachedLibraryRegistry.openTimeout);
  } catch (e) {
    debugPrint('⚠️ attached era cache skipped ($slug): $e');
    return null;
  }
}

/// האם טבלת הדורות נטענה מה-DB.
///
/// כשלא — כל סיווג דור יוצא "מפרשים נוספים", ואין לשמור אותו במטמון.
bool get isEraTableLoaded => _csvCache != null;

/// מנקה את ה-cache של תקופות כדי לאלץ טעינה מחדש
void clearCommentatorOrderCache() {
  _eraTableRevision++;
  _attachedEraMaps.clear();
  _csvCache = null;
  _userEraCache = null;
  _userEraRepository = null;
  _userEraRetryAfter = null;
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
      final tagEnd = _htmlTagEnd(text, i);
      if (tagEnd != -1) {
        final anchorEnd = _linkAnchorElementEnd(text, i, tagEnd);
        i = anchorEnd == -1 ? tagEnd + 1 : anchorEnd;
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

/// גודל הטקסט שבסוגריים מרובעים ביחס לסובב: חצי הפער של העגולים (5/6).
/// עגולים הם לרוב מראה מקום, ומרובעים הערה תוכנית, ולכן בידולם עדין.
const double kSquareBracketFontScale = 11 / 12;

final String _squareSpanOpen =
    '<span style="font-size: ${kSquareBracketFontScale.toStringAsFixed(4)}em">';

/// תג שמסיים פסקה בתוך השורה: הזיווג אינו עובר אותו.
final RegExp _squareParagraphTag = RegExp(
  r'<(?:br|hr|/?(?:address|article|aside|blockquote|caption|dd|details|'
  r'dialog|div|dl|dt|fieldset|figcaption|figure|footer|form|h[1-6]|header|'
  r'hgroup|li|main|menu|nav|ol|p|pre|search|section|summary|table|tbody|'
  r'td|tfoot|th|thead|tr|ul))'
  r'(?=[\s/>])',
  caseSensitive: false,
);
final RegExp _squareSmallTag = RegExp(
  r'<(/?)small(?=[\s/>])',
  caseSensitive: false,
);

/// סוגר מרובע כישות HTML: `&#91;` · `&#x5B;` · `&lsqb;` · `&lbrack;`, וכנגדם.
final RegExp _squareEntity = RegExp(
  r'&(?:#0*(9[13]);|#[xX]0*(5[bBdD]);|(l|r)(?:sqb|brack);)',
);

final RegExp _squareOpenTagName = RegExp(r'<([a-zA-Z][a-zA-Z0-9]*)(?=[\s/>])');

/// תגים שתוכנם אינו צומתי טקסט רגילים (raw text / RCDATA): תג שיוזרק לתוכם
/// נעשה טקסט, וסוגר שבהם אינו גלוי.
const Set<String> _squareRawTextTags = {
  'script',
  'style',
  'textarea',
  'title',
  'xmp',
  'noscript',
  'noembed',
  'noframes',
  'iframe',
};

/// ציונים מורמים: `RaisedMarkers` מחלץ את תוכנם ומצייר אותו בגודל משלו, ולכן
/// הקטנה בתוכם או סביבם הייתה מוכפלת או סוטה מן הגליף שבשורה.
const Set<String> _squareMarkerTags = {'sup', 'sub'};
final RegExp _squareMarkerClass = RegExp(
  r'\sclass\s*=\s*["'
  "'"
  r'][^"'
  "'"
  r']*?(?<![\w-])'
  r'(?:footnote-marker[\w-]*|raised-sup|book-note-marker|numbered-note-marker'
  r'|link-anchor-head)'
  r'(?![\w-])',
  caseSensitive: false,
);
final Map<String, RegExp> _squareSameTag = {};

String? _squareTagName(String text, int start) =>
    _squareOpenTagName.matchAsPrefix(text, start)?.group(1)?.toLowerCase();

RegExp _squareElementTag(String name) => _squareSameTag[name] ??= RegExp(
  '<(/?)$name(?=[\\s/>])',
  caseSensitive: false,
);

// Returns -1 for ordinary elements and -2 if the raw element has no end.
int _squareRawElementEnd(String text, String? name, int tagEnd) {
  if (name == 'plaintext') return text.length;
  if (!_squareRawTextTags.contains(name)) return -1;
  for (final match in _squareElementTag(name!).allMatches(text, tagEnd + 1)) {
    if (match.group(1)!.isEmpty) continue;
    final end = _htmlTagEnd(text, match.start);
    return end == -1 ? -2 : end + 1;
  }
  return -2;
}

/// סוף אלמנט שהסוגריים המרובעים אינם נכנסים לתוכו: תג של טקסט גולמי או ציון
/// מורם. -1 כשהאלמנט אינו כזה; -2 כשהוא כזה ואינו נסגר.
int _squareOpaqueElementEnd(String text, int start, int tagEnd) {
  final name = _squareTagName(text, start);
  if (name == null) return -1;
  // ב-HTML לוכסן סופי אינו סוגר אלמנט טקסט גולמי.
  final rawEnd = _squareRawElementEnd(text, name, tagEnd);
  if (rawEnd != -1) return rawEnd;
  final opening = text.substring(start, tagEnd + 1);
  if (!_squareMarkerTags.contains(name) &&
      !_squareMarkerClass.hasMatch(opening) &&
      !((name == 'a' || name == 'span') && _hasLinkAnchorClass(opening))) {
    return -1;
  }
  final sameTag = _squareElementTag(name);
  var depth = 1;
  for (
    var i = text.indexOf('<', tagEnd + 1);
    i != -1;
    i = text.indexOf('<', i + 1)
  ) {
    final end = _htmlTagEnd(text, i);
    if (end == -1) return -2;
    final rawEnd = _squareRawElementEnd(text, _squareTagName(text, i), end);
    if (rawEnd == -2) return -2;
    if (rawEnd != -1) {
      i = rawEnd - 1;
      continue;
    }
    final tag = sameTag.matchAsPrefix(text, i);
    if (tag != null) {
      if (tag.group(1)!.isNotEmpty) {
        if (--depth == 0) return end + 1;
      } else {
        depth++;
      }
    }
    i = end;
  }
  return -2;
}

/// מקטין מעט טקסט בסוגריים מרובעים, עם הסוגריים. רץ אחרי
/// [formatTextWithParentheses], על שורה אחת:
/// 1. הזיווג בתוך פסקה אחת בלבד (`<br>`, `p`, `div`, כותרת וכדומה מפסיקים
///    אותו). סוגר שאין לו זוג באותה פסקה — אינו מקטין דבר.
/// 2. מחסנית: מרובעים שבתוך מרובעים הם חלק מן החיצוניים, וההקטנה מסתיימת
///    בסוגר החיצוני, גם כשיש ביניהם עגולים.
/// 3. ההקטנה נכנסת רק בתוך צומתי טקסט: תגים קיימים, ערכי מאפיינים, ציוני
///    מפרש והערות (`link-anchor`, `sup`, `footnote-marker`) ותגי טקסט גולמי
///    (`style`, `textarea` וכדומה) נשארים כמות שהם, וה-HTML נשאר תקין.
///    שורה שיש בה `<` שאינו פותח תג שלם — אינה משתנה.
/// 4. טקסט שבתוך `<small>` (עגולים) אינו מוקטן שוב.
String formatTextWithSquareBrackets(String text) {
  if (!text.contains('[') && !text.contains('&')) return text;
  final runs = <(int, int)>[]; // צומתי טקסט שמחוץ ל-small
  final ranges = <(int, int)>[];
  final opens = <int>[];
  var small = 0;
  var runStart = -1;
  void endRun(int at) {
    if (runStart == -1) return;
    if (small == 0) runs.add((runStart, at));
    runStart = -1;
  }

  var i = 0;
  while (i < text.length) {
    final char = text.codeUnitAt(i);
    if (char == 0x3C) {
      final tagEnd = _htmlTagEnd(text, i);
      // `<` שאינו פותח תג שלם (גם `<!--` שלא נסגר): `removeHtmlTags` מוחק ממנו
      // עד ה-`>` הבא, ותג שיוזרק אחריו יבלע את הטקסט שביניהם. השורה כמות שהיא.
      if (tagEnd == -1) return text;
      endRun(i);
      var next = _squareOpaqueElementEnd(text, i, tagEnd);
      if (next == -2) return text;
      if (next == -1) {
        if (_squareParagraphTag.matchAsPrefix(text, i) != null) {
          opens.clear();
        }
        final tag = _squareSmallTag.matchAsPrefix(text, i);
        if (tag != null && text.codeUnitAt(tagEnd - 1) != 0x2F) {
          small = tag.group(1)!.isEmpty ? small + 1 : max(0, small - 1);
        }
        next = tagEnd + 1;
      }
      i = next;
      continue;
    }
    if (runStart == -1) runStart = i;
    var length = 1;
    bool? opening;
    if (char == 0x5B) {
      opening = true;
    } else if (char == 0x5D) {
      opening = false;
    } else if (char == 0x26) {
      final entity = _squareEntity.matchAsPrefix(text, i);
      if (entity != null) {
        length = entity.end - i;
        opening =
            entity.group(1) == '91' ||
            (entity.group(2)?.toLowerCase() == '5b') ||
            entity.group(3) == 'l';
      }
    }
    if (opening == true) {
      opens.add(i);
    } else if (opening == false && opens.isNotEmpty) {
      final start = opens.removeLast();
      // הזוגות נסגרים לפי סדר הופעתם. זוג חיצוני חדש מחליף את הזוגות שכבר
      // נסגרו בתוכו, ולכן הטווחים נשארים מסודרים ללא מיון.
      while (ranges.isNotEmpty && ranges.last.$1 > start) {
        ranges.removeLast();
      }
      ranges.add((start, i + length));
    }
    i += length;
  }
  endRun(text.length);
  if (ranges.isEmpty) return text;

  final result = StringBuffer();
  var written = 0;
  var first = 0;
  for (final (start, end) in runs) {
    while (first < ranges.length && ranges[first].$2 <= start) {
      first++;
    }
    for (var r = first; r < ranges.length && ranges[r].$1 < end; r++) {
      final from = max(start, ranges[r].$1);
      final to = min(end, ranges[r].$2);
      if (from >= to) continue;
      result
        ..write(text.substring(written, from))
        ..write(_squareSpanOpen)
        ..write(text.substring(from, to))
        ..write('</span>');
      written = to;
    }
  }
  if (written == 0) return text;
  result.write(text.substring(written));
  return result.toString();
}

final RegExp _whitespaceRun = RegExp(r'\s+');
final RegExp _linkAnchorTag = RegExp(
  r'<(/?)(a|span)(?=[\s/>])',
  caseSensitive: false,
);
final RegExp _linkAnchorClasses = RegExp(
  r'''\sclass\s*=\s*(["'])(.*?)\1|"[^"]*"|\x27[^\x27]*\x27''',
  caseSensitive: false,
  dotAll: true,
);

/// מחליף כל ציון מפרש מוזרק (`link-anchor`) בתג ריק באותו אורך: המתאם מדלג על
/// תגים, והאופסטים נשארים תקפים לשורה המקורית.
String _maskLinkAnchors(String text) {
  if (!text.contains('link-anchor')) return text;
  final result = StringBuffer();
  var written = 0;
  for (var i = text.indexOf('<'); i != -1; i = text.indexOf('<', i + 1)) {
    final tagEnd = _htmlTagEnd(text, i);
    if (tagEnd == -1) {
      if (text.startsWith('<!--', i)) break;
      continue;
    }
    final end = _linkAnchorElementEnd(text, i, tagEnd);
    if (end != -1) {
      result
        ..write(text.substring(written, i))
        ..write('<a${'x' * (end - i - 3)}>');
      written = end;
    }
    i = end == -1 ? tagEnd : end - 1;
  }
  if (written == 0) return text;
  result.write(text.substring(written));
  return result.toString();
}

bool _hasLinkAnchorClass(String opening) {
  if (!opening.contains('link-anchor')) return false;
  for (final match in _linkAnchorClasses.allMatches(opening)) {
    final classes = match.group(2);
    if (classes != null) {
      return classes.split(_whitespaceRun).contains('link-anchor');
    }
  }
  return false;
}

int _linkAnchorElementEnd(String text, int start, int tagEnd) {
  final opening = tagEnd == -1
      ? null
      : _linkAnchorTag.matchAsPrefix(text, start);
  if (opening == null ||
      opening.group(1)!.isNotEmpty ||
      text.codeUnitAt(tagEnd - 1) == 0x2F ||
      !_hasLinkAnchorClass(text.substring(start, tagEnd + 1))) {
    return -1;
  }

  final name = opening.group(2)!.toLowerCase();
  var depth = 1;
  for (
    var i = text.indexOf('<', tagEnd + 1);
    i != -1;
    i = text.indexOf('<', i + 1)
  ) {
    final end = _htmlTagEnd(text, i);
    if (end == -1) {
      if (text.startsWith('<!--', i)) return -1;
      continue;
    }
    final tag = _linkAnchorTag.matchAsPrefix(text, i);
    if (tag != null) {
      final closes = tag.group(1)!.isNotEmpty;
      // ציון נוסף מתחיל תחום חדש גם כאשר הציון הקודם לא נסגר.
      if (!closes && _hasLinkAnchorClass(text.substring(i, end + 1))) return -1;
      if (tag.group(2)!.toLowerCase() == name) {
        if (closes) {
          if (--depth == 0) return end + 1;
        } else if (text.codeUnitAt(end - 1) != 0x2F) {
          depth++;
        }
      }
    }
    i = end;
  }
  return -1;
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
    } else if (char == '<') {
      return -1;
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
final RegExp _tzevaotPlaceholderWord = RegExp(
  r'^((?:[\u05D5\u05D1\u05DB\u05DC\u05DE\u05E9\u05D4]\p{Mn}*){0,2})'
  r'(\u05E6\p{Mn}*\u05D1\p{Mn}*)\u05E7(\p{Mn}*\u05D5\p{Mn}*\u05EA\p{Mn}*)$',
  unicode: true,
);
const String holyNamePlaceholder = '\u05D9\u05E7\u05D5\u05E7';

/// "ידוד" — צורת התצוגה החלופית של שם הוי"ה ([HolyNameStyle.daletDalet]).
const String holyNameDaletPlaceholder = '\u05D9\u05D3\u05D5\u05D3';

/// הכינויים שהחיפוש מרחיב לכתיב שבמקור.
const List<String> holyNamePlaceholders = [
  holyNamePlaceholder,
  holyNameDaletPlaceholder,
  '\u05E6\u05D1\u05E7\u05D5\u05EA',
];

/// מחזיר את הכתיב המקורי של כינוי שלם, עם הניקוד ואותיות השימוש שהוקלדו.
String? holyNameForPlaceholderWord(String token) {
  final m = _holyNamePlaceholderWord.firstMatch(token);
  if (m != null) {
    return '${m[1]}\u05D9${m[2]}\u05D4${m[4]}\u05D5${m[5]}\u05D4${m[6]}';
  }
  final tzevaot = _tzevaotPlaceholderWord.firstMatch(token);
  return tzevaot == null
      ? null
      : '${tzevaot[1]}${tzevaot[2]}\u05D0${tzevaot[3]}';
}

/// מוסיף לכל כינוי נתמך ב-[query] את הכתיב המקורי כחלופה: החיפוש וההדגשה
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
      ..write(_holyNameReplacement(match, style));
    copied = match.end;
  }
  return (out..write(s.substring(copied))).toString();
}

/// החלפת שם אחת של [replaceHolyNamesMapped]: טווח השם בקלט ([start], [end])
/// וטווח ההחלפה בפלט.
typedef HolyNameReplacement = ({
  int start,
  int end,
  int outputStart,
  int outputEnd,
});

/// כמו [replaceHolyNames], ומחזיר גם את טווחי ההחלפות (UTF-16) בקלט ובפלט,
/// כדי שמיפוי מקור לתצוגה לא ינחש אותם מהשוואת טקסטים.
({String text, List<HolyNameReplacement> replacements}) replaceHolyNamesMapped(
  String s, {
  HolyNameStyle style = HolyNameStyle.kufKuf,
}) {
  final matches = findReplaceableHolyNames(s);
  if (matches.isEmpty) return (text: s, replacements: const []);

  final out = StringBuffer();
  final replacements = <HolyNameReplacement>[];
  var copied = 0;
  for (final match in matches) {
    out.write(s.substring(copied, match.start));
    final outputStart = out.length;
    out.write(_holyNameReplacement(match, style));
    replacements.add((
      start: match.start,
      end: match.end,
      outputStart: outputStart,
      outputEnd: out.length,
    ));
    copied = match.end;
  }
  out.write(s.substring(copied));
  return (text: out.toString(), replacements: replacements);
}

String _holyNameReplacement(Match match, HolyNameStyle style) =>
    switch (style) {
      HolyNameStyle.kufKuf =>
        'י${match[1]}ק${match[2]}ו${match[3]}ק${match[4]}',
      HolyNameStyle.hehApostrophe => "ה'",
      HolyNameStyle.doubleYod => 'י${match[1]}י${match[3]}${match[4]}',
      HolyNameStyle.daletDalet =>
        'י${match[1]}ד${match[2]}ו${match[3]}ד${match[4]}',
    };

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
    if (!_hasHolyNamePrefixBeforeMatch(s, match.start)) continue;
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

// ד נחוצה ל"יקרא דיהוה" (ארמית); אסור להחליף ברשימת divine_name_forms.
const String _holyNameSinglePrefixes = 'ובכלמשהד';
const String _holyNameOuterPrefixes = 'והמש';
const String _holyNameInnerPrefixes = 'בכלמ';

/// האם הרצף שלפני ההתאמה הוא תחילית אמיתית (אות שימוש, או שתיים כמו "ומ"),
/// ולא חלק ממילה כמו "ניהוה" או "הגביהוהו".
bool _hasHolyNamePrefixBeforeMatch(String text, int matchStart) {
  var inner = -1;
  var outer = -1;
  for (var index = matchStart - 1; index >= 0; index--) {
    final c = text.codeUnitAt(index);

    if (c >= 0x05D0 && c <= 0x05EA) {
      if (inner < 0) {
        inner = c;
      } else if (outer < 0) {
        outer = c;
      } else {
        return false;
      }
      continue;
    }

    // אין Mn מתחת ל-U+0300 — חוסך הקצאת מחרוזת ובדיקת RegExp לרוב התווים.
    if (c >= 0x0300 && _nonspacingMark.hasMatch(text[index])) {
      continue;
    }

    break;
  }

  if (inner < 0) return true;
  if (outer < 0) {
    return _holyNameSinglePrefixes.contains(String.fromCharCode(inner));
  }
  return _holyNameInnerPrefixes.contains(String.fromCharCode(inner)) &&
      _holyNameOuterPrefixes.contains(String.fromCharCode(outer));
}

bool _isTeamimMark(int c) =>
    (c >= 0x0591 && c <= 0x05AF) || c == 0x05BD || c == 0x05BE || c == 0x05C0;

/// מקף הופך לרווח; פסק, מתג וטעמים נמחקים. פסק נבלע ברווח שסביבו
/// ([_removeMarksCollapsingPaseq]).
String removeTeamim(String s, {List<int>? sourceOffsets}) {
  if (!_nonLatin1.hasMatch(s)) return s;
  var firstChange = 0;
  while (firstChange < s.length && !_isTeamimMark(s.codeUnitAt(firstChange))) {
    firstChange++;
  }
  if (firstChange == s.length) return s;
  if (sourceOffsets != null && s.contains('\u05C0')) {
    return _removeMarksCollapsingPaseq(s, sourceOffsets, nikud: false);
  }

  final units = Uint16List(s.length);
  var n = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x05BE) {
      sourceOffsets?[n] = sourceOffsets[i];
      units[n++] = 0x20;
    } else if (c == 0x05C0) {
      return _removeMarksCollapsingPaseq(s, null, nikud: false, buffer: units);
    } else if (c != 0x05BD && (c < 0x0591 || c > 0x05AF)) {
      sourceOffsets?[n] = sourceOffsets[i];
      units[n++] = c;
    }
  }
  if (sourceOffsets != null) sourceOffsets.length = n;
  return String.fromCharCodes(units, 0, n);
}

final RegExp _paseqInlineTag = RegExp(
  r'</?(?:a|b|bdi|bdo|big|cite|code|del|em|font|i|ins|kbd|mark|q|s|samp|small|span|strike|strong|sub|sup|tt|u|var)(?=[\s/>])',
  caseSensitive: false,
);
final RegExp _numericThinSpace = RegExp(r'&#(?:0*8201|[xX]0*2009);');
final RegExp _numericNbsp = RegExp(r'&#(?:0*160|[xX]0*[aA]0);');

// רוחב חיובי לרווח רגיל, רוחב שלילי לרווח דק, ו-0 לתו אחר.
int _paseqSpaceWidth(String s, int i, int c, bool nikud) {
  if (c == 0x20 || c == 0xA0 || c == 0x05BE || (nikud && c == 0x7C)) {
    return 1;
  }
  if (c == 0x2009) return -1;
  if (c != 0x26) return 0;
  if (s.startsWith('&thinsp;', i)) return -8;
  if (s.startsWith('&nbsp;', i)) return 6;
  if (i + 1 >= s.length || s.codeUnitAt(i + 1) != 0x23) return 0;
  final thin = _numericThinSpace.matchAsPrefix(s, i);
  if (thin != null) return i - thin.end;
  final nbsp = _numericNbsp.matchAsPrefix(s, i);
  return nbsp == null ? 0 : nbsp.end - i;
}

int _keptUnit(int c, bool nikud) {
  if (c == 0x05BE || (nikud && c == 0x7C)) return 0x20;
  if (nikud) return c < 0x0591 || c > 0x05C7 ? c : -1;
  return c == 0x05BD || (c >= 0x0591 && c <= 0x05AF) ? -1 : c;
}

/// רווחים סביב פסק מתכווצים לרווח רגיל אחד. תגי עיצוב שבתוך הרצף
/// נשמרים, ומעבר שורה, אלמנט בלוק ותוכן ממשי מפרידים בין רצפים.
String _removeMarksCollapsingPaseq(
  String s,
  List<int>? sourceOffsets, {
  required bool nikud,
  Uint16List? buffer,
}) {
  final length = s.length;
  final units = buffer ?? Uint16List(length);
  var n = 0;

  void emit(int c, int at) {
    sourceOffsets?[n] = sourceOffsets[at];
    units[n++] = c;
  }

  var i = 0;
  while (i < length) {
    final c = s.codeUnitAt(i);
    if (c >= 0x05D0 && c <= 0x05EA) {
      emit(c, i++);
      continue;
    }
    if (c == 0x3C) {
      final tagEnd = _htmlTagEnd(s, i);
      if (tagEnd >= 0) {
        for (; i <= tagEnd; i++) {
          emit(s.codeUnitAt(i), i);
        }
        continue;
      }
    }
    final spaceWidth = _paseqSpaceWidth(s, i, c, nikud);
    if (c != 0x05C0 && spaceWidth == 0) {
      final kept = _keptUnit(c, nikud);
      if (kept >= 0) emit(kept, i);
      i++;
      continue;
    }

    var end = i + (spaceWidth == 0 ? 1 : spaceWidth.abs());
    var firstPaseq = c == 0x05C0 ? i : -1;
    var firstSpace = spaceWidth > 0 ? i : -1;
    var firstSpaceWidth = spaceWidth > 0 ? spaceWidth : 0;
    while (end < length) {
      final u = s.codeUnitAt(end);
      if (u == 0x05C0) {
        if (firstPaseq < 0) firstPaseq = end;
        end++;
        continue;
      }
      if (u == 0x3C) {
        if (_paseqInlineTag.matchAsPrefix(s, end) == null) break;
        final tagEnd = _htmlTagEnd(s, end);
        if (tagEnd < 0) break;
        end = tagEnd + 1;
        continue;
      }
      final width = _paseqSpaceWidth(s, end, u, nikud);
      if (width > 0 && firstSpace < 0) {
        firstSpace = end;
        firstSpaceWidth = width;
      }
      if (width != 0) {
        end += width.abs();
      } else if (_keptUnit(u, nikud) < 0) {
        end++;
      } else {
        break;
      }
    }

    while (i < end) {
      final u = s.codeUnitAt(i);
      if (u == 0x3C) {
        final tagEnd = _htmlTagEnd(s, i);
        for (; i <= tagEnd; i++) {
          emit(s.codeUnitAt(i), i);
        }
      } else if (firstPaseq < 0) {
        final kept = _keptUnit(u, nikud);
        if (kept >= 0) emit(kept, i);
        i++;
      } else if (i == firstSpace) {
        final spaceEnd = i + firstSpaceWidth;
        for (; i < spaceEnd; i++) {
          emit(_keptUnit(s.codeUnitAt(i), nikud), i);
        }
      } else {
        if (firstSpace < 0 && i == firstPaseq) emit(0x20, i);
        final width = _paseqSpaceWidth(s, i, u, nikud);
        i += width == 0 ? 1 : width.abs();
      }
    }
  }

  if (sourceOffsets != null) sourceOffsets.length = n;
  return String.fromCharCodes(units, 0, n);
}

/// נורמליזציה להתאמת מקור: בלי ניקוד, טעמים, גרשיים ופיסוק; "שו"ע" → "שוע".
/// "ב." → "ב א", "ב:" → "ב ב" לרצף 1–3 אותיות שלפניו אין גרש ("פ"א." = קיצור).
//פונקציה לחלוקת מפרשים לפי תקופה
///
/// [source] — המקור של הספר הפתוח: מפרשי מסד מצורף מסווגים קודם לפי הדורות
/// של המסד שלו. [sourceByTitle] — מפרש ממסד אחר (קישור חוצה-מסדים).
Future<Map<String, List<String>>> splitByEra(
  List<String> titles, {
  BookSource source = BookSource.official,
  Map<String, BookSource> sourceByTitle = const {},
}) async => (await splitByEraWithStatus(
  titles,
  source: source,
  sourceByTitle: sourceByTitle,
)).byEra;

/// מחלק לפי דורות ומציין אם התוצאה מתאימה לשימוש במטמון.
Future<({Map<String, List<String>> byEra, bool cacheable})>
splitByEraWithStatus(
  List<String> titles, {
  BookSource source = BookSource.official,
  Map<String, BookSource> sourceByTitle = const {},
}) async {
  final revision = _eraTableRevision;
  // טעינת ה-cache פעם אחת בהתחלה (אם עדיין לא נטען).
  // קריאות מקבילות חולקות את אותה טעינה ולא רואות מפה ריקה באמצע.
  await _ensureEraTablesLoaded();
  final sources = {source, ...sourceByTitle.values};
  final overlays = <BookSource, Map<String, String>?>{
    for (final source in sources) source: await _eraOverlayFor(source),
  };

  // יוצרים מבנה נתונים ריק לכל הקטגוריות
  final Map<String, List<String>> byEra = {
    for (var category in _eraCategories) category: [],
    _defaultCategory: [],
  };

  final userRepo = UserBooksDatabaseHolder.instance.repositoryIfInitialized;
  final userFallbackPending =
      _userEraRetryAfter != null ||
      (userRepo != null && !identical(userRepo, _userEraRepository?.target));
  var cacheable =
      revision == _eraTableRevision &&
      isEraTableLoaded &&
      !overlays.containsValue(null);
  for (final title in titles) {
    final raw = _generationForTitle(
      title,
      overlays[sourceByTitle[title] ?? source],
    );
    // גם פנייה מן המסד הרשמי יכולה להשתמש בנתון של ספר משתמש.
    if (raw == null && userFallbackPending) cacheable = false;
    byEra[_getTopicSync(raw)]!.add(title);
  }

  return (byEra: byEra, cacheable: cacheable);
}

String? _generationForTitle(String title, Map<String, String>? overlay) =>
    overlay?[title] ?? _csvCache?[title] ?? _userEraCache?[title];

String _getTopicSync(String? generationRaw) {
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

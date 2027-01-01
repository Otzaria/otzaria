/// כלים לעיגון הערות אישיות למילים ספציפיות בתוך שורה.
///
/// השורה הגולמית מכילה HTML, ניקוד/טעמים ופיסוק, בעוד שהטקסט שנבחר נשמר מנורמל
/// (בלי ניקוד ופיסוק, רווחים מכווצים). כדי לסמן את המילים במקומן צריך:
/// 1. להקרין את השורה הגולמית למחרוזת מנורמלת + מפת אינדקסים חזרה לגולמי
///    ([projectLine]).
/// 2. לאתר את הביטוי המנורמל בתוך ההקרנה, תוך שימוש בהקשר (prefix/suffix)
///    לבחירת המופע הנכון כשהטקסט חוזר ([locateAnchor]).
/// 3. להזריק תגיות עיטוף ל-HTML בטווחים שנמצאו ([wrapHtmlRanges]).
library;

import 'dart:math';

import 'package:characters/characters.dart';

import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_text_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

/// תוצאת הקרנת שורה גולמית לטקסט מנורמל.
class LineProjection {
  /// הטקסט המנורמל: בלי תגיות HTML, ניקוד/טעמים ופיסוק, רווחים מכווצים לרווח יחיד.
  final String normalized;

  /// מיפוי מאינדקס בטקסט המנורמל לאינדקס המתאים בשורה הגולמית.
  /// האורך הוא `normalized.length + 1`; הערך האחרון מצביע אל סוף האזור התורם.
  final List<int> rawIndex;

  const LineProjection(this.normalized, this.rawIndex);
}

// מקף עברי (U+05BE) נמצא בטווח הניקוד/טעמים אך אינו ניקוד — הוא מטופל כרווח
// (כמו ב-removeHebrewDiacritics), לכן הוא מוחרג מבדיקת הניקוד.
bool _isDiacritic(int code) =>
    code >= 0x0591 && code <= 0x05C7 && code != 0x05BE;

bool _isHebrewSpacingPunctuation(int code) =>
    code == 0x05BE || code == 0x05C0 || code == 0x05C3 || code == 0x05C6;

final _htmlEntity = RegExp(
  r'&(?:#[0-9]+|#x[0-9a-f]+|[a-z]+);',
  caseSensitive: false,
);
// פיסוק שעשוי להיות מוסתר בתצוגה (כמו _isIgnored ב-html_slice): הבחירה מגיעה
// בלעדיו, ולכן מתעלמים ממנו בשני צידי ההשוואה.
bool _isPunctuation(int code) => switch (code) {
  0x21 || 0x22 || 0x27 || 0x2C || 0x2D || 0x2E || 0x3A || 0x3B || 0x3F => true,
  0x05F3 || 0x05F4 || 0x2013 || 0x2014 => true,
  _ => false,
};

// בודק אם המקטע rawLine[start..end] (מ-'<' עד '>') הוא תגית <br>.
bool _isBreakTag(String s, int start, int end) {
  int i = start + 1;
  if (i < end && s[i] == '/') i++;
  if (i + 1 >= end) return false;
  final c0 = s.codeUnitAt(i);
  final c1 = s.codeUnitAt(i + 1);
  final isBr = (c0 == 0x62 || c0 == 0x42) && (c1 == 0x72 || c1 == 0x52);
  if (!isBr) return false;
  final next = (i + 2) < end ? s[i + 2] : '>';
  return next == '>' || next == '/' || next.trim().isEmpty;
}

/// מקרין שורה גולמית (HTML+ניקוד) למחרוזת מנורמלת עם מפת אינדקסים חזרה.
///
/// פיסוק בין שתי מילים נספר כרווח, כמו בתצוגה שמסתירה פיסוק. [joinAtPunctuation]
/// מדביק אותן, כפי שהתצוגה עשתה כשנשמרו הערות ישנות.
LineProjection projectLine(
  String rawLine, {
  bool keepPunctuation = false,
  bool keepHebrewPunctuation = false,
  bool omitInjectedAnchorMarkers = false,
  bool plainText = false,
  bool joinAtPunctuation = false,
  bool omitInvisible = false,
}) {
  final buffer = StringBuffer();
  final rawIndex = <int>[];
  final removedQuotes = keepPunctuation || joinAtPunctuation
      ? const <int>{}
      : text_utils.removedQuoteOffsets(rawLine);
  bool inTag = false;
  int tagStart = 0;
  bool pendingWhitespace = false;
  int pendingWhitespaceRawStart = 0;
  int? punctuationRawStart;
  var previous = 0;

  void markWhitespace(int rawStart) {
    if (!pendingWhitespace) {
      pendingWhitespace = true;
      pendingWhitespaceRawStart = rawStart;
    }
  }

  void flushWhitespace() {
    if (pendingWhitespace) {
      rawIndex.add(pendingWhitespaceRawStart);
      buffer.write(' ');
      pendingWhitespace = false;
    }
  }

  void appendCode(int code, int rawOffset) {
    // תו שקוף אינו נראה למשתמש, ולכן אינו חלק מהטקסט שנבחר.
    if (omitInvisible &&
        (code == 0xAD || text_utils.isSearchInvisibleUnit(code))) {
      return;
    }
    if (!keepPunctuation && !joinAtPunctuation) {
      if (text_utils.isRemovablePunctuationUnit(code)) {
        punctuationRawStart ??= rawOffset;
        return;
      }
      if (punctuationRawStart != null &&
          text_utils.punctuationSeparatesWords(previous, code)) {
        markWhitespace(punctuationRawStart!);
      }
      punctuationRawStart = null;
      previous = code;
    }
    final keepSpacingMark =
        keepHebrewPunctuation && _isHebrewSpacingPunctuation(code);
    if ((!keepSpacingMark && _isDiacritic(code)) ||
        (!keepPunctuation && _isPunctuation(code))) {
      return;
    }
    final isWhitespace =
        (code == 0x05BE && !keepSpacingMark) ||
        ((code < 0x05D0 || code > 0x05EA) &&
            String.fromCharCode(code).trim().isEmpty);
    if (isWhitespace) {
      markWhitespace(rawOffset);
      return;
    }
    flushWhitespace();
    rawIndex.add(rawOffset);
    buffer.writeCharCode(code);
  }

  for (int i = 0; i < rawLine.length; i++) {
    final code = rawLine.codeUnitAt(i);
    if (removedQuotes.contains(i)) continue;

    if (!plainText && omitInjectedAnchorMarkers && !inTag && code == 0x3C) {
      final isAnchor = rawLine.startsWith('<a class="link-anchor ', i);
      final isSpan = rawLine.startsWith('<span class="link-anchor ', i);
      if (isAnchor || isSpan) {
        final closingTag = isAnchor ? '</a>' : '</span>';
        final end = rawLine.indexOf(closingTag, i);
        if (end >= 0) {
          i = end + closingTag.length - 1;
          continue;
        }
      }
    }

    if (!plainText && inTag) {
      if (code == 0x3E) {
        inTag = false;
        // <br> הוא שבירת שורה — הרינדור מציג אותו כרווח, לכן גם כאן, אחרת
        // בחירה שחוצה <br> לא תאותר בעיגון ותיפול לסימון כל השורה.
        if (_isBreakTag(rawLine, tagStart, i)) markWhitespace(tagStart);
      }
      continue;
    }
    if (!plainText && code == 0x3C) {
      inTag = true;
      tagStart = i;
      continue;
    }
    if (!plainText && code == 0x26) {
      final entity = _htmlEntity.matchAsPrefix(rawLine, i);
      if (entity != null) {
        for (final decodedCode
            in text_utils.decodeHtmlEntities(entity[0]!).codeUnits) {
          appendCode(decodedCode, i);
        }
        i = entity.end - 1;
        continue;
      }
    }
    appendCode(code, i);
  }

  // רווח שממתין בסוף השורה אינו נכתב; המפה מסתיימת באינדקס סוף השורה.
  rawIndex.add(rawLine.length);
  return LineProjection(buffer.toString(), rawIndex);
}

/// מנרמל טקסט שנבחר לצורך חיפוש: הסרת ניקוד ופיסוק, כיווץ רווחים וקיצוץ.
String normalizeAnchorText(String text) => projectLine(
  removeHebrewDiacritics(text),
  plainText: true,
  omitInvisible: true,
).normalized.trim();

/// בחירה של סימני פיסוק בלבד (למשל `:`), שמעוגנת לפי הפיסוק עצמו.
bool isPunctuationOnlyAnchor(String text) =>
    _containsAnchorPunctuation(text) && normalizeAnchorText(text).isEmpty;

bool _containsAnchorPunctuation(String text) => text.codeUnits.any(
  (code) => _isPunctuation(code) || _isHebrewSpacingPunctuation(code),
);

final RegExp _hebrewMarks = RegExp(
  '[\u0591-\u05BD\u05BF\u05C1\u05C2\u05C4\u05C5\u05C7]',
);

/// הפיסוק שנבחר לפני האות הראשונה ואחרי האחרונה של [text], למשל `(` ו-`),`.
({String before, String after}) anchorEdges(String text) {
  final letters = AnchorLetters.ofText(text);
  if (letters.length == 0) return (before: '', after: '');
  final shown = text.characters;
  return (
    before: shown.take(letters.starts.first).join().trimLeft(),
    after: shown
        .skip(letters.ends.last)
        .join()
        .replaceAll(_hebrewMarks, '')
        .trimRight(),
  );
}

/// [text] כפי שנשמר בהערה: מנורמל, עם הפיסוק שבקצוות הבחירה.
String anchorTextOf(String text) {
  final words = normalizeAnchorText(text);
  if (words.isEmpty) return text.trim();
  final edges = anchorEdges(text), mine = anchorEdges(words);
  return '${edges.before}'
      '${words.substring(mine.before.length, words.length - mine.after.length)}'
      '${edges.after}';
}

/// [range] עם הפיסוק שבקצות [anchorText], כשהוא כתוב צמוד לו ב-[line].
/// תצוגה שהסתירה אותו מסומנת בלעדיו.
NoteAnchorRange withAnchorEdges(
  String line,
  NoteAnchorRange range,
  String anchorText, {
  bool plainText = false,
}) {
  final edges = anchorEdges(anchorText);
  var start = range.start, end = range.end;
  for (final sign in edges.after.split('')) {
    var at = end;
    // הסימן יכול להיות אחרי תגית שנסגרת בסוף המילה.
    while (!plainText && line.startsWith('</', at)) {
      final close = line.indexOf('>', at);
      if (close < 0) break;
      at = close + 1;
    }
    if (!line.startsWith(sign, at)) break;
    end = at + sign.length;
  }
  for (final sign in edges.before.split('').reversed) {
    var at = start;
    // הסימן יכול להיות לפני תגית שנפתחת בתחילת המילה.
    while (!plainText && at > 0 && line[at - 1] == '>') {
      final open = line.lastIndexOf('<', at - 1);
      if (open < 0 ||
          line.startsWith('</', open) ||
          line.indexOf('>', open) != at - 1) {
        break;
      }
      at = open;
    }
    if (at < sign.length || !line.startsWith(sign, at - sign.length)) break;
    start = at - sign.length;
  }
  return NoteAnchorRange(start, end);
}

String _projectPunctuationAnchor(String text) => projectLine(
  text,
  plainText: true,
  keepPunctuation: true,
  keepHebrewPunctuation: true,
).normalized.trim();

/// האם [normalizedText] (מ-[normalizeAnchorText]) נמצא ב-[rawLine], גם כפי
/// שנשמר כשהסתרת הפיסוק עוד הדביקה מילים.
bool lineContainsAnchorText(String rawLine, String normalizedText) =>
    projectLine(rawLine).normalized.contains(normalizedText) ||
    projectLine(
      rawLine,
      joinAtPunctuation: true,
    ).normalized.contains(normalizedText);

/// טווח עוגן בשורה הגולמית (offset של תווים).
class NoteAnchorRange {
  final int start;
  final int end;

  const NoteAnchorRange(this.start, this.end);
}

/// תוצאה מלאה של חישוב עוגן בעת היצירה — כולל הקשר לשמירה.
class ComputedAnchor {
  final int start;
  final int end;
  final String prefix;
  final String suffix;

  const ComputedAnchor({
    required this.start,
    required this.end,
    required this.prefix,
    required this.suffix,
  });
}

/// כמה תווי הקשר נשמרים בכל צד של עוגן, אלא אם נדרש יותר כדי להבדיל אותו
/// ממקום אחר בספר.
const int noteContextLength = 24;

/// מאתר את כל המופעים, גם חופפים: כך סופרים אותם גם התוספים.
List<int> _allOccurrences(String haystack, String needle) {
  final result = <int>[];
  if (needle.isEmpty) return result;
  int from = 0;
  while (true) {
    final idx = haystack.indexOf(needle, from);
    if (idx < 0) break;
    result.add(idx);
    from = idx + 1;
  }
  return result;
}

/// משווה הקשר ליד הגבול [at], בלי להעתיק את יתר הטקסט לכל מופע.
int _contextScoreAt(
  String text,
  int at,
  String context, {
  required bool before,
}) {
  final available = before ? at : text.length - at;
  final limit = available < context.length ? available : context.length;
  var score = 0;
  for (; score < limit; score++) {
    final textIndex = before ? at - score - 1 : at + score;
    final contextIndex = before ? context.length - score - 1 : score;
    if (text.codeUnitAt(textIndex) != context.codeUnitAt(contextIndex)) break;
  }
  return score;
}

/// סוף הטווח הגולמי: אחרי התו האחרון שהתאים והניקוד שלו, בלי הפיסוק שאחריו.
int _rawEnd(
  LineProjection p,
  String rawLine,
  int matchEnd, {
  bool plainText = false,
  bool keepHebrewPunctuation = false,
}) {
  final lastRawStart = p.rawIndex[matchEnd - 1];
  final entity = plainText
      ? null
      : _htmlEntity.matchAsPrefix(rawLine, lastRawStart);
  var end = entity?.end ?? lastRawStart + 1;
  while (end < rawLine.length) {
    final code = rawLine.codeUnitAt(end);
    if (!_isDiacritic(code) ||
        (keepHebrewPunctuation && _isHebrewSpacingPunctuation(code))) {
      break;
    }
    end++;
  }
  return end;
}

/// ממפה אינדקס בטקסט המנורמל לאינדקס המתאים ברמז הגולמי הקרוב ביותר.
int _rawToNormalizedIndex(LineProjection p, int rawHint) {
  if (rawHint <= 0) return 0;
  var low = 0;
  var high = p.normalized.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (p.rawIndex[middle] < rawHint) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low;
}

/// מאתר את טווח הביטוי בשורה הגולמית, או null כשהוא אינו שם בוודאות.
///
/// [hintStart] נמדד ב-[hintSourceLine] אם סופקה, ואז האיתור הוא בה, והתוצאה
/// היא המקום המקביל ב-[rawLine].
/// [plainText] — [rawLine] הוא טקסט בלי HTML, והטווח נמדד בו.
/// [requirePunctuationContext] מאמת עיגון מחדש של פיסוק בלבד בהקשר זהה.
/// [evidence] — הפסקה שבה נמדד [hintStart]; באחרת הוא אינו מבדיל בין מופעים.
NoteAnchorRange? locateAnchor({
  required String rawLine,
  required String anchorText,
  String? prefix,
  String? suffix,
  int? hintStart,
  String? hintSourceLine,
  bool plainText = false,
  bool requirePunctuationContext = false,
  ParagraphEvidence? evidence,
}) {
  final query = wordsQuery(anchorText, prefix, suffix);
  final source = hintSourceLine ?? rawLine;
  final letters = AnchorLetters.ofHtml(
    source,
    plainText: plainText && hintSourceLine == null,
  );
  // בפסקה שהשתנתה, מופע זהה שנוסף יכול לעמוד עכשיו בהיסט הישן.
  final start =
      evidence == null || paragraphPrint(letters.joined) == evidence.lines.first
      ? hintStart
      : null;
  if (query.needle.isEmpty) {
    return _projectPunctuationAnchor(anchorText).isNotEmpty
        ? _locatePunctuation(
            rawLine: rawLine,
            anchorText: anchorText,
            prefix: prefix,
            suffix: suffix,
            hintStart: start,
            hintSourceLine: hintSourceLine,
            plainText: plainText,
            requireContext: requirePunctuationContext,
          )
        : null;
  }
  final opening = anchorEdges(anchorText).before.length;
  ({AnchorLetters letters, AnchorCandidate match})? find(
    AnchorLetters letters,
  ) {
    final candidates = anchorCandidates(letters, query);
    final at = start == null ? -1 : letters.indexAt(start);
    final match = matchAnchor(
      letters,
      query,
      candidates: candidates,
      expectedAt:
          at >= 0 &&
              at < letters.length &&
              (letters.starts[at] == start ||
                  letters.starts[at] == start! + opening)
          ? at
          : null,
    ).match;
    return match == null ? null : (letters: letters, match: match);
  }

  // בחירה שעברה מעל הערה מוטמעת נשמרה בלי גוף ההערה, שאינו מוצג בשורה.
  final shown = plainText ? letters : letters.withoutInlineNotes(source);
  final found =
      find(letters) ?? (identical(shown, letters) ? null : find(shown));
  if (found == null) return null;
  final first = found.match.first, last = found.match.last;
  if (source == rawLine) {
    return withAnchorEdges(
      rawLine,
      NoteAnchorRange(
        found.letters.starts[first],
        found.letters.ends[last - 1],
      ),
      anchorText,
      plainText: plainText,
    );
  }
  final target = AnchorLetters.ofHtml(
    rawLine,
    plainText: plainText,
    injected: false,
  );
  final place = target.locateFrom(found.letters, first, last);
  return place == null
      ? null
      : withAnchorEdges(
          rawLine,
          NoteAnchorRange(
            target.starts[place.first],
            target.ends[place.last - 1],
          ),
          anchorText,
          plainText: plainText,
        );
}

/// המילים של [note] בשורת הספר [rawLine], או null כשאינן שם בוודאות.
NoteAnchorRange? locateNoteWords(PersonalNote note, String rawLine) =>
    note.isWordAnchored
    ? locateAnchor(
        rawLine: rawLine,
        anchorText: note.anchorText!,
        prefix: note.anchorPrefix,
        suffix: note.anchorSuffix,
        hintStart: note.anchorStart,
        requirePunctuationContext: true,
        evidence: note.evidence,
      )
    : null;

/// המילים של [note] כחיפוש לפי אותיות; null להערת שורה ולעוגן של פיסוק.
AnchorQuery? noteWordsQuery(PersonalNote note) {
  final text = note.anchorText;
  if (text == null) return null;
  final query = wordsQuery(text, note.anchorPrefix, note.anchorSuffix);
  return query.needle.isEmpty ? null : query;
}

/// [text] עם ההקשר שנשמר לו, כחיפוש לפי אותיות.
AnchorQuery wordsQuery(String text, String? prefix, String? suffix) =>
    AnchorQuery(
      before: prefix ?? '',
      text: text,
      after: suffix ?? '',
      // הקשר ריק, בשונה מהקשר שלא נשמר: הביטוי נגע בקצה השורה.
      atStart: prefix != null,
      atEnd: suffix != null,
    );

/// עוגן של פיסוק בלבד, שמאותר לפי הסימנים עצמם וההקשר שלהם.
NoteAnchorRange? _locatePunctuation({
  required String rawLine,
  required String anchorText,
  required String? prefix,
  required String? suffix,
  required int? hintStart,
  required String? hintSourceLine,
  required bool plainText,
  required bool requireContext,
}) {
  final needle = _projectPunctuationAnchor(anchorText);
  if (needle.isEmpty) return null;
  final before = prefix ?? '', after = suffix ?? '';
  final p = projectLine(
    rawLine,
    omitInjectedAnchorMarkers: hintSourceLine != null,
    keepPunctuation: true,
    keepHebrewPunctuation: true,
    plainText: plainText,
  );

  int? rawHint;
  if (hintStart != null) {
    if (hintSourceLine == null || hintSourceLine == rawLine) {
      rawHint = hintStart;
    } else {
      final source = projectLine(
        hintSourceLine,
        keepPunctuation: true,
        keepHebrewPunctuation: true,
      );
      final offset = p.normalized.indexOf(source.normalized);
      if (source.normalized.isNotEmpty && offset >= 0) {
        rawHint = p.rawIndex[offset + _rawToNormalizedIndex(source, hintStart)];
      }
    }
  }

  NoteAnchorRange? best;
  var bestScore = -1;
  var bestDistance = double.infinity;
  var ambiguous = false;
  for (final start in _allOccurrences(p.normalized, needle)) {
    final end = start + needle.length;
    final rawStart = p.rawIndex[start];
    final rawEnd = _rawEnd(
      p,
      rawLine,
      end,
      plainText: plainText,
      keepHebrewPunctuation: true,
    );
    if (rawStart < 0 || rawEnd > rawLine.length || rawStart >= rawEnd) {
      continue;
    }
    final score =
        _contextScoreAt(p.normalized, start, before, before: true) +
        _contextScoreAt(p.normalized, end, after, before: false);
    final distance = rawHint == null ? 0 : (rawStart - rawHint).abs();
    if (requireContext) {
      if (score != before.length + after.length ||
          (score == 0 && rawStart != rawHint)) {
        continue;
      }
      if (best != null && distance == bestDistance) {
        ambiguous = true;
        continue;
      }
    }
    if (score > bestScore ||
        (score == bestScore && distance < bestDistance) ||
        (score == bestScore &&
            distance == bestDistance &&
            (best == null || rawStart < best.start))) {
      best = NoteAnchorRange(rawStart, rawEnd);
      ambiguous = false;
      bestScore = score;
      bestDistance = distance.toDouble();
    }
  }
  return ambiguous ? null : best;
}

/// מחשב עוגן (טווח + הקשר) עבור טקסט שנבחר, לשמירה בעת יצירת ההערה.
///
/// [selectionColumnHint] הוא עמודת ההתחלה המשוערת של הבחירה (במרחב המרונדר,
/// בלי ניקוד) — כשהביטוי חוזר באותה שורה, נבחר המופע הקרוב ביותר לעמודה זו.
/// בלי רמז, או ברמז שרחוק משני מופעים במידה שווה — null. [occurrenceIndex] (מ-0)
/// בוחר מופע מפורש וגובר על הרמזים; מופע שאינו קיים מחזיר null.
ComputedAnchor? computeAnchorForSelection({
  required String rawLine,
  required String selectedText,
  int? selectionColumnHint,
  int? sourceSelectionOffset,
  String? sourceSelectionText,
  bool punctuationHidden = false,
  int? occurrenceIndex,
  int contextLength = noteContextLength,
}) {
  final normalized = normalizeAnchorText(selectedText);
  final punctuationOnly =
      normalized.isEmpty && _containsAnchorPunctuation(selectedText);
  final needle = punctuationOnly
      ? _projectPunctuationAnchor(selectedText)
      : normalized;
  if (needle.isEmpty) return null;

  final p = projectLine(
    rawLine,
    keepPunctuation: punctuationOnly,
    keepHebrewPunctuation: punctuationOnly,
    omitInvisible: true,
  );
  final exact =
      punctuationOnly ||
          occurrenceIndex != null ||
          sourceSelectionOffset == null ||
          sourceSelectionText == null
      ? null
      : _exactSourcePlace(
          rawLine,
          selectedText,
          sourceSelectionText,
          sourceSelectionOffset,
        );
  final occurrences = _allOccurrences(p.normalized, needle);
  if (occurrences.isEmpty && exact == null) return null;
  if (occurrenceIndex != null &&
      (occurrenceIndex < 0 || occurrenceIndex >= occurrences.length)) {
    return null;
  }

  if (exact != null) {
    return _anchorAt(p, exact.start, exact.end, contextLength);
  }

  int? nearest;
  int? normalizedHint;
  if (sourceSelectionOffset != null && sourceSelectionText != null) {
    final source = projectLine(
      sourceSelectionText,
      plainText: true,
      keepPunctuation: punctuationOnly,
      keepHebrewPunctuation: punctuationOnly,
      omitInvisible: true,
    );
    final offset = p.normalized.indexOf(source.normalized);
    if (source.normalized.isNotEmpty && offset >= 0) {
      normalizedHint =
          offset + _rawToNormalizedIndex(source, sourceSelectionOffset);
    }
  }
  if (normalizedHint == null && selectionColumnHint != null) {
    final displayedLine = punctuationHidden
        ? text_utils.removePunctuation(rawLine)
        : rawLine;
    final shown = projectLine(
      displayedLine,
      keepPunctuation: true,
      keepHebrewPunctuation: punctuationOnly,
    );
    final displayedMatch = punctuationHidden ? projectLine(displayedLine) : p;
    final sameMatchText = displayedMatch.normalized == p.normalized;
    int shownIndex(int idx) => sameMatchText
        ? _rawToNormalizedIndex(shown, displayedMatch.rawIndex[idx])
        : idx;
    nearest = nearestPlace(occurrences, selectionColumnHint, at: shownIndex);
  } else if (normalizedHint case final hint?) {
    nearest = nearestPlace(occurrences, hint);
  } else {
    nearest = occurrences.length == 1 ? occurrences.single : null;
  }
  // כמה מופעים ואין מה שמבדיל ביניהם: הראשון הוא ניחוש.
  final matchStart = occurrenceIndex == null
      ? nearest
      : occurrences[occurrenceIndex];
  if (matchStart == null) return null;
  final matchEnd = matchStart + needle.length;

  return _computed(
    p,
    matchStart,
    matchEnd,
    contextLength: contextLength,
    start: p.rawIndex[matchStart],
    end: _rawEnd(
      p,
      rawLine,
      matchEnd,
      keepHebrewPunctuation: punctuationOnly,
    ),
  );
}

ComputedAnchor _computed(
  LineProjection p,
  int from,
  int to, {
  required int contextLength,
  required int start,
  required int end,
}) => ComputedAnchor(
  start: start,
  end: end,
  prefix: p.normalized.substring(
    _runeStart(p.normalized, max(0, from - contextLength)),
    from,
  ),
  suffix: p.normalized.substring(
    to,
    _runeStart(
      p.normalized,
      min(to + contextLength, p.normalized.length),
    ),
  ),
);

/// [at], או תחילת התו כש-[at] באמצע זוג UTF-16.
int _runeStart(String text, int at) =>
    at > 0 && at < text.length && (text.codeUnitAt(at) & 0xFC00) == 0xDC00
    ? at - 1
    : at;

/// הבחירה [selectedText] שמתחילה ב-[offset] בטקסט המקור [sourceText] של
/// [rawLine], כטווח בשורה הגולמית; null כשהיא אינה בדיוק שם.
({int start, int end})? _exactSourcePlace(
  String rawLine,
  String selectedText,
  String sourceText,
  int offset,
) {
  final wanted = AnchorLetters.ofText(selectedText).keys;
  final source = AnchorLetters.ofHtml(sourceText, plainText: true);
  final raw = AnchorLetters.ofHtml(rawLine);
  final at = source.indexAt(offset);
  if (wanted.isEmpty ||
      at + wanted.length > raw.length ||
      raw.length != source.length) {
    return null;
  }
  for (var i = 0; i < wanted.length; i++) {
    if (raw.keys[at + i] != wanted[i]) return null;
  }
  return (start: raw.starts[at], end: raw.ends[at + wanted.length - 1]);
}

/// העוגן של הטווח הגולמי [start] עד [end], עם ההקשר שלו בהקרנה [p].
ComputedAnchor? _anchorAt(
  LineProjection p,
  int start,
  int end,
  int contextLength,
) {
  final from = _rawToNormalizedIndex(p, start);
  final to = _rawToNormalizedIndex(p, end);
  if (from >= to) return null;
  // הרווח שאחרי המילה האחרונה שייך להקשר.
  var last = to;
  while (last > from && p.normalized.codeUnitAt(last - 1) == 0x20) {
    last--;
  }
  return _computed(
    p,
    from,
    last,
    contextLength: contextLength,
    start: start,
    end: end,
  );
}

/// טווח עיטוף ב-HTML.
class HtmlWrapRange {
  final int start;
  final int end;
  final String openTag;
  final String closeTag;

  /// מקטעים ממוינים בטקסט המקורי שיש להותיר מחוץ לעטיפה.
  final List<Match> exclusions;

  const HtmlWrapRange({
    required this.start,
    required this.end,
    required this.openTag,
    required this.closeTag,
    this.exclusions = const [],
  });
}

/// עוטף טווחי תווים ב-HTML בתגיות שסופקו, בפעולה אחת.
///
/// הטווחים ממוינים לפי תחילתם; טווחים חופפים מדולגים (הראשון מנצח).
String wrapHtmlRanges(String text, List<HtmlWrapRange> ranges) {
  if (ranges.isEmpty || text.isEmpty) return text;

  final sorted = [...ranges]..sort((a, b) => a.start.compareTo(b.start));

  final buffer = StringBuffer();
  int currentPos = 0;

  for (final range in sorted) {
    if (range.start < 0 ||
        range.end > text.length ||
        range.start >= range.end) {
      continue;
    }
    if (range.start < currentPos) {
      continue; // חפיפה — מדלגים.
    }
    if (range.start > currentPos) {
      buffer.write(text.substring(currentPos, range.start));
    }
    var start = range.start;
    for (final exclusion in range.exclusions) {
      if (exclusion.end <= start) continue;
      if (exclusion.start >= range.end) break;
      if (start < exclusion.start) {
        _appendWrapped(
          buffer,
          text.substring(start, exclusion.start),
          range.openTag,
          range.closeTag,
        );
        start = exclusion.start;
      }
      final end = exclusion.end < range.end ? exclusion.end : range.end;
      buffer.write(text.substring(start, end));
      start = end;
    }
    if (start < range.end) {
      _appendWrapped(
        buffer,
        text.substring(start, range.end),
        range.openTag,
        range.closeTag,
      );
    }
    currentPos = range.end;
  }

  if (currentPos < text.length) {
    buffer.write(text.substring(currentPos));
  }

  return buffer.toString();
}

/// עוטף את [text] וסוגר ופותח מחדש סביב תגיות לא מאוזנות, למניעת HTML מוצלב.
/// תגיות מאוזנות נשארות בתוך העטיפה כדי לשמור קו רציף.
void _appendWrapped(
  StringBuffer buffer,
  String text,
  String openTag,
  String closeTag,
) {
  // text מכיל רק את הטווח המעוטף, כדי שחיפוש תגית לא יסרוק את המשך השורה.
  final end = text.length;
  // שלב 1: איתור אינדקסי ה-'<' של תגיות לא-מאוזנות בטווח.
  final boundaries = <int>{};
  final openStack = <int>[];
  var i = text.indexOf('<');
  while (i >= 0 && i < end) {
    final gt = text.indexOf('>', i);
    final tagEnd = (gt < 0 || gt >= end) ? end - 1 : gt;
    final isClose = i + 1 < end && text[i + 1] == '/';
    final isSelfClose = tagEnd > i && text[tagEnd - 1] == '/';
    if (isClose) {
      if (openStack.isNotEmpty) {
        openStack.removeLast();
      } else {
        boundaries.add(i);
      }
    } else if (!isSelfClose) {
      openStack.add(i);
    }
    i = text.indexOf('<', tagEnd + 1);
  }
  boundaries.addAll(openStack);

  // שלב 2: בנייה — עוטפים רצפי טקסט, סוגרים/פותחים סביב תגיות-הגבול.
  bool wrapOpen = false;
  i = 0;
  while (i < end) {
    if (text[i] == '<') {
      final gt = text.indexOf('>', i);
      final tagEnd = (gt < 0 || gt >= end) ? end - 1 : gt;
      final isBoundary = boundaries.contains(i);
      final isOpening =
          i + 1 < end && text[i + 1] != '/' && text[tagEnd - 1] != '/';
      if (isBoundary && wrapOpen) {
        buffer.write(closeTag);
        wrapOpen = false;
      } else if (!isBoundary && isOpening && !wrapOpen) {
        // תגית מאוזנת נפתחת בתוך העטיפה — אחרת `<b><a>…</b>…</a>`.
        buffer.write(openTag);
        wrapOpen = true;
      }
      buffer.write(text.substring(i, tagEnd + 1));
      i = tagEnd + 1;
    } else {
      if (!wrapOpen) {
        buffer.write(openTag);
        wrapOpen = true;
      }
      final lt = text.indexOf('<', i);
      final runEnd = lt < 0 || lt > end ? end : lt;
      buffer.write(text.substring(i, runEnd));
      i = runEnd;
    }
  }
  if (wrapOpen) buffer.write(closeTag);
}

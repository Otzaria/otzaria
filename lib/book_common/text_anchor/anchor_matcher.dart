import 'dart:math';

import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';

/// איפה עוגן נמצא בטקסט: [found] בוודאות, [uncertain] כשיש מועמד בלי ראיה
/// מספקת, [notFound] כשהטקסט אינו שם.
enum AnchorMatchStatus { found, uncertain, notFound }

/// כמה אותיות הקשר (משני הצדדים יחד) צריכות להתאים כדי שמועמד ייחשב ודאי,
/// ומהן כמה לפחות בצד אחד. כשנשמר פחות, נדרש כל ההקשר שנשמר.
const int anchorContextNeeded = 12;
const int anchorSideNeeded = 6;

/// מועמד נוסף ששונה מהטוב ביותר בפחות מזה (ובהקשר קצר, בפחות ממחציתו) אינו
/// "רחוק בבירור", והמיקום אינו ודאי.
const int anchorContextMargin = 6;

/// מה מחפשים: אותיות הטקסט המעוגן וההקשר שנשמר סביבו.
class AnchorQuery {
  AnchorQuery._({
    required this.needle,
    required this.gaps,
    required this.before,
    required this.after,
    required this.startsWord,
    required this.endsWord,
    required this.whole,
  });

  /// [before], [text] ו-[after] רצופים, כפי שהיו במקור. [atStart] ו-[atEnd] —
  /// הטקסט נגע בקצה הפסקה; בלעדיהם, הקשר חסר אינו מלמד על גבול מילה.
  factory AnchorQuery({
    required String before,
    required String text,
    required String after,
    required bool atStart,
    required bool atEnd,
  }) {
    final head = AnchorLetters.ofText(before);
    final body = AnchorLetters.ofText('$before$text');
    final all = AnchorLetters.ofText('$before$text$after');
    final from = head.length, to = body.length;
    return AnchorQuery._(
      needle: all.keys.sublist(from, to),
      gaps: all.gaps.sublist(from, to),
      before: all.keys.sublist(0, from),
      after: all.keys.sublist(to),
      startsWord:
          from < to &&
          all.startsWord[from] &&
          (from > 0 || atStart || before.isNotEmpty),
      endsWord:
          from < to &&
          (to < all.length ? all.startsWord[to] : all.endsWithBreak || atEnd),
      whole: atStart && atEnd && from == 0 && to == all.length,
    );
  }

  final List<int> needle;

  /// מה שלפני כל אות של [needle].
  final List<LetterGap> gaps;
  final List<int> before;
  final List<int> after;

  /// הטקסט התחיל בתחילת מילה, או נגמר בסופה; אותן אותיות בתוך מילה אחרת אינן
  /// הטקסט.
  final bool startsWord;
  final bool endsWord;

  /// הטקסט היה הפסקה כולה.
  final bool whole;

  int get contextLength => before.length + after.length;

  /// רווח שבתוך הטקסט הוא חלק ממנו ("אב גד" אינו "אבגד"). פיסוק שתצוגה
  /// הסתירה, או החליפה ברווח, אינו הבדל.
  bool sameWords(AnchorLetters text, int first) {
    for (var i = 1; i < gaps.length; i++) {
      final mine = gaps[i], theirs = text.gaps[first + i];
      if (mine.separates && theirs == LetterGap.none ||
          theirs == LetterGap.space && !mine.separates) {
        return false;
      }
    }
    return true;
  }
}

/// מקום אפשרי: האותיות [first] עד [last] (לא כולל), וכמה אותיות הקשר תואמות
/// בכל צד. בעוגן של פיסוק בלבד [first] ו-[last] שווים.
typedef AnchorCandidate = ({int first, int last, int before, int after});

/// כל המקומות ב-[text] שבהם אותיות [query] כתובות, על גבולות המילה שלו.
List<AnchorCandidate> anchorCandidates(AnchorLetters text, AnchorQuery query) {
  final needle = query.needle;
  if (needle.isEmpty) return const [];
  final keys = text.keys;
  final result = <AnchorCandidate>[];
  for (var i = 0; i + needle.length <= keys.length; i++) {
    if (keys[i] != needle.first) continue;
    var j = 1;
    while (j < needle.length && keys[i + j] == needle[j]) {
      j++;
    }
    if (j < needle.length) continue;
    final end = i + needle.length;
    if (query.startsWord && !text.startsWord[i]) continue;
    if (query.endsWord && end < keys.length && !text.startsWord[end]) continue;
    if (!query.sameWords(text, i)) continue;
    result.add(anchorContextAt(text, query, i, end));
  }
  return result;
}

/// ההקשר של [query] סביב האותיות [first] עד [last].
AnchorCandidate anchorContextAt(
  AnchorLetters text,
  AnchorQuery query,
  int first,
  int last,
) {
  final keys = text.keys;
  final before = query.before, after = query.after;
  var b = 0;
  while (b < before.length &&
      first - 1 - b >= 0 &&
      keys[first - 1 - b] == before[before.length - 1 - b]) {
    b++;
  }
  var a = 0;
  while (a < after.length &&
      last + a < keys.length &&
      keys[last + a] == after[a]) {
    a++;
  }
  return (first: first, last: last, before: b, after: a);
}

/// כל ההקשר של [query] כתוב סביב [c], חוץ ממה שנקטע בקצה הפסקה. הקשר קצר
/// מאשר רק פסקה שהוא והטקסט הם כולה: ראיה לזיהוי פסקה אחרת מזו שסומנה.
bool anchorFitsWhole(AnchorLetters text, AnchorQuery query, AnchorCandidate c) {
  final before = c.before == query.before.length;
  final after = c.after == query.after.length;
  final fromStart = c.first == c.before;
  final toEnd = c.last + c.after == text.length;
  return (before || fromStart) &&
      (after || toEnd) &&
      (c.before + c.after >= anchorContextNeeded ||
          before && after && fromStart && toEnd);
}

/// כל ההקשר שנשמר ל-[query] כתוב סביב [c].
bool anchorHasContext(AnchorQuery query, AnchorCandidate c) =>
    c.before == query.before.length && c.after == query.after.length;

/// המועמד היחיד שההקשר מאשר. [expectedAt] — האות שבמקום השמור: שם, עם כל
/// ההקשר, הוא נמצא גם כשיש מופע זהה, ולכן הוא נמסר רק בפסקה שלא השתנתה. [fullContext] — לפסקה אחרת מזו שסומנה.
({AnchorMatchStatus status, AnchorCandidate? match}) matchAnchor(
  AnchorLetters text,
  AnchorQuery query, {
  int? expectedAt,
  bool fullContext = false,
  List<AnchorCandidate>? candidates,
}) {
  const uncertain = (status: AnchorMatchStatus.uncertain, match: null);
  final all = candidates ?? anchorCandidates(text, query);
  if (all.isEmpty) return (status: AnchorMatchStatus.notFound, match: null);
  final available = query.contextLength;
  if (available == 0) {
    final expected = all.where((c) => c.first == expectedAt).firstOrNull;
    // פסקה שלמה שמופיעה עכשיו פעמיים השתנתה, והמקום השמור אינו מבדיל ביניהן.
    if (expected != null && (all.length == 1 || !query.whole)) {
      return (status: AnchorMatchStatus.found, match: expected);
    }
    final words = all.length > 1
        ? all.where((c) => text.wholeWords(c.first, c.last)).toList()
        : all;
    if (words.length != 1) return uncertain;
    final only = words.single;
    final whole = only.first == 0 && only.last == text.length;
    if (fullContext && !whole) return uncertain;
    return (status: AnchorMatchStatus.found, match: only);
  }

  bool complete(AnchorCandidate c) => anchorHasContext(query, c);
  if (expectedAt != null) {
    for (final c in all) {
      if (c.first == expectedAt && complete(c)) {
        return (status: AnchorMatchStatus.found, match: c);
      }
    }
  }

  int score(AnchorCandidate c) => c.before + c.after;
  bool passes(AnchorCandidate c) {
    if (fullContext) return anchorFitsWhole(text, query, c);
    if (available < anchorContextNeeded) return complete(c);
    final side =
        (query.before.isNotEmpty &&
            c.before >= min(anchorSideNeeded, query.before.length)) ||
        (query.after.isNotEmpty &&
            c.after >= min(anchorSideNeeded, query.after.length));
    return score(c) >= anchorContextNeeded && side;
  }

  final passing = all.where(passes).toList();
  if (passing.length != 1) return uncertain;
  final best = passing.single;
  final margin = min(anchorContextMargin, (available + 1) ~/ 2);
  final close = all.any(
    (c) => c.first != best.first && score(c) > score(best) - margin,
  );
  return close ? uncertain : (status: AnchorMatchStatus.found, match: best);
}

/// הטקסט שסביב [query] עדיין ב-[text], והוא עצמו נערך: ההקשר משני הצדדים
/// (או הצד שנשמר) כתוב פעם אחת, וביניהם לכל היותר טקסט באורך דומה. [whole] —
/// ההקשר כולו, ולא רק מה שסמוך.
bool anchorSurroundingsIn(
  AnchorLetters text,
  AnchorQuery query, {
  bool whole = false,
}) {
  final before = query.before, after = query.after;
  if (query.contextLength == 0) return false;
  int tail(int end) {
    var n = 0;
    while (n < before.length &&
        end - 1 - n >= 0 &&
        text.keys[end - 1 - n] == before[before.length - 1 - n]) {
      n++;
    }
    return n;
  }

  int head(int start) {
    var n = 0;
    while (n < after.length &&
        start + n < text.length &&
        text.keys[start + n] == after[n]) {
      n++;
    }
    return n;
  }

  final needed = whole ? query.contextLength : anchorSideNeeded;
  final needBefore = min(needed, before.length);
  final needAfter = min(needed, after.length);
  final gap = query.needle.length * 2 + anchorContextNeeded;
  final heads = [
    for (var i = 0; i <= text.length; i++)
      after.isEmpty ? (i == text.length ? 0 : -1) : head(i),
  ];
  var pairs = 0;
  for (var end = before.isEmpty ? 0 : needBefore; end <= text.length; end++) {
    if (before.isEmpty && end > 0) break;
    final matched = tail(end);
    if (matched < needBefore) continue;
    final last = min(end + gap, text.length);
    for (var start = end; start <= last; start++) {
      if (heads[start] < needAfter) continue;
      if (matched + heads[start] <
          min(anchorContextNeeded, query.contextLength)) {
        continue;
      }
      if (++pairs > 1) return false;
    }
  }
  return pairs == 1;
}

/// המקום מבין [places] שהכי קרוב ל-[hint]; null כשאין מקום, או כששניים רחוקים
/// ממנו במידה שווה והראשון הוא ניחוש. [at] — המקום בקנה המידה של [hint].
int? nearestPlace(Iterable<int> places, int hint, {int Function(int)? at}) {
  int? nearest;
  var distance = 0;
  var tied = false;
  for (final place in places) {
    final now = ((at?.call(place) ?? place) - hint).abs();
    if (nearest == null || now < distance) {
      (nearest, distance, tied) = (place, now, false);
    } else if (now == distance) {
      tied = true;
    }
  }
  return tied ? null : nearest;
}

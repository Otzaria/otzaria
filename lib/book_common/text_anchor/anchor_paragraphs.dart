import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/letters_index.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart';

/// פסקאות ספר לחיפוש עוגן שזז. האותיות של כל פסקה, ושל כל הספר ברצף, נבנות
/// רק כשהן נדרשות.
class AnchorParagraphs {
  /// [lines] — שורות הספר כפי שנשמרו (HTML).
  AnchorParagraphs(this.lines)
    : _letters = List.filled(lines.length, null),
      _joined = List.filled(lines.length, null);

  final List<String> lines;
  final List<AnchorLetters?> _letters;
  final List<String?> _joined;

  int get length => lines.length;

  AnchorLetters letters(int index) =>
      _letters[index] ??= AnchorLetters.ofHtml(lines[index]);

  /// האותיות של השורה ברצף, לסינון מהיר.
  String joined(int index) => _joined[index] ??=
      _letters[index]?.joined ?? AnchorLetters.joinedOfHtml(lines[index]);

  late final ({String text, List<int> starts}) _book = () {
    final text = StringBuffer();
    final starts = <int>[];
    for (var i = 0; i < length; i++) {
      starts.add(text.length);
      // מפריד שאינו אות: טקסט אינו נמצא על גבול של שתי שורות.
      text
        ..write(joined(i))
        ..write('\n');
    }
    return (text: text.toString(), starts: starts);
  }();

  late final LettersIndex _index = LettersIndex(_book.text);
  int _searches = 0;

  /// המקומות של [part] ברצף האותיות של הספר, בסדר עולה. בניית האינדקס שקולה
  /// לכמה עשרות סריקות, ולכן הוא נבנה רק כשיש הרבה חיפושים.
  Iterable<int> _offsetsOf(String part) sync* {
    if (part.isEmpty) return;
    if (part.length >= LettersIndex.run && ++_searches > 32) {
      yield* _index.offsetsOf(part);
      return;
    }
    final text = _book.text;
    for (
      var at = text.indexOf(part);
      at >= 0;
      at = text.indexOf(part, at + 1)
    ) {
      yield at;
    }
  }

  /// השורות שיש בהן את האותיות [needle], בסדר עולה.
  Iterable<int> linesContaining(String needle) => _linesOf(_offsetsOf(needle));

  /// השורות של [offsets], בלי כפילות. שניהם בסדר עולה.
  Iterable<int> _linesOf(Iterable<int> offsets) sync* {
    var last = -1;
    for (final at in offsets) {
      final line = _lineAt(_book.starts, at);
      if (line != last) yield last = line;
    }
  }

  /// השורות שיש בהן את [query] עם [context] אותיות הקשר סמוכות לפחות, ו-[fits]
  /// מאשר את מספרן מכל צד ואת המגע בקצות השורה. ההשוואה היא ברצף האותיות של
  /// הספר, כי בניית השורה עצמה יקרה, ולמילה נפוצה יש מופעים כמעט בכל שורה. אות
  /// נדירה נספרת כשתיים, ולכן זה סינון בלבד.
  Iterable<int> _linesWithContext(
    AnchorQuery query, {
    required int context,
    bool Function(int before, int after, bool fromStart, bool toEnd)? fits,
  }) {
    final needle = String.fromCharCodes(query.needle);
    if (needle.isEmpty) return const [];
    final text = _book.text;
    const newLine = 0x0A;
    final before = String.fromCharCodes(query.before);
    final after = String.fromCharCodes(query.after);
    bool confirmed(int at) {
      var b = 0;
      while (b < before.length &&
          at - 1 - b >= 0 &&
          text.codeUnitAt(at - 1 - b) ==
              before.codeUnitAt(before.length - 1 - b)) {
        b++;
      }
      final end = at + needle.length;
      var a = 0;
      while (a < after.length &&
          text.codeUnitAt(end + a) == after.codeUnitAt(a)) {
        a++;
      }
      return b + a >= context &&
          (fits == null ||
              fits(
                b,
                a,
                at == b || text.codeUnitAt(at - 1 - b) == newLine,
                text.codeUnitAt(end + a) == newLine,
              ));
    }

    const run = LettersIndex.run;
    // מילה קצרה כתובה בכל הספר. בהקשר כזה באחד הצדדים יש רצף שלם, וחיפוש
    // שלו עם המילה מוצא רק מועמדים אמיתיים.
    final offsets = context < 2 * run - 1
        ? _offsetsOf(needle)
        : ({
            if (before.length >= run)
              for (final at in _offsetsOf(
                before.substring(before.length - run) + needle,
              ))
                at + run,
            if (after.length >= run)
              ..._offsetsOf(needle + after.substring(0, run)),
          }.toList()..sort());
    return _linesOf(offsets.where(confirmed));
  }

  static int _lineAt(List<int> starts, int offset) {
    var low = 0;
    var high = starts.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (starts[mid] <= offset) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }

  /// כמה אותיות מההקשר של [query] תואמות בשורה [line], במקום הטוב ביותר שבה;
  /// -1 כשהטקסט עצמו אינו שם.
  int contextIn(int line, AnchorQuery query) => anchorCandidates(
    letters(line),
    query,
  ).fold(-1, (best, c) => max(best, c.before + c.after));

  /// השורות, מלבד [except], שבהן [query] כתוב עם [context] אותיות הקשר לפחות.
  Iterable<int> linesFitting(
    AnchorQuery query, {
    required int context,
    int? except,
  }) =>
      (context >= query.contextLength
              ? linesContaining(_whole(query))
              : _linesWithContext(query, context: context))
          .where((line) => line != except && contextIn(line, query) >= context);

  /// הטקסט וכל ההקשר שלו, שהם רצף אחד.
  static String _whole(AnchorQuery query) => String.fromCharCodes([
    ...query.before,
    ...query.needle,
    ...query.after,
  ]);

  /// השורות שבהן [query] כתוב עם כל ההקשר ([anchorFitsWhole]), בסדר עולה.
  /// `single` — רק במקום אחד בשורה.
  Iterable<({int line, bool single})> placesOf(AnchorQuery query) sync* {
    if (query.needle.isEmpty) return;
    // התנאי של [anchorFitsWhole] על ההקשר; גבולות המילה נבדקים בשורה.
    final lines = query.contextLength < anchorContextNeeded
        ? linesContaining(_whole(query))
        : _linesWithContext(
            query,
            context: anchorContextNeeded,
            fits: (before, after, fromStart, toEnd) =>
                (before >= query.before.length || fromStart) &&
                (after >= query.after.length || toEnd),
          );
    for (final line in lines) {
      final text = letters(line);
      final fitting = anchorCandidates(
        text,
        query,
      ).where((c) => anchorFitsWhole(text, query, c)).take(2).length;
      if (fitting > 0) yield (line: line, single: fitting == 1);
    }
  }

  /// השורות שבהן ההקשר של [query] כתוב כולו, והטקסט עצמו נערך או נמחק.
  Iterable<int> linesAround(AnchorQuery query) {
    if (query.contextLength < anchorContextNeeded) return const [];
    final longer = query.before.length >= query.after.length
        ? query.before
        : query.after;
    return linesContaining(String.fromCharCodes(longer)).where(
      (line) =>
          contextIn(line, query) < query.contextLength &&
          anchorSurroundingsIn(letters(line), query, whole: true),
    );
  }

  // --- זיהוי פסקה לפי ראיות ---

  final Map<int, String> _prints = {};

  String print(int line) => _prints[line] ??= paragraphPrint(joined(line));

  /// טביעת הספר: אותן אותיות באותן פסקאות.
  late final String book = paragraphPrint(
    [for (var i = 0; i < length; i++) print(i)].join('\n'),
  );

  late final Map<String, List<int>> _linesByPrint = () {
    final lines = <String, List<int>>{};
    for (var i = 0; i < length; i++) {
      (lines[print(i)] ??= []).add(i);
    }
    return lines;
  }();

  /// המקומות שבהם כתובות ברצף הפסקאות [prints].
  List<int> sequences(List<String> prints) => [
    for (final first in _linesByPrint[prints.first] ?? const <int>[])
      if (_writtenAt(prints, first)) first,
  ];

  /// הפסקאות [prints] כתובות ברצף מ-[first].
  bool _writtenAt(List<String> prints, int first) =>
      first + prints.length <= length &&
      prints.indexed.every((p) => print(first + p.$1) == p.$2);

  /// הפסקאות הסמוכות שיש בהן טקסט, מ-[from] בכיוון [step].
  Iterable<int> _neighbors(int from, int step) sync* {
    for (var i = from + step; i >= 0 && i < length; i += step) {
      if (joined(i).isNotEmpty) yield i;
    }
  }

  /// טביעות [count] השכנות, ו-[bookEdge] במקום שהספר נגמר בו.
  List<String> _around(int from, int step, int count) {
    final result = [
      for (final line in _neighbors(from, step).take(count)) print(line),
    ];
    if (result.length < count) result.add(bookEdge);
    return result;
  }

  /// הראיה לפסקאות [first] עד [last]. [repeated] — יש בספר עוד מקום כזה.
  ParagraphEvidence evidence(
    int first,
    int last, {
    bool repeated = false,
    String key = '',
    String source = '',
  }) {
    final lines = [for (var i = first; i <= last; i++) print(i)];
    final span = lines.length;
    final copies = lines.first.isEmpty
        ? const <int>[]
        : sequences(lines).where((place) => place != first).toList();
    var count = anchorNeighbors;
    List<String> before() => _around(first, -1, count);
    List<String> after() => _around(last, 1, count);
    bool alike(int place) =>
        listEquals(_around(place, -1, count), before()) &&
        listEquals(_around(place + span - 1, 1, count), after());
    while (count < anchorMaxNeighbors && copies.any(alike)) {
      count += anchorNeighbors;
    }
    return ParagraphEvidence(
      lines: lines,
      words: [for (var i = first; i <= last; i++) ParagraphWords(_words(i))],
      before: before(),
      after: after(),
      line: first,
      book: book,
      repeated: repeated || copies.isNotEmpty,
      key: key,
      source: source,
    );
  }

  List<String> _words(int line) => letters(line).words();

  /// כמה מהשכנות שב-[evidence] כתובות סביב המקטע שמתחיל ב-[first], לפי הסדר.
  /// שכנה שנוספה או נמחקה אינה מסתירה את האחרות.
  int _support(ParagraphEvidence evidence, int first) {
    int side(List<String> stored, int from, int step) =>
        commonInOrder(stored, _around(from, step, stored.length + 2));
    return side(evidence.before, first, -1) +
        side(evidence.after, first + evidence.span - 1, 1);
  }

  /// כמה משתי השכנות הצמודות שנשמרו עדיין צמודות.
  int _touching(ParagraphEvidence evidence, int first) =>
      (_around(first, -1, 1).single == evidence.before.first ? 1 : 0) +
      (_around(first + evidence.span - 1, 1, 1).single == evidence.after.first
          ? 1
          : 0);

  /// שתי השכנות הצמודות שנשמרו עדיין משני צדי המקטע, גם כשנוספו ביניהם כמה
  /// פסקאות.
  bool _isBetween(ParagraphEvidence evidence, int first) {
    bool near(int from, int step, String neighbor) =>
        _around(from, step, 4).contains(neighbor);
    return near(first, -1, evidence.before.first) &&
        near(first + evidence.span - 1, 1, evidence.after.first);
  }

  /// המקטע שמתחיל ב-[first] הוא זה שנשמר אחרי עריכה: כל פסקה בו היא אותה
  /// פסקה, או שרוב מילותיה נשארו והיא אינה כתובה במקום אחר בשלמותה.
  bool _isEdited(ParagraphEvidence evidence, int first) {
    if (first < 0 || first + evidence.span > length) return false;
    for (final (i, stored) in evidence.lines.indexed) {
      final line = first + i;
      final now = print(line);
      if (now == stored) continue;
      if (evidence.before.contains(now) || evidence.after.contains(now)) {
        return false;
      }
      if (evidence.span > 1 && (_linesByPrint[stored]?.isNotEmpty ?? false)) {
        return false;
      }
      final words = evidence.words[i].comparedWith(_words(line));
      if (words.kept < 0.5 || words.same < 0.5) return false;
    }
    return true;
  }

  /// המקומות שצמודים לאחת השכנות הקרובות.
  Iterable<int> _besideNeighbors(
    ParagraphEvidence evidence, [
    int near = 2,
  ]) sync* {
    // שורה שכתובה בכל הספר אינה מצביעה על מקום.
    const common = 200;
    for (final print in evidence.before.take(near)) {
      final lines = print == bookEdge
          ? const [-1]
          : _linesByPrint[print] ?? const <int>[];
      if (lines.length > common) continue;
      for (final line in lines) {
        yield* _neighbors(line, 1).take(near);
      }
    }
    for (final print in evidence.after.take(near)) {
      final lines = print == bookEdge
          ? [length]
          : _linesByPrint[print] ?? const <int>[];
      if (lines.length > common) continue;
      for (final line in lines) {
        yield* _neighbors(
          line,
          -1,
        ).take(near).map((last) => last - evidence.span + 1);
      }
    }
  }

  /// יש מקום אחר מ-[place] שאולי הוא המקור, אחרי עריכה רבה: פסקה שצמודה
  /// לשכנה שנשמרה, וחלק מהטקסט כתוב בה.
  bool _hasRemains(ParagraphEvidence evidence, int place) {
    final whole = _writtenAt(evidence.lines, place);
    bool remains(int line, double needed) => evidence.words.any((words) {
      final now = words.comparedWith(_words(line));
      // ליד פסקה שלמה, פסקה שכל מילותיה ממנה היא המקור אחרי מחיקה.
      return now.kept >= needed || whole && now.kept > 0 && now.same == 1;
    });
    bool foreign(int line) =>
        (line < place || line >= place + evidence.span) &&
        !evidence.before.contains(print(line)) &&
        !evidence.after.contains(print(line));
    return _besideNeighbors(evidence, 1).any((first) {
      final line = first < 0 ? 0 : first;
      if (!foreign(line)) return false;
      // נשאר שבר של מילה: השאר נמחק, והפסקה השלמה היא עותק.
      final left = joined(line);
      return _touching(evidence, first) < 2
          ? whole &&
                    left.isNotEmpty &&
                    left.length < 3 &&
                    joined(place).contains(left) ||
                remains(line, 0.5)
          : left.length < 3 || remains(line, 0.3);
    });
  }

  /// פסקאות המקטע שב-[place] אינן אותן יחידות: אחת מהן חולקה, וחלק ממנה
  /// בפסקה הסמוכה, או שאוחדה עם שכנה. סימון של פסקה שלמה אינו מתאר אותן.
  bool isReshaped(ParagraphEvidence evidence, int place) {
    if (print(place) == evidence.lines.first &&
        print(place + evidence.span - 1) == evidence.lines.last) {
      return false;
    }
    bool changed(int line, int beside, ParagraphWords words, String neighbor) {
      final now = _words(line);
      final here = words.comparedWith(now);
      if (beside >= 0 && beside < length) {
        final both = words.comparedWith(
          beside < line
              ? [..._words(beside), ...now]
              : [...now, ..._words(beside)],
        );
        // הסמוכה כולה היא מילים שחסרות כאן: היא נחתכה מהפסקה.
        final cut =
            both.kept > here.kept &&
            print(beside) != neighbor &&
            words.comparedWith(_words(beside)).same == 1;
        if (cut ||
            both.kept >= here.kept + 0.2 ||
            both.kept == 1 && here.kept < 1) {
          return true;
        }
      }
      // השכנה אינה עוד, ומה שנוסף לפסקה יכול להיות היא.
      return neighbor != bookEdge &&
          here.same < 0.9 &&
          (_linesByPrint[neighbor]?.isEmpty ?? true) &&
          (beside < 0 || beside >= length || print(beside) != neighbor);
    }

    final last = place + evidence.span - 1;
    return changed(
          place,
          place - 1,
          evidence.words.first,
          evidence.before.first,
        ) ||
        changed(last, last + 1, evidence.words.last, evidence.after.first);
  }

  /// תחילת המקטע ש-[evidence] נשמרה בשבילו, או null כשאין לדעת איפה הוא.
  ///
  /// כל המקומות האפשריים מושווים לפני ההכרעה: עותקים שלמים, המקטע שנערך
  /// בשורה שבה היה או ליד שכנותיו, והפסקאות [byText] שההקשר של הסימון כתוב בהן.
  /// מכריעות השכנות; מספר השורה ומרחק אינם ראיה, ותיקו הוא ספק. התוצאה תלויה
  /// רק בראיות ובספר, ולא בנוסחים שנפתחו בדרך.
  int? placeOf(
    ParagraphEvidence evidence, {
    Iterable<int> Function()? byText,
  }) {
    // מספר שורה שאינו מתאים לפסקאות (גיבוי שנערך) אינו מקום.
    if (evidence.book == book && _writtenAt(evidence.lines, evidence.line)) {
      return evidence.line;
    }
    final span = evidence.span;
    final known = evidence.before.length + evidence.after.length;
    final whole = sequences(evidence.lines);
    final places = {
      for (final place in whole) place: _support(evidence, place),
    };
    void add(int place) {
      if (place < 0 || place + span > length || places.containsKey(place)) {
        return;
      }
      if (whole.any((w) => (w - place).abs() < span)) return;
      places[place] = _support(evidence, place);
      // גם מקטע שנערך יכול להיות כתוב, כפי שהוא עכשיו, במקום נוסף.
      for (final copy in sequences([
        for (var i = place; i < place + span; i++) print(i),
      ])) {
        places[copy] ??= _support(evidence, copy);
      }
    }

    for (final place in {evidence.line, ..._besideNeighbors(evidence)}) {
      if (_isEdited(evidence, place)) add(place);
    }
    int? best;
    var second = -1;
    void rank() {
      best = null;
      second = -1;
      for (final MapEntry(key: place, value: support) in places.entries) {
        if (best == null || support > places[best]!) {
          if (best != null) second = places[best]!;
          best = place;
        } else if (support > second) {
          second = support;
        }
      }
    }

    rank();
    // המקטע במקומו, וכמעט כל השכנות סביבו: אין צורך לחפש את הטקסט בכל הספר.
    if (best case final place?
        when places[place]! >= known - 1 &&
            places[place]! - second >= 2 &&
            _touching(evidence, place) == 2) {
      return place;
    }
    if (byText != null) {
      byText().forEach(add);
      rank();
    }
    final place = best;
    if (place == null) return null;
    final support = places[place]!;
    final touching = _touching(evidence, place);
    if (places.length > 1) {
      // שכנה שעברה עם הפסקה, ועותק שלה שנשאר ליד האחרת: אין מה שמבדיל.
      final rival = [
        for (final other in places.keys)
          if (other != place) _touching(evidence, other),
      ].reduce(max);
      final sure = switch (touching) {
        2 => rival < 2 || support - second >= 2,
        // רק נוספו פסקאות בינו לבין שכנה אחת.
        1 =>
          rival == 0 &&
              (support == known ||
                  support - second >= 3 && _isBetween(evidence, place)),
        _ => false,
      };
      return sure ? place : null;
    }
    if (touching == 2) return place;
    // כשהיו בספר כמה כאלה, גם שכנות של עותק יכולות להיות דומות.
    if (evidence.repeated || _hasRemains(evidence, place)) return null;
    return touching > 0 || support > 1 || whole.isNotEmpty ? place : null;
  }
}

/// המקום היחיד ש-[placeAt] מאשר, מלבד [from], מבין השורות [containing]. שני
/// מקומות הם ספק ולכן null, גם כשאחד מהם קרוב: מרחק אינו ראיה.
T? uniqueAnchorPlace<T extends Object>({
  required int from,
  required int length,
  required T? Function(int line) placeAt,
  required Iterable<int> Function() containing,
}) {
  T? found;
  for (final line in containing()) {
    if (line == from || line < 0 || line >= length) continue;
    final place = placeAt(line);
    if (place == null) continue;
    if (found != null) return null;
    found = place;
  }
  return found;
}

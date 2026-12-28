import 'dart:math';

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:otzaria/text_book/utils/inline_notes_utils.dart'
    show inlineNoteBodyRanges;
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

/// מה שכתוב בין שתי אותיות סמוכות. [joined] — גרש או גרשיים, שהם חלק מהמילה;
/// [mark] — פיסוק או מקף, שתצוגה יכולה להסתיר; [space] — רווח או תגית שוברת.
enum LetterGap {
  none,
  joined,
  mark,
  space;

  bool get separates => index >= mark.index;
}

/// האותיות והספרות של טקסט, בלי הסימנים שעליהן, עם מקומן בו. איתור של טקסט
/// שמור משווה לפיהן: ניקוד, טעמים, פיסוק ורווחים אינם משנים את התוצאה.
class AnchorLetters {
  AnchorLetters._(
    this.keys,
    this.starts,
    this.ends,
    this.gaps,
    this.endsWithBreak,
  ) : startsWord = [for (final gap in gaps) gap.separates];

  /// [starts] ו-[ends] הם grapheme ב-[graphemes].
  factory AnchorLetters.ofGraphemes(Iterable<String> graphemes) {
    final builder = _Builder();
    var i = 0;
    for (final grapheme in graphemes) {
      for (final rune in grapheme.runes) {
        builder.add(rune, i, i + 1);
      }
      i++;
    }
    return builder.build();
  }

  factory AnchorLetters.ofText(String text) =>
      AnchorLetters.ofGraphemes(text.characters);

  /// [starts] ו-[ends] הם UTF-16 ב-[html]; תגיות אינן טקסט, וישות היא תו אחד.
  /// [injected] false מדלג על הסמנים שהתצוגה מוסיפה לשורה.
  factory AnchorLetters.ofHtml(
    String html, {
    bool plainText = false,
    bool injected = true,
  }) {
    final builder = _Builder();
    _scanHtml(html, builder, plainText: plainText, injected: injected);
    return builder.build();
  }

  /// [joined] של [html], בלי לשמור מקומות: לסינון של ספר שלם.
  static String joinedOfHtml(String html) {
    final sink = _JoinedSink();
    _scanHtml(html, sink);
    return sink.text.toString();
  }

  /// האותיות כקודי Unicode.
  final List<int> keys;
  final List<int> starts;

  /// אחרי הסימנים שעל האות.
  final List<int> ends;

  /// מה שבין האות לאות שלפניה.
  final List<LetterGap> gaps;

  /// האות פותחת מילה: לפניה רווח, מקף או פיסוק שמפריד, או תחילת הטקסט.
  final List<bool> startsWord;

  /// אחרי האות האחרונה יש מפריד.
  final bool endsWithBreak;

  int get length => keys.length;

  late final String joined = String.fromCharCodes(keys);

  /// המילים, כרצפי אותיות.
  List<String> words() {
    final result = <String>[];
    var start = 0;
    for (var i = 1; i <= length; i++) {
      if (i < length && !startsWord[i]) continue;
      result.add(String.fromCharCodes(keys, start, i));
      start = i;
    }
    return result;
  }

  /// האות הראשונה שמתחילה ב-[offset] או אחריו.
  int indexAt(int offset) {
    var low = 0;
    var high = starts.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (starts[mid] < offset) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  /// האותיות מ-[from] עד [to] הן מילים שלמות: אין אות צמודה מחוץ לטווח.
  bool wholeWords(int from, int to) =>
      startsWord[from] && (to == length || startsWord[to]);

  /// האותיות [first] עד [last] (לא כולל) של [source] כפי שהן כאן, כשזה אותו
  /// טקסט עם תוספות תצוגה. null כשאחד הקצוות אינו כאן.
  ({int first, int last})? locateFrom(
    AnchorLetters source,
    int first,
    int last,
  ) {
    final wanted = source.keys, shown = keys;
    if (listEquals(wanted, shown)) return (first: first, last: last);
    // לכל אות של המקור, מקומה בתצוגה.
    final at = List<int>.filled(source.length, -1);
    var i = 0, j = 0;
    while (i < wanted.length && j < shown.length) {
      if (wanted[i] == shown[j]) {
        at[i++] = j++;
        continue;
      }
      final skip = _resync(wanted, i, shown, j);
      if (skip == null) break;
      // אות שזהה במקרה לתחילת התוספת שייכת לטקסט שאחריה.
      if (skip.source == 0) {
        for (
          var back = 1;
          back <= i &&
              at[i - back] >= 0 &&
              wanted[i - back] == shown[j + skip.shown - back] &&
              source.startsWord[i - back] == startsWord[j + skip.shown - back];
          back++
        ) {
          at[i - back] = j + skip.shown - back;
        }
      }
      i += skip.source;
      j += skip.shown;
    }
    final from = at[first], to = at[last - 1];
    return from < 0 || to < from ? null : (first: from, last: to + 1);
  }

  /// הדילוג הקצר ביותר שאחריו שני הטקסטים שוב זהים.
  static ({int source, int shown})? _resync(
    List<int> source,
    int i,
    List<int> shown,
    int j,
  ) {
    const probe = 6, window = 400;
    bool same(int a, int b) {
      final n = min(probe, min(source.length - a, shown.length - b));
      if (n <= 0) return false;
      for (var k = 0; k < n; k++) {
        if (source[a + k] != shown[b + k]) return false;
      }
      return true;
    }

    for (var d = 1; d <= window; d++) {
      if (same(i, j + d)) return (source: 0, shown: d);
      if (same(i + d, j)) return (source: d, shown: 0);
    }
    return null;
  }

  /// בלי גופי ההערות המוטמעות שב-[html], שאינם מוצגים בשורה.
  AnchorLetters withoutInlineNotes(String html) {
    final notes = inlineNoteBodyRanges(html);
    if (notes.isEmpty) return this;
    final shown = [
      for (var i = 0; i < length; i++)
        if (!notes.any((n) => starts[i] >= n.start && starts[i] < n.end)) i,
    ];
    return AnchorLetters._(
      [for (final i in shown) keys[i]],
      [for (final i in shown) starts[i]],
      [for (final i in shown) ends[i]],
      [
        for (final (at, i) in shown.indexed)
          at > 0 && !startsWord[i] ? gaps[shown[at - 1] + 1] : gaps[i],
      ],
      endsWithBreak,
    );
  }
}

final RegExp _injectedMarker = RegExp(
  r'<(a|span|b) class="(?:link-anchor |section-marker")[^>]*>.*?</\1>',
  dotAll: true,
);
final RegExp _breakTag = RegExp(
  r'</?(?:br|p|div|h[1-6]|li|ul|ol|tr|td|table|blockquote|hr)\b',
  caseSensitive: false,
);
final RegExp _entity = RegExp(
  r'&(?:#[0-9]+|#x[0-9a-f]+|[a-z]+);',
  caseSensitive: false,
);

void _scanHtml(
  String html,
  _Sink sink, {
  bool plainText = false,
  bool injected = true,
}) {
  var i = 0;
  while (i < html.length) {
    final code = html.codeUnitAt(i);
    if (code == 0x3C && !plainText) {
      if (!injected) {
        final marker = _injectedMarker.matchAsPrefix(html, i);
        if (marker != null) {
          i = marker.end;
          continue;
        }
      }
      final close = html.indexOf('>', i);
      if (close < 0) break;
      if (_breakTag.matchAsPrefix(html, i) != null) sink.wordBreak();
      i = close + 1;
      continue;
    }
    if (code == 0x26 && !plainText) {
      final entity = _entity.matchAsPrefix(html, i);
      if (entity != null) {
        for (final rune in text_utils.decodeHtmlEntities(entity[0]!).runes) {
          sink.add(rune, i, entity.end);
        }
        i = entity.end;
        continue;
      }
    }
    var end = i + 1;
    var rune = code;
    if ((code & 0xFC00) == 0xD800 && end < html.length) {
      final low = html.codeUnitAt(end);
      if ((low & 0xFC00) == 0xDC00) {
        rune = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
        end++;
      }
    }
    sink.add(rune, i, end);
    i = end;
  }
}

abstract class _Sink {
  LetterGap _gap = LetterGap.space;

  bool get _break => _gap.separates;

  void wordBreak() => _gap = LetterGap.space;

  void _widen(LetterGap gap) {
    if (gap.index > _gap.index) _gap = gap;
  }

  /// תו שתופס את המקום מ-[start] עד [end] בטקסט.
  void add(int rune, int start, int end) {
    if (_isAttachedMark(rune)) {
      if (!_break) extend(start, end);
      return;
    }
    if (_isInvisible(rune)) return;
    if (rune >= 0xFB1D && rune <= 0xFB4F) {
      if (rune == 0xFB4F) {
        letter(0x05D0, start, end, _gap);
        letter(0x05DC, start, end, LetterGap.none);
        _gap = LetterGap.none;
        return;
      }
      final folded = _presentationLetters.codeUnitAt(rune - 0xFB1D);
      if (folded != 0x20) rune = folded;
    }
    if (!_isLetter(rune)) {
      _widen(
        _joinsWord(rune)
            ? LetterGap.joined
            : _isSpace(rune)
            ? LetterGap.space
            : LetterGap.mark,
      );
      return;
    }
    letter(rune, start, end, _gap);
    _gap = LetterGap.none;
  }

  void letter(int key, int start, int end, LetterGap gap);

  /// סימן שצמוד לאות האחרונה.
  void extend(int start, int end) {}
}

class _JoinedSink extends _Sink {
  final text = StringBuffer();

  @override
  void letter(int key, int start, int end, LetterGap gap) =>
      text.writeCharCode(key);
}

class _Builder extends _Sink {
  final _keys = <int>[];
  final _starts = <int>[];
  final _ends = <int>[];
  final _gaps = <LetterGap>[];

  @override
  void letter(int key, int start, int end, LetterGap gap) {
    _keys.add(key);
    _starts.add(start);
    _ends.add(end);
    _gaps.add(gap);
  }

  @override
  void extend(int start, int end) {
    if (_ends.isNotEmpty && _ends.last == start) _ends.last = end;
  }

  AnchorLetters build() =>
      AnchorLetters._(_keys, _starts, _ends, _gaps, _break);
}

bool _isAttachedMark(int c) =>
    c >= 0x0591 &&
    c <= 0x05C7 &&
    c != 0x05BE &&
    c != 0x05C0 &&
    c != 0x05C3 &&
    c != 0x05C6;

bool _isInvisible(int c) => c == 0xAD || text_utils.isSearchInvisibleUnit(c);

bool _isSpace(int c) => c == 0xA0 || String.fromCharCode(c).trim().isEmpty;

/// גרש וגרשיים הם חלק מהמילה (רש"י, ד').
bool _joinsWord(int c) => switch (c) {
  0x22 || 0x27 || 0x05F3 || 0x05F4 => true,
  0x2018 || 0x2019 || 0x201C || 0x201D => true,
  _ => false,
};

final RegExp _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

bool _isLetter(int c) =>
    (c >= 0x05D0 && c <= 0x05F2) ||
    (c >= 0x30 && c <= 0x39) ||
    (c > 0x7F || (c >= 0x41 && c <= 0x7A)) &&
        c != 0xA0 &&
        c != 0x05BE &&
        _letter.hasMatch(String.fromCharCode(c));

/// האותיות של צורות התצוגה העבריות, מ-U+FB1D; רווח — אין אות כזו.
const String _presentationLetters =
    // FB1D..FB29
    'י  עאדהכלםרת '
    // FB2A..FB36
    'ששששאאאבגדהוז'
    // FB37..FB4E
    ' טיךכל מ נס ףפ צקרשתובכפ';

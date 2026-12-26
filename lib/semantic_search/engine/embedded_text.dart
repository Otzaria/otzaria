/// הטקסט המדויק שממנו חושב כל וקטור בסט, והמפתח שלו.
///
/// חייב להישאר זהה תו בתו ל-crate `seforim-text` של המנוע (`normalize.rs`,
/// `chunker.rs`, `daas_clean.rs`, `source.rs`): שינוי כאן מאבד תוצאות נכונות.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;
import 'package:otzaria/semantic_search/engine/nfkc_subset.dart';

/// המתכון שהקובץ מממש: `chunking_identity` של הסט.
const int kEmbeddedTextRecipe = 5649720201833056504;

const _minEmbeddable = 5;
const _minMeaningful = 20;

/// כמה שורות מכל צד משלימות שורה קצרה.
const int kContextLines = 2;
const _cap = 512;
const _window = 512;
const _overlap = 128;
const _maxWindows = 255;

/// שורת ספר כפי שהמתכון רואה אותה.
class EmbeddedLine {
  const EmbeddedLine(this.text, {required this.heading});

  /// [stored] — השורה מהמסד, אחרי שהערות השוליים הוחזרו למקומן.
  factory EmbeddedLine.of(String stored) {
    final line = _stripDataUris(stored);
    return EmbeddedLine(
      normalizeEmbeddedLine(line),
      heading: line.startsWith('<h'),
    );
  }

  final String text;

  /// פותחת מקטע: שורה קצרה אינה שואלת הקשר מעבר לה.
  final bool heading;
}

/// 8 הבתים הראשונים של ה-SHA-256, כמספר big-endian: המזהה של וקטור בסט.
int embeddedTextKey(String text) {
  final digest = sha256.convert(utf8.encode(text)).bytes;
  var key = 0;
  for (var i = 0; i < 8; i++) {
    key = key << 8 | digest[i];
  }
  return key;
}

/// השורה תלויה בשכנותיה, ולכן צריך לקרוא גם אותן כדי לחשב את המפתח שלה.
bool borrowsContext(String text) {
  final n = _runes(text).length;
  return n >= _minEmbeddable && n < _minMeaningful;
}

/// החלונות של `lines[index]`: מספר החלון והטקסט שהמודל קיבל. חלון שהתרוקן או
/// חזר על קודמו חסר, ומספרו אינו בשימוש.
List<(int, String)> embeddedWindows(List<EmbeddedLine> lines, int index) {
  final chars = _runes(lines[index].text);
  if (chars.length < _minEmbeddable) return const [];
  final whole = chars.length < _minMeaningful
      ? _runes(_context(lines, index))
      : chars;
  final first = _clean(_string(whole, 0, _wordPrefixEnd(whole, 0, _cap)));
  if (first.isEmpty) return const [];
  final out = [(0, first)];
  if (chars.length <= _cap) return out;
  final spans = _windowSpans(chars);
  for (var i = 1; i < spans.length; i++) {
    final text = _clean(_string(chars, spans[i].$1, spans[i].$2));
    if (text.isEmpty || out.any((w) => w.$2 == text)) continue;
    out.add((i, text));
  }
  return out;
}

/// מה להציג לתוצאה שנמצאה בחלון [window] של `lines[index]`: החלון עצמו בשורה
/// ארוכה, והשורה עם שכנותיה בשורה קצרה. `null` — השורה כולה.
String? embeddedPassage(List<EmbeddedLine> lines, int index, int window) {
  final chars = _runes(lines[index].text);
  if (window == 0) {
    return borrowsContext(lines[index].text) ? _context(lines, index) : null;
  }
  if (chars.length <= _cap) return null;
  final spans = _windowSpans(chars);
  if (window >= spans.length) return null;
  final (start, end) = spans[window];
  final text = String.fromCharCodes(_runes(_string(chars, start, end)));
  return end < chars.length ? '…$text…' : '…$text';
}

// ── חלונות (chunker.rs) ──

/// התווים בלי רווחים בקצוות. `String.trim` של Dart מסיר גם U+FEFF.
List<int> _runes(String text) {
  final runes = text.runes.toList(growable: false);
  var start = 0, end = runes.length;
  while (start < end && _isSpace(runes[start])) {
    start++;
  }
  while (end > start && _isSpace(runes[end - 1])) {
    end--;
  }
  return start == 0 && end == runes.length ? runes : runes.sublist(start, end);
}

String _string(List<int> chars, int start, int end) =>
    String.fromCharCodes(chars, start, end);

bool _isSpace(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0x85 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000;

/// סוף הקידומת של `chars[from..]` באורך [cap] לכל היותר, בגבול מילה כשאפשר.
int _wordPrefixEnd(List<int> chars, int from, int cap) {
  final length = chars.length - from;
  if (length <= cap) return length;
  if (cap == 0) return 0;
  if (_isSpace(chars[from + cap]) || _isSpace(chars[from + cap - 1])) {
    return cap;
  }
  for (var at = cap - 1; at >= 1; at--) {
    if (_isSpace(chars[from + at])) return at;
  }
  return cap;
}

List<(int, int)> _windowSpans(List<int> chars) {
  final initial = _spansWithOverlap(chars, _overlap);
  if (initial.last.$2 >= chars.length) return initial;
  final firstEnd = _wordPrefixEnd(chars, 0, _cap);
  final capacity = firstEnd + _window * (_maxWindows - 1);
  if (chars.length > capacity) return initial;
  final reduced = math.min(
    _overlap,
    (capacity - chars.length) ~/ (_maxWindows - 1),
  );
  final adapted = _spansWithOverlap(chars, reduced);
  if (adapted.last.$2 >= chars.length) return adapted;
  final out = [(0, firstEnd)];
  while (out.last.$2 < chars.length && out.length < _maxWindows) {
    final start = out.last.$2;
    final remaining = _maxWindows - out.length;
    final minimumEnd = math.max(0, chars.length - _window * (remaining - 1));
    final naturalEnd = start + _wordPrefixEnd(chars, start, _window);
    out.add((
      start,
      naturalEnd >= minimumEnd && naturalEnd > start
          ? naturalEnd
          : math.min(start + _window, chars.length),
    ));
  }
  return out;
}

List<(int, int)> _spansWithOverlap(List<int> chars, int overlap) {
  final out = [(0, _wordPrefixEnd(chars, 0, _cap))];
  while (true) {
    final (previousStart, previousEnd) = out.last;
    if (previousEnd >= chars.length || out.length >= _maxWindows) break;
    var start = math.max(
      math.max(0, previousEnd - overlap),
      previousStart + 1,
    );
    if (!_isSpace(chars[start - 1])) {
      for (var at = start; at < previousEnd; at++) {
        if (_isSpace(chars[at])) {
          start = at + 1;
          break;
        }
      }
    }
    var end = start + _wordPrefixEnd(chars, start, _window);
    if (end <= previousEnd) {
      start = previousEnd;
      end = start + _wordPrefixEnd(chars, start, _window);
    }
    if (end <= previousEnd) break;
    out.add((start, end));
  }
  return out;
}

/// שורה קצרה יחד עם שכנותיה מאותו מקטע, עד [_cap] תווים.
String _context(List<EmbeddedLine> lines, int index) {
  var start = index;
  while (index - start < kContextLines && start > 0 && !lines[start].heading) {
    start--;
  }
  var end = index;
  while (end - index < kContextLines &&
      end + 1 < lines.length &&
      !lines[end + 1].heading) {
    end++;
  }
  final center = _runes(lines[index].text);
  final before = _runes(
    [for (var i = start; i < index; i++) lines[i].text].join(' '),
  );
  final after = _runes(
    [for (var i = index + 1; i <= end; i++) lines[i].text].join(' '),
  );
  final remaining = _cap - center.length;
  List<int> trimmed(List<int> chars, int from, int to) =>
      _runes(_string(chars, from, to));
  List<int> preceding(int budget) {
    if (budget <= 1 || before.isEmpty) return const [];
    var from = math.max(0, before.length - (budget - 1));
    if (from > 0 && !_isSpace(before[from - 1])) {
      for (var i = from; i < before.length; i++) {
        if (_isSpace(before[i])) {
          from = i + 1;
          break;
        }
      }
    }
    return trimmed(before, from, before.length);
  }

  List<int> following(int budget) => budget <= 1 || after.isEmpty
      ? const []
      : trimmed(after, 0, _wordPrefixEnd(after, 0, budget - 1));
  int cost(List<int> chars) => chars.isEmpty ? 0 : chars.length + 1;
  var left = preceding(remaining ~/ 2);
  var right = following(remaining - cost(left));
  left = preceding(remaining - cost(right));
  right = following(remaining - cost(left));
  return [
    for (final part in [left, center, right])
      if (part.isNotEmpty) String.fromCharCodes(part),
  ].join(' ');
}

// ── ניקוי הטקסט למודל (daas_clean.rs) ──

String _clean(String text) {
  final normalized = nfkcSubset(_dropTags(text));
  final out = StringBuffer();
  var space = false;
  for (final c in normalized.runes) {
    if (c >= 0x0591 && c <= 0x05C7) continue;
    if (_isSpace(c) || (c >= 0x1C && c <= 0x1F)) {
      space = out.isNotEmpty;
      continue;
    }
    if (space) {
      out.write(' ');
      space = false;
    }
    out.writeCharCode(switch (c) {
      0x05F4 => 0x22,
      0x05F3 => 0x27,
      _ => c,
    });
  }
  return out.toString();
}

String _dropTags(String text) {
  if (!text.contains('<')) return text;
  final out = StringBuffer();
  var at = 0;
  while (true) {
    final open = text.indexOf('<', at);
    if (open < 0) break;
    out.write(text.substring(at, open));
    final close = text.indexOf('>', open + 1);
    if (close < 0) {
      out.write(text.substring(open));
      return out.toString();
    }
    if (close == open + 1) {
      out.write('<');
      at = open + 1;
    } else {
      out.write(' ');
      at = close + 1;
    }
  }
  out.write(text.substring(at));
  return out.toString();
}

// ── נרמול השורה (normalize.rs) ──

const _breakingTags = {
  'address', 'article', 'aside', 'blockquote', 'br', 'caption', 'center', //
  'dd', 'div', 'dl', 'dt', 'figcaption', 'figure', 'footer', 'h1', 'h2',
  'h3', 'h4', 'h5', 'h6', 'header', 'hr', 'li', 'main', 'nav', 'ol', 'p',
  'pre', 'section', 'table', 'tbody', 'td', 'tfoot', 'th', 'thead', 'tr',
  'ul',
};
const _scriptTags = {'sub', 'sup'};
const _spaceEntities = ['&nbsp;', '&thinsp;', '&ensp;', '&emsp;'];

/// השורה בלי תגיות, ניקוד וטעמים, וברווחים בודדים.
String normalizeEmbeddedLine(String line) {
  final out = StringBuffer();
  var space = false;
  void push(int c) {
    if (_isSpace(c)) {
      space = out.isNotEmpty;
      return;
    }
    if (space) {
      out.writeCharCode(0x20);
      space = false;
    }
    out.writeCharCode(c);
  }

  void piece(int from, int to) {
    for (var i = from; i < to; i++) {
      final c = line.codeUnitAt(i);
      if (c >= 0xFB1D && c <= 0xFB4F) {
        for (final folded
            in (_foldForm(c) ?? String.fromCharCode(c)).codeUnits) {
          if (!_isAttachedMark(folded)) push(folded);
        }
      } else if (!_isAttachedMark(c)) {
        push(c);
      }
    }
  }

  var copied = 0, i = 0;
  var tagEnds = true, entityEnds = true;
  while (i < line.length) {
    final c = line.codeUnitAt(i);
    var replacement = '';
    int next;
    if (c == 0x3C /* < */ ) {
      final close = tagEnds ? line.indexOf('>', i + 1) : -1;
      if (close < 0) {
        tagEnds = false;
        i++;
        continue;
      }
      if (_tagBreaksWord(line, i, close)) replacement = ' ';
      next = close + 1;
    } else if (c == 0x26 /* & */ ) {
      final width = _spaceEntityAt(line, i);
      if (width > 0) {
        replacement = ' ';
        next = i + width;
      } else {
        final semi = entityEnds ? _entityEnd(line, i) : -1;
        if (semi < 0) entityEnds = false;
        if (semi <= i + 1) {
          i++;
          continue;
        }
        next = semi + 1;
      }
    } else {
      i++;
      continue;
    }
    piece(copied, i);
    if (replacement.isNotEmpty) push(0x20);
    copied = i = next;
  }
  piece(copied, line.length);
  return out.toString();
}

int _spaceEntityAt(String s, int at) {
  for (final entity in _spaceEntities) {
    if (s.startsWith(entity, at)) return entity.length;
  }
  return 0;
}

/// ה-`;` שסוגר את הישות שב-[at]; ישות רווח שבתוכה היא תו אחד.
int _entityEnd(String s, int at) {
  var i = at + 1;
  while (i < s.length) {
    final c = s.codeUnitAt(i);
    if (c == 0x3B) return i;
    final width = c == 0x26 ? _spaceEntityAt(s, i) : 0;
    i += width == 0 ? 1 : width;
  }
  return -1;
}

bool _isAttachedMark(int c) =>
    c >= 0x0591 &&
    c <= 0x05C7 &&
    c != 0x05BE &&
    c != 0x05C0 &&
    c != 0x05C3 &&
    c != 0x05C6;

bool _isWordMark(int c) =>
    _isAttachedMark(c) || (c >= 0x0300 && c <= 0x036F) || c == 0xFB1E;

bool _isInvisible(int c) =>
    (c >= 0x200B && c <= 0x200F) ||
    (c >= 0x202A && c <= 0x202E) ||
    (c >= 0x2066 && c <= 0x2069) ||
    c == 0xFEFF ||
    c == 0x034F ||
    c == 0xFB1E;

const _forms = <int, String>{
  0xFB1D: '\u05D9\u05B4', 0xFB1E: '', 0xFB1F: '\u05F2\u05B7', //
  0xFB20: '\u05E2', 0xFB21: '\u05D0', 0xFB22: '\u05D3', 0xFB23: '\u05D4',
  0xFB24: '\u05DB', 0xFB25: '\u05DC', 0xFB26: '\u05DD', 0xFB27: '\u05E8',
  0xFB28: '\u05EA', 0xFB2A: '\u05E9\u05C1', 0xFB2B: '\u05E9\u05C2',
  0xFB2C: '\u05E9\u05BC\u05C1', 0xFB2D: '\u05E9\u05BC\u05C2',
  0xFB2E: '\u05D0\u05B7', 0xFB2F: '\u05D0\u05B8', 0xFB30: '\u05D0\u05BC',
  0xFB31: '\u05D1\u05BC', 0xFB32: '\u05D2\u05BC', 0xFB33: '\u05D3\u05BC',
  0xFB34: '\u05D4\u05BC', 0xFB35: '\u05D5\u05BC', 0xFB36: '\u05D6\u05BC',
  0xFB38: '\u05D8\u05BC', 0xFB39: '\u05D9\u05BC', 0xFB3A: '\u05DA\u05BC',
  0xFB3B: '\u05DB\u05BC', 0xFB3C: '\u05DC\u05BC', 0xFB3E: '\u05DE\u05BC',
  0xFB40: '\u05E0\u05BC', 0xFB41: '\u05E1\u05BC', 0xFB43: '\u05E3\u05BC',
  0xFB44: '\u05E4\u05BC', 0xFB46: '\u05E6\u05BC', 0xFB47: '\u05E7\u05BC',
  0xFB48: '\u05E8\u05BC', 0xFB49: '\u05E9\u05BC', 0xFB4A: '\u05EA\u05BC',
  0xFB4B: '\u05D5\u05B9', 0xFB4C: '\u05D1\u05BF', 0xFB4D: '\u05DB\u05BF',
  0xFB4E: '\u05E4\u05BF', 0xFB4F: '\u05D0\u05DC',
};

String? _foldForm(int c) => _forms[c];

bool _isScriptLetter(int c) {
  bool letter(int c) => c >= 0x05D0 && c <= 0x05EA;
  final folded = _foldForm(c);
  if (folded == null) return letter(c);
  final units = folded.codeUnits;
  return units.isNotEmpty &&
      letter(units.first) &&
      units.skip(1).every(_isAttachedMark);
}

/// שם התגית שגופה `s[from..to]` והאם היא סוגרת; `null` כשאין שם תקין.
({bool closing, String name})? _tagName(String s, int from, int to) {
  final closing = from < to && s.codeUnitAt(from) == 0x2F;
  final start = closing ? from + 1 : from;
  var end = start;
  while (end < to && _isAsciiWord(s.codeUnitAt(end))) {
    end++;
  }
  if (end == start || end - start > 10) return null;
  return (closing: closing, name: s.substring(start, end).toLowerCase());
}

bool _isAsciiWord(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A);

/// תגית בלוק מפרידה מילים, וכך גם sup/sub, חוץ מאות תלויה בתוך מילה.
bool _tagBreaksWord(String s, int lt, int gt) {
  final tag = _tagName(s, lt + 1, gt);
  if (tag == null) return false;
  if (_breakingTags.contains(tag.name)) return true;
  if (!_scriptTags.contains(tag.name)) return false;
  final open = tag.closing ? _scriptOpenBefore(s, lt) : (lt, gt);
  return open == null || !_isWordInternalScript(s, open.$1, open.$2);
}

(int, int)? _scriptOpenBefore(String s, int lt) {
  final end = _contextEnd(s, lt);
  if (end == 0 || !_isScriptLetter(s.codeUnitAt(end - 1))) return null;
  final gt = _formattingEnd(s, end - 1) - 1;
  if (gt < 0 || s.codeUnitAt(gt) != 0x3E) return null;
  final open = gt == 0 ? -1 : s.lastIndexOf('<', gt - 1);
  if (open < 0 || s.substring(open + 1, gt).contains('>')) return null;
  return (open, gt);
}

bool _isInlineTag(String s, int from, int to) {
  final tag = _tagName(s, from, to);
  return tag == null ||
      !(_breakingTags.contains(tag.name) || _scriptTags.contains(tag.name));
}

/// מדלג קדימה על תגיות עיצוב ותווים בלתי נראים.
int _formattingStart(String s, int at) {
  while (true) {
    while (at < s.length && _isInvisible(s.codeUnitAt(at))) {
      at++;
    }
    if (at >= s.length || s.codeUnitAt(at) != 0x3C) return at;
    final gt = s.indexOf('>', at + 1);
    if (gt < 0 || !_isInlineTag(s, at + 1, gt)) return at;
    at = gt + 1;
  }
}

/// כמו [_formattingStart], אחורה מ-[end].
int _formattingEnd(String s, int end) {
  while (true) {
    while (end > 0 && _isInvisible(s.codeUnitAt(end - 1))) {
      end--;
    }
    if (end < 2 || s.codeUnitAt(end - 1) != 0x3E) return end;
    final lt = s.lastIndexOf('<', end - 2);
    if (lt < 0 ||
        s.substring(lt + 1, end - 1).contains('>') ||
        !_isInlineTag(s, lt + 1, end - 1)) {
      return end;
    }
    end = lt;
  }
}

int _contextEnd(String s, int end) {
  while (true) {
    var trimmed = _formattingEnd(s, end);
    while (trimmed > 0 && _isWordMark(s.codeUnitAt(trimmed - 1))) {
      trimmed--;
    }
    if (trimmed == end) return end;
    end = trimmed;
  }
}

int _contextStart(String s, int at) {
  while (true) {
    var trimmed = _formattingStart(s, at);
    while (trimmed < s.length && _isWordMark(s.codeUnitAt(trimmed))) {
      trimmed++;
    }
    if (trimmed == at) return at;
    at = trimmed;
  }
}

final _footnoteMarker = RegExp(
  '(?<![a-z0-9_])footnote-marker(?![a-z0-9_])',
  caseSensitive: false,
);

/// התגית הפותחת `s[lt..gt]` עוטפת אות אחת בין אותיות.
bool _isWordInternalScript(String s, int lt, int gt) {
  final tag = _tagName(s, lt + 1, gt);
  if (tag == null || tag.closing) return false;
  if (_footnoteMarker.hasMatch(s.substring(lt + 1, gt))) return false;
  final before = _contextEnd(s, lt);
  if (before == 0 || !_isScriptLetter(s.codeUnitAt(before - 1))) return false;
  final content = _formattingStart(s, gt + 1);
  if (content >= s.length || !_isScriptLetter(s.codeUnitAt(content))) {
    return false;
  }
  final close = _contextStart(s, content + 1);
  if (close >= s.length || s.codeUnitAt(close) != 0x3C) return false;
  final closeEnd = s.indexOf('>', close + 1);
  if (closeEnd < 0) return false;
  final closing = _tagName(s, close + 1, closeEnd);
  if (closing == null || !closing.closing || closing.name != tag.name) {
    return false;
  }
  final after = _contextStart(s, closeEnd + 1);
  return after < s.length && _isScriptLetter(s.codeUnitAt(after));
}

final _dataUri = RegExp(r'data:[A-Za-z0-9+/;,=.\-]{64,}');

String _stripDataUris(String line) =>
    line.contains('data:') ? line.replaceAll(_dataUri, '') : line;

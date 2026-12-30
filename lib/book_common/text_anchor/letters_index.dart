import 'dart:typed_data';

/// אינדקס של כל רצפי [run] אותיות בטקסט: חיפוש של עוגן אחרי עדכון ספר היה
/// סורק את כל הספר לכל הערה.
class LettersIndex {
  LettersIndex(this.text)
    : _next = Int32List(text.length),
      _first = Int32List(1 << _bitsFor(text.length)) {
    // מהסוף להתחלה: כל שרשרת יוצאת בסדר עולה. 0 — אין המשך.
    var packed = 0;
    for (var i = text.length - 1; i >= 0; i--) {
      packed = packed >> _letterBits | _code(i) << _letterBits * (run - 1);
      if (i > text.length - run) continue;
      final slot = _slot(packed);
      _next[i] = _first[slot];
      _first[slot] = i + 1;
    }
  }

  static const int run = 6;
  static const int _letterBits = 5;

  final String text;
  final Int32List _first;
  final Int32List _next;

  static int _bitsFor(int length) => (length ~/ 2).bitLength.clamp(8, 22);

  int _code(int at) => text.codeUnitAt(at) & 31;

  int _slot(int packed) =>
      (packed * 0x9E3779B1 & 0xFFFFFFFF) >> 33 - _first.length.bitLength;

  /// המקומות של [part], באורך [run] לפחות, בסדר עולה.
  Iterable<int> offsetsOf(String part) sync* {
    var packed = 0;
    for (var i = 0; i < run; i++) {
      packed = packed << _letterBits | part.codeUnitAt(i) & 31;
    }
    for (var at = _first[_slot(packed)]; at > 0; at = _next[at - 1]) {
      if (text.startsWith(part, at - 1)) yield at - 1;
    }
  }
}

// ===========================================================================
// סיווג תווים
// ===========================================================================

enum RuneClass {
  /// עברית, ניקוד, ASCII, רווחים ופיסוק תקין.
  hebrewOrAscii,

  /// תווי כיווניות ורווחים דקים — סבירים, אך אינם עדות לטקסט.
  formatMark,

  /// תו מוקצה שאינו עברית/ASCII: לטינית מוטעמת, יוונית, CJK, מסגרות DOS.
  /// סביר בטקסט, אך אינו עדות שזה הקידוד הנכון — ולכן משקל חלקי.
  otherAssigned,

  control,

  replacement,

  /// surrogate בודד, noncharacter, שימוש פרטי, מעל `U+10FFFF`.
  invalidScalar,
}

RuneClass classifyRune(int rune) {
  if (rune == 0x09 || rune == 0x0A || rune == 0x0D) {
    return RuneClass.hebrewOrAscii;
  }
  if (rune < 0x20 || rune == 0x7F) return RuneClass.control;
  if (rune <= 0x7E) return RuneClass.hebrewOrAscii;
  if (rune <= 0x9F) return RuneClass.control;
  if (rune == 0x00A0 || rune == 0x00AD) return RuneClass.formatMark;
  if (rune <= 0x00FF) return RuneClass.otherAssigned;
  if (rune >= 0x0591 && rune <= 0x05F4) return RuneClass.hebrewOrAscii;
  if (rune >= 0x0590 && rune <= 0x05FF) return RuneClass.otherAssigned;
  if (rune >= 0x200B && rune <= 0x200F) return RuneClass.formatMark;
  if (rune >= 0x2010 && rune <= 0x2027) return RuneClass.hebrewOrAscii;
  if (rune >= 0x202A && rune <= 0x202E) return RuneClass.formatMark;
  if (rune == 0x20AA) return RuneClass.hebrewOrAscii;
  if (rune >= 0xD800 && rune <= 0xDFFF) return RuneClass.invalidScalar;
  if (rune >= 0xE000 && rune <= 0xF8FF) return RuneClass.invalidScalar;
  if (rune >= 0xFDD0 && rune <= 0xFDEF) return RuneClass.invalidScalar;
  if (rune == 0xFEFF) return RuneClass.formatMark;
  if (rune == 0xFFFD) return RuneClass.replacement;
  if (rune == 0xFFFE || rune == 0xFFFF) return RuneClass.invalidScalar;
  if (rune > 0x10FFFF) return RuneClass.invalidScalar;
  return RuneClass.otherAssigned;
}

/// אוסף סבירות טקסט. שני מדדים: `score` — עד כמה זה טקסט של ספר עברי,
/// `plausibility` — עד כמה אלה בכלל תווי טקסט חוקיים.
class TextPlausibility {
  double _weight = 0;
  int _total = 0;
  int _control = 0;
  int _replacement = 0;
  int _invalid = 0;

  void addRune(int rune) => addRunes(rune, 1);

  void addRunes(int rune, int count) {
    final runeClass = classifyRune(rune);
    _total += count;
    _weight +=
        count *
        switch (runeClass) {
          RuneClass.hebrewOrAscii => 1.0,
          RuneClass.formatMark => 0.6,
          RuneClass.otherAssigned => 0.5,
          _ => 0.0,
        };
    switch (runeClass) {
      case RuneClass.control:
        _control += count;
      case RuneClass.replacement:
        _replacement += count;
      case RuneClass.invalidScalar:
        _invalid += count;
      default:
        break;
    }
  }

  double get score => _total == 0
      ? 0
      : (_weight / _total -
                3.0 * (_control + _invalid) / _total -
                4.0 * _replacement / _total)
            .clamp(0.0, 1.0);

  double get plausibility =>
      _total == 0 ? 0 : (_total - _control - _replacement - _invalid) / _total;
}

import 'dart:typed_data';

import 'package:otzaria/utils/file/text_plausibility.dart';

/// מספר נקודות הקוד שסבירות הטקסט של UTF-8 נמדדת עליהן. נמדד בנקודות קוד
/// ולא בבתים, כדי ששני מסלולי ה-UTF-8 (אימות בלבד ופענוח מלא) יחזירו ניקוד
/// זהה בדיוק.
const int utf8ProbeRunes = 8192;

// ===========================================================================
// אימות UTF-8
// ===========================================================================

class Utf8Scan {
  const Utf8Scan({
    required this.valid,
    required this.truncatedTail,
    required this.validPrefixLength,
    required this.score,
    required this.nulRatio,
  });

  final bool valid;

  /// הכשל היחיד הוא רצף רב-בתי שנקטע בסוף הקובץ.
  final bool truncatedTail;

  final int validPrefixLength;

  /// 0..1 — סבירות הטקסט של החלק שנקרא.
  final double score;

  final double nulRatio;
}

/// אימות UTF-8 קפדני בלי הקצאת מחרוזת, זהה בהחמרתו ל-`utf8.decode`.
///
/// דוחה רצפים מקוצרים-יתר (overlong), surrogates ונקודות קוד מעל `U+10FFFF`,
/// ובדרך אוסף את סבירות הטקסט ואת שיעור בתי-האפס.
Utf8Scan scanUtf8(Uint8List bytes, int start) {
  final length = bytes.length;
  final acc = TextPlausibility();
  var nuls = 0;
  var chars = 0;
  var i = start;

  while (i < length) {
    final lead = bytes[i];
    if (lead < 0x80) {
      if (chars < utf8ProbeRunes) {
        if (lead == 0) nuls++;
        acc.addRune(lead);
      }
      i++;
      chars++;
      continue;
    }

    final int need;
    int codePoint;
    if (lead >= 0xC2 && lead <= 0xDF) {
      need = 1;
      codePoint = lead & 0x1F;
    } else if (lead >= 0xE0 && lead <= 0xEF) {
      need = 2;
      codePoint = lead & 0x0F;
    } else if (lead >= 0xF0 && lead <= 0xF4) {
      need = 3;
      codePoint = lead & 0x07;
    } else {
      return _failedUtf8(i, acc, nuls, chars, truncated: false);
    }

    if (i + need >= length) {
      // "קטוע" רק אם הבתים שכן קיימים הם המשך תקין; אחרת זה רצף פגום, ואסור
      // לחתוך אותו כאילו נגמר הקובץ — כך נעלמו תווים תקינים שאחריו.
      for (var k = 1; i + k < length; k++) {
        if ((bytes[i + k] & 0xC0) != 0x80) {
          return _failedUtf8(i, acc, nuls, chars, truncated: false);
        }
      }
      return _failedUtf8(i, acc, nuls, chars, truncated: true);
    }
    for (var k = 1; k <= need; k++) {
      final continuation = bytes[i + k];
      if ((continuation & 0xC0) != 0x80) {
        return _failedUtf8(i, acc, nuls, chars, truncated: false);
      }
      codePoint = (codePoint << 6) | (continuation & 0x3F);
    }
    final overlongOrSurrogate =
        (need == 2 &&
            (codePoint < 0x800 ||
                (codePoint >= 0xD800 && codePoint <= 0xDFFF))) ||
        (need == 3 && (codePoint < 0x10000 || codePoint > 0x10FFFF));
    if (overlongOrSurrogate) {
      return _failedUtf8(i, acc, nuls, chars, truncated: false);
    }

    // `utf8.decode` מפשיט U+FEFF פותח, ולכן גם הניקוד כאן מדלג עליו — אחרת
    // שני מסלולי ה-UTF-8 היו מנקדים רצף תווים אחר על אותו קובץ.
    if (chars == 0 && codePoint == 0xFEFF) {
      i += need + 1;
      continue;
    }
    if (chars < utf8ProbeRunes) acc.addRune(codePoint);
    i += need + 1;
    chars++;
  }

  return Utf8Scan(
    valid: true,
    truncatedTail: false,
    validPrefixLength: length,
    score: acc.score,
    nulRatio: _probeNulRatio(nuls, chars),
  );
}

/// שיעור בתי-האפס בחלון הזיהוי בלבד — אותו חלון שבו נמדד גם הניקוד.
double _probeNulRatio(int nuls, int chars) {
  final probed = chars < utf8ProbeRunes ? chars : utf8ProbeRunes;
  return probed == 0 ? 0 : nuls / probed;
}

Utf8Scan _failedUtf8(
  int failureOffset,
  TextPlausibility acc,
  int nuls,
  int chars, {
  required bool truncated,
}) => Utf8Scan(
  valid: false,
  truncatedTail: truncated,
  validPrefixLength: failureOffset,
  score: acc.score,
  nulRatio: _probeNulRatio(nuls, chars),
);

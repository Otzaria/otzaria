/// ספרי המקרא שחלוקתם לשניים אינה מן המסורה — שמואל, מלכים, דברי הימים,
/// ועזרא ונחמיה (#2786, שלב 2): הקריאה ממשיכה ברצף מסוף החלק הראשון לתחילת
/// השני, ומתחילת השני לסוף הראשון. כל חלק נשאר ספר בפני עצמו במסד, ולכן
/// המפרשים, ההערות והסימניות אינם משתנים.
library;

import 'dart:math' as math;

/// החלק הראשון ← החלק השני.
const Map<String, String> kSplitBookNextPart = {
  'שמואל א': 'שמואל ב',
  'מלכים א': 'מלכים ב',
  'דברי הימים א': 'דברי הימים ב',
  'עזרא': 'נחמיה',
};

/// החלק שאחרי [title], או null.
String? splitBookNextPart(String title) => kSplitBookNextPart[title];

/// החלק שלפני [title], או null.
String? splitBookPreviousPart(String title) {
  for (final entry in kSplitBookNextPart.entries) {
    if (entry.value == title) return entry.key;
  }
  return null;
}

enum SplitBookStep { next, previous }

/// מזהה דחיפה מכוונת אל מעבר לקצה הספר: גלילה (גלגלת או גרירה) בכיוון הקצה
/// כשהרשימה כבר בו, שמצטברת עד [threshold] פיקסלים. גלילה לכיוון אחר, או
/// כשהרשימה אינה בקצה, מאפסת את הצבירה — כדי שגלילה מקרית לא תעביר ספר.
class SplitBookEdgeTracker {
  SplitBookEdgeTracker({this.threshold = 160});

  final double threshold;
  double _pushed = 0;

  /// [delta] חיובי — למטה (אל סוף הספר), שלילי — למעלה.
  SplitBookStep? push(
    double delta, {
    required bool atStart,
    required bool atEnd,
  }) {
    if (delta > 0 && atEnd) {
      _pushed = math.max(0, _pushed) + delta;
      if (_pushed >= threshold) {
        _pushed = 0;
        return SplitBookStep.next;
      }
    } else if (delta < 0 && atStart) {
      _pushed = math.min(0, _pushed) + delta;
      if (_pushed <= -threshold) {
        _pushed = 0;
        return SplitBookStep.previous;
      }
    } else {
      _pushed = 0;
    }
    return null;
  }

  void reset() => _pushed = 0;
}

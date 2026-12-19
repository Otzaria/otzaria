/// ספרי המקרא שחלוקתם לשניים אינה מן המסורה — שמואל, מלכים, דברי הימים,
/// ועזרא ונחמיה (#2786, שלב 2): בסוף החלק הראשון מוצג כפתור המעביר לתחילת
/// השני. כל חלק נשאר ספר בפני עצמו במסד, ולכן המפרשים, ההערות והסימניות
/// אינם משתנים.
library;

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
  for (final MapEntry(:key, :value) in kSplitBookNextPart.entries) {
    if (value == title) return key;
  }
  return null;
}

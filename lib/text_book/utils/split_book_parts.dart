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

/// מתאים את המפרשים הפעילים ב-[fromTitle] אל מפרשי [toTitle] ([available]):
/// "רש"י על שמואל א" ← "רש"י על שמואל ב". מפרש שאינו קשור לספר מסוים (כגון
/// "הערות") נשאר כשהוא זמין גם בחלק הבא. מפרש שאין לו בן-משפחה יחיד בחלק
/// הבא — חסר או עמום — נשמט, ואינו נשאר משויך לחלק הקודם.
List<String> splitBookCommentatorsFor({
  required List<String> active,
  required String fromTitle,
  required String toTitle,
  required List<String> available,
}) {
  final sourceSuffix = _commentedPartSuffix(fromTitle);
  final targetSuffix = _commentedPartSuffix(toTitle);
  final result = <String>[];
  for (final commentator in active) {
    final String? match;
    if (available.contains(commentator)) {
      match = commentator;
    } else {
      final base = commentator.replaceFirst(sourceSuffix, '');
      final family = base == commentator
          ? const <String>[]
          : [
              for (final candidate in available)
                if (candidate != base &&
                    candidate.replaceFirst(targetSuffix, '') == base)
                  candidate,
            ];
      match = family.length == 1 ? family.single : null;
    }
    if (match != null && !result.contains(match)) result.add(match);
  }
  return result;
}

/// האם הכותרת משייכת את המפרש במפורש לחלק הזה.
bool isSplitBookPartCommentator(String title, String part) =>
    _commentedPartSuffix(part).hasMatch(title);

// גם ״תרגום דברי הימים א״ ו״רד״ק על מלכים א׳״ משויכים לחלק בכותרת.
RegExp _commentedPartSuffix(String title) => RegExp(
  '(?: על)? ${RegExp.escape(title)}'
  r"""['׳’]?(?: \([^()]+\))?$""",
);

/// צפיפות התצוגה של כרטיסי התוצאות בחיפוש בספרייה.
///
/// המעבר בין המצבים הוא תצוגתי בלבד: רשימת התוצאות, הדירוג ומסלול הפתיחה
/// נשארים כפי שהם, ואין חיפוש מחדש.
enum SearchSnippetDensity {
  /// הכרטיס המלא — כל הטקסט שהמנוע החזיר.
  regular,

  /// גזיר קצר סביב ההתאמה הראשונה, מוגבל ל-1–3 שורות, בריפוד מצומצם.
  snippets,

  /// שורה אחת צפופה: שם הספר, המיקום והגזיר באותה שורה.
  singleLine;

  /// השם השמור בהגדרות, ובחזרה; ערך לא מוכר נופל לתצוגה הרגילה.
  static SearchSnippetDensity fromName(String? name) =>
      SearchSnippetDensity.values.firstWhere(
        (density) => density.name == name,
        orElse: () => SearchSnippetDensity.regular,
      );

  bool get isCompact => this != SearchSnippetDensity.regular;
}

/// טווח שורות ההקשר בתצוגת הגזירים.
const int minSearchSnippetLines = 1;
const int maxSearchSnippetLines = 3;
const int defaultSearchSnippetLines = 2;

int clampSearchSnippetLines(int? lines) =>
    (lines ?? defaultSearchSnippetLines).clamp(
      minSearchSnippetLines,
      maxSearchSnippetLines,
    );

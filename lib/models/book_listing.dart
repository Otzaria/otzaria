/// נראות ספר בממשק לפי `book.unlisted` במסד (סכמה 8). ספר שאינו מוצג נשאר זמין
/// כמפרש, בקישורים, בצורת הדף ובפתיחה ישירה.
enum BookListing {
  /// ספר רגיל.
  listed,

  /// אינו מופיע בעץ הספרייה ובאיתור, אבל נכלל בחיפוש.
  unlisted,

  /// כמו [unlisted], וגם אינו עולה בחיפוש. באינדקס הוא נשאר, והחיפוש מדלג עליו.
  unlistedUnsearchable;

  /// ערך לא מוכר או חסר נחשב לספר רגיל, כדי שלא ייעלם ספר בגלל נתון פגום.
  static BookListing fromDb(Object? value) => switch (value) {
    1 => unlisted,
    2 => unlistedUnsearchable,
    _ => listed,
  };

  bool get isListed => this == listed;
  bool get isSearchable => this != unlistedUnsearchable;
}

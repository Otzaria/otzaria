enum BookReadOperation {
  allBooks,
  allLocalBooks,
  localBooksSlim,
  allBooksWithRelations,
  byId,
  byCategory,
  byTitle,
  byTitleAndCategory,
  byTitleCategoryAndFileType,
  byFilePath,
  defaultCommentators,
  count,
}

/// שורות ברירת המחדל, ממוינות לפי מיקום בתוך כל אחת משתי הרשימות.
typedef DefaultCommentatorRows = ({
  List<Map<String, dynamic>> commentators,
  List<Map<String, dynamic>> targums,
});

/// קריאת ספרים על חיבור אחר; חיבורי כתיבה וחיבורי ה-worker נשארים מקומיים.
typedef BookReadDelegate = Future<Object?> Function(
  BookReadOperation operation,
  List<Object?> arguments, {
  required bool includeRelations,
});

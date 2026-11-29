/// סדר התצוגה של מדפי הספרייה ורשימות בחירת המפרשים.
enum BookSortOrder {
  catalog,
  alphabetical,
  chronological;

  static BookSortOrder fromName(String? value) => values.firstWhere(
    (order) => order.name == value,
    orElse: () => catalog,
  );

  String get label => switch (this) {
    catalog => 'הסדר הקיים',
    alphabetical => 'לפי שם הספר',
    chronological => 'לפי שנת פטירת המחברים',
  };
}

/// שוויון ושנים חסרות שומרים על סדר הקלט; שנים חסרות מוצגות בסוף.
List<T> orderBooks<T>(
  Iterable<T> books, {
  required BookSortOrder order,
  required String Function(T) titleOf,
  required int? Function(T) deathYearOf,
}) {
  if (order == BookSortOrder.catalog) return books.toList();
  final indexed = books.indexed.toList();
  indexed.sort((a, b) {
    final int compared;
    if (order == BookSortOrder.alphabetical) {
      compared = titleOf(a.$2).compareTo(titleOf(b.$2));
    } else {
      final aYear = deathYearOf(a.$2);
      final bYear = deathYearOf(b.$2);
      compared = aYear == null
          ? (bYear == null ? 0 : 1)
          : bYear == null
          ? -1
          : aYear.compareTo(bYear);
    }
    return compared == 0 ? a.$1.compareTo(b.$1) : compared;
  });
  return [for (final item in indexed) item.$2];
}

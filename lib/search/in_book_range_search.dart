import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

/// המנוע מסנן לפי ספר, ולא לפי שורות. עמוד מלא של התאמות מחוץ לטווח אינו
/// סוף החיפוש: מדפדפים באותו דור אינדקס עד סוף התוצאות או מגבלת התצוגה.
/// null מסמן ביטול; אין הצגה של תוצאה חלקית כששאילתה חדשה כבר התחילה.
Future<({List<SearchResult> results, bool truncated})?>
searchBookRangeWithEngine(
  SearchRepository repository, {
  required String query,
  required String bookPath,
  required String bookTitle,
  required ({int start, int? end}) range,
  required InBookSearchSettings settings,
  required int cancelRequestId,
  required bool Function() isCurrent,
}) async {
  if (range.start < 0 || (range.end != null && range.end! <= range.start)) {
    throw ArgumentError.value(range, 'range', 'טווח החיפוש ריק או הפוך');
  }
  if (!isCurrent()) return null;
  final snapshot = await repository.searchSnapshot();
  final results = <SearchResult>[];
  final expectedTitle = bookTitle.trim();
  var offset = 0;
  while (isCurrent()) {
    final page = await searchBookWithEngine(
      repository,
      query: query,
      bookPath: bookPath,
      limit: kInBookEngineFetchLimit,
      offset: offset,
      settings: settings,
      cancelRequestId: cancelRequestId,
      expectedSnapshot: snapshot,
    );
    if (!isCurrent()) return null;
    for (final result in page) {
      final line = result.segment.toInt();
      if (result.isPdf ||
          result.title.trim() != expectedTitle ||
          line < range.start ||
          (range.end != null &&
              (line >= range.end! ||
                  (result.continuesToNextLine && line + 1 >= range.end!)))) {
        continue;
      }
      if (results.length == kInBookResultsShown) {
        return (results: results, truncated: true);
      }
      results.add(result);
    }
    if (page.length < kInBookEngineFetchLimit) {
      return (results: results, truncated: false);
    }
    // הספירה היא לפני הסינון; קידום לפי ההתאמות בטווח היה חוזר לאותו עמוד.
    offset += page.length;
  }
  return null;
}

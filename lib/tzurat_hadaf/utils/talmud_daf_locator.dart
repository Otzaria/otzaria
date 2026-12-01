import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';

/// מיקום של ספר טקסט במסד צורת הדף: המסכת, המיפוי, והעמוד של השורה.
class TalmudDafLocation {
  const TalmudDafLocation(this.tract, this.map, this.page);

  final String tract;
  final TalmudDafIndexMap map;

  /// העמוד במסכת (מ-0).
  final int page;

  TalmudDafRef get ref => TalmudDafRef(tract, map.stems[page]);
}

/// ממפה את השורה [textIndex] ב-[book] לעמוד ב-[source]; null אם הספר אינו
/// מסכת בבלי שבמסד, או שאין לו כותרות "דף" בתוכן העניינים.
///
/// [toc] - תוכן העניינים אם כבר נטען; אחרת נקרא מהספר.
Future<TalmudDafLocation?> locateTalmudDaf(
  TextBook book,
  int textIndex,
  TalmudDafPageSource source, {
  List<TocEntry>? toc,
}) async {
  final tract = talmudDafTractFor(book, [
    for (final t in source.tracts) t.name,
  ]);
  if (tract == null) return null;
  final stems = [for (final p in source.pages(tract)) p.page];
  final map = TalmudDafIndexMap.fromToc(
    stems,
    toc ?? await book.tableOfContents,
  );
  final page = map.pageAt(textIndex);
  if (page == null) return null;
  return TalmudDafLocation(tract, map, page);
}

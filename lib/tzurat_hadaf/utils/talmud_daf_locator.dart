import 'package:otzaria/models/books.dart';

import '../repository/daf_source_coverage.dart';

import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'fixed_page_source_index.dart';

import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';

/// מיקום של ספר טקסט במסד צורת הדף: המסכת, המיפוי, והעמוד של השורה.
class TalmudDafLocation {
  const TalmudDafLocation(this.tract, this.map, this.page, {this.sourceLine});
  final int? sourceLine;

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
  DafSourceProtectionResolver? verifySource,
}) async {
  if (source is DafSourceIndexedPages) {
    final coverage = (source as DafSourceIndexedPages).coverage;
    if (coverage != null) {
      final entries =
          (source as DafSourceIndexedPages).sourceIndex?.forBook(book) ??
          const <FixedPageSourceEntry>[];
      final nearest = nearestFixedPageSource(entries, textIndex);
      if (nearest != null) {
        try {
          final verification = DafOutputPolicy(coverage, resolve: verifySource);
          await verification.verifySource(nearest.entry.source);
          coverage.verify(await source.load(nearest.entry.page));
          verification.assertCurrentLibrary();
        } catch (_) {
          return null;
        }
        final tract = nearest.entry.page.tract;
        final pages = source.pages(tract);
        final ranges = <int, List<(int, int)>>{};
        for (final entry in entries.where((e) => e.page.tract == tract)) {
          final page = pages.indexWhere((p) => p.page == entry.page.page);
          if (page >= 0) {
            (ranges[page] ??= []).add((
              entry.source.firstLine,
              entry.source.lastLine,
            ));
          }
        }
        final map = TalmudDafIndexMap.fromSourceRanges(
          [
            for (final p in pages) p.page,
          ],
          ranges,
          toc: toc ?? const [],
        );
        final page = pages.indexWhere((p) => p.page == nearest.entry.page.page);
        return TalmudDafLocation(tract, map, page, sourceLine: nearest.line);
      }
      if ((source as DafSourceIndexedPages).sourceIndex?.hasSources ?? false) {
        return null;
      }
    }
  }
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

/// מאמת את מקור הספר הנבחר בעמוד הנראה לפני עדכון מיקום הקריאה שלו.
Future<List<int>> verifiedFixedPageSourceLines(
  TextBook book,
  DafPageRef page,
  TalmudDafPageSource source, {
  DafSourceProtectionResolver? verifySource,
}) async {
  final coverage = source is DafSourceIndexedPages
      ? (source as DafSourceIndexedPages).coverage
      : null;
  if (coverage == null) throw StateError('Reviewed source mapping unavailable');
  final verification = DafOutputPolicy(coverage, resolve: verifySource);
  coverage.verify(await source.load(page));
  final lines = <int>{};
  final index = (source as DafSourceIndexedPages).sourceIndex;
  if (index == null) throw StateError('Reviewed source index unavailable');
  for (final entry in index.onPage(book, page)) {
    await verification.verifySource(entry.source);
    for (var i = entry.source.firstLine; i <= entry.source.lastLine; i++) {
      lines.add(i);
    }
  }
  verification.assertCurrentLibrary();
  return lines.toList()..sort();
}

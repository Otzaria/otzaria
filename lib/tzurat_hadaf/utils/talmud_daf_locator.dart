import 'dart:async';
import 'dart:convert';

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
/// [landsOn] - לשורה שנפרשת על כמה עמודים: העמוד הראשון שעונה עליו (תוצאת חיפוש).
Future<TalmudDafLocation?> locateTalmudDaf(
  TextBook book,
  int textIndex,
  TalmudDafPageSource source, {
  List<TocEntry>? toc,
  DafSourceProtectionResolver? verifySource,
  TalmudDafRef? preferredPage,
  double intraLineFraction = 0,
  FutureOr<bool> Function(DafPage page)? landsOn,
}) async {
  if (source is TalmudDafRepository) await source.prepareFor(book);
  if (source is DafSourceIndexedPages) {
    final indexed = source as DafSourceIndexedPages;
    final coverage = indexed.coverage;
    if (coverage != null) {
      final index = indexed.sourceIndex;
      final entries = index?.forBook(book) ?? const <FixedPageSourceEntry>[];
      // מקום שנשמר נשאר במהדורה שלו גם כשהספר אינו ראשי בה.
      final nearest = nearestFixedPageSource(
        index?.openingsOf(book) ?? const [],
        textIndex,
      );
      if (nearest != null) {
        // שורה שנמשכת על כמה עמודים: העמוד שנבחר, או לפי המקום בתוך השורה.
        final byPage = _entriesCoveringLine(entries, textIndex);
        final hinted = preferredPage == null
            ? null
            : byPage[(preferredPage.tract, preferredPage.stem)];
        final edition = _editionOf(nearest.entry.page.tract);
        final covering = byPage.values
            .where((entry) => _editionOf(entry.page.tract) == edition)
            .toList();
        final preferred =
            hinted ??
            (covering.length > 1
                ? covering[(intraLineFraction * covering.length).floor().clamp(
                    0,
                    covering.length - 1,
                  )]
                : null);
        var target = nearest;
        if (preferred != null &&
            preferred != nearest.entry &&
            await _verifyLocation(preferred, coverage, source, verifySource)) {
          target = (entry: preferred, line: textIndex);
        } else if (!await _verifyLocation(
          nearest.entry,
          coverage,
          source,
          verifySource,
        )) {
          return null;
        }
        if (landsOn != null && hinted == null && covering.length > 1) {
          target = await _landingPage(
            target,
            covering,
            textIndex,
            landsOn,
            coverage,
            source,
            verifySource,
          );
        }
        return _locationFromSources(target, entries, source, toc);
      }
      if (index?.hasSources ?? false) {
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

/// הרשומות שמכסות את השורה [textIndex], רשומה אחת לכל עמוד.
Map<(String, String), FixedPageSourceEntry> _entriesCoveringLine(
  List<FixedPageSourceEntry> entries,
  int textIndex,
) {
  final byPage = <(String, String), FixedPageSourceEntry>{};
  for (final entry in entries) {
    if (entry.source.firstLine <= textIndex &&
        textIndex <= entry.source.lastLine) {
      byPage.putIfAbsent((entry.page.tract, entry.page.page), () => entry);
    }
  }
  return byPage;
}

/// המיקום ב-[target]: המיפוי של כל המסכת נבנה מטווחי השורות של [entries].
TalmudDafLocation? _locationFromSources(
  ({FixedPageSourceEntry entry, int line}) target,
  List<FixedPageSourceEntry> entries,
  TalmudDafPageSource source,
  List<TocEntry>? toc,
) {
  final tract = target.entry.page.tract;
  final pages = source.pages(tract);
  final pageIndices = {
    for (var i = 0; i < pages.length; i++) pages[i].page: i,
  };
  final ranges = <int, List<(int, int)>>{};
  for (final entry in entries.where((e) => e.page.tract == tract)) {
    final page = pageIndices[entry.page.page];
    if (page != null) {
      (ranges[page] ??= []).add((
        entry.source.firstLine,
        entry.source.lastLine,
      ));
    }
  }
  final map = TalmudDafIndexMap.fromSourceRanges(
    [for (final p in pages) p.page],
    ranges,
    toc: toc ?? const [],
  );
  final page = pages.indexOf(target.entry.page);
  if (page < 0) return null;
  return TalmudDafLocation(tract, map, page, sourceLine: target.line);
}

// במסד המשולב זהות המסכת היא [מהדורה, כרך].
String? _editionOf(String tract) {
  try {
    return switch (jsonDecode(tract)) {
      [final String edition, String _] => edition,
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

Future<({FixedPageSourceEntry entry, int line})> _landingPage(
  ({FixedPageSourceEntry entry, int line}) target,
  List<FixedPageSourceEntry> covering,
  int line,
  FutureOr<bool> Function(DafPage page) landsOn,
  DafSourceCoverage coverage,
  TalmudDafPageSource source,
  DafSourceProtectionResolver? verifySource,
) async {
  if (target.line != line) return target;
  for (final entry in covering) {
    final DafPage page;
    try {
      page = await source.load(entry.page);
    } on Object {
      continue;
    }
    if (!await landsOn(page)) continue;
    if (entry == target.entry ||
        await _verifyLocation(entry, coverage, source, verifySource)) {
      return (entry: entry, line: line);
    }
  }
  return target;
}

Future<bool> _verifyLocation(
  FixedPageSourceEntry entry,
  DafSourceCoverage coverage,
  TalmudDafPageSource source,
  DafSourceProtectionResolver? verifySource,
) async {
  try {
    final verification = DafOutputPolicy(coverage, resolve: verifySource);
    await verification.verifySource(entry.source);
    coverage.verify(await source.load(entry.page));
    verification.assertCurrentLibrary();
    return true;
  } catch (_) {
    return false;
  }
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

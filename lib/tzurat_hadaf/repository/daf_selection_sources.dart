import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'daf_source_coverage.dart';

/// כתובת מדויקת במסד הספרייה, שנגזרה מריצת טקסט במניפסט המאומת.
/// ref אינו מזהה: ספרים שונים יכולים לחלוק את כל שדות DafTextSource.
class DafCoveredTextSource extends DafTextSource {
  DafCoveredTextSource(this.covered, int line, String ref)
    : super(ref: ref, title: covered.title, lineIndex: line);

  final DafCoveredSource covered;
  int get bookId => covered.bookId;
}

typedef DafSelectionRefLoader = Future<String?> Function(int bookId, int line);

/// בחירת טקסט מדויקת לפי הריצות שנבחרו, ולא לפי selectedSources של החבילה,
/// שמאחדת כתובות ref ואף אינה מחזירה את עמוד/ריצה של המקור.
/// שומר את קצות הבחירה לפני await; מאמת את העמוד השמור ואת מקור כל ריצה.
Future<List<DafCoveredTextSource>> coveredDafSelectionSources(
  DafSelectionController selection,
  DafPageLoader storedLoader,
  DafSourceCoverage coverage, {
  (int, DafHit)? pointer,
  DafSourceProtectionResolver? resolve,
  DafSelectionRefLoader? getRef,
  bool requireComplete = false,
}) async {
  final ends = selection.ordered;
  if (pointer == null && ends == null) return const [];
  final whole = selection.selectedPage;
  final hasSelection = selection.hasSelection;
  final loadShown = selection.loader;
  final repository = SqliteDataProvider.instance.repository;
  final readRef = getRef ?? repository?.getLineHeRef;
  if (readRef == null) throw StateError('Official source unavailable');
  final policy = DafOutputPolicy(coverage, resolve: resolve);
  final first = pointer?.$1 ?? whole ?? ends!.$1.page;
  final last = pointer?.$1 ?? whole ?? ends!.$2.page;
  // רק דפי הקצוות נדרשים לשחזור הבחירה. עמודי הביניים מעובדים בזה אחר זה,
  // כך שבחירה ארוכה אינה מחזיקה בזיכרון שני עותקים של כל עמוד.
  final endpoints = <int, DafPage>{};
  final snapshot = DafSelectionController(
    length: selection.length,
    loader: loadShown,
  );
  final result = <(int, int), DafCoveredTextSource>{};
  final verified = <(int, String, int, int, String)>{};
  try {
    if (pointer == null) {
      final (a, b) = ends!;
      endpoints[a.page] = await loadShown(a.page);
      snapshot.register(a.page, endpoints[a.page]!);
      if (b.page != a.page) {
        endpoints[b.page] = await loadShown(b.page);
        snapshot.register(b.page, endpoints[b.page]!);
      }
      if (whole != null) {
        snapshot.selectPage(whole);
      } else {
        snapshot.begin(a.page, a.element, a.offset);
        if (hasSelection) snapshot.extend(b.page, b.element, b.offset);
      }
    }
    for (var p = first; p <= last; p++) {
      final display = endpoints[p] ?? await loadShown(p);
      final page = await storedLoader(p);
      final records = coverage.verify(page);
      final byRun = {
        for (final entry in records) (entry.element, entry.run): entry,
      };
      _requireCorrespondingRuns(display, page);
      final selected = <(int, int)>[];
      if (pointer != null) {
        final hit = pointer.$2;
        final run = hit.isMark ? _coveredMarkRun(display, hit, byRun) : hit.run;
        if (run != null) selected.add((hit.element, run));
      } else if (!hasSelection && whole == null) {
        final a = ends!.$1;
        final element = display.elements[a.element];
        if (element.text.isNotEmpty) {
          final offset = a.offset.clamp(0, element.text.length - 1);
          var start = 0;
          for (var r = 0; r < element.runs.length; r++) {
            final end = start + element.runs[r].text.length;
            if (start <= offset && offset < end) {
              selected.add((a.element, r));
              break;
            }
            start = end;
          }
        }
      } else {
        snapshot.register(p, display);
        for (final MapEntry(key: e, value: (from, to))
            in snapshot.ranges(p).entries) {
          var start = 0;
          final runs = display.elements[e].runs;
          for (var r = 0; r < runs.length; r++) {
            final text = runs[r].text;
            final end = start + text.length;
            final lo = from.clamp(start, end) - start;
            final hi = to.clamp(start, end) - start;
            if (lo < hi &&
                !text.substring(lo, hi).codeUnits.every(isSpaceUnit)) {
              selected.add((e, r));
            }
            start = end;
          }
        }
      }
      for (final (e, r) in selected) {
        final entry = byRun[(e, r)];
        if (entry == null) throw StateError('Missing selected run coverage');
        final source = entry.source;
        if (source == null) {
          if (requireComplete &&
              !page.elements[e].runs[r].flags.contains('mk')) {
            throw StateError('Selected text has no covered source');
          }
          continue; // כותרת/עיטור שאין לו שורת מקור.
        }
        final identity = (
          source.bookId,
          source.title,
          source.firstLine,
          source.lastLine,
          source.contentSha256,
        );
        if (verified.add(identity)) await policy.verifySource(source);
        final run = page.elements[e].runs[r];
        final index = run.source?.sourceIndex;
        if (index != null &&
            (index < 0 || index >= page.sourceDetails.length)) {
          throw StateError('Invalid selected source reference');
        }
        final address = index == null ? null : page.sourceDetails[index];
        if (address?.title != null && address!.title != source.title) {
          throw StateError('Selected source title conflicts with coverage');
        }
        final line =
            address?.lineIndex ??
            (source.firstLine == source.lastLine ? source.firstLine : null);
        if (line == null || line < source.firstLine || line > source.lastLine) {
          throw StateError('Selected run has no exact covered source line');
        }
        final key = (source.bookId, line);
        final ref =
            result[key]?.ref ?? await readRef(source.bookId, line) ?? '';
        if (address?.ref.isNotEmpty == true && address!.ref != ref) {
          throw StateError('Selected source address conflicts with library');
        }
        result.putIfAbsent(key, () => DafCoveredTextSource(source, line, ref));
      }
    }
    policy.assertCurrentLibrary();
    return List.unmodifiable(result.values);
  } finally {
    snapshot.dispose();
  }
}

/// הפרופילים רשאים לשנות אורך של ריצה, אך לא לשנות את מקור הריצה או את סדרה.
void _requireCorrespondingRuns(DafPage shown, DafPage stored) {
  if (shown.tract != stored.tract ||
      shown.page != stored.page ||
      shown.elements.length != stored.elements.length) {
    throw StateError('Displayed page differs from covered page');
  }
  for (var e = 0; e < stored.elements.length; e++) {
    final a = shown.elements[e].runs, b = stored.elements[e].runs;
    if (a.length != b.length) throw StateError('Displayed runs changed');
    for (var r = 0; r < b.length; r++) {
      if (a[r].source != b[r].source ||
          a[r].target != b[r].target ||
          !listEquals(a[r].flags, b[r].flags)) {
        throw StateError('Displayed run identity changed');
      }
    }
  }
}

/// סימן הפניה ללא מקור: הריצה המכוסה הקרובה באותו אלמנט, העדפת זו שאחריו.
int? _coveredMarkRun(
  DafPage shown,
  DafHit hit,
  Map<(int, int), DafCoveredRun> records,
) {
  final runs = shown.elements[hit.element].runs;
  if (!hit.isMark || !runs[hit.run].flags.contains('mk')) {
    throw StateError('Selected mark changed');
  }
  if (records[(hit.element, hit.run)]?.source != null) return hit.run;
  final from = hit.offset - hit.runOffset,
      to = from + runs[hit.run].text.length;
  int? best, distance;
  var start = 0;
  for (var r = 0; r < runs.length; r++) {
    final end = start + runs[r].text.length;
    if (end > start && records[(hit.element, r)]?.source != null) {
      final d = start >= to ? start - to : from - end;
      if (d >= 0 &&
          (distance == null ||
              d < distance ||
              (d == distance && start >= to))) {
        best = r;
        distance = d;
      }
    }
    start = end;
  }
  return best;
}

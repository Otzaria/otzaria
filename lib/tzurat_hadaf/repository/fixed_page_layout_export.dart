import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'daf_source_coverage.dart';
import 'talmud_daf_fonts.dart';
import 'talmud_daf_repository.dart';

/// גופני העמוד של [tract], כפי שהקורא טוען אותם.
Future<TalmudDafFontSet> loadTalmudDafFontsFor(
  TalmudDafRepository? repository,
  String tract,
) async {
  final set = await TalmudDafFontLoader.load(
    face: repository?.squareFace(tract) ?? DafSquareFace.vilna,
  );
  if (repository == null) return set;
  return TalmudDafFontLoader.withEditionFaces(
    set,
    repository.editionFonts(tract),
    repository.readEditionFont,
  );
}

/// מזהה המהדורה והכרך שבשם הכרך של מהדורה משולבת (`["id","volume"]`).
({String? editionId, String volume}) fixedPageEditionOf(String tract) {
  try {
    final value = jsonDecode(tract);
    if (value case [final String id, final String volume]) {
      return (editionId: id, volume: volume);
    }
  } on FormatException {
    // מסד עמודים עצמאי: שם הכרך הוא שם המסכת.
  }
  return (editionId: null, volume: tract);
}

/// למה טקסט ריצה לא נמסר לתוסף.
enum FixedPageTextWithheld {
  /// אין מיפוי מקורות מאושר לעמוד, ולכן גם העתקה אינה אפשרית.
  uncovered,

  /// לספר המקור או לספר הפתוח יש הגבלת מו"ל.
  protected,
}

/// ההחלטה לכל ריצה בעמוד: [withheld] של ריצה שהטקסט שלה נשמר, וזהות ספר המקור.
class FixedPageTextRelease {
  const FixedPageTextRelease._(this._withheld, this._books, this.pageReason);

  /// כל הטקסט בעמוד נשמר מסיבה אחת.
  const FixedPageTextRelease.withheldAll(FixedPageTextWithheld reason)
    : this._(const {}, const {}, reason);

  final Map<(int, int), FixedPageTextWithheld> _withheld;
  final Map<(int, int), DafCoveredSource> _books;
  final FixedPageTextWithheld? pageReason;

  FixedPageTextWithheld? withheld(int element, int run) =>
      pageReason ?? _withheld[(element, run)];

  /// ספר המקור המאומת של הריצה, אם יש לה.
  DafCoveredSource? sourceBook(int element, int run) => _books[(element, run)];
}

/// מחליט איזה טקסט מותר לתוסף: כמו בהעתקה, רק עמוד שמיפוי מקורותיו אומת, ובלי
/// טקסט מספר מוגן. תוסף קורא עמוד אחר עמוד בלי מחוות משתמש, ולכן אין כאן מכסה.
Future<FixedPageTextRelease> fixedPageTextRelease(
  DafPage page, {
  required DafSourceCoverage? coverage,
  BookProtection baseProtection = BookProtection.none,
  TextBook? selectedBook,
  DafSourceProtectionResolver? resolve,
}) async {
  if (coverage == null) {
    return const FixedPageTextRelease.withheldAll(
      FixedPageTextWithheld.uncovered,
    );
  }
  try {
    final policy = DafOutputPolicy(coverage, resolve: resolve);
    if (selectedBook != null) await policy.includeSelectedBook(selectedBook);
    if (baseProtection.strictest(policy.selectedProtection).isProtected) {
      return const FixedPageTextRelease.withheldAll(
        FixedPageTextWithheld.protected,
      );
    }
    final withheld = <(int, int), FixedPageTextWithheld>{};
    final books = <(int, int), DafCoveredSource>{};
    final verified = <(int, String, int, int, String), BookProtection>{};
    for (final entry in coverage.verify(page)) {
      final source = entry.source;
      if (source == null) continue;
      final key = (
        source.bookId,
        source.title,
        source.firstLine,
        source.lastLine,
        source.contentSha256,
      );
      final protection = verified[key] ??= await policy.verifySource(source);
      books[(entry.element, entry.run)] = source;
      if (protection.isProtected) {
        withheld[(entry.element, entry.run)] = FixedPageTextWithheld.protected;
      }
    }
    policy.assertCurrentLibrary();
    return FixedPageTextRelease._(withheld, books, null);
  } on StateError {
    return const FixedPageTextRelease.withheldAll(
      FixedPageTextWithheld.uncovered,
    );
  }
}

/// מה מכל ריצה נכנס לפריסה: בלי תיבות, תיבת מילה או גם תיבת אשכול.
enum FixedPageLayoutBoxes { none, words, clusters }

double _r(double v) => (v * 100).roundToDouble() / 100;

List<double> _rect(Rect r) => [
  _r(r.left),
  _r(r.top),
  _r(r.width),
  _r(r.height),
];

/// הגאומטריה של עמוד, בלי טקסט; [withText] מוסיף את הטקסט שמותר למסור.
class FixedPageLayoutGeometry {
  FixedPageLayoutGeometry(this.page, DafLayoutExport export, this.boxes)
    : _json = _geometry(page, export, boxes);

  final DafPage page;
  final FixedPageLayoutBoxes boxes;
  final Map<String, dynamic> _json;

  static Map<String, dynamic> _geometry(
    DafPage page,
    DafLayoutExport export,
    FixedPageLayoutBoxes boxes,
  ) {
    final index = DafTextIndex(page);
    Map<String, dynamic>? source(int element, DafExportRun run) {
      final src = page.elements[element].runs[run.run].source;
      if (src == null ||
          src.sourceIndex < 0 ||
          src.sourceIndex >= page.sourceDetails.length) {
        return null;
      }
      final detail = page.sourceDetails[src.sourceIndex];
      final words = index
          .sourcesForRange(DafTextRange(element, run.start, run.end))
          .where((r) => r.sourceIndex == src.sourceIndex)
          .firstOrNull;
      return {
        'sourceIndex': src.sourceIndex,
        'ref': detail.ref,
        'title': detail.title,
        'lineIndex': detail.lineIndex,
        'wordStart': words?.wordStart ?? src.firstWord,
        'wordEnd': words?.wordEnd ?? src.firstWord,
      };
    }

    return {
      'size': {
        'width': _r(export.size.width),
        'height': _r(export.size.height),
      },
      'sources': [
        for (final (i, s) in page.sourceDetails.indexed)
          {
            'index': i,
            'ref': s.ref,
            'title': s.title,
            'lineIndex': s.lineIndex,
          },
      ],
      'elements': [
        for (final line in export.lines)
          if (line.element >= 0 && line.element < page.elements.length)
            _element(page.elements[line.element], line, boxes, source),
      ],
      'frames': [
        for (final f in export.frames)
          {'element': f.element, 'rect': _rect(f.rect)},
      ],
      'diagrams': [
        for (final d in export.diagrams)
          {'element': d.element, 'rect': _rect(d.rect)},
      ],
    };
  }

  static Map<String, dynamic> _element(
    DafElement el,
    DafExportLine line,
    FixedPageLayoutBoxes boxes,
    Map<String, dynamic>? Function(int, DafExportRun) source,
  ) => {
    'element': line.element,
    'kind': el.kind,
    'stream': el.selectionStream,
    'streamOrder': el.streamOrder,
    'commentaryKind': el.commentaryKind,
    'header': el.isHeader,
    'classes': el.classes,
    'bounds': _rect(line.bounds),
    'baseline': _r(line.baseline),
    'scaleX': _r(line.scaleX),
    'runs': [
      for (final run in line.runs)
        if (run.run >= 0 && run.run < el.runs.length)
          {
            'run': run.run,
            'start': run.start,
            'end': run.end,
            'font': {
              'role': run.role.name,
              'family': run.fontFamily,
              'size': _r(run.fontSize),
              'bold': run.bold,
            },
            'isMark': run.isMark,
            'baseline': _r(run.baseline),
            'rise': _r(run.rise),
            'source': source(line.element, run),
            if (boxes != FixedPageLayoutBoxes.none)
              'words': [for (final b in run.words) _rect(b.rect)],
            if (boxes == FixedPageLayoutBoxes.clusters)
              'clusters': [for (final b in run.clusters) _rect(b.rect)],
          },
    ],
  };

  /// עותק של הפריסה עם הטקסט שמותר; טקסט שנשמר מוחלף ב-null ומסומן.
  Map<String, dynamic> withText(FixedPageTextRelease release) {
    final withheldRuns = <int>{};
    final elements = [
      for (final raw in _json['elements'] as List)
        () {
          final el = raw as Map<String, dynamic>;
          final index = el['element'] as int;
          final runs = page.elements[index].runs;
          return {
            ...el,
            'runs': [
              for (final r in el['runs'] as List)
                () {
                  final run = r as Map<String, dynamic>;
                  final i = run['run'] as int;
                  final text = runs[i].text;
                  final reason = text.isEmpty
                      ? null
                      : release.withheld(index, i);
                  if (reason != null) withheldRuns.add(index);
                  final book = release.sourceBook(index, i);
                  final anchor = run['source'] as Map<String, dynamic>?;
                  return {
                    ...run,
                    'text': reason == null ? text : null,
                    'textWithheld': reason != null,
                    'withheldReason': reason?.name,
                    'source': anchor == null
                        ? null
                        : {
                            ...anchor,
                            'bookId': book?.bookId,
                            'bookTitle': book?.title,
                          },
                  };
                }(),
            ],
          };
        }(),
    ];
    final diagrams = [
      for (final raw in _json['diagrams'] as List)
        () {
          final d = raw as Map<String, dynamic>;
          final index = d['element'] as int;
          final runs = page.elements[index].runs;
          final hidden = [
            for (var i = 0; i < runs.length; i++)
              if (runs[i].text.isNotEmpty) release.withheld(index, i),
          ].nonNulls.isNotEmpty;
          return {
            ...d,
            'altText': hidden ? null : page.elements[index].text,
            'textWithheld': hidden,
          };
        }(),
    ];
    return {
      ..._json,
      'elements': elements,
      'diagrams': diagrams,
      'text': {
        'available': release.pageReason == null,
        'withheldReason': release.pageReason?.name,
        'partial': release.pageReason == null && withheldRuns.isNotEmpty,
      },
    };
  }
}

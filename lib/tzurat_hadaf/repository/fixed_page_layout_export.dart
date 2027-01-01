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

  /// הספר הפתוח אינו ספר רשמי של הספרייה (או שהוא גרסה), ולכן גם העתקה חסומה.
  unsupported,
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
    if (selectedBook != null) {
      try {
        await policy.includeSelectedBook(selectedBook);
      } on StateError {
        return const FixedPageTextRelease.withheldAll(
          FixedPageTextWithheld.unsupported,
        );
      }
    }
    if (baseProtection.strictest(policy.selectedProtection).isProtected) {
      return const FixedPageTextRelease.withheldAll(
        FixedPageTextWithheld.protected,
      );
    }
    final withheld = <(int, int), FixedPageTextWithheld>{};
    final books = <(int, int), DafCoveredSource>{};
    final protections = <DafSourceKey, BookProtection>{};
    for (final entry in coverage.verify(page)) {
      final source = entry.source;
      if (source == null) continue;
      final protection = protections[source.key] ??= await policy.protectionOf(
        source,
      );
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

List<double>? _union(List<DafExportBox> boxes) => boxes.isEmpty
    ? null
    : _rect(boxes.map((b) => b.rect).reduce((a, b) => a.expandToInclude(b)));

/// הגאומטריה של עמוד; רק [withText] מוסרת אותה, עם הטקסט שמותר למסור.
class FixedPageLayoutGeometry {
  FixedPageLayoutGeometry(this.page, this._shown, DafLayoutExport export)
    : _json = _geometry(page, _shown, export);

  final DafPage page;
  final DafPage _shown;
  final Map<String, dynamic> _json;

  static Map<String, dynamic> _geometry(
    DafPage page,
    DafPage shown,
    DafLayoutExport export,
  ) {
    // המילים לפי DAF-FORMAT: firstWord ועוד מילה לכל מילה נוספת בריצה; ריצה שהדפוס
    // בה שונה מהמקור — כל טווח המקור שלה, ובתוספת טווח ריק במקומה.
    Map<String, dynamic>? source(int element, DafExportRun run) {
      final runs = page.elements[element].runs;
      final src = runs[run.run].source;
      if (src == null ||
          src.sourceIndex < 0 ||
          src.sourceIndex >= page.sourceDetails.length) {
        return null;
      }
      final detail = page.sourceDetails[src.sourceIndex];
      var first = src.firstWord;
      final int words;
      if (src.sourceWords case final whole? when src.differs) {
        words = whole;
      } else {
        // בכותרת בכמה שורות ריצה נחלקת ביניהן; הפרופיל שומר על מספר המילים.
        final shownRuns = shown.elements[element].runs;
        final shownText = shownRuns[run.run].text;
        final split = run.text.length != shownText.length;
        if (split) {
          var at = run.start;
          for (var i = 0; i < run.run; i++) {
            at -= shownRuns[i].text.length;
          }
          first += wordRanges(shownText.substring(0, at)).length;
        }
        words = wordRanges(split ? run.text : runs[run.run].text).length;
      }
      return {
        'sourceIndex': src.sourceIndex,
        'ref': detail.ref,
        'title': detail.title,
        'lineIndex': detail.lineIndex,
        'wordStart': first,
        'wordEnd': first + words,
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
            _element(page.elements[line.element], line, source),
      ],
      'frames': [
        for (final f in export.frames)
          {'element': f.element, 'rect': _rect(f.rect)},
      ],
      'diagrams': [
        for (final d in export.diagrams)
          {'element': d.element, 'rect': _rect(d.rect)},
      ],
      'rules': [
        for (final r in export.rules)
          {'element': r.element, 'rect': _rect(r.rect)},
      ],
    };
  }

  static Map<String, dynamic> _element(
    DafElement el,
    DafExportLine line,
    Map<String, dynamic>? Function(int, DafExportRun) source,
  ) => {
    'element': line.element,
    'row': line.row,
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
            'rect': _union(run.words.isEmpty ? run.clusters : run.words),
            'start': run.start,
            'end': run.end,
            'text': run.text,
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
            'words': [for (final b in run.words) _rect(b.rect)],
            'clusters': [for (final b in run.clusters) _rect(b.rect)],
          },
    ],
  };

  /// מה שנשאר מריצה שהטקסט שלה נשמר: מלבן ושורת מקור, בלי אורך, מילים וגופן
  /// שמהם אפשר לשחזר את הטקסט.
  static const _withheldRunKeys = {'run', 'rect', 'isMark'};
  static const _withheldSourceKeys = {
    'sourceIndex',
    'ref',
    'title',
    'lineIndex',
  };

  /// עותק של הפריסה עם הטקסט שמותר ועם התיבות של [boxes].
  Map<String, dynamic> withText(
    FixedPageTextRelease release, {
    FixedPageLayoutBoxes boxes = FixedPageLayoutBoxes.words,
  }) {
    // מראש ולא תוך כדי הבנייה: שורות של כותרת אחת הן רשומות נפרדות באותו אלמנט.
    final withheldRuns = {
      for (final (e, el) in page.elements.indexed)
        for (final (i, r) in el.runs.indexed)
          if (r.text.isNotEmpty && release.withheld(e, i) != null) e,
    };
    // ההפרש בין עוגנים גלויים של מקור שיש בו ריצה מוגנת מסגיר את מספר מילותיה.
    final hiddenSources = {
      for (final (e, el) in page.elements.indexed)
        for (final (i, r) in el.runs.indexed)
          if (r.text.isNotEmpty && release.withheld(e, i) != null)
            ?r.source?.sourceIndex,
    };
    Map<String, dynamic> run(int element, Map<String, dynamic> run) {
      final i = run['run'] as int;
      final stored = page.elements[element].runs[i].text;
      final reason = stored.isEmpty ? null : release.withheld(element, i);
      final book = release.sourceBook(element, i);
      final anchor = run['source'] as Map<String, dynamic>?;
      final words =
          reason == null && !hiddenSources.contains(anchor?['sourceIndex']);
      return {
        for (final e in run.entries)
          if (reason == null
              ? e.key != 'source' &&
                    (e.key != 'words' || boxes != FixedPageLayoutBoxes.none) &&
                    (e.key != 'clusters' ||
                        boxes == FixedPageLayoutBoxes.clusters)
              : _withheldRunKeys.contains(e.key))
            e.key: e.value,
        'text': reason == null ? run['text'] : null,
        'textWithheld': reason != null,
        'withheldReason': reason?.name,
        'source': anchor == null
            ? null
            : {
                for (final e in anchor.entries)
                  if (words || _withheldSourceKeys.contains(e.key))
                    e.key: e.value,
                'bookId': book?.bookId,
                'bookTitle': book?.title,
              },
      };
    }

    final elements = [
      for (final raw in _json['elements'] as List)
        () {
          final el = raw as Map<String, dynamic>;
          final index = el['element'] as int;
          final runs = [
            for (final r in el['runs'] as List)
              run(index, r as Map<String, dynamic>),
          ];
          // הדחיסה של השורה וההיסטים של ריצות אחרות מסגירים את אורך המוגנת.
          final hidden = withheldRuns.contains(index);
          return {
            for (final e in el.entries)
              if (!hidden || e.key != 'scaleX') e.key: e.value,
            'runs': [
              for (final r in runs)
                {
                  for (final e in r.entries)
                    if (!hidden || (e.key != 'start' && e.key != 'end'))
                      e.key: e.value,
                },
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
            'altText': hidden ? null : _shown.elements[index].text,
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

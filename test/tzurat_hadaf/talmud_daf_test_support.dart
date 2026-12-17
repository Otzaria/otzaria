import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:sqlite3/sqlite3.dart' as sq;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// JSON של עמוד קטן בפורמט 1: שורת גמרא אחת.
Map<String, Object?> pageJson(String tract, String stem) => {
  'v': 1,
  'tract': tract,
  'page': stem,
  'w': 1000,
  'h': 1500,
  'boldEm': 1.0,
  'leadEm': 1.0,
  'els': [
    {
      'c': ['line', 'g'],
      'r': 30,
      't': 20,
      'w': 40,
      'h': 2,
      'fs': 2,
      'dw': 40,
      'df': 1.0,
      'runs': [
        ['שורה $stem', <String>[]],
      ],
    },
  ],
};

/// מקור עמודים בזיכרון.
class FakeDafSource implements TalmudDafPageSource {
  FakeDafSource(this.byTract);

  final Map<String, List<String>> byTract;
  final loads = <DafPageRef>[];

  @override
  List<DafTract> get tracts => [
    for (final (i, e) in byTract.entries.indexed)
      DafTract(e.key, i, e.value.length),
  ];

  @override
  List<DafPageRef> pages(String tract) => [
    for (final (i, s) in (byTract[tract] ?? const <String>[]).indexed)
      DafPageRef(tract, s, i),
  ];

  @override
  Future<DafPage> load(DafPageRef ref) async {
    loads.add(ref);
    return DafPage.fromJson(pageJson(ref.tract, ref.page));
  }
}

const fakeFonts = TalmudDafFontSet(DafFonts());

/// בונה מסד בפורמט 1 שהעמודים בו JSON לא דחוס; קוראים אותו עם [identityDecompressor].
void writeTestDb(
  String path,
  Map<String, List<String>> byTract, {
  Map<String, String>? meta,
  Map<String, Object?> Function(String tract, String stem) page = pageJson,
}) {
  final db = sq.sqlite3.open(path);
  try {
    db.execute('CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    db.execute(
      'CREATE TABLE tract(name TEXT PRIMARY KEY, ord INTEGER NOT NULL UNIQUE, pages INTEGER NOT NULL)',
    );
    db.execute(
      'CREATE TABLE page(tract TEXT NOT NULL, page TEXT NOT NULL, ord INTEGER NOT NULL, '
      'data BLOB NOT NULL, PRIMARY KEY(tract, page)) WITHOUT ROWID',
    );
    for (final e
        in (meta ??
                const {
                  'format': 'tzurat-hadaf-page',
                  'version': '1',
                  'compression': 'zstd',
                })
            .entries) {
      db.execute('INSERT INTO meta VALUES (?, ?)', [e.key, e.value]);
    }
    for (final (t, e) in byTract.entries.indexed) {
      db.execute('INSERT INTO tract VALUES (?, ?, ?)', [
        e.key,
        t,
        e.value.length,
      ]);
      for (final (i, s) in e.value.indexed) {
        db.execute('INSERT INTO page VALUES (?, ?, ?, ?)', [
          e.key,
          s,
          i,
          Uint8List.fromList(utf8.encode(jsonEncode(page(e.key, s)))),
        ]);
      }
    }
  } finally {
    db.close();
  }
}

Future<Uint8List> identityDecompressor(Uint8List frame) async => frame;

/// תיקייה זמנית לקובץ בדיקה.
Directory tempDir() => Directory.systemTemp.createTempSync('talmud_daf_test_');

/// מאשר במפורש תוכן בדיקה ידוע, ללא השפעה על רשימת הנכסים בייצור.
/// [source] — מקור ספר הטקסט של כל עמוד, למיפוי לפי מקורות במקום תוכן העניינים.
Future<void> trustTestDb(
  String path, {
  DafCoveredSource? Function(String page)? source,
}) async {
  final db = sq.sqlite3.open(path, mode: sq.OpenMode.readOnly);
  final pages = <String, List<DafCoveredRun>>{};
  try {
    for (final row in db.select('SELECT tract, page, data FROM page')) {
      final page = jsonDecode(
        utf8.decode(row['data'] as List<int>),
      ) as Map<String, dynamic>;
      final elements = page['els'] as List<dynamic>;
      pages[DafSourceCoverage.pageKey(
        row['tract'] as String,
        row['page'] as String,
      )] = [
        for (var e = 0; e < elements.length; e++)
          for (
            var r = 0;
            r < (elements[e]['runs'] as List<dynamic>).length;
            r++
          )
            if ((elements[e]['runs'][r][0] as String).isNotEmpty)
              DafCoveredRun(
                e,
                r,
                DafSourceCoverage.textHash(elements[e]['runs'][r][0] as String),
                source: source?.call(row['page'] as String),
                reviewedUnrestricted: source == null,
              ),
      ];
    }
  } finally {
    db.close();
  }
  TalmudDafRepository.debugApprovedCoverage = {
    ...?TalmudDafRepository.debugApprovedCoverage,
    await sha256OfFileFast(path): DafSourceCoverage(pages),
  };
}

import 'dart:convert';
import 'dart:io';

import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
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

/// המהדורה שבה [writeTestDb] שומר את הכרכים.
const testEdition = 'test';

/// זהות הכרך [volume] במסד שכתב [writeTestDb]: `[מהדורה, כרך]`.
String testTract(String volume) => jsonEncode([testEdition, volume]);

/// ספר התלות של מהדורת הבדיקה, כדי שהמהדורה תהיה מוכנה.
const _dependency = (1, 'ספר בדיקה');

/// בונה ספרייה עם מהדורה אחת בפורמט 1, וכרך לכל מפתח ב-[byTract]. הכיסוי של
/// כל ריצה אינו מוגבל; [trustTestDb] מחליף אותו במקורות.
void writeTestDb(
  String path,
  Map<String, List<String>> byTract, {
  Map<String, Object?> Function(String tract, String stem) page = pageJson,
}) {
  final db = sq.sqlite3.open(path);
  try {
    db.execute(
      'CREATE TABLE book(id INTEGER PRIMARY KEY,title TEXT NOT NULL,contentHash INTEGER NOT NULL)',
    );
    db.execute(
      'CREATE TABLE fixed_page_edition(id TEXT NOT NULL PRIMARY KEY,title TEXT NOT NULL,formatVersion INTEGER NOT NULL,recipeJson TEXT NOT NULL,inputHash TEXT NOT NULL,builtInputHash TEXT)',
    );
    db.execute(
      'CREATE TABLE fixed_page_dependency(editionId TEXT NOT NULL,bookId INTEGER NOT NULL,contentHash TEXT NOT NULL,PRIMARY KEY(editionId,bookId))',
    );
    db.execute(
      'CREATE TABLE fixed_page_page(editionId TEXT NOT NULL,volume TEXT NOT NULL,page TEXT NOT NULL,ordinal INTEGER NOT NULL,coverageJson TEXT NOT NULL,payload BLOB NOT NULL,payloadSha256 TEXT NOT NULL,PRIMARY KEY(editionId,volume,page))',
    );
    db.execute('INSERT INTO book VALUES(?,?,10)', [
      _dependency.$1,
      _dependency.$2,
    ]);
    db.execute('INSERT INTO fixed_page_edition VALUES(?,?,1,?,?,?)', [
      testEdition,
      testEdition,
      jsonEncode({
        'recipe': {'generator': 'test'},
        'books': [_dependency.$1],
        'reviewedArtifact': {'requiredRenderer': '0.9.0'},
      }),
      'input',
      'input',
    ]);
    db.execute('INSERT INTO fixed_page_dependency VALUES(?,?,?)', [
      testEdition,
      _dependency.$1,
      '10',
    ]);
    for (final e in byTract.entries) {
      for (final (i, s) in e.value.indexed) {
        final json = page(e.key, s);
        final text = jsonEncode(json);
        db.execute('INSERT INTO fixed_page_page VALUES(?,?,?,?,?,?,?)', [
          testEdition,
          e.key,
          s,
          i,
          jsonEncode(_coverage(json, null)),
          text,
          DafSourceCoverage.textHash(text),
        ]);
      }
    }
  } finally {
    db.close();
  }
}

List<Map<String, Object?>> _coverage(
  Map<String, Object?> page,
  DafCoveredSource? source,
) {
  final elements = page['els'] as List<dynamic>;
  return [
    for (var e = 0; e < elements.length; e++)
      for (var r = 0; r < (elements[e]['runs'] as List<dynamic>).length; r++)
        if ((elements[e]['runs'][r][0] as String).isNotEmpty)
          {
            'element': e,
            'run': r,
            'textSha256': DafSourceCoverage.textHash(
              elements[e]['runs'][r][0] as String,
            ),
            if (source == null)
              'reviewedUnrestricted': true
            else
              'source': {
                'bookId': source.bookId,
                'title': source.title,
                'firstLine': source.firstLine,
                'lastLine': source.lastLine,
                'contentSha256': source.contentSha256,
              },
          },
  ];
}

/// תיקייה זמנית לקובץ בדיקה.
Directory tempDir() => Directory.systemTemp.createTempSync('talmud_daf_test_');

/// [source] — מקור ספר הטקסט של כל עמוד, למיפוי לפי מקורות; null: ללא מקור.
Future<void> trustTestDb(
  String path, {
  DafCoveredSource? Function(String page)? source,
}) async {
  final db = sq.sqlite3.open(path);
  try {
    for (final row in db.select(
      'SELECT volume,page,payload FROM fixed_page_page',
    )) {
      final page = jsonDecode(row['payload'] as String) as Map<String, Object?>;
      db.execute(
        'UPDATE fixed_page_page SET coverageJson=? WHERE volume=? AND page=?',
        [
          jsonEncode(_coverage(page, source?.call(row['page'] as String))),
          row['volume'],
          row['page'],
        ],
      );
    }
  } finally {
    db.close();
  }
}

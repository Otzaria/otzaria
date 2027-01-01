import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:sqlite3/sqlite3.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/integrated_page_database.dart';

import '../support/zstd_test_lib.dart';

const integratedTestSources = <(int, String, String)>[
  (101, 'משנה תורה, הלכות תשובה', 'כל מצות שבתורה'),
  (102, 'כסף משנה על משנה תורה, הלכות תשובה', 'כתב רבינו'),
  (103, 'ספר עתידי', 'מקור עתידי'),
];

const integratedTestVolume = 'הלכות תשובה';

class IntegratedPageFixture {
  /// [legacyFonts]: המבנה הישן, שבו בתי הגופן נשמרים ב-`fixed_page_font.data`
  /// ואין טבלת בתים משותפת.
  IntegratedPageFixture({this.legacyFonts = false}) {
    directory = Directory.systemTemp.createTempSync('integrated_pages_');
    path = '${directory.path}/seforim.db';
    db = sqlite3.open(path);
    db.execute('PRAGMA foreign_keys=ON');
    db.execute(
      'CREATE TABLE book(id INTEGER PRIMARY KEY,title TEXT NOT NULL,contentHash INTEGER NOT NULL)',
    );
    db.execute(
      'CREATE TABLE fixed_page_edition(id TEXT NOT NULL PRIMARY KEY,title TEXT NOT NULL,formatVersion INTEGER NOT NULL,recipeJson TEXT NOT NULL,inputHash TEXT NOT NULL,builtInputHash TEXT)',
    );
    db.execute(
      'CREATE TABLE fixed_page_dependency(editionId TEXT NOT NULL REFERENCES fixed_page_edition(id) ON DELETE CASCADE,bookId INTEGER NOT NULL REFERENCES book(id) ON DELETE CASCADE,contentHash TEXT NOT NULL,PRIMARY KEY(editionId,bookId))',
    );
    db.execute(
      'CREATE TABLE fixed_page_page(editionId TEXT NOT NULL REFERENCES fixed_page_edition(id) ON DELETE CASCADE,volume TEXT NOT NULL,page TEXT NOT NULL,ordinal INTEGER NOT NULL,payload BLOB NOT NULL,payloadSha256 TEXT NOT NULL,coverageJson TEXT NOT NULL,PRIMARY KEY(editionId,volume,page))',
    );
    db.execute(
      'CREATE TABLE fixed_page_font(editionId TEXT NOT NULL,name TEXT NOT NULL,sha256 TEXT NOT NULL CHECK(length(sha256)=64),boldName TEXT CHECK(boldName IS NULL OR boldName<>name),${legacyFonts ? 'data BLOB NOT NULL,' : ''}PRIMARY KEY(editionId,name))',
    );
    if (!legacyFonts) {
      db.execute(
        'CREATE TABLE fixed_page_font_data(sha256 TEXT NOT NULL PRIMARY KEY CHECK(length(sha256)=64),data BLOB NOT NULL)',
      );
    }
    for (final source in integratedTestSources) {
      db.execute('INSERT INTO book VALUES(?,?,?)', [
        source.$1,
        source.$2,
        source.$1 * 10,
      ]);
    }
    edition('rambam');
  }
  final bool legacyFonts;
  late final Directory directory;
  late final String path;
  late final Database db;

  /// האינדקס של סדר הקריאה, כמו בסכמה של הספרייה.
  void readOrderIndex() => db.execute(
    'CREATE INDEX idx_fixed_page_read_order ON fixed_page_page(editionId,volume,ordinal)',
  );

  /// [requiredRenderer] נכתב ל-`reviewedArtifact.requiredRenderer`; null משמיט אותו.
  /// [presentation] נכתב כמות שהוא, גם כשהוא פגום; null משמיט אותו.
  void edition(
    String id, {
    Map<String, String>? fonts,
    String? requiredRenderer = '0.9.0',
    int format = 1,
    String volume = integratedTestVolume,
    Object? presentation,
  }) {
    db.execute('INSERT INTO fixed_page_edition VALUES(?,?,?,?,?,?)', [
      id,
      id,
      format,
      jsonEncode({
        'recipe': {'generator': 'v1', 'fonts': ?fonts},
        'books': [101, 102, 103],
        'reviewedArtifact': {'requiredRenderer': ?requiredRenderer},
        'presentation': ?presentation,
      }),
      'input-1',
      'input-1',
    ]);
    for (final source in integratedTestSources) {
      db.execute('INSERT INTO fixed_page_dependency VALUES(?,?,?)', [
        id,
        source.$1,
        '${source.$1 * 10}',
      ]);
    }
    page(edition: id, volume: volume, format: format);
  }

  /// קובץ גופן של מהדורה, מוצמד ב-`recipe.fonts` כ-`<name>.<extension>`. [sha] מחליף
  /// את ה-SHA-256 האמיתי של [data], ו-[pin] את ההצמדה (ברירת המחדל: ה-SHA של השורה).
  void font(
    String name,
    Uint8List data, {
    String edition = 'rambam',
    String? boldName,
    String? sha,
    String? pin,
    String extension = 'ttf',
  }) {
    final hash = sha ?? sha256.convert(data).toString();
    db.execute(
      'INSERT INTO fixed_page_font VALUES(?,?,?,?${legacyFonts ? ',?' : ''})',
      [edition, name, hash, boldName, if (legacyFonts) data],
    );
    if (!legacyFonts) {
      db.execute('INSERT OR IGNORE INTO fixed_page_font_data VALUES(?,?)', [
        hash,
        data,
      ]);
    }
    final row = db.select(
      'SELECT recipeJson FROM fixed_page_edition WHERE id=?',
      [edition],
    ).single;
    final recipe = jsonDecode(row['recipeJson'] as String) as Map;
    ((recipe['recipe'] as Map)['fonts'] ??= {})['$name.$extension'] =
        pin ?? hash;
    db.execute('UPDATE fixed_page_edition SET recipeJson=? WHERE id=?', [
      jsonEncode(recipe),
      edition,
    ]);
  }

  /// בפורמט 2 כל ריצה מעוגנת לשורה 0 של מקורה, ונוספות ריצת רווח וריצה בלי מקור.
  Map<String, Object?> payload({
    String volume = integratedTestVolume,
    String page = 'א',
    int format = 1,
  }) => {
    'v': 1,
    'tract': volume,
    'page': page,
    if (format == 2)
      'srcs': [
        for (final (i, source) in integratedTestSources.indexed)
          {'ref': 'מקור $i', 'title': source.$2, 'lineIndex': 0},
      ],
    'w': 600,
    'h': 900,
    'boldEm': 1.0,
    'leadEm': 1.0,
    'els': [
      {
        'c': ['line', 't'],
        'r': 10,
        't': 10,
        'w': 80,
        'h': 5,
        'fs': 3,
        'runs': [
          if (format == 1)
            for (final source in integratedTestSources) [source.$3, <String>[]]
          else ...[
            for (final (i, source) in integratedTestSources.indexed)
              [
                source.$3,
                <String>[],
                [i, 0, source.$3.split(' ').length],
              ],
            [' ', <String>[]],
            ['כותרת', <String>[], null],
          ],
        ],
      },
    ],
  };

  /// פורמט 1: רשומה לכל ריצה; פורמט 2: רשימת המקורות של העמוד.
  List<Map<String, Object?>> coverage({int format = 1}) => [
    for (final (i, source) in integratedTestSources.indexed)
      if (format == 2)
        _coveredSource(source)
      else
        {
          'element': 0,
          'run': i,
          'textSha256': DafSourceCoverage.textHash(source.$3),
          'source': _coveredSource(source),
        },
  ];

  static const sourceKeys = [
    'bookId',
    'title',
    'firstLine',
    'lastLine',
    'contentSha256',
  ];

  static Map<String, Object?> _coveredSource((int, String, String) source) => {
    'bookId': source.$1,
    'title': source.$2,
    'firstLine': 0,
    'lastLine': 0,
    'contentSha256': DafSourceCoverage.textHash(
      jsonEncode([
        [0, source.$3],
      ]),
    ),
  };

  void page({
    String edition = 'rambam',
    String volume = integratedTestVolume,
    String page = 'א',
    int ordinal = 0,
    int format = 1,
  }) {
    final data = jsonEncode(
      payload(volume: volume, page: page, format: format),
    );
    db.execute('INSERT INTO fixed_page_page VALUES(?,?,?,?,?,?,?)', [
      edition,
      volume,
      page,
      ordinal,
      format == 2 ? frame(utf8.encode(data)) : data,
      DafSourceCoverage.textHash(data),
      jsonEncode(coverage(format: format)),
    ]);
  }

  static final lineDictionary = File(
    'test/fixtures/line_content_codec/dict.zdict',
  ).readAsBytesSync();

  /// מסגרת zstd של עמוד בפורמט 2, במילון השורות של המסד או ב-[dictionary].
  Uint8List frame(List<int> data, {Uint8List? dictionary}) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS zstd_dict(id INTEGER PRIMARY KEY,dict BLOB NOT NULL)',
    );
    db.execute('INSERT OR IGNORE INTO zstd_dict VALUES(1,?)', [lineDictionary]);
    return compressWithDictionary(
      openZstdForTests()!,
      Uint8List.fromList(data),
      dictionary ?? lineDictionary,
    );
  }

  IntegratedEagerIndex get index => readIntegratedPageIndex(path)!;
  Set<(int, String)> get sourceBooks => readIntegratedSourceBooks(path).books;
  DafPageRef get ref => index.pages.values.first.first;
  DafPage load(DafPageRef ref, {String? expectedHash}) => loadIntegratedPage(
    path,
    ref,
    expectedHash ??
        index.hashes[DafSourceCoverage.pageKey(ref.tract, ref.page)]!,
  );

  /// מחליף את גרסת המצייר שהמהדורות דורשות; null מוחק את הערך.
  void setRequiredRenderer(Object? version) => db.execute(
    version == null
        ? "UPDATE fixed_page_edition SET recipeJson=json_remove(recipeJson,'\$.reviewedArtifact.requiredRenderer')"
        : "UPDATE fixed_page_edition SET recipeJson=json_set(recipeJson,'\$.reviewedArtifact.requiredRenderer',?)",
    [?version],
  );

  void close() {
    db.dispose();
    directory.deleteSync(recursive: true);
  }
}

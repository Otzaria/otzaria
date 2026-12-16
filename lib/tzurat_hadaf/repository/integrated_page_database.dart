import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:otzaria/migration/database/line_content_codec.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../models/fixed_page_presentation.dart';
import 'daf_source_coverage.dart';
import 'talmud_daf_fonts.dart';

typedef IntegratedPageIndex = ({
  List<DafTract> tracts,
  Map<String, List<DafPageRef>> pages,
  DafSourceCoverage coverage,
  Map<String, String> hashes,
  Map<String, DafSquareFace> squareFaces,
  Map<String, String> editionTitles,
  Map<String, FixedPagePresentation> presentations,
  Map<String, Map<String, IntegratedFontFace>> fonts,
});

/// גופן שהמהדורה נושאת במסד, בשם שעמודיה מבקשים ב-`fonts`, עם קובץ ההדגשה שלו.
/// [boldSha256] הוא null כשקובץ ההדגשה שהוגדר חסר במהדורה או אינו מוצמד במתכון.
typedef IntegratedFontFace = ({
  String editionId,
  String name,
  String sha256,
  String? boldName,
  String? boldSha256,
});

const _readyEdition = r'''
  e.formatVersion IN (1,2) AND e.builtInputHash=e.inputHash
  AND EXISTS(SELECT 1 FROM fixed_page_dependency d WHERE d.editionId=e.id)
  AND (SELECT COUNT(*) FROM fixed_page_dependency d WHERE d.editionId=e.id)
    = json_array_length(e.recipeJson,'$.books')
  AND NOT EXISTS(SELECT 1 FROM json_each(e.recipeJson,'$.books') j
    WHERE NOT EXISTS(SELECT 1 FROM fixed_page_dependency d
      WHERE d.editionId=e.id AND d.bookId=j.value))
  AND NOT EXISTS(SELECT 1 FROM fixed_page_dependency d LEFT JOIN book b ON b.id=d.bookId
    WHERE d.editionId=e.id AND (b.id IS NULL OR b.contentHash=0
      OR CAST(b.contentHash AS TEXT)<>d.contentHash))
''';

const _requiredRenderer =
    r"json_extract(e.recipeJson,'$.reviewedArtifact.requiredRenderer') AS renderer";

/// השורה נקראה עם [_requiredRenderer]; ערך חסר, פגום או חדש מהמצייר הזה פוסל.
bool _rendererSupported(Row row) => switch (row['renderer']) {
  final String required => dafRendererSupports(required),
  _ => false,
};

/// המהדורות המוכנות שהמצייר תומך בהן, עם נתוני התצוגה של כל אחת.
Map<String, FixedPagePresentation> _supportedEditions(Database db) => {
  for (final row in db.select('''
    SELECT e.id,$_requiredRenderer,
      e.recipeJson->'\$.presentation' AS presentation,
      e.recipeJson->'\$.books' AS books
    FROM fixed_page_edition e WHERE $_readyEdition
  '''))
    if (_rendererSupported(row))
      row['id'] as String: FixedPagePresentation.parse(
        row['presentation'] as String?,
        books: row['books'] as String?,
      ),
};

void _requireSupported(Row row) {
  if (!_rendererSupported(row)) {
    throw StateError('Fixed-page edition needs a newer renderer');
  }
}

/// קובץ גופן ש-`recipe.fonts` של המהדורה מצמיד, בשם הקובץ וב-SHA של השורה [row].
String _pinnedFont(String row) =>
    '''
  EXISTS(SELECT 1 FROM json_each(e.recipeJson,'\$.recipe.fonts') p
    WHERE p.value=$row.sha256 AND p.key IN ($row.name||'.ttf',$row.name||'.otf'))
''';

/// הספרים שפתיחתם מציעה צורת דף, כ-(bookId, כותרת): ספרי המקור שמופיעים בעמודי
/// המהדורות המוכנות, ובמהדורה עם `primaryBooks` רק הספרים שבו.
/// הכיסוי נקרא ב-SQLite בלי לבנות את אינדקס העמודים.
Set<(int, String)> readIntegratedSourceBooks(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    db.execute('BEGIN');
    if (db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='fixed_page_edition'",
        )
        .isEmpty) {
      return const {};
    }
    final supported = _supportedEditions(db);
    if (supported.isEmpty) return const {};

    const supportedPages = r'''
      FROM json_each(?) s CROSS JOIN fixed_page_edition e ON e.id=s.value
      CROSS JOIN fixed_page_page p ON p.editionId=e.id
    ''';
    final editions = [jsonEncode(supported.keys.toList())];
    if (db.select('''
      SELECT 1 $supportedPages
      GROUP BY p.editionId,p.volume
      HAVING MIN(p.ordinal)<>0 OR MAX(p.ordinal)<>COUNT(*)-1
        OR COUNT(DISTINCT p.ordinal)<>COUNT(*)
        OR MAX(typeof(p.ordinal)<>'integer')
      LIMIT 1
    ''', editions).isNotEmpty) {
      throw StateError('Fixed-page order is not contiguous and unique');
    }

    // ספר מהמתכון שאינו מופיע באף עמוד אינו נחשב; כיסוי פגום פוסל את הטעינה.
    // בפורמט 2 כל רשומה היא המקור עצמו, ובפורמט 1 המקור הוא `source` של ריצה.
    const src = r"(CASE e.formatVersion WHEN 2 THEN '$' ELSE '$.source' END)";
    final books = <(int, String)>{};
    for (final row in db.select('''
      SELECT DISTINCT e.id AS editionId,
        json_extract(c.value,$src||'.bookId') AS bookId,
        json_extract(c.value,$src||'.title') AS title,
        CASE
          WHEN c.type<>'object' THEN 1
          WHEN e.formatVersion=1 AND (json_type(c.value,'\$.element') IS NOT 'integer'
            OR json_type(c.value,'\$.run') IS NOT 'integer'
            OR json_type(c.value,'\$.textSha256') IS NOT 'text') THEN 1
          WHEN e.formatVersion=1
            AND COALESCE(json_type(c.value,'\$.source'),'null')='null' THEN 0
          ELSE json_type(c.value,$src||'.bookId') IS NOT 'integer'
            OR json_type(c.value,$src||'.title') IS NOT 'text'
            OR json_type(c.value,$src||'.firstLine') IS NOT 'integer'
            OR json_type(c.value,$src||'.lastLine') IS NOT 'integer'
            OR json_type(c.value,$src||'.contentSha256') IS NOT 'text'
        END AS invalid
      $supportedPages
      CROSS JOIN jsonb_each(CASE WHEN json_valid(p.coverageJson)
        AND json_type(p.coverageJson)='array' THEN p.coverageJson ELSE '[null]' END) c
    ''', editions)) {
      if (row['invalid'] == 1) {
        throw StateError('Invalid fixed-page coverage');
      }
      final bookId = row['bookId'] as int?;
      if (bookId != null && supported[row['editionId']]!.isPrimary(bookId)) {
        books.add((bookId, row['title'] as String));
      }
    }
    return books;
  } finally {
    db.dispose();
  }
}

/// קובץ הספרייה נפתח לזמן השאילתה בלבד, כדי לא לחסום החלפת ספרייה ב-Windows.
IntegratedPageIndex? readIntegratedPageIndex(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    // העמודים והגופנים נקראים מאותה תמונת מצב.
    db.execute('BEGIN');
    if (db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='fixed_page_edition'",
        )
        .isEmpty) {
      return null;
    }
    final records = <String, List<DafCoveredRun>>{};
    final anchored = <String, List<DafCoveredSource>>{};
    final pages = <String, List<DafPageRef>>{};
    final hashes = <String, String>{};
    // בדיקת התלויות והגופן פעם אחת לכל מהדורה, באותה תמונת מצב של העמודים.
    final rows = db.select('''
      WITH ready AS MATERIALIZED (
        SELECT e.id, e.title, e.formatVersion, EXISTS(
          SELECT 1 FROM json_each(e.recipeJson,'\$.recipe.fonts') f
          WHERE f.key LIKE 'FrankRuehlCLM%'
        ) AS frankRuehl
        FROM fixed_page_edition e WHERE $_readyEdition
      )
      SELECT p.editionId,p.volume,p.page,p.ordinal,p.payloadSha256,p.coverageJson,
        e.frankRuehl, e.title, e.formatVersion
      FROM fixed_page_page p JOIN ready e ON e.id=p.editionId
      ORDER BY p.editionId,p.volume,p.ordinal
    ''');
    final squareFaces = <String, DafSquareFace>{};
    final supported = _supportedEditions(db);
    final editionTitles = <String, String>{};
    final presentations = <String, FixedPagePresentation>{};
    for (final row in rows) {
      final presentation = supported[row['editionId']];
      if (presentation == null) continue;
      final tract = jsonEncode([row['editionId'], row['volume']]);
      editionTitles[tract] = row['title'] as String;
      presentations[tract] = presentation;
      if (row['frankRuehl'] == 1) {
        squareFaces[tract] = DafSquareFace.frankRuehl;
      }
      final page = row['page'] as String;
      if (row['ordinal'] != (pages[tract]?.length ?? 0)) {
        throw StateError('Fixed-page order is not contiguous and unique');
      }
      final key = DafSourceCoverage.pageKey(tract, page);
      _readCoverage(row, key, records, anchored);
      hashes[key] = row['payloadSha256'] as String;
      (pages[tract] ??= []).add(DafPageRef(tract, page, row['ordinal'] as int));
    }
    final editionFonts = _editionFonts(db, supported.keys.toSet());
    return (
      tracts: [
        for (final entry in pages.entries.indexed)
          DafTract(entry.$2.key, entry.$1, entry.$2.value.length),
      ],
      pages: pages,
      coverage: DafSourceCoverage(records, anchored: anchored),
      hashes: hashes,
      squareFaces: squareFaces,
      editionTitles: editionTitles,
      presentations: presentations,
      fonts: {
        for (final tract in pages.keys)
          tract: ?editionFonts[(jsonDecode(tract) as List).first],
      },
    );
  } finally {
    // הסגירה מבטלת את טרנזקציית הקריאה; אין מה לאשר.
    db.dispose();
  }
}

/// הגופנים של המהדורות המוכנות, בלי הקבצים עצמם; ספרייה בלי הטבלה: אין גופנים.
/// שורה שה-SHA שלה אינו מוצמד במתכון אינה נמסרת, גם לא כקובץ הדגשה.
Map<String, Map<String, IntegratedFontFace>> _editionFonts(
  Database db,
  Set<String> supported,
) {
  if (db
      .select(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='fixed_page_font'",
      )
      .isEmpty) {
    return const {};
  }
  final result = <String, Map<String, IntegratedFontFace>>{};
  for (final row in db.select('''
    SELECT f.editionId,f.name,f.sha256,f.boldName,b.sha256 AS boldSha256
    FROM fixed_page_font f
    JOIN fixed_page_edition e ON e.id=f.editionId
    LEFT JOIN fixed_page_font b
      ON b.editionId=f.editionId AND b.name=f.boldName AND ${_pinnedFont('b')}
    WHERE $_readyEdition AND ${_pinnedFont('f')}
  ''')) {
    final edition = row['editionId'] as String;
    if (!supported.contains(edition)) continue;
    final name = row['name'] as String;
    (result[edition] ??= {})[name] = (
      editionId: edition,
      name: name,
      sha256: row['sha256'] as String,
      boldName: row['boldName'] as String?,
      boldSha256: row['boldSha256'] as String?,
    );
  }
  return result;
}

/// קובץ גופן של מהדורה, אחרי אימות ה-SHA-256 מול [expectedSha256].
Uint8List loadIntegratedFont(
  String path,
  String editionId,
  String name,
  String expectedSha256,
) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    db.execute('BEGIN');
    final shared = db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='fixed_page_font_data'",
        )
        .isNotEmpty;
    final rows = db.select(
      '''
      SELECT ${shared ? 'd' : 'f'}.data,$_requiredRenderer FROM fixed_page_font f
      JOIN fixed_page_edition e ON e.id=f.editionId
      ${shared ? 'JOIN fixed_page_font_data d ON d.sha256=f.sha256' : ''}
      WHERE f.editionId=? AND f.name=? AND f.sha256=? AND $_readyEdition
        AND ${_pinnedFont('f')}
    ''',
      [editionId, name, expectedSha256],
    );
    if (rows.length != 1) {
      throw StateError('Fixed-page font changed during reading');
    }
    _requireSupported(rows.single);
    final data = rows.single['data'] as Uint8List;
    if (sha256.convert(data).toString() != expectedSha256) {
      throw StateError('Fixed-page font hash mismatch');
    }
    return data;
  } finally {
    db.dispose();
  }
}

/// פורמט 1: רשומה לכל ריצה; פורמט 2: רשימת המקורות של העמוד, והריצות מעוגנות בו.
void _readCoverage(
  Row row,
  String key,
  Map<String, List<DafCoveredRun>> records,
  Map<String, List<DafCoveredSource>> anchored,
) {
  final values = jsonDecode(row['coverageJson'] as String) as List;
  if (row['formatVersion'] == 2) {
    anchored[key] = [for (final raw in values) _coveredSource(raw as Map)];
  } else {
    records[key] = [
      for (final raw in values)
        _coveredRun((raw as Map).cast<String, dynamic>()),
    ];
  }
}

DafCoveredRun _coveredRun(Map<String, dynamic> value) {
  final raw = value['source'] as Map?;
  return DafCoveredRun(
    value['element'] as int,
    value['run'] as int,
    value['textSha256'] as String,
    reviewedUnrestricted: value['reviewedUnrestricted'] == true,
    source: raw == null ? null : _coveredSource(raw),
  );
}

DafCoveredSource _coveredSource(Map raw) => DafCoveredSource(
  raw['bookId'] as int,
  raw['title'] as String,
  raw['firstLine'] as int,
  raw['lastLine'] as int,
  raw['contentSha256'] as String,
);

DafPage loadIntegratedPage(String path, DafPageRef ref, String expectedHash) {
  final identity = jsonDecode(ref.tract) as List;
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    db.execute('BEGIN');
    final rows = db.select(
      '''
      SELECT p.payload,p.payloadSha256,p.coverageJson,e.formatVersion,
        $_requiredRenderer
      FROM fixed_page_page p
      JOIN fixed_page_edition e ON e.id=p.editionId
      WHERE p.editionId=? AND p.volume=? AND p.page=?
        AND $_readyEdition
    ''',
      [identity[0], identity[1], ref.page],
    );
    if (rows.length != 1 || rows.single['payloadSha256'] != expectedHash) {
      throw StateError('Fixed-page edition changed during reading');
    }
    _requireSupported(rows.single);
    final row = rows.single;
    // בפורמט 2 החתימה היא של הבתים המפוענחים, ומילון חסר ב-zstd_dict נדחה.
    final String json;
    switch ((row['formatVersion'], row['payload'])) {
      case (1, final String text):
        if (DafSourceCoverage.textHash(text) != expectedHash) {
          throw StateError('Fixed-page payload hash mismatch');
        }
        json = text;
      case (2, final Uint8List frame):
        final bytes = LineContentCodec.of(db).bytes(frame);
        if (sha256.convert(bytes).toString() != expectedHash) {
          throw StateError('Fixed-page payload hash mismatch');
        }
        json = utf8.decode(bytes);
      default:
        throw StateError('Fixed-page payload does not match its format');
    }
    final value = jsonDecode(json) as Map<String, dynamic>;
    if (value['tract'] != identity[1] || value['page'] != ref.page) {
      throw StateError('Fixed-page payload identity mismatch');
    }
    value['tract'] = ref.tract;
    final page = DafPage.fromJson(value);
    if (row['formatVersion'] == 2) DafSourceCoverage.requireAnchoredRuns(value);
    final records = <String, List<DafCoveredRun>>{};
    final anchored = <String, List<DafCoveredSource>>{};
    _readCoverage(
      row,
      DafSourceCoverage.pageKey(ref.tract, ref.page),
      records,
      anchored,
    );
    DafSourceCoverage(records, anchored: anchored).verify(page);
    return page;
  } finally {
    db.dispose();
  }
}

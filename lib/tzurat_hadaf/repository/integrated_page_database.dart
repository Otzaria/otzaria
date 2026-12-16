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
  Map<String, String> invalidEditions,
});

/// הספרים שפתיחתם מציעה צורת דף, כ-(bookId, כותרת), והמהדורות הפגומות שהוסתרו.
typedef IntegratedSourceBooks = ({
  Set<(int, String)> books,
  Map<String, String> invalidEditions,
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

/// המתכון, או NULL כשאינו JSON: חילוץ ישיר ממנו היה מכשיל את השאילתה לכל המהדורות.
const _recipe = 'CASE WHEN json_valid(e.recipeJson) THEN e.recipeJson END';

const _currentEdition =
    'e.formatVersion IN (1,2) AND e.builtInputHash=e.inputHash';

const _readyEdition =
    '''
  $_currentEdition
  AND EXISTS(SELECT 1 FROM fixed_page_dependency d WHERE d.editionId=e.id)
  AND (SELECT COUNT(*) FROM fixed_page_dependency d WHERE d.editionId=e.id)
    = json_array_length($_recipe,'\$.books')
  AND NOT EXISTS(SELECT 1 FROM json_each($_recipe,'\$.books') j
    WHERE NOT EXISTS(SELECT 1 FROM fixed_page_dependency d
      WHERE d.editionId=e.id AND d.bookId=j.value))
  AND NOT EXISTS(SELECT 1 FROM fixed_page_dependency d LEFT JOIN book b ON b.id=d.bookId
    WHERE d.editionId=e.id AND (b.id IS NULL OR b.contentHash=0
      OR CAST(b.contentHash AS TEXT)<>d.contentHash))
''';

const _requiredRenderer =
    "json_extract($_recipe,'\$.reviewedArtifact.requiredRenderer') AS renderer";

/// השורה נקראה עם [_requiredRenderer]; ערך חסר, פגום או חדש מהמצייר הזה פוסל.
bool _rendererSupported(Row row) => switch (row['renderer']) {
  final String required => dafRendererSupports(required),
  _ => false,
};

/// מהדורה מוכנה שהמצייר תומך בה, עם מה שהמתכון קובע לקורא.
typedef _Edition = ({
  String id,
  String title,
  int format,
  bool frankRuehl,
  FixedPagePresentation presentation,
});

/// המהדורות המוכנות שהמצייר תומך בהן וסדר עמודיהן תקין, לפי המזהה. כל השאר אינן
/// נקראות יותר; הפגומות שבהן נוספות ל-[invalid] עם הסיבה.
List<_Edition> _supportedEditions(Database db, Map<String, String> invalid) {
  for (final row in db.select('''
    SELECT e.id FROM fixed_page_edition e
    WHERE $_currentEdition AND json_type($_recipe,'\$.books') IS NOT 'array'
  ''')) {
    invalid[row['id'] as String] = 'Invalid fixed-page recipe';
  }
  final editions = <_Edition>[];
  for (final row in db.select('''
    SELECT e.id,e.title,e.formatVersion,$_requiredRenderer,
      ($_recipe)->'\$.presentation' AS presentation,
      ($_recipe)->'\$.books' AS books,
      EXISTS(SELECT 1 FROM json_each($_recipe,'\$.recipe.fonts') f
        WHERE f.key LIKE 'FrankRuehlCLM%') AS frankRuehl
    FROM fixed_page_edition e WHERE $_readyEdition ORDER BY e.id
  ''')) {
    if (!_rendererSupported(row)) continue;
    final id = row['id'] as String;
    final title = row['title'];
    if (title is! String || !_hasValidPageRows(db, id)) {
      invalid[id] = 'Invalid fixed-page order or column types';
      continue;
    }
    editions.add((
      id: id,
      title: title,
      format: row['formatVersion'] as int,
      frankRuehl: row['frankRuehl'] == 1,
      presentation: FixedPagePresentation.parse(
        row['presentation'] as String?,
        books: row['books'] as String?,
      ),
    ));
  }
  return editions;
}

/// בכל כרך של המהדורה המספרים הסידוריים הם 0 עד מספר העמודים פחות 1, ועמודות
/// הטקסט שהאינדקס קורא הן טקסט.
bool _hasValidPageRows(Database db, String editionId) => db
    .select(
      '''
      SELECT 1 FROM fixed_page_page p WHERE p.editionId=?
      GROUP BY p.volume
      HAVING MIN(p.ordinal)<>0 OR MAX(p.ordinal)<>COUNT(*)-1
        OR COUNT(DISTINCT p.ordinal)<>COUNT(*)
        OR MAX(typeof(p.ordinal)<>'integer' OR typeof(p.volume)<>'text'
          OR typeof(p.page)<>'text'
          OR typeof(p.payloadSha256)<>'text' OR typeof(p.coverageJson)<>'text')
      LIMIT 1
    ''',
      [editionId],
    )
    .isEmpty;

void _requireSupported(Row row) {
  if (!_rendererSupported(row)) {
    throw StateError('Fixed-page edition needs a newer renderer');
  }
}

/// קובץ גופן ש-`recipe.fonts` של המהדורה מצמיד, בשם הקובץ וב-SHA של השורה [row].
String _pinnedFont(String row) =>
    '''
  EXISTS(SELECT 1 FROM json_each($_recipe,'\$.recipe.fonts') p
    WHERE p.value=$row.sha256 AND p.key IN ($row.name||'.ttf',$row.name||'.otf'))
''';

/// הספרים שפתיחתם מציעה צורת דף: ספרי המקור שמופיעים בעמודי המהדורות המוכנות,
/// ובמהדורה עם `primaryBooks` רק הספרים שבו.
/// הכיסוי נקרא ב-SQLite בלי לבנות את אינדקס העמודים, ונבדק באותם כללים של
/// [_readCoverage]: מהדורה שהאינדקס מסתיר אינה מוצעת גם כאן.
IntegratedSourceBooks readIntegratedSourceBooks(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    db.execute('BEGIN');
    final books = <(int, String)>{};
    final invalid = <String, String>{};
    if (db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='fixed_page_edition'",
        )
        .isEmpty) {
      return (books: books, invalidEditions: invalid);
    }
    for (final edition in _supportedEditions(db, invalid)) {
      // ספר מהמתכון שאינו מופיע באף עמוד אינו נחשב.
      final rows = db.select(_sourceBooksQuery(edition.format), [edition.id]);
      if (rows.any((row) => row['invalid'] == 1 || row['bookId'] is! int?)) {
        invalid[edition.id] = _invalidCoverage;
        continue;
      }
      for (final row in rows) {
        final bookId = row['bookId'] as int?;
        if (bookId != null && edition.presentation.isPrimary(bookId)) {
          books.add((bookId, row['title'] as String));
        }
      }
    }
    return (books: books, invalidEditions: invalid);
  } finally {
    db.dispose();
  }
}

const _invalidCoverage = 'Invalid fixed-page coverage';

/// ספרי הכיסוי של מהדורה אחת, וסימון של רשומה פגומה. `typeof` פוסל מספר שלם שחורג
/// מ-64 ביט: `json_type` שלו `integer`, אבל ערכו, כמו ב-Dart, מספר עשרוני.
/// בפורמט 2 כל רשומה היא המקור עצמו, ובפורמט 1 המקור הוא `source` של ריצה.
/// שדות נקראים רק מאובייקט: חילוץ ממחרוזת שאינה JSON מכשיל את השאילתה.
String _sourceBooksQuery(int format) {
  final src = format == 2 ? r'$' : r'$.source';
  final run = format == 2
      ? ''
      : r'''
        WHEN json_type(c.value,'$.element') IS NOT 'integer'
          OR json_type(c.value,'$.run') IS NOT 'integer'
          OR typeof(json_extract(c.value,'$.element'))<>'integer'
          OR typeof(json_extract(c.value,'$.run'))<>'integer'
          OR json_type(c.value,'$.textSha256') IS NOT 'text' THEN 1
        WHEN COALESCE(json_type(c.value,'$.source'),'null')='null' THEN 0''';
  const record = "CASE WHEN c.type='object' THEN c.value END";
  return '''
    SELECT DISTINCT json_extract($record,'$src.bookId') AS bookId,
      json_extract($record,'$src.title') AS title,
      CASE
        WHEN c.type<>'object' THEN 1$run
        ELSE json_type(c.value,'$src.bookId') IS NOT 'integer'
          OR json_type(c.value,'$src.title') IS NOT 'text'
          OR json_type(c.value,'$src.firstLine') IS NOT 'integer'
          OR json_type(c.value,'$src.lastLine') IS NOT 'integer'
          OR json_type(c.value,'$src.contentSha256') IS NOT 'text'
          OR typeof(json_extract(c.value,'$src.firstLine'))<>'integer'
          OR typeof(json_extract(c.value,'$src.lastLine'))<>'integer'
      END AS invalid
    FROM fixed_page_page p
    CROSS JOIN jsonb_each(CASE WHEN json_valid(p.coverageJson)
      AND json_type(p.coverageJson)='array' THEN p.coverageJson ELSE '[null]' END) c
    WHERE p.editionId=?
  ''';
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
    final squareFaces = <String, DafSquareFace>{};
    final editionTitles = <String, String>{};
    final presentations = <String, FixedPagePresentation>{};
    final invalid = <String, String>{};
    final valid = <String>{};
    for (final edition in _supportedEditions(db, invalid)) {
      final rows = db.select(
        '''
        SELECT volume,page,ordinal,payloadSha256,coverageJson
        FROM fixed_page_page WHERE editionId=? ORDER BY volume,ordinal
      ''',
        [edition.id],
      );
      final editionRecords = <String, List<DafCoveredRun>>{};
      final editionAnchored = <String, List<DafCoveredSource>>{};
      final refs = <DafPageRef>[];
      try {
        for (final row in rows) {
          final ref = DafPageRef(
            jsonEncode([edition.id, row['volume']]),
            row['page'] as String,
            row['ordinal'] as int,
          );
          refs.add(ref);
          _readCoverage(
            edition.format,
            row['coverageJson'] as String,
            DafSourceCoverage.pageKey(ref.tract, ref.page),
            editionRecords,
            editionAnchored,
          );
        }
      } on FormatException {
        invalid[edition.id] = _invalidCoverage;
        continue;
      }
      valid.add(edition.id);
      records.addAll(editionRecords);
      anchored.addAll(editionAnchored);
      for (final (i, ref) in refs.indexed) {
        final tract = ref.tract;
        (pages[tract] ??= []).add(ref);
        hashes[DafSourceCoverage.pageKey(tract, ref.page)] =
            rows[i]['payloadSha256'] as String;
        editionTitles[tract] = edition.title;
        presentations[tract] = edition.presentation;
        if (edition.frankRuehl) squareFaces[tract] = DafSquareFace.frankRuehl;
      }
    }
    final editionFonts = _editionFonts(db, valid);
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
      invalidEditions: invalid,
    );
  } finally {
    // הסגירה מבטלת את טרנזקציית הקריאה; אין מה לאשר.
    db.dispose();
  }
}

/// הגופנים של המהדורות [editions], בלי הקבצים עצמם; ספרייה בלי הטבלה: אין גופנים.
/// שורה שה-SHA שלה אינו מוצמד במתכון אינה נמסרת, גם לא כקובץ הדגשה.
Map<String, Map<String, IntegratedFontFace>> _editionFonts(
  Database db,
  Set<String> editions,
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
    WHERE ${_pinnedFont('f')}
  ''')) {
    final edition = row['editionId'] as String;
    if (!editions.contains(edition)) continue;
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
/// זורק [FormatException] על מבנה פגום; [_sourceBooksQuery] פוסל את אותם מבנים.
void _readCoverage(
  int format,
  String coverageJson,
  String key,
  Map<String, List<DafCoveredRun>> records,
  Map<String, List<DafCoveredSource>> anchored,
) {
  final values = jsonDecode(coverageJson);
  if (values is! List) throw const FormatException(_invalidCoverage);
  if (format == 2) {
    anchored[key] = [for (final raw in values) _coveredSource(raw)];
  } else {
    records[key] = [for (final raw in values) _coveredRun(raw)];
  }
}

DafCoveredRun _coveredRun(Object? raw) => switch (raw) {
  {
    'element': final int element,
    'run': final int run,
    'textSha256': final String textSha256,
  } =>
    DafCoveredRun(
      element,
      run,
      textSha256,
      reviewedUnrestricted: raw['reviewedUnrestricted'] == true,
      source: raw['source'] == null ? null : _coveredSource(raw['source']),
    ),
  _ => throw const FormatException(_invalidCoverage),
};

DafCoveredSource _coveredSource(Object? raw) => switch (raw) {
  {
    'bookId': final int bookId,
    'title': final String title,
    'firstLine': final int firstLine,
    'lastLine': final int lastLine,
    'contentSha256': final String contentSha256,
  } =>
    DafCoveredSource(bookId, title, firstLine, lastLine, contentSha256),
  _ => throw const FormatException(_invalidCoverage),
};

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
      row['formatVersion'] as int,
      row['coverageJson'] as String,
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

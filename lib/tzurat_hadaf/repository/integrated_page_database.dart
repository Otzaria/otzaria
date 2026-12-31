import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:otzaria/migration/database/line_content_codec.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../models/fixed_page_presentation.dart';
import 'daf_source_coverage.dart';
import 'talmud_daf_fonts.dart';

/// אינדקס העמודים של המהדורות, בלי הכיסוי: מקורות כל מהדורה נקראים לפי הצורך.
typedef IntegratedPageIndex = ({
  List<DafTract> tracts,
  Map<String, List<DafPageRef>> pages,
  Map<String, IntegratedEdition> editions,
  Map<String, DafSquareFace> squareFaces,
  Map<String, String> editionTitles,
  Map<String, FixedPagePresentation> presentations,
  Map<String, Map<String, IntegratedFontFace>> fonts,
  Map<String, String> invalidEditions,
});

/// [books]: ספרי המקור של המהדורה מ-`fixed_page_source_book`; null בספרייה בלעדיה.
typedef IntegratedEdition = ({int format, Set<int>? books});

/// האינדקס עם הכיסוי של כל המהדורות וחתימות העמודים, כמו שנקרא לפני הקריאה העצלה.
typedef IntegratedEagerIndex = ({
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

/// עמוד שנקרא ואומת, עם רשומות הריצות שאומת מולן; [sources] — רשימת המקורות של
/// עמוד בפורמט 2 כשהיא נקראה מהשורה עצמה.
typedef LoadedIntegratedPage = ({
  DafPage page,
  List<DafCoveredRun> records,
  List<DafCoveredSource>? sources,
});

/// הספרים שפתיחתם מציעה צורת דף, כ-(bookId, כותרת), והמהדורות הפגומות שהוסתרו.
typedef IntegratedSourceBooks = ({
  Set<(int, String)> books,
  Map<String, Set<(int, String)>> booksByEdition,
  Map<String, String> invalidEditions,
  // קבוצת המהדורות של ספר, לספרים שהמהדורה שלהם מוצגת בקבוצה.
  Map<(int, String), String> groups,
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
  List<_PageRow> pages,
});

typedef _PageRow = ({String volume, String page, int ordinal});

/// המהדורות המוכנות שהמצייר תומך בהן וסדר עמודיהן תקין, לפי המזהה. כל השאר אינן
/// נקראות יותר; הפגומות שבהן נוספות ל-[invalid] עם הסיבה.
List<_Edition> _supportedEditions(
  IntegratedConnection db,
  Map<String, String> invalid,
) {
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
    List<_PageRow>? pages;
    try {
      if (title is String) pages = _pageRows(db, id);
    } on FormatException {
      // sqlite3 מפענח את מפתחות הטקסט כ-UTF-8 בזמן הקריאה.
    }
    if (title is! String || pages == null) {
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
      pages: pages,
    ));
  }
  return editions;
}

/// עמודי המהדורה לפי הסדר, או null כשעמודת מפתח אינה טקסט או שהמספרים בכרך אינם
/// 0, 1, 2... כל שאילתה נענית מאינדקס אחד; עמודה נוספת תקרא את שורות התוכן מהדיסק.
List<_PageRow>? _pageRows(IntegratedConnection db, String editionId) {
  final names = <int, String>{};
  for (final row in db.select(
    'SELECT rowid AS id,page FROM fixed_page_page WHERE editionId=?',
    [editionId],
  )) {
    final page = row['page'];
    if (page is! String) return null;
    names[row['id'] as int] = page;
  }
  final rows = <_PageRow>[];
  for (final row in db.select(
    '''
      SELECT rowid AS id,volume,ordinal FROM fixed_page_page
      WHERE editionId=? ORDER BY volume,ordinal
    ''',
    [editionId],
  )) {
    final volume = row['volume'];
    final expected = rows.isNotEmpty && rows.last.volume == volume
        ? rows.last.ordinal + 1
        : 0;
    final ordinal = row['ordinal'];
    if (volume is! String || ordinal is! int || ordinal != expected) {
      return null;
    }
    rows.add((volume: volume, page: names[row['id']]!, ordinal: ordinal));
  }
  return rows;
}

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

/// חיבור קריאה ל-seforim.db. [persistent]: חיבור של קורא מתמשך, ששומר את
/// המשפטים המוכנים לאורך חייו.
class IntegratedConnection {
  IntegratedConnection(this.db, {this.persistent = false});

  /// פותח את [path] לקריאה בלבד.
  factory IntegratedConnection.open(String path, {bool persistent = false}) =>
      IntegratedConnection(
        sqlite3.open(path, mode: OpenMode.readOnly),
        persistent: persistent,
      );

  final Database db;
  final bool persistent;
  final _statements = <String, PreparedStatement>{};
  final _tables = <String, bool>{};

  ResultSet select(String sql, [List<Object?> parameters = const []]) {
    if (!persistent) return db.select(sql, parameters);
    final statement = _statements[sql] ??= db.prepare(sql, persistent: true);
    try {
      return statement.select(parameters);
    } on FormatException {
      // פענוח טקסט יכול להיכשל לפני שהשאילתה משחררת את נעילת הקריאה.
      statement.reset();
      rethrow;
    }
  }

  bool hasTable(String name) => _tables[name] ??= db.select(
    "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",
    [name],
  ).isNotEmpty;

  /// קריאה אחת מתמונת מצב אחת של המסד.
  T read<T>(T Function() action) {
    db.execute('BEGIN');
    try {
      return action();
    } finally {
      // אין מה לאשר בטרנזקציית קריאה.
      db.execute('ROLLBACK');
    }
  }

  /// מספר הגרסה של הנתונים בחיבור; משתנה כשחיבור אחר כותב למסד.
  int get dataVersion => select('PRAGMA data_version').first.columnAt(0) as int;

  void close() {
    for (final statement in _statements.values) {
      statement.close();
    }
    _statements.clear();
    db.close();
  }
}

T _withConnection<T>(String path, T Function(IntegratedConnection db) action) {
  final db = IntegratedConnection.open(path);
  try {
    return db.read(() => action(db));
  } finally {
    db.close();
  }
}

/// הספרים שפתיחתם מציעה צורת דף: ספרי המקור שמופיעים בעמודי המהדורות המוכנות,
/// ובמהדורה עם `primaryBooks` רק הספרים שבו.
IntegratedSourceBooks readIntegratedSourceBooks(String path) =>
    _withConnection(path, readIntegratedSourceBooksFrom);

/// בספרייה עם `fixed_page_source_book` הספרים נקראים ממנה; בלעדיה הכיסוי נקרא
/// ב-SQLite ונבדק באותם כללים של [_readCoverage], כך שמהדורה פגומה אינה מוצעת.
IntegratedSourceBooks readIntegratedSourceBooksFrom(IntegratedConnection db) {
  final booksByEdition = <String, Set<(int, String)>>{};
  final invalid = <String, String>{};
  final groups = <(int, String), String>{};
  if (!db.hasTable('fixed_page_edition')) {
    return (
      books: const {},
      booksByEdition: const {},
      invalidEditions: invalid,
      groups: groups,
    );
  }
  final listed = db.hasTable('fixed_page_source_book');
  for (final edition in _supportedEditions(db, invalid)) {
    final books = booksByEdition[edition.id] = {};
    void add(int bookId, String title) {
      if (!edition.presentation.isPrimary(bookId)) return;
      final book = (bookId, title);
      books.add(book);
      if (edition.presentation.group?.id case final group?) {
        groups[book] = group;
      }
    }

    if (listed) {
      for (final row in db.select(_listedSourceBooks, [edition.id])) {
        add(row['bookId'] as int, row['title'] as String);
      }
      continue;
    }
    // ספר מהמתכון שאינו מופיע באף עמוד אינו נחשב.
    final rows = db.select(_sourceBooksQuery(edition.format), [edition.id]);
    if (rows.any((row) => row['invalid'] == 1 || row['bookId'] is! int?)) {
      invalid[edition.id] = _invalidCoverage;
      continue;
    }
    for (final row in rows) {
      final bookId = row['bookId'] as int?;
      if (bookId != null) add(bookId, row['title'] as String);
    }
  }
  return (
    books: booksByEdition.values.expand((books) => books).toSet(),
    booksByEdition: booksByEdition,
    invalidEditions: invalid,
    groups: groups,
  );
}

const _listedSourceBooks = '''
  SELECT s.bookId AS bookId,b.title AS title FROM fixed_page_source_book s
  JOIN book b ON b.id=s.bookId WHERE s.editionId=?
''';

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
    CROSS JOIN jsonb_each(CASE WHEN typeof(p.coverageJson)='text'
      AND json_valid(p.coverageJson)
      AND json_type(p.coverageJson)='array' THEN p.coverageJson ELSE '[null]' END) c
    WHERE p.editionId=?
  ''';
}

/// האינדקס בחיבור זמני, עם הכיסוי של כל המהדורות וחתימות העמודים.
IntegratedEagerIndex? readIntegratedPageIndex(String path) =>
    _withConnection(path, (db) {
      final index = readIntegratedIndexFrom(db);
      if (index == null) return null;
      final invalid = {...index.invalidEditions};
      final anchored = <String, List<DafCoveredSource>>{};
      final records = <String, List<DafCoveredRun>>{};
      final hashes = <String, String>{};
      final valid = <String>{};
      for (final MapEntry(key: id, value: edition) in index.editions.entries) {
        try {
          final editionRecords = <String, List<DafCoveredRun>>{};
          final editionAnchored = <String, List<DafCoveredSource>>{};
          for (final row in db.select(
            'SELECT volume,page,payloadSha256,coverageJson FROM fixed_page_page WHERE editionId=?',
            [id],
          )) {
            final key = DafSourceCoverage.pageKey(
              jsonEncode([id, row['volume']]),
              row['page'] as String,
            );
            final hash = row['payloadSha256'];
            if (hash is! String) throw const FormatException(_invalidCoverage);
            hashes[key] = hash;
            _readCoverage(
              edition.format,
              row['coverageJson'],
              key,
              editionRecords,
              editionAnchored,
            );
          }
          records.addAll(editionRecords);
          anchored.addAll(editionAnchored);
          valid.add(id);
        } on FormatException {
          invalid[id] = _invalidCoverage;
        }
      }
      bool kept(String tract) => valid.contains(jsonDecode(tract)[0]);
      final pages = {
        for (final MapEntry(:key, :value) in index.pages.entries)
          if (kept(key)) key: value,
      };
      return (
        tracts: [
          for (final (i, entry) in pages.entries.indexed)
            DafTract(entry.key, i, entry.value.length),
        ],
        pages: pages,
        coverage: DafSourceCoverage(records, anchored: anchored),
        hashes: {
          for (final MapEntry(:key, :value) in hashes.entries)
            if (kept((jsonDecode(key) as List).first as String)) key: value,
        },
        squareFaces: index.squareFaces,
        editionTitles: index.editionTitles,
        presentations: index.presentations,
        fonts: index.fonts,
        invalidEditions: invalid,
      );
    });

/// אינדקס העמודים והגופנים מתמונת המצב של [db], בלי הכיסוי ובלי לעבור על תוכן
/// העמודים; null בספרייה בלי מהדורות.
IntegratedPageIndex? readIntegratedIndexFrom(IntegratedConnection db) {
  if (!db.hasTable('fixed_page_edition')) return null;
  final listed = db.hasTable('fixed_page_source_book');
  final pages = <String, List<DafPageRef>>{};
  final editions = <String, IntegratedEdition>{};
  final squareFaces = <String, DafSquareFace>{};
  final editionTitles = <String, String>{};
  final presentations = <String, FixedPagePresentation>{};
  final invalid = <String, String>{};
  for (final edition in _supportedEditions(db, invalid)) {
    editions[edition.id] = (
      format: edition.format,
      books: listed
          ? {
              for (final row in db.select(
                'SELECT bookId FROM fixed_page_source_book WHERE editionId=?',
                [edition.id],
              ))
                row['bookId'] as int,
            }
          : null,
    );
    String? tract;
    for (final (:volume, :page, :ordinal) in edition.pages) {
      if (tract == null || (jsonDecode(tract) as List)[1] != volume) {
        tract = jsonEncode([edition.id, volume]);
        editionTitles[tract] = edition.title;
        presentations[tract] = edition.presentation;
        if (edition.frankRuehl) squareFaces[tract] = DafSquareFace.frankRuehl;
      }
      (pages[tract] ??= []).add(DafPageRef(tract, page, ordinal));
    }
  }
  final editionFonts = _editionFonts(db, editions.keys.toSet());
  return (
    tracts: [
      for (final (i, entry) in pages.entries.indexed)
        DafTract(entry.key, i, entry.value.length),
    ],
    pages: {
      for (final MapEntry(:key, :value) in pages.entries)
        key: List<DafPageRef>.unmodifiable(value),
    },
    editions: editions,
    squareFaces: squareFaces,
    editionTitles: editionTitles,
    presentations: presentations,
    fonts: {
      for (final tract in pages.keys)
        tract: ?editionFonts[(jsonDecode(tract) as List).first],
    },
    invalidEditions: invalid,
  );
}

/// מקורות כל עמוד במהדורה (פורמט 2: רשימת העמוד; 1: מקורות ריצותיו), מקור זהה
/// הוא אותו אובייקט בכל העמודים. זורק [FormatException] על כיסוי פגום.
Map<String, List<DafCoveredSource>> readEditionSourcesFrom(
  IntegratedConnection db,
  String editionId,
  int format,
) {
  final canonical = <(int, String, int, int, String), DafCoveredSource>{};
  DafCoveredSource canon(DafCoveredSource source) => canonical.putIfAbsent(
    (
      source.bookId,
      source.title,
      source.firstLine,
      source.lastLine,
      source.contentSha256,
    ),
    () => source,
  );
  final result = <String, List<DafCoveredSource>>{};
  for (final row in db.select(
    'SELECT volume,page,coverageJson FROM fixed_page_page WHERE editionId=?',
    [editionId],
  )) {
    final key = DafSourceCoverage.pageKey(
      jsonEncode([editionId, row['volume']]),
      row['page'] as String,
    );
    final values = _coverageValues(row['coverageJson']);
    if (format == 2) {
      result[key] = List.unmodifiable([
        for (final raw in values) canon(_coveredSource(raw)),
      ]);
    } else {
      final sources = <DafCoveredSource>[];
      for (final raw in values) {
        final source = _coveredRun(raw).source;
        if (source == null) continue;
        final shared = canon(source);
        if (!sources.any((s) => identical(s, shared))) sources.add(shared);
      }
      result[key] = List.unmodifiable(sources);
    }
  }
  return result;
}

/// הגופנים של המהדורות [editions], בלי הקבצים עצמם; ספרייה בלי הטבלה: אין גופנים.
/// שורה שה-SHA שלה אינו מוצמד במתכון אינה נמסרת, גם לא כקובץ הדגשה.
Map<String, Map<String, IntegratedFontFace>> _editionFonts(
  IntegratedConnection db,
  Set<String> editions,
) {
  if (!db.hasTable('fixed_page_font')) return const {};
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
) => _withConnection(
  path,
  (db) => loadIntegratedFontFrom(db, editionId, name, expectedSha256),
);

Uint8List loadIntegratedFontFrom(
  IntegratedConnection db,
  String editionId,
  String name,
  String expectedSha256,
) {
  final shared = db.hasTable('fixed_page_font_data');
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
}

List<dynamic> _coverageValues(Object? coverageJson) {
  if (coverageJson is! String) throw const FormatException(_invalidCoverage);
  final values = jsonDecode(coverageJson);
  if (values is! List) throw const FormatException(_invalidCoverage);
  return values;
}

/// פורמט 1: רשומה לכל ריצה; פורמט 2: רשימת המקורות של העמוד, והריצות מעוגנות בו.
/// זורק [FormatException] על מבנה פגום; [_sourceBooksQuery] פוסל את אותם מבנים.
void _readCoverage(
  int format,
  Object? coverageJson,
  String key,
  Map<String, List<DafCoveredRun>> records,
  Map<String, List<DafCoveredSource>> anchored,
) {
  final values = _coverageValues(coverageJson);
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

/// עמוד בחיבור זמני, אחרי אימות החתימה מול [expectedHash].
DafPage loadIntegratedPage(String path, DafPageRef ref, String expectedHash) =>
    _withConnection(
      path,
      (db) => loadIntegratedPageFrom(db, ref, expectedHash: expectedHash).page,
    );

/// קורא ומאמת עמוד. [anchored]: מקורות העמוד בפורמט 2 שכבר נקראו, ואז הכיסוי
/// אינו נקרא שוב; [expectedHash]: החתימה שהאינדקס ראה, כשהיא ידועה.
LoadedIntegratedPage loadIntegratedPageFrom(
  IntegratedConnection db,
  DafPageRef ref, {
  List<DafCoveredSource>? anchored,
  String? expectedHash,
}) {
  final identity = jsonDecode(ref.tract) as List;
  final rows = db.select(
    '''
      SELECT p.payload,p.payloadSha256,
        ${anchored == null ? 'p.coverageJson' : 'NULL AS coverageJson'},
        e.formatVersion,$_requiredRenderer
      FROM fixed_page_page p
      JOIN fixed_page_edition e ON e.id=p.editionId
      WHERE p.editionId=? AND p.volume=? AND p.page=?
        AND $_readyEdition
    ''',
    [identity[0], identity[1], ref.page],
  );
  if (rows.length != 1) {
    throw StateError('Fixed-page edition changed during reading');
  }
  final row = rows.single;
  final hash = row['payloadSha256'];
  if (hash is! String || (expectedHash != null && hash != expectedHash)) {
    throw StateError('Fixed-page edition changed during reading');
  }
  _requireSupported(row);
  final format = row['formatVersion'] as int;
  // בפורמט 2 החתימה היא של הבתים המפוענחים, ומילון חסר ב-zstd_dict נדחה.
  final String json;
  switch ((format, row['payload'])) {
    case (1, final String text):
      if (DafSourceCoverage.textHash(text) != hash) {
        throw StateError('Fixed-page payload hash mismatch');
      }
      json = text;
    case (2, final Uint8List frame):
      final bytes = LineContentCodec.of(db.db).bytes(frame);
      if (sha256.convert(bytes).toString() != hash) {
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
  if (format == 2) DafSourceCoverage.requireAnchoredRuns(value);
  final key = DafSourceCoverage.pageKey(ref.tract, ref.page);
  final records = <String, List<DafCoveredRun>>{};
  final sources = <String, List<DafCoveredSource>>{};
  if (format == 2 && anchored != null) {
    sources[key] = anchored;
  } else {
    try {
      _readCoverage(format, row['coverageJson'], key, records, sources);
    } on FormatException {
      throw StateError(_invalidCoverage);
    }
  }
  final verified = DafSourceCoverage(
    records,
    anchored: sources,
  ).verify(page);
  return (
    page: page,
    records: verified,
    sources: format == 2 && anchored == null ? sources[key] : null,
  );
}

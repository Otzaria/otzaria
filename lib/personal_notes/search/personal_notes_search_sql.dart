import 'dart:convert';
import 'dart:math' as math;

import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/models/personal_notes_sort_order.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';

import 'personal_notes_search_models.dart';
import 'personal_notes_search_normalizer.dart';
import 'personal_notes_sql_read.dart';
import 'personal_notes_text_matcher.dart';
import 'personal_notes_text_query.dart';

enum PersonalNotesReadKind { page, catalog, snapshot }

/// נתונים ניתנים להעברה ל-isolate, בלי חיבור מסד או אובייקט UI.
class PersonalNotesReadRequest implements PersonalNotesSqlRead<Object> {
  const PersonalNotesReadRequest({
    required this.kind,
    this.text = '',
    this.normalizedText = '',
    this.snippetPattern,
    this.textQuery,
    this.normalizerLibraryPath,
    this.options = const PersonalNotesSearchOptions(),
    this.bookFilter,
    this.includeTotalWithoutBookFilter = false,
    this.offset = 0,
    this.limit = 50,
  });

  final PersonalNotesReadKind kind;
  final String text;
  final String normalizedText;
  final String? snippetPattern;
  final PersonalNotesTextQuery? textQuery;
  final String? normalizerLibraryPath;
  final PersonalNotesSearchOptions options;
  final List<String>? bookFilter;
  final bool includeTotalWithoutBookFilter;
  final int offset;
  final int limit;

  @override
  Future<Object> run(Database db, Future<void> Function() checkpoint) async {
    if (normalizedText.isEmpty && textQuery == null) {
      return readPersonalNotesSql(db, this, checkpoint);
    }
    final ownsNormalizer =
        await PersonalNotesSearchNormalizer.initializeInWorker(
          normalizerLibraryPath,
        );
    try {
      if (normalizedText.isNotEmpty) {
        db.createFunction(
          functionName: 'personal_notes_normalize',
          argumentCount: const AllowedArgumentCount(1),
          deterministic: true,
          directOnly: true,
          function: (args) =>
              normalizePersonalNotesSearchText(args.single as String),
        );
      }
      return await readPersonalNotesSql(db, this, checkpoint);
    } finally {
      if (ownsNormalizer) PersonalNotesSearchNormalizer.disposeInWorker();
    }
  }
}

typedef PersonalNotesSqlPage = ({
  List<PersonalNotesSearchHit> hits,
  int total,
  int? totalWithoutBookFilter,
});
typedef PersonalNotesSqlCatalog = ({
  List<BookNotesInfo> books,
  List<String> tags,
  int missingCount,
});

const _bookScope = "(COALESCE(scope, '') = 'book' OR status = 'book')";
const _bookFilter = 'book_id IN (SELECT value FROM json_each(?))';
const _missing =
    "NOT $_bookScope AND (status != 'located' OR line_number IS NULL)";

/// פונקציות Dart נשארות בחיבור של ה-worker; הוא אינו מועבר בין isolate-ים.
void _registerFunctions(Database db) {
  db.createCollation(
    name: 'personal_notes_text',
    function: (a, b) => switch ((a, b)) {
      (null, null) => 0,
      (null, _) => -1,
      (_, null) => 1,
      (final String left, final String right) => left.compareTo(right),
    },
  );
  final functions = <String, Object? Function(String)>{
    'personal_notes_lower': (text) => text.toLowerCase(),
    'personal_notes_tag_key': personalNoteTagKey,
    'personal_notes_instant': (text) =>
        DateTime.parse(text).microsecondsSinceEpoch,
    'personal_notes_day': (text) => _day(DateTime.parse(text)),
  };
  for (final entry in functions.entries) {
    db.createFunction(
      functionName: entry.key,
      argumentCount: const AllowedArgumentCount(1),
      deterministic: true,
      directOnly: true,
      function: (args) => entry.value(args.single as String),
    );
  }
}

int _day(DateTime date) => date.year * 10000 + date.month * 100 + date.day;

String _sortSql(PersonalNotesSortOrder order) {
  final primary = switch (order) {
    PersonalNotesSortOrder.bookLocation => '',
    PersonalNotesSortOrder.newestCreated =>
      'personal_notes_instant(created_at) DESC, ',
    PersonalNotesSortOrder.oldestCreated =>
      'personal_notes_instant(created_at), ',
    PersonalNotesSortOrder.lastUpdated =>
      'personal_notes_instant(updated_at) DESC, ',
  };
  return '${primary}book_id COLLATE personal_notes_text, '
      'COALESCE(line_number, 0), personal_notes_instant(created_at), '
      'id COLLATE personal_notes_text';
}

/// COUNT והעמוד נקראים מאותה טרנזקציה. אין סינון של רשימת תוצאות אחרי LIMIT.
Future<Object> readPersonalNotesSql(
  Database db,
  PersonalNotesReadRequest request,
  Future<void> Function() checkpoint,
) async {
  _registerFunctions(db);
  await checkpoint();
  db.execute('BEGIN');
  try {
    switch (request.kind) {
      case PersonalNotesReadKind.catalog:
        final books = db
            .select('''
          SELECT book_id, COUNT(*) AS count, MAX(updated_at) AS updated
          FROM personal_notes GROUP BY book_id
          ORDER BY book_id COLLATE personal_notes_text
        ''')
            .map(
              (row) => BookNotesInfo(
                bookId: row['book_id'] as String,
                noteCount: row['count'] as int,
                lastUpdated: DateTime.parse(row['updated'] as String),
              ),
            )
            .toList();
        await checkpoint();
        final tags = db
            .select('''
          SELECT MIN(value) AS tag, personal_notes_tag_key(value) AS tag_key
          FROM personal_notes, json_each(tags)
          WHERE personal_notes_tag_key(value) != ''
          GROUP BY tag_key ORDER BY tag_key COLLATE personal_notes_text
        ''')
            .map((row) => row['tag'] as String)
            .toList();
        await checkpoint();
        final missing =
            db
                    .select(
                      'SELECT COUNT(*) FROM personal_notes WHERE $_missing',
                    )
                    .single
                    .values
                    .single
                as int;
        return (
          books: books,
          tags: tags,
          missingCount: missing,
        );
      case PersonalNotesReadKind.snapshot:
        final rows = db.select(
          'SELECT * FROM personal_notes ORDER BY ${_sortSql(PersonalNotesSortOrder.bookLocation)}',
        );
        final notes = <PersonalNote>[];
        for (final row in rows) {
          if (notes.length % 64 == 0) await checkpoint();
          notes.add(PersonalNotesDatabase.decodeNote(row));
        }
        return notes;
      case PersonalNotesReadKind.page:
        return await _readPage(db, request, checkpoint);
    }
  } finally {
    if (!db.autocommit) db.execute('ROLLBACK');
  }
}

Future<PersonalNotesSqlPage> _readPage(
  Database db,
  PersonalNotesReadRequest request,
  Future<void> Function() checkpoint,
) async {
  final clauses = <String>[];
  final args = <Object?>[];
  final options = request.options;
  final rawQuery = request.text.trim().toLowerCase();
  final hasNormalizedQuery = request.normalizedText.isNotEmpty;
  final textMatcher = request.textQuery == null
      ? null
      : PersonalNotesTextMatcher(request.text, request.textQuery!);
  _addTextClauses(
    db,
    request,
    textMatcher,
    rawQuery,
    hasNormalizedQuery,
    clauses,
    args,
  );
  final encodedBooks = _encodedBookFilter(request);
  _addOptionClauses(options, clauses, args);
  String where(List<String> clauses) =>
      clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';

  final scopedWhere = encodedBooks == null
      ? where(clauses)
      : where([...clauses, _bookFilter]);
  final scopedArgs = [...args, ?encodedBooks];
  final countAcrossBooks =
      request.includeTotalWithoutBookFilter && encodedBooks != null;
  await checkpoint();
  // ספירה אחת לשני ההיקפים, והעמוד עצמו נשאר מסונן לפי הספרים.
  final counts = countAcrossBooks
      ? db
            .select(
              '''
          SELECT COUNT(*) FILTER (WHERE $_bookFilter) AS total,
                 COUNT(*) AS all_books
          FROM personal_notes ${where(clauses)}
        ''',
              [encodedBooks, ...args],
            )
            .single
      : db
            .select(
              'SELECT COUNT(*) AS total FROM personal_notes $scopedWhere',
              scopedArgs,
            )
            .single;
  final total = counts['total'] as int;
  final totalWithoutBookFilter = request.includeTotalWithoutBookFilter
      ? (countAcrossBooks ? counts['all_books'] as int : total)
      : null;
  if (request.offset >= total) {
    return (
      hits: const <PersonalNotesSearchHit>[],
      total: total,
      totalWithoutBookFilter: totalWithoutBookFilter,
    );
  }
  await checkpoint();
  final rows = db.select(
    '''
    SELECT * FROM personal_notes $scopedWhere
    ORDER BY ${_sortSql(options.sortOrder)} LIMIT ? OFFSET ?
  ''',
    [...scopedArgs, request.limit, request.offset],
  );
  final hits = await _readHits(
    rows,
    request,
    textMatcher,
    rawQuery,
    hasNormalizedQuery,
    checkpoint,
  );
  return (
    hits: hits,
    total: total,
    totalWithoutBookFilter: totalWithoutBookFilter,
  );
}

/// תנאי הטקסט של השאילתה: פונקציית ההתאמה של מנוע החיפוש, או חיפוש בטקסט
/// המנורמל ובטקסט הליטרלי.
void _addTextClauses(
  Database db,
  PersonalNotesReadRequest request,
  PersonalNotesTextMatcher? textMatcher,
  String rawQuery,
  bool hasNormalizedQuery,
  List<String> clauses,
  List<Object?> args,
) {
  if (textMatcher != null) {
    db.createFunction(
      functionName: 'personal_notes_matches',
      argumentCount: const AllowedArgumentCount(1),
      deterministic: true,
      directOnly: true,
      function: (args) => textMatcher.matches(args[0] as String) ? 1 : 0,
    );
    clauses.add('personal_notes_matches(content_plain) = 1');
  } else if (rawQuery.isNotEmpty) {
    final textClauses = <String>[];
    if (hasNormalizedQuery) {
      textClauses.add(
        "instr(COALESCE(NULLIF(content_search, ''), personal_notes_normalize(content_plain)), ?) > 0",
      );
      args.add(request.normalizedText);
    }
    // החיפוש הליטרלי משמר גם פיסוק או כתיב שנעלמו בנרמול.
    textClauses.addAll([
      'instr(personal_notes_lower(book_id), ?) > 0',
      'instr(CAST(line_number AS TEXT), ?) > 0',
      'instr(personal_notes_lower(content_plain), ?) > 0',
    ]);
    args.addAll(List.filled(3, rawQuery));
    clauses.add('(${textClauses.join(' OR ')})');
  }
}

/// תנאי האפשרויות: הערות חסרות, תגית וטווח תאריכי העדכון.
void _addOptionClauses(
  PersonalNotesSearchOptions options,
  List<String> clauses,
  List<Object?> args,
) {
  if (options.missingOnly) {
    clauses.add(_missing);
  } else if (!options.includeMissing) {
    clauses.add(
      "($_bookScope OR (status = 'located' AND line_number IS NOT NULL))",
    );
  }
  final tagKey = options.tag == null ? '' : personalNoteTagKey(options.tag!);
  if (tagKey.isNotEmpty) {
    clauses.add(
      'EXISTS (SELECT 1 FROM json_each(tags) WHERE personal_notes_tag_key(value) = ?)',
    );
    args.add(tagKey);
  }
  if (options.updatedFrom case final from?) {
    clauses.add('personal_notes_day(updated_at) >= ?');
    args.add(_day(from));
  }
  if (options.updatedThrough case final through?) {
    clauses.add('personal_notes_day(updated_at) <= ?');
    args.add(_day(through));
  }
}

/// מפתחות הספרים של המסנן, ממוינים ובלי כפילויות, כ-JSON; null בלי מסנן.
String? _encodedBookFilter(PersonalNotesReadRequest request) {
  final options = request.options;
  if (request.bookFilter case final books?) {
    final keys =
        books
            .where(
              (key) =>
                  options.allowGeneralBookFilter ||
                  key != PersonalNote.generalBookId,
            )
            .toSet()
            .toList()
          ..sort();
    return jsonEncode(keys);
  }
  return null;
}

/// ההערות של העמוד עם הקטע המודגש של כל אחת.
Future<List<PersonalNotesSearchHit>> _readHits(
  ResultSet rows,
  PersonalNotesReadRequest request,
  PersonalNotesTextMatcher? textMatcher,
  String rawQuery,
  bool hasNormalizedQuery,
  Future<void> Function() checkpoint,
) async {
  final pattern = request.snippetPattern == null
      ? null
      : RegExp(request.snippetPattern!, caseSensitive: false, unicode: true);
  final hits = <PersonalNotesSearchHit>[];
  for (final row in rows) {
    if (hits.length % 8 == 0) await checkpoint();
    final note = PersonalNotesDatabase.decodeNote(row);
    if (textMatcher != null) {
      final match = textMatcher.snippet(note.contentPlain);
      hits.add(
        PersonalNotesSearchHit(
          note: note,
          highlights: match.ranges,
          snippet: match.text,
        ),
      );
      continue;
    }
    final storedNormalized = row['content_search'] as String;
    final normalized = hasNormalizedQuery && storedNormalized.isEmpty
        ? normalizePersonalNotesSearchText(note.contentPlain)
        : storedNormalized;
    hits.add(
      PersonalNotesSearchHit(
        note: note,
        snippet: _snippet(
          note.contentPlain,
          normalized,
          rawQuery,
          request.normalizedText,
          pattern,
        ),
      ),
    );
  }
  return hits;
}

final _snippetWhitespace = RegExp(r'\s+');

String _snippet(
  String plain,
  String normalized,
  String rawQuery,
  String query,
  RegExp? pattern,
) {
  var text = plain.replaceAll(_snippetWhitespace, ' ').trim();
  var match = rawQuery.isEmpty ? 0 : text.toLowerCase().indexOf(rawQuery);
  if (match < 0) match = pattern?.firstMatch(text)?.start ?? -1;
  if (match < 0 && query.isNotEmpty && normalized.contains(query)) {
    // פיסוק שנמחק בנרמול עשוי למנוע תבנית ליטרלית במקור. הקטע עדיין נלקח
    // מהטקסט שהתאים בפועל; התוכן המקורי נשמר במלואו ב-note.
    text = normalized;
    match = normalized.indexOf(query);
  }
  // כרטיס התוצאה מציג מעט שורות; הקשר קצר משאיר את ההתאמה בשטח הגלוי.
  var start = math.max(0, match - 24);
  var end = math.min(text.length, start + 220);
  if (start > 0 && _lowSurrogate(text.codeUnitAt(start))) start--;
  if (end < text.length &&
      end > 0 &&
      _highSurrogate(text.codeUnitAt(end - 1))) {
    end++;
  }
  return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
}

bool _lowSurrogate(int code) => code >= 0xDC00 && code <= 0xDFFF;
bool _highSurrogate(int code) => code >= 0xD800 && code <= 0xDBFF;

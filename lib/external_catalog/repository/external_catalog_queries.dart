part of 'external_catalog_repository.dart';

List<ExternalLibraryBook> _queryOtzarBooksForOtzariaId(
  String dbPath,
  int otzariaId,
) {
  sqlite3.Database? db;
  try {
    db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
    final rows = db.select(
      'SELECT b.* FROM otzaria_otzar_hahochma m '
      'JOIN otzar_hahochma b ON b.book_id = m.oh_id '
      'WHERE m.otzaria_id = ? '
      "ORDER BY m.is_best DESC, CASE m.confidence WHEN 'certain' THEN 0 "
      "WHEN 'likely' THEN 1 ELSE 2 END, m.oh_id LIMIT 20",
      [otzariaId],
    );
    return [for (final row in rows) _mapOtzarBook(row as Map<String, Object?>)];
  } catch (e) {
    debugPrint('ExternalCatalogRepository: Otzar mapping query failed: $e');
    return const [];
  } finally {
    db?.close();
  }
}

List<int> _queryMappingColumn(
  String dbPath,
  String select,
  String where,
  List<int> arguments,
) {
  sqlite3.Database? db;
  try {
    db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
    final statement = db.prepare(
      'SELECT $select FROM otzaria_hebrew_books WHERE $where '
      'ORDER BY is_best DESC, confidence DESC LIMIT 20',
    );
    try {
      final ids = <int>[];
      for (final argument in arguments) {
        try {
          for (final row in statement.select([argument])) {
            if (row[select] case final int id) ids.add(id);
          }
        } on sqlite3.SqliteException catch (e) {
          debugPrint('ExternalCatalogRepository: mapping $argument failed: $e');
        }
      }
      return ids;
    } finally {
      statement.close();
    }
  } catch (e) {
    debugPrint('ExternalCatalogRepository: mapping query failed: $e');
    return const [];
  } finally {
    db?.close();
  }
}

/// קריאה ומיפוי של כ-160K שורות חוסמים את ה-UI; ה-isolate פותח את המסד לפי
/// נתיב. סטטית כדי שה-closure לא יתפוס את `this`.
Future<List<T>> _queryBooksInIsolate<T extends Book>(
  String dbPath,
  String tableName,
  T Function(Map<String, Object?> row) mapper,
  String? idColumn,
  List<int>? idList,
) {
  return Isolate.run(
    () => _queryBooks(dbPath, tableName, mapper, idColumn, idList),
  );
}

List<T> _queryBooks<T extends Book>(
  String dbPath,
  String tableName,
  T Function(Map<String, Object?> row) mapper,
  String? idColumn,
  List<int>? idList,
) {
  sqlite3.Database? db;
  try {
    db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);

    if (idColumn != null && idList != null) {
      if (idList.isEmpty) {
        return <T>[];
      }
      final results = <T>[];
      for (
        var i = 0;
        i < idList.length;
        i += ExternalCatalogRepository._idChunkSize
      ) {
        final end = (i + ExternalCatalogRepository._idChunkSize < idList.length)
            ? i + ExternalCatalogRepository._idChunkSize
            : idList.length;
        final chunk = idList.sublist(i, end);
        final placeholders = List.filled(chunk.length, '?').join(',');
        final rows = db.select(
          'SELECT * FROM $tableName WHERE $idColumn IN ($placeholders)',
          chunk,
        );
        results.addAll(rows.map((row) => mapper(row as Map<String, Object?>)));
      }
      return results;
    }

    final statement = db.prepare(
      'SELECT * FROM $tableName ORDER BY title COLLATE NOCASE',
    );
    try {
      final cursor = statement.selectCursor();
      final results = <T>[];
      while (cursor.moveNext()) {
        results.add(mapper(cursor.current as Map<String, Object?>));
      }
      return results.toList(growable: false);
    } finally {
      // גם כשל במיפוי חייב לשחרר את ה-cursor ואת נעילת הקריאה שלו.
      statement.close();
    }
  } catch (e, st) {
    // דגרדציה מכוונת: כשל כאן (DB פגום/סכמה) לא מפיל את חיפוש הספרים
    // כולו — רק הספרים החיצוניים חסרים. הלוג המלא נדרש לאבחון.
    debugPrint('Error loading external catalog table $tableName: $e\n$st');
    return <T>[];
  } finally {
    db?.close();
  }
}

ExternalLibraryBook _mapOtzarBook(Map<String, Object?> row) {
  final bookId = (row['book_id'] as num).toInt();
  final authors = _decodeStringList(row['authors']);
  final subjects = _decodeStringList(row['subjects']);
  final fromYear = row['from_year']?.toString().trim();
  final toYear = row['to_year']?.toString().trim();
  final years = _buildYearRange(fromYear, toYear);
  final places = _normalizeNullableString(row['places']);

  return ExternalLibraryBook(
    title: row['title']?.toString() ?? '',
    // קטלוג ישן בלי עמודת volume: row['volume'] הוא null.
    volume: _normalizeNullableString(row['volume']),
    id: bookId,
    author: authors.isEmpty ? null : authors.join(', '),
    pubPlace: places,
    pubDate: years,
    topics: subjects.join(', '),
    link: 'https://tablet.otzar.org/book/book.php?book=$bookId',
    externalLibraryId: 'oh:$bookId',
  );
}

ExternalLibraryBook _mapHebrewBook(Map<String, Object?> row) {
  final bookId = (row['id_book'] as num).toInt();
  final tags = _decodeStringList(row['tags']);
  final author = _normalizeNullableString(row['author']);
  final printingPlace = _normalizeNullableString(row['printing_place']);
  final printingYear = _normalizeNullableString(row['printing_year']);
  final pubDateYear = row['pub_date']?.toString();

  return ExternalLibraryBook(
    title: row['title']?.toString() ?? '',
    id: bookId,
    author: author,
    pubPlace: printingPlace,
    pubDate: printingYear ?? pubDateYear,
    topics: tags.join(', '),
    link: 'https://hebrewbooks.org/$bookId',
    externalLibraryId: 'hb:$bookId',
  );
}

List<String> _decodeStringList(Object? rawValue) {
  if (rawValue == null) {
    return const <String>[];
  }

  final value = rawValue.toString().trim();
  if (value.isEmpty) {
    return const <String>[];
  }

  if (value.startsWith('[') && value.endsWith(']')) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return decoded
            .map((item) => item?.toString().trim() ?? '')
            .where((item) => item.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // Fall back to plain-text splitting below.
    }
  }

  return value
      .split(',')
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

String? _buildYearRange(String? fromYear, String? toYear) {
  if (fromYear == null || fromYear.isEmpty) {
    return toYear == null || toYear.isEmpty ? null : toYear;
  }
  if (toYear == null || toYear.isEmpty || toYear == fromYear) {
    return fromYear;
  }
  return '$fromYear-$toYear';
}

String? _normalizeNullableString(Object? value) {
  final normalized = value?.toString().trim();
  if (normalized == null || normalized.isEmpty) {
    return null;
  }
  return normalized;
}

extension _ExternalCatalogQueries on ExternalCatalogRepository {
  Future<List<int>> _selectMappingColumn({
    required String select,
    required String where,
    required List<int> arguments,
  }) {
    if (arguments.isEmpty) return Future.value(const <int>[]);
    final ids = List<int>.of(arguments);
    return _runMappingQuery(
      (dbPath) => _queryMappingColumn(dbPath, select, where, ids),
      const <int>[],
    );
  }

  /// מריץ שאילתה על הקטלוג ב-isolate ורושם אותה, כדי שהחלפת הקטלוג תמתין
  /// לה: ב-Windows קובץ פתוח חוסם את שינוי השם.
  Future<T> _runMappingQuery<T>(
    T Function(String dbPath) query,
    T empty,
  ) async {
    final dbPath = databasePath;
    if (!await File(dbPath).exists()) return empty;
    final key = ExternalCatalogRepository._catalogKey(dbPath);
    while (ExternalCatalogRepository._catalogSwaps.containsKey(key)) {
      await ExternalCatalogRepository._catalogSwaps[key];
    }
    final finished = Completer<void>();
    final queries = ExternalCatalogRepository._mappingQueries.putIfAbsent(
      key,
      () => {},
    );
    queries.add(finished.future);
    try {
      return await Isolate.run(() => query(dbPath));
    } finally {
      queries.remove(finished.future);
      if (queries.isEmpty) {
        ExternalCatalogRepository._mappingQueries.remove(key);
      }
      finished.complete();
    }
  }

  /// טוען ספרים מטבלה בקטלוג.
  ///
  /// כברירת מחדל טוען את כל הטבלה ממוינת לפי כותרת. אם הועברו [idColumn]
  /// ו-[ids], נטענים רק הספרים שמזההם נמצא ב-[ids] (ב-chunks כדי לעמוד
  /// במגבלת המשתנים של SQLite), ללא מיון.
  Future<List<T>> _loadBooks<T extends Book>({
    required String tableName,
    required T Function(Map<String, Object?> row) mapper,
    String? idColumn,
    Iterable<int>? ids,
  }) async {
    if (!await databaseExists()) {
      return <T>[];
    }
    return _queryBooksInIsolate(
      databasePath,
      tableName,
      mapper,
      idColumn,
      ids?.toList(),
    );
  }
}

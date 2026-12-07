import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

enum BavliLibrarySchema { legacyPdf, integrated, unknown }

/// Reads the installed file. Missing or malformed metadata does not establish
/// a schema, except for legacy libraries with the original core tables and no
/// schema metadata or fixed-page tables.
Future<BavliLibrarySchema> readBavliLibrarySchema(String dbPath) =>
    Isolate.run(() => _readSchema(dbPath));

BavliLibrarySchema _readSchema(String dbPath) {
  Database? db;
  try {
    db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    final tables = db
        .select("SELECT name FROM sqlite_master WHERE type = 'table'")
        .map((row) => row['name'] as String)
        .toSet();
    if (tables.contains('schema_meta')) {
      final rows = db.select(
        "SELECT value FROM schema_meta WHERE key = 'db_schema_version'",
      );
      if (rows.length != 1) return BavliLibrarySchema.unknown;
      final value = rows.single['value'].toString();
      final version = RegExp(r'^[0-9]+$').hasMatch(value)
          ? int.tryParse(value)
          : null;
      if (version == null || version < 1) return BavliLibrarySchema.unknown;
      return version >= 8
          ? BavliLibrarySchema.integrated
          : BavliLibrarySchema.legacyPdf;
    }
    if (tables.containsAll(const {'category', 'book', 'line'}) &&
        !tables.any((name) => name.startsWith('fixed_page_'))) {
      return BavliLibrarySchema.legacyPdf;
    }
    return BavliLibrarySchema.unknown;
  } on SqliteException {
    return BavliLibrarySchema.unknown;
  } finally {
    db?.dispose();
  }
}

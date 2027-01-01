// Adapters to convert between otzaria models and migration models

import 'package:otzaria/models/books.dart' as otzaria_models;

import 'toc_entry.dart' as migration_models;

/// Converts a migration TocEntry to an otzaria TocEntry
otzaria_models.TocEntry migrationTocToOtzariaToc(
  migration_models.TocEntry migrationToc,
  otzaria_models.TocEntry? parent,
) {
  final otzariaToc = otzaria_models.TocEntry(
    text: migrationToc.text,
    index: migrationToc.lineIndex ?? 0,
    level: migrationToc.level,
    parent: parent,
  );

  return otzariaToc;
}

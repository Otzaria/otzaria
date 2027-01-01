part of 'user_content_importer.dart';

Future<void> _ingestGenerations(
  ImportedFile file,
  UserContentRepository repo,
  Map<int, String> out,
  Map<int, String> authorsOut,
  List<String> errors, {
  Map<int, String>? selectedOut,
}) async {
  final fileName = file.name;
  final ParseResult<ParsedBookGeneration> parsed;
  try {
    parsed = UserImportParser.parseGenerations(file.content);
  } catch (e) {
    errors.add('$fileName: קריאת הקובץ נכשלה ($e)');
    return;
  }
  for (final err in parsed.errors) {
    errors.add('$fileName ${err.message} (שורה ${err.lineNumber})');
  }
  for (final row in parsed.rows) {
    final bookId = await repo.bookIdByTitle(
      row.bookTitle,
      categoryId: row.categoryId,
    );
    if (bookId == null) {
      errors.add('$fileName: הספר "${row.bookTitle}" לא נמצא בספרייה האישית');
      continue;
    }
    out[bookId] = row.eraName;
    selectedOut?[bookId] = row.eraName;
    final author = row.author?.trim();
    if (author != null && author.isNotEmpty) {
      authorsOut[bookId] = author;
    }
  }
}

Future<void> _ingestHeadings(
  ImportedFile file,
  UserContentRepository repo,
  Map<int, List<UserAltTocStructureData>> out,
  List<String> errors, {
  required String? bookTitleFromFile,
  Map<int, List<UserAltTocStructureData>>? selectedOut,
}) async {
  final fileName = file.name;
  final ParseResult<ParsedHeading> parsed;
  try {
    parsed = UserImportParser.parseHeadings(
      file.content,
      requireBook: bookTitleFromFile == null,
    );
  } catch (e) {
    errors.add('$fileName: קריאת הקובץ נכשלה ($e)');
    return;
  }
  for (final err in parsed.errors) {
    errors.add('$fileName ${err.message} (שורה ${err.lineNumber})');
  }

  final rowsByBook = <(String, int?), List<ParsedHeading>>{};
  for (final row in parsed.rows) {
    final title = bookTitleFromFile ?? row.bookTitle!;
    (rowsByBook[(title, row.categoryId)] ??= []).add(row);
  }
  for (final MapEntry(key: (title, categoryId), value: rows)
      in rowsByBook.entries) {
    final book = await repo.bookFileByTitle(title, categoryId: categoryId);
    if (book == null) {
      errors.add(
        SettingsMessages.headingsBookNotFound(
          fileName,
          title,
          rows.length,
          categoryId: categoryId,
        ),
      );
      continue;
    }
    // ספר ששמור כעותק עצמאי אין לו קובץ, והשורות שלו נקראות מהמסד.
    final lines = await UserSidecarSync.readUserBookLines(
      repo,
      bookId: book.id,
      filePath: book.filePath,
      fileType: book.fileType,
      title: title,
      errors: errors,
      errorPrefix: fileName,
    );
    if (lines == null) continue;
    final built = UserHeadingsBuilder.build(rows, lines);
    for (final error in built.errors) {
      errors.add('$fileName $error');
    }
    out[book.id] = built.structures;
    selectedOut?[book.id] = built.structures;
  }
}

Future<void> _ingestVersions(
  ImportedFile file,
  UserContentRepository repo,
  UserImportIngest ingest,
  List<String> errors, {
  required UserLinkSourceChecker sourceExists,
  required AttachedLinkBooks attached,
}) async {
  final fileName = file.name;
  final ParseResult<ParsedBookVersion> parsed;
  try {
    parsed = UserImportParser.parseVersions(file.content);
  } catch (e) {
    errors.add('$fileName: קריאת הקובץ נכשלה ($e)');
    return;
  }
  for (final err in parsed.errors) {
    errors.add('$fileName ${err.message} (שורה ${err.lineNumber})');
  }
  for (final row in parsed.rows) {
    // ספר הגרסה: אישי, ואם אינו שם — מהמסד המצורף הגלוי הראשון שמכיל אותו.
    final versionId = row.versionDb == null
        ? await repo.bookIdByTitle(row.version)
        : null;
    String? versionDb;
    if (versionId == null) {
      versionDb = (await attached.locate(
        row.version,
        slug: row.versionDb,
      ))?.slug;
      if (versionDb == null) {
        final where = row.versionDb != null
            ? 'במסד "${row.versionDb}"'
            : attached.isEmpty
            ? 'בספרייה האישית'
            : 'בספרייה האישית או במסד מצורף';
        errors.add(
          '$fileName: הספר "${row.version}" לא נמצא $where '
          '(שורה ${row.rowNumber})',
        );
        continue;
      }
    }
    final primaryId = row.primarySource.isUser
        ? await repo.bookIdByTitle(row.primary)
        : null;
    if (!row.primarySource.isUser) {
      // מסד מצורף עשוי להיות מנותק כרגע; הראשי שלו נפתר בטעינת הקטלוג.
      if (row.primarySource.isOfficial &&
          !await sourceExists(
            title: row.primary,
            categoryId: null,
            isUserBook: false,
          )) {
        errors.add(
          '$fileName: הספר "${row.primary}" לא נמצא בספריית אוצריא '
          '(שורה ${row.rowNumber})',
        );
        continue;
      }
    } else if (primaryId == null) {
      errors.add(
        '$fileName: הספר "${row.primary}" לא נמצא בספרייה האישית '
        '(שורה ${row.rowNumber})',
      );
      continue;
    }
    final versionTitle = row.label ?? row.version;
    if (versionDb != null) {
      ingest.attachedVersions.add(
        AttachedBookVersionRecord(
          versionDb: versionDb,
          versionBookTitle: row.version,
          primarySource: row.primarySource,
          primaryTitle: row.primary,
          primaryCategoryPath: row.primaryCategoryPath,
          versionTitle: versionTitle,
          versionNotes: row.notes,
          priority: row.priority,
        ),
      );
    } else if (row.primarySource.isUser) {
      ingest.versions.add(
        UserBookVersionRecord(
          versionBookId: versionId!,
          primaryBookId: primaryId!,
          versionTitle: versionTitle,
          versionNotes: row.notes,
          priority: row.priority,
        ),
      );
    } else {
      ingest.versions.add(
        UserBookVersionRecord.ofCatalogBook(
          versionBookId: versionId!,
          primarySource: row.primarySource,
          primaryTitle: row.primary,
          primaryCategoryPath: row.primaryCategoryPath,
          versionTitle: versionTitle,
          versionNotes: row.notes,
          priority: row.priority,
        ),
      );
    }
  }
}

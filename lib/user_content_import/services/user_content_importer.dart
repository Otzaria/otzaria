import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/user_content_import/services/user_headings_builder.dart';
import 'package:otzaria/user_content_import/services/user_import_parser.dart';
import 'package:otzaria/user_content_import/services/user_sidecar_sync.dart';
import 'package:otzaria/user_content_import/services/user_link_ref_resolver.dart';
import 'package:otzaria/utils/file/text_encoding.dart';

/// תוצאת ייבוא נתוני-משתמש מקבצים: ספירות + שגיאות מרוכזות (עם הקשר קובץ).
class UserImportResult {
  final int generationsApplied;
  final int linksApplied;

  /// מספר הספרים שקיבלו כותרות.
  final int headingsApplied;
  final int versionsApplied;
  final List<String> errors;

  const UserImportResult({
    this.generationsApplied = 0,
    this.linksApplied = 0,
    this.headingsApplied = 0,
    this.versionsApplied = 0,
    this.errors = const [],
  });
}

/// קולט קבצי CSV/JSON שהמשתמש בחר ידנית, וכותב את הדורות והקישורים
/// ל-user_books.db לצמיתות. הייבוא מצטבר: דור דורס דור קודם לאותו ספר,
/// וקישור דורס קישור זהה (ראה [UserContentRepository.upsertUserLink]).
/// מחיקה אינה נגזרת מהקבצים — לאיפוס משמשת פעולת "נקה הכל".
///
/// סוג כל קובץ נקבע משמו:
/// - `דורות.csv` / `generations.csv` — דורות (עמודות: ספר, דור, [מחבר]).
/// - `קישורים.csv|json` / `links.csv|json` — קישורים רוחביים (עם ספר_מקור).
/// - `<שם הספר>.links.csv` / `<שם הספר>.links.json` — קישורים לספר בודד.
/// - `<שם הספר>_links.json` — פורמט ה-native של אוצריא (תיקיית links);
///   שם הספר בקובץ הוא ספר הבסיס (path_1), והצדדים מאותרים אוטומטית.
/// - `כותרות.csv` / `headings.csv` — כותרות ללשונית 'כותרות' (עם עמודת ספר);
///   `<שם הספר>.כותרות.csv` — כותרות לספר בודד.
/// - `גרסאות.csv` / `versions.csv` — גרסאות (ראשי, גרסה — כותרות ספרים).
///
/// קובץ קישורים ב-JSON הוא מערך אובייקטים באותה סמנטיקה כמו ה-CSV
/// (ראה [UserImportParser.parseLinksJson]).
class UserContentImporter {
  static const _generationFileNames = {'דורות.csv', 'generations.csv'};
  static const _headingFileNames = {'כותרות.csv', 'headings.csv'};
  static const _perBookHeadingSuffixes = ['.כותרות.csv', '.headings.csv'];
  static const _versionFileNames = {'גרסאות.csv', 'versions.csv'};
  static const _folderLinkFileNames = {
    'קישורים.csv',
    'links.csv',
    'קישורים.json',
    'links.json',
  };

  /// סוג התוכן שהקובץ נושא לפי שמו, או null אם השם אינו מזוהה. מקור-אמת יחיד
  /// גם לייבוא, גם לסריקת התיקייה וגם לתצוגה בהגדרות.
  static UserImportKind? kindOf(String fileName) {
    final lower = fileName.toLowerCase();
    if (_headingFileNames.contains(fileName) ||
        _perBookHeadingSuffixes.any(lower.endsWith)) {
      return UserImportKind.headings;
    }
    if (_versionFileNames.contains(fileName)) return UserImportKind.versions;
    if (_generationFileNames.contains(fileName)) {
      return UserImportKind.generations;
    }
    if (_folderLinkFileNames.contains(fileName) ||
        lower.endsWith('.links.csv') ||
        lower.endsWith('.links.json') ||
        lower.endsWith('_links.json')) {
      return UserImportKind.links;
    }
    return null;
  }

  /// ייבוא של קבצים נבחרים כפעולה אחת אטומית: מפענח את כולם, וכל שגיאה
  /// (פענוח, ספר-לא-נמצא, או כתובת-יעד שלא נפתרה) חוסמת כתיבה כלשהי — לא
  /// כותבים חלקית, כך שטעות לא תפגע בנתונים קיימים. אם אין שגיאות — מיישם
  /// בדריסה מצטברת. [resolveRef] מאפשר הזרקת פותר-כתובות לבדיקות.
  static Future<UserImportResult> importFiles(
    Iterable<String> filePaths,
    MyDatabase userDb, {
    UserLinkRefResolver resolveRef = resolveUserLinkTargetLine,
    UserLinkSourceChecker sourceExists = userLinkSourceBookExists,
    UserLinkBookLocator locateBook = locateUserLinkBook,
    AttachedLinkBooks? attachedBooks,
  }) async {
    final files = <ImportedFile>[];
    final readErrors = <String>[];
    for (final filePath in filePaths) {
      final file = File(filePath);
      if (!await file.exists()) {
        readErrors.add('${_baseName(filePath)}: הקובץ לא נמצא');
        continue;
      }
      try {
        files.add(
          ImportedFile(
            name: _baseName(filePath),
            content: await readTextFileSmart(file),
          ),
        );
      } catch (e) {
        readErrors.add('${_baseName(filePath)}: קריאת הקובץ נכשלה ($e)');
      }
    }
    if (readErrors.isNotEmpty) return UserImportResult(errors: readErrors);
    return importContents(
      files,
      userDb,
      resolveRef: resolveRef,
      sourceExists: sourceExists,
      locateBook: locateBook,
      attachedBooks: attachedBooks,
    );
  }

  /// אותו ייבוא על תוכן שכבר נקרא. [source] = נתיב הקובץ בתיקיית הספרים (null = ידני).
  static Future<UserImportResult> importContents(
    Iterable<ImportedFile> files,
    MyDatabase userDb, {
    UserLinkRefResolver resolveRef = resolveUserLinkTargetLine,
    UserLinkSourceChecker sourceExists = userLinkSourceBookExists,
    UserLinkBookLocator locateBook = locateUserLinkBook,
    AttachedLinkBooks? attachedBooks,
    String? source,
  }) async {
    final ingest = await ingestContents(
      files,
      userDb,
      resolveRef: resolveRef,
      sourceExists: sourceExists,
      locateBook: locateBook,
      attachedBooks: attachedBooks,
    );
    if (ingest.errors.isNotEmpty) {
      return UserImportResult(errors: ingest.errors);
    }
    return applyIngest(ingest, userDb, source: source);
  }

  /// שלב הפענוח והפתירה בלבד — קורא מהמסדים ואינו כותב דבר.
  static Future<UserImportIngest> ingestContents(
    Iterable<ImportedFile> files,
    MyDatabase userDb, {
    UserLinkRefResolver resolveRef = resolveUserLinkTargetLine,
    UserLinkSourceChecker sourceExists = userLinkSourceBookExists,
    UserLinkBookLocator locateBook = locateUserLinkBook,
    AttachedLinkBooks? attachedBooks,
    bool skipStoredAmbiguousLinks = false,
  }) async {
    final attached = attachedBooks ?? AttachedLinkBooks.none;
    final repo = UserContentRepository(userDb);
    final ingest = UserImportIngest._();
    final errors = ingest.errors;
    // מה שהקבצים שנבחרו עכשיו הפיקו נאסף גם לחוד, לספירה שמדווחת למשתמש.
    final selected = UserImportIngest._();

    for (final file in files) {
      final name = file.name;
      final lower = name.toLowerCase();
      final perBookHeadingSuffix = _perBookHeadingSuffixes
          .where(lower.endsWith)
          .firstOrNull;
      final selectedOut = file.selected ? selected : null;
      final linksFrom = ingest.links.length;
      final versionsFrom = ingest.versions.length;
      if (_headingFileNames.contains(name) || perBookHeadingSuffix != null) {
        await _ingestHeadings(
          file,
          repo,
          ingest.headingsByBook,
          errors,
          bookTitleFromFile: perBookHeadingSuffix == null
              ? null
              : name.substring(0, name.length - perBookHeadingSuffix.length),
          selectedOut: selectedOut?.headingsByBook,
        );
      } else if (_versionFileNames.contains(name)) {
        await _ingestVersions(
          file,
          repo,
          ingest,
          errors,
          sourceExists: sourceExists,
          attached: attached,
        );
      } else if (_generationFileNames.contains(name)) {
        await _ingestGenerations(
          file,
          repo,
          ingest.generationByBook,
          ingest.authorByBook,
          errors,
          selectedOut: selectedOut?.generationByBook,
        );
      } else if (_folderLinkFileNames.contains(name)) {
        await _ingestLinks(
          file,
          repo,
          ingest.links,
          errors,
          bookTitleFromFile: null,
          resolveRef: resolveRef,
          sourceExists: sourceExists,
          attached: attached,
        );
      } else if (lower.endsWith('.links.csv')) {
        final bookTitle = name.substring(0, name.length - '.links.csv'.length);
        await _ingestLinks(
          file,
          repo,
          ingest.links,
          errors,
          bookTitleFromFile: bookTitle,
          resolveRef: resolveRef,
          sourceExists: sourceExists,
          attached: attached,
        );
      } else if (lower.endsWith('.links.json')) {
        final bookTitle = name.substring(0, name.length - '.links.json'.length);
        await _ingestLinks(
          file,
          repo,
          ingest.links,
          errors,
          bookTitleFromFile: bookTitle,
          resolveRef: resolveRef,
          sourceExists: sourceExists,
          attached: attached,
        );
      } else if (lower.endsWith('_links.json')) {
        final baseTitle = name.substring(0, name.length - '_links.json'.length);
        final skipIfAmbiguous = skipStoredAmbiguousLinks && !file.selected;
        final errorsFrom = errors.length;
        final ambiguous = await _ingestNativeLinks(
          file,
          ingest.links,
          errors,
          baseTitle: baseTitle,
          skipIfAmbiguous: skipIfAmbiguous,
          locateBook: locateBook,
          attached: attached,
        );
        // קובץ שמור שנעשה דו-משמעי (למשל כשמסד מצורף נוסף אחריו) מדולג כולו,
        // ואינו חוסם בנייה של שאר הקבצים; קובץ חדש נחסם כרגיל.
        if (ambiguous && skipIfAmbiguous) {
          ingest.links.removeRange(linksFrom, ingest.links.length);
          ingest.skipped.addAll(errors.sublist(errorsFrom));
          errors.removeRange(errorsFrom, errors.length);
        }
      } else {
        errors.add('$name: $kUnrecognizedImportFileMessage');
      }
      selectedOut?.links.addAll(ingest.links.skip(linksFrom));
      selectedOut?.versions.addAll(ingest.versions.skip(versionsFrom));
    }
    ingest.selectedCounts = UserImportResult(
      generationsApplied: selected.generationByBook.length,
      linksApplied: mergeUserLinks(selected.links).length,
      headingsApplied: selected.headingsByBook.length,
      versionsApplied: selected.versions.length,
    );
    return ingest;
  }

  /// [ingestContents] עם הפותרים האמיתיים, ב-isolate ועל חיבורי read-only:
  /// קובץ גדול נפתר דקות, ועל ה-UI isolate זה תוקע את התוכנה.
  static Future<UserImportIngest> ingestContentsInBackground(
    List<ImportedFile> files,
    MyDatabase userDb,
  ) async {
    String? officialDbPath;
    String? officialError;
    try {
      officialDbPath = (await officialUserLinkRepository())?.database.path;
    } on Exception catch (e) {
      officialError = '$e';
    }
    await QueryLoader.initialize();
    return Isolate.run(
      _backgroundIngestTask(
        files,
        userDbPath: userDb.path,
        officialDbPath: officialDbPath,
        officialError: officialError,
        attachedLibraries: await attachedLinkLibraries(),
        queries: QueryLoader.cacheSnapshot,
      ),
    );
  }

  /// המסדים המצורפים התקינים לפי עדיפות; בלי הגדרות טעונות אין רשימה לקרוא.
  static Future<List<AttachedLinkLibrary>> attachedLinkLibraries() async {
    if (!Settings.isInitialized) return const [];
    await AttachedLibraryRegistry.waitForPortablePaths();
    return [
      for (final library in AttachedLibraryRegistry.instance.libraries)
        if (library.isOk)
          (
            slug: library.slug,
            path: library.path,
            immutable: library.immutable,
            visible: library.isVisibleInLibrary,
          ),
    ];
  }

  /// כותב תוצאת פענוח נקייה משגיאות, בדריסה מצטברת.
  static Future<UserImportResult> applyIngest(
    UserImportIngest ingest,
    MyDatabase userDb, {
    String? source,
  }) async {
    assert(ingest.errors.isEmpty);
    final repo = UserContentRepository(userDb);
    for (final entry in ingest.generationByBook.entries) {
      await repo.setBookGeneration(entry.key, entry.value);
    }
    for (final entry in ingest.authorByBook.entries) {
      await repo.setBookAuthor(entry.key, entry.value);
    }
    final contentSource = source ?? UserContentRepository.manualImportSource;
    for (final entry in ingest.headingsByBook.entries) {
      await repo.replaceBookHeadings(
        entry.key,
        entry.value,
        source: contentSource,
      );
    }
    if (ingest.versions.isNotEmpty || ingest.attachedVersions.isNotEmpty) {
      await repo.replaceVersions(
        ingest.versions,
        attachedVersions: ingest.attachedVersions,
        source: contentSource,
      );
    }
    // איחוד רשומות זהות מכל הקבצים (למשל שני צדי צמד דו-כיווני שנורמלו
    // לאותו כיוון), תוך שמירת עוגנים נפרדים באותו צמד-שורות.
    final unique = mergeUserLinks(ingest.links);
    await repo.replaceUserLinks(unique, source: source);

    return UserImportResult(
      generationsApplied: ingest.generationByBook.length,
      linksApplied: unique.length,
      headingsApplied: ingest.headingsByBook.length,
      versionsApplied: ingest.versions.length + ingest.attachedVersions.length,
    );
  }

  static Future<void> _ingestGenerations(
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

  static Future<void> _ingestHeadings(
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

  static Future<void> _ingestVersions(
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

  static Future<void> _ingestLinks(
    ImportedFile file,
    UserContentRepository repo,
    List<UserLinkRecord> out,
    List<String> errors, {
    required String? bookTitleFromFile,
    required UserLinkRefResolver resolveRef,
    required UserLinkSourceChecker sourceExists,
    required AttachedLinkBooks attached,
  }) async {
    final fileName = file.name;
    final ParseResult<ParsedUserLink> parsed;
    try {
      final content = file.content;
      parsed = fileName.toLowerCase().endsWith('.json')
          ? UserImportParser.parseLinksJson(content)
          : UserImportParser.parseLinks(content);
    } catch (e, stackTrace) {
      debugPrint('⚠️ [UserContentImporter] $fileName: $e\n$stackTrace');
      errors.add(SettingsMessages.customFolderFileImportFailed(fileName));
      return;
    }
    for (final err in parsed.errors) {
      errors.add('$fileName ${err.message} (שורה ${err.lineNumber})');
    }
    // אלפי שורות חוזרות על אותו ספר ואותה כתובת; כל חיפוש נעשה פעם אחת.
    final foundCache = <(String, int?, bool), bool>{};
    final refCache = <(String, int?, bool, String?, String), int?>{};
    Future<bool> cachedFound(
      String title,
      int? categoryId,
      bool isUserBook,
    ) async {
      final key = (title, categoryId, isUserBook);
      final cached = foundCache[key];
      if (cached != null) return cached;
      // אישי מאומת מול user_books.db הנתון; רשמי מול seforim.db דרך
      // [sourceExists] — כדי לחסום כותרת שגויה שתיצור קישור מת.
      final found = isUserBook
          ? await repo.bookIdByTitle(title, categoryId: categoryId) != null
          : await sourceExists(
              title: title,
              categoryId: categoryId,
              isUserBook: false,
            );
      return foundCache[key] = found;
    }

    /// ה-slug של הצד: המפורש, או כשהספר חסר במקור שסומן — המסד הגלוי הראשון
    /// שמכיל אותו. '' = הצד אינו במסד מצורף; null = הספר לא נמצא.
    Future<String?> attachedSide(
      String title,
      String? explicitDb,
      Future<bool> Function() foundElsewhere,
    ) async {
      if (explicitDb != null) {
        return (await attached.locate(title, slug: explicitDb))?.slug;
      }
      if (attached.isEmpty || await foundElsewhere()) return '';
      return (await attached.locate(title))?.slug;
    }

    Future<int?> cachedResolveRef({
      required String targetTitle,
      required int? targetCategoryId,
      required bool targetIsUserBook,
      required String? targetDb,
      required String ref,
    }) async {
      final key = (
        targetTitle,
        targetCategoryId,
        targetIsUserBook,
        targetDb,
        ref,
      );
      if (refCache.containsKey(key)) return refCache[key];
      return refCache[key] = targetDb != null
          ? await attached.resolveRef(targetDb, targetTitle, ref)
          : await resolveRef(
              targetTitle: targetTitle,
              targetCategoryId: targetCategoryId,
              targetIsUserBook: targetIsUserBook,
              ref: ref,
            );
    }

    for (final row in parsed.rows) {
      final sourceTitle = bookTitleFromFile ?? row.sourceBookTitle;
      if (sourceTitle == null || sourceTitle.isEmpty) {
        errors.add('$fileName: חסר ספר מקור (עמודת "ספר_מקור")');
        continue;
      }
      final sourceDb = await attachedSide(
        sourceTitle,
        row.sourceDb,
        () => cachedFound(
          sourceTitle,
          row.sourceCategoryId,
          row.sourceIsUserBook,
        ),
      );
      final sourceFound = sourceDb == null
          ? false
          : sourceDb.isNotEmpty ||
                await cachedFound(
                  sourceTitle,
                  row.sourceCategoryId,
                  row.sourceIsUserBook,
                );
      if (!sourceFound) {
        errors.add('$fileName: ספר המקור "$sourceTitle" לא נמצא');
        continue;
      }
      // יעד שלא נמצא בלי מסד מפורש נשמר כרגיל (כמו בלי מסדים מצורפים).
      final targetDb =
          await attachedSide(
            row.targetTitle,
            row.targetDb,
            () => cachedFound(
              row.targetTitle,
              row.targetCategoryId,
              row.targetIsUserBook,
            ),
          ) ??
          (row.targetDb == null ? '' : null);
      if (targetDb == null) {
        errors.add('$fileName: ספר היעד "${row.targetTitle}" לא נמצא');
        continue;
      }
      final record = await _resolveRecord(
        sourceTitle,
        row,
        cachedResolveRef,
        fileName,
        errors,
        sourceDb: sourceDb.isEmpty ? null : sourceDb,
        targetDb: targetDb.isEmpty ? null : targetDb,
      );
      if (record != null) out.add(record);
    }
  }

  /// בקובץ native, שם הקובץ מזהה את ספר המקור ו-path_2 את ספר היעד.
  /// אינדקסי השורות נבדקים מול totalLines של כל ספר. מחזיר אם נמצא בו ספר
  /// דו-משמעי.
  static Future<bool> _ingestNativeLinks(
    ImportedFile file,
    List<UserLinkRecord> out,
    List<String> errors, {
    required String baseTitle,
    required bool skipIfAmbiguous,
    required UserLinkBookLocator locateBook,
    required AttachedLinkBooks attached,
  }) async {
    final fileName = file.name;
    final ParseResult<ParsedNativeLink> parsed;
    try {
      parsed = UserImportParser.parseNativeLinksJson(file.content);
    } catch (e, stackTrace) {
      debugPrint('⚠️ [UserContentImporter] $fileName: $e\n$stackTrace');
      errors.add(SettingsMessages.customFolderFileImportFailed(fileName));
      return false;
    }
    for (final err in parsed.errors) {
      errors.add('$fileName ${err.message} (שורה ${err.lineNumber})');
    }

    // התאמה מדויקת קודמת לכתיב קרוב, גם אם היא במסד מצורף.
    Future<_LocatedLinkBook?> locate(String title) async {
      final found = await locateBook(title);
      if (found?.title != title) {
        final inAttached = await attached.locate(title);
        if (inAttached != null) {
          return (
            title: title,
            isUserBook: false,
            categoryId: null,
            totalLines: inAttached.totalLines > 0
                ? inAttached.totalLines
                : null,
            isDependentOnly: inAttached.isDependentOnly,
            db: inAttached.slug,
          );
        }
        if (found != null && await attached.hasLooseTitle(title)) {
          throw AmbiguousUserLinkBookException(title, normalized: true);
        }
      } else if (await attached.locate(
            title,
            requireKnownAbsence: !skipIfAmbiguous,
          ) !=
          null) {
        // ב-native אין סימון מסד שמכריע בהתנגשות עם ספר אישי או רשמי.
        throw AmbiguousUserLinkBookException(title);
      }
      if (found == null) return null;
      return (
        title: found.title,
        isUserBook: found.isUserBook,
        categoryId: found.categoryId,
        totalLines: found.totalLines,
        isDependentOnly: found.isDependentOnly,
        db: null,
      );
    }

    String ambiguity(AmbiguousUserLinkBookException e) => e.normalized
        ? e.details
        : 'קיים ביותר ממקור אחד (אישי, רשמי או מסד מצורף)';

    final _LocatedLinkBook? source;
    try {
      source = await locate(baseTitle);
    } on AmbiguousUserLinkBookException catch (e) {
      errors.add('$fileName: ספר הבסיס "$baseTitle" ${ambiguity(e)}');
      return true;
    } on UnavailableUserLinkCatalogException catch (e) {
      errors.add('$fileName: ${e.message}');
      return false;
    }
    if (source == null) {
      errors.add('$fileName: ספר הבסיס "$baseTitle" לא נמצא בספרייה');
      return false;
    }

    final targetCache = <String, _LocatedLinkBook?>{};
    final ambiguousTargets = <String>{};
    for (final row in parsed.rows) {
      if (ambiguousTargets.contains(row.targetTitle)) continue;
      if (!targetCache.containsKey(row.targetTitle)) {
        try {
          targetCache[row.targetTitle] = await locate(row.targetTitle);
        } on AmbiguousUserLinkBookException catch (e) {
          errors.add(
            '$fileName: ספר היעד "${row.targetTitle}" ${ambiguity(e)}',
          );
          if (skipIfAmbiguous) return true;
          ambiguousTargets.add(row.targetTitle);
          continue;
        } on UnavailableUserLinkCatalogException catch (e) {
          errors.add('$fileName: ${e.message}');
          return false;
        }
      }
      final target = targetCache[row.targetTitle];
      if (target == null) {
        errors.add('$fileName: ספר היעד "${row.targetTitle}" לא נמצא בספרייה');
        continue;
      }
      final sourceLines = source.totalLines;
      final targetLines = target.totalLines;
      if (sourceLines != null && row.sourceLineNumber > sourceLines) {
        errors.add(
          '$fileName: שורה ${row.sourceLineNumber} חורגת מגבולות '
          '"$baseTitle" ($sourceLines שורות)',
        );
        continue;
      }
      if (targetLines != null && row.targetLineNumber > targetLines) {
        errors.add(
          '$fileName: שורה ${row.targetLineNumber} חורגת מגבולות '
          '"${row.targetTitle}" ($targetLines שורות)',
        );
        continue;
      }
      if (sourceLines != null &&
          row.sourceLineNumberEnd != null &&
          row.sourceLineNumberEnd! > sourceLines) {
        errors.add(
          '$fileName: שורת-סיום ${row.sourceLineNumberEnd} חורגת מגבולות '
          '"$baseTitle" ($sourceLines שורות)',
        );
        continue;
      }
      if (targetLines != null &&
          row.targetLineNumberEnd != null &&
          row.targetLineNumberEnd! > targetLines) {
        errors.add(
          '$fileName: שורת-סיום ${row.targetLineNumberEnd} חורגת מגבולות '
          '"${row.targetTitle}" ($targetLines שורות)',
        );
        continue;
      }
      // צמד קבצים דו-כיווני של הכלי מייצר גם רשומת מפרש→בסיס; מנרמלים אותה
      // לכיוון הקנוני (בסיס→מפרש) כך שהיא מתלכדת עם הרשומה מהקובץ של הבסיס.
      // ציטוט בטקסט נשמר כ-LINKER: מוצג בגוף הטקסט ונפתח ישר בספר היעד.
      final connectionType = switch (row.connectionType) {
        LinkTypes.linker => LinkTypes.commentary,
        kInlineLinkerImportType => LinkTypes.linker,
        final type => type,
      };
      final flip =
          LinkTypes.isDependentTextLink(connectionType) &&
          source.isUserBook &&
          !target.isUserBook &&
          !target.isDependentOnly;
      out.add(
        flip
            ? UserLinkRecord(
                sourceTitle: target.title,
                sourceCategoryId: target.categoryId,
                sourceIsUserBook: target.isUserBook,
                sourceDb: target.db,
                sourceLineIndex: row.targetLineNumber - 1,
                targetTitle: source.title,
                targetCategoryId: source.categoryId,
                targetIsUserBook: source.isUserBook,
                targetDb: source.db,
                targetLineIndex: row.sourceLineNumber - 1,
                sourceLineIndexEnd: row.targetLineNumberEnd == null
                    ? null
                    : row.targetLineNumberEnd! - 1,
                targetLineIndexEnd: row.sourceLineNumberEnd == null
                    ? null
                    : row.sourceLineNumberEnd! - 1,
                connectionType: connectionType,
              )
            : UserLinkRecord(
                sourceTitle: source.title,
                sourceCategoryId: source.categoryId,
                sourceIsUserBook: source.isUserBook,
                sourceDb: source.db,
                sourceLineIndex: row.sourceLineNumber - 1,
                targetTitle: target.title,
                targetCategoryId: target.categoryId,
                targetIsUserBook: target.isUserBook,
                targetDb: target.db,
                targetRef: row.targetRef,
                targetLineIndex: row.targetLineNumber - 1,
                anchorStart: row.anchorStart,
                anchorEnd: row.anchorEnd,
                anchorLabel: row.anchorLabel,
                sourceLineIndexEnd: row.sourceLineNumberEnd == null
                    ? null
                    : row.sourceLineNumberEnd! - 1,
                targetLineIndexEnd: row.targetLineNumberEnd == null
                    ? null
                    : row.targetLineNumberEnd! - 1,
                targetRefEnd: row.targetRefEnd,
                connectionType: connectionType,
              ),
      );
    }
    return ambiguousTargets.isNotEmpty;
  }

  /// בונה רשומת קישור עם אינדקס-שורה ביעד. "מיקום_יעד" מספרי = אינדקס שורה
  /// ישיר (1-based); אחרת זו כתובת טקסטואלית שנפתרת לשורה דרך [resolveRef].
  /// מחזיר null (ומוסיף שגיאה) אם חסרה כתובת או שהכתובת לא נפתרה.
  static Future<UserLinkRecord?> _resolveRecord(
    String sourceTitle,
    ParsedUserLink row,
    Future<int?> Function({
      required String targetTitle,
      required int? targetCategoryId,
      required bool targetIsUserBook,
      required String? targetDb,
      required String ref,
    })
    resolveRef,
    String fileName,
    List<String> errors, {
    String? sourceDb,
    String? targetDb,
  }) async {
    final ref = row.targetRef?.trim();
    if (ref == null || ref.isEmpty) {
      errors.add('$fileName: חסר מיקום_יעד לקישור אל "${row.targetTitle}"');
      return null;
    }
    final numeric = int.tryParse(ref);
    final int targetLineIndex;
    if (numeric != null) {
      if (numeric < 1) {
        errors.add('$fileName: מיקום_יעד לא חוקי: "$ref"');
        return null;
      }
      targetLineIndex = numeric - 1;
    } else {
      final resolved = await resolveRef(
        targetTitle: row.targetTitle,
        targetCategoryId: row.targetCategoryId,
        targetIsUserBook: row.targetIsUserBook,
        targetDb: targetDb,
        ref: ref,
      );
      if (resolved == null) {
        errors.add(
          '$fileName: לא נמצא המיקום "$ref" בספר "${row.targetTitle}"',
        );
        return null;
      }
      targetLineIndex = resolved;
    }
    // קישור תלוי-טקסט (פירוש/תרגום) נשמר בכיוון הקנוני של seforim.db —
    // הבסיס הוא המקור. בפורמט ה-CSV עמודת המקור היא המפרש, לכן הופכים:
    // כך המפרש מוצג בפאנל המפרשים של הבסיס, והבסיס כ'מקור' בפאנל הקישורים.
    if (LinkTypes.isDependentTextLink(row.connectionType)) {
      return UserLinkRecord(
        sourceTitle: row.targetTitle,
        sourceCategoryId: targetDb == null ? row.targetCategoryId : null,
        sourceIsUserBook: targetDb == null && row.targetIsUserBook,
        sourceDb: targetDb,
        sourceLineIndex: targetLineIndex,
        targetTitle: sourceTitle,
        targetCategoryId: sourceDb == null ? row.sourceCategoryId : null,
        targetIsUserBook: sourceDb == null && row.sourceIsUserBook,
        targetDb: sourceDb,
        targetLineIndex: row.sourceLineNumber - 1,
        connectionType: row.connectionType,
      );
    }
    return UserLinkRecord(
      sourceTitle: sourceTitle,
      sourceCategoryId: sourceDb == null ? row.sourceCategoryId : null,
      sourceIsUserBook: sourceDb == null && row.sourceIsUserBook,
      sourceDb: sourceDb,
      sourceLineIndex: row.sourceLineNumber - 1,
      targetTitle: row.targetTitle,
      targetCategoryId: targetDb == null ? row.targetCategoryId : null,
      targetIsUserBook: targetDb == null && row.targetIsUserBook,
      targetDb: targetDb,
      // כתובת טקסטואלית נשמרת להצגה; מספרית מיותרת (heRef נופל לכותרת היעד).
      targetRef: numeric != null ? null : ref,
      targetLineIndex: targetLineIndex,
      connectionType: row.connectionType,
    );
  }

  static String _baseName(String path) =>
      path.replaceAll('\\', '/').split('/').last;
}

typedef _LocatedLinkBook = ({
  String title,
  bool isUserBook,
  int? categoryId,
  int? totalLines,
  bool isDependentOnly,
  String? db,
});

/// מה שהפענוח הפיק, לפני כתיבה. bookId → דור / מחבר (אחרון מנצח).
class UserImportIngest {
  final generationByBook = <int, String>{};
  final authorByBook = <int, String>{};
  final links = <UserLinkRecord>[];
  final headingsByBook = <int, List<UserAltTocStructureData>>{};
  final versions = <UserBookVersionRecord>[];
  final attachedVersions = <AttachedBookVersionRecord>[];
  final errors = <String>[];

  /// שגיאות של קבצים שמורים שדולגו כי ספר בהם דו-משמעי; אינן חוסמות.
  final skipped = <String>[];

  UserImportIngest._();

  /// מה שהפיקו רק הקבצים המסומנים [ImportedFile.selected], בספירה של
  /// [UserContentImporter.applyIngest] — זה מה שמדווח למשתמש.
  var selectedCounts = const UserImportResult();
}

// פונקציה נפרדת: סגירה בתוך המתודה הייתה לוכדת את userDb, שאינו נשלח.
Future<UserImportIngest> Function() _backgroundIngestTask(
  List<ImportedFile> files, {
  required String userDbPath,
  required String? officialDbPath,
  required String? officialError,
  required List<AttachedLinkLibrary> attachedLibraries,
  required Map<String, Map<String, String>> queries,
}) => () async {
  QueryLoader.seedCache(queries);
  final userDb = MyDatabase.withPath(userDbPath, readOnly: true);
  final officialDb = officialDbPath == null
      ? null
      : MyDatabase.withPath(officialDbPath, readOnly: true, official: true);
  final attachedBooks = AttachedLinkBooks.open(attachedLibraries);
  try {
    (await userDb.database).execute('PRAGMA busy_timeout=5000');
    final resolvers = userLinkResolversFor(
      userDb,
      officialRepository: officialDb == null
          ? null
          : SeforimRepository(officialDb),
      officialError: officialError == null
          ? null
          : _OfficialCatalogException(officialError),
    );
    return await UserContentImporter.ingestContents(
      files,
      userDb,
      resolveRef: resolvers.resolveRef,
      sourceExists: resolvers.sourceExists,
      locateBook: resolvers.locateBook,
      attachedBooks: attachedBooks,
      skipStoredAmbiguousLinks: true,
    );
  } finally {
    userDb.close();
    officialDb?.close();
    attachedBooks.close();
  }
};

/// כשל פתיחת seforim.db בצד הראשי, נזרק ב-isolate רק כשבאמת פונים אליו.
class _OfficialCatalogException implements Exception {
  final String message;

  const _OfficialCatalogException(this.message);

  @override
  String toString() => message;
}

/// ההסבר שמוצג למשתמש כשבחר קובץ ששמו אינו מזוהה.
const String kUnrecognizedImportFileMessage =
    'קובץ לא מזוהה (צפוי "דורות.csv", "כותרות.csv", "גרסאות.csv", '
    '"<ספר>.links.csv", "<ספר>.links.json" או "<ספר>_links.json")';

/// בצמד-שורות, כל `anchorStart` שונה הוא רשומה נפרדת; רשומה חסרת-עוגן (הצד
/// ההפוך של צמד דו-כיווני) נבלעת במעוגנת ומשלימה לה heRef.
@visibleForTesting
List<UserLinkRecord> mergeUserLinks(List<UserLinkRecord> links) {
  final groups = <String, List<UserLinkRecord>>{};
  for (final link in links) {
    final key = [
      link.sourceIsUserBook,
      link.sourceCategoryId,
      link.sourceTitle,
      link.sourceLineIndex,
      link.targetIsUserBook,
      link.targetCategoryId,
      link.targetTitle,
      link.targetLineIndex,
      link.connectionType,
      link.sourceDb,
      link.targetDb,
    ].join('|');
    (groups[key] ??= []).add(link);
  }
  return [for (final group in groups.values) ..._mergeLinkGroup(group)];
}

List<UserLinkRecord> _mergeLinkGroup(List<UserLinkRecord> group) {
  if (group.length == 1) return group;
  final anchored = <int, UserLinkRecord>{};
  UserLinkRecord? plain;
  for (final link in group) {
    final start = link.anchorStart;
    if (start == null) {
      if (plain == null || _linkRichness(link) > _linkRichness(plain)) {
        plain = link;
      }
    } else if (anchored[start] == null ||
        _linkRichness(link) > _linkRichness(anchored[start]!)) {
      anchored[start] = link;
    }
  }
  if (anchored.isEmpty) return [plain!];
  final starts = anchored.keys.toList()..sort();
  return [
    for (final start in starts)
      // מה שיש ברשומה חסרת-העוגן ואין במעוגנת (heRef, קצות טווח) שווה
      // לתצוגה גם בה, ואובד אילו היא הייתה פשוט נזרקת.
      plain == null
          ? anchored[start]!
          : anchored[start]!.fillMissingFrom(plain),
  ];
}

/// כמה שדות-תצוגה אופציונליים הרשומה נושאת — מכריע בין שתי רשומות שקולות.
int _linkRichness(UserLinkRecord link) => [
  link.targetRef,
  link.anchorEnd,
  link.anchorLabel,
  link.sourceLineIndexEnd,
  link.targetLineIndexEnd,
  link.targetRefEnd,
].where((value) => value != null).length;

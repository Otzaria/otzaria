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

part 'user_content_importer_links.dart';
part 'user_content_importer_sections.dart';

part 'user_link_merge.dart';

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

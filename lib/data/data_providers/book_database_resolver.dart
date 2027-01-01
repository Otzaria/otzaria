import 'dart:io';

import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/official_book_title_renames.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/models/book_source.dart';

class ResolvedBookRepositoryCandidate {
  final SeforimRepository repository;
  final BookSource source;

  const ResolvedBookRepositoryCandidate({
    required this.repository,
    required this.source,
  });
}

class ResolvedDbBookRecord {
  final migration_models.Book book;
  final SeforimRepository repository;
  final BookSource source;

  const ResolvedDbBookRecord({
    required this.book,
    required this.repository,
    required this.source,
  });
}

class BookDatabaseResolver {
  static const String _personalRootTitle = 'ספרים אישיים';

  /// המקור המשוער של ספר: [source] כשאינו רשמי, אחרת אישי כשהנתיב שלו
  /// מתחיל בשורש 'ספרים אישיים' (ספר שהמקור שלו לא נשמר).
  static BookSource likelySource({
    BookSource source = BookSource.official,
    String? categoryPath,
  }) {
    if (!source.isOfficial) return source;
    return _isUnderPersonalRoot(categoryPath)
        ? BookSource.user
        : BookSource.official;
  }

  static bool _isUnderPersonalRoot(String? categoryPath) {
    if (categoryPath == null || categoryPath.trim().isEmpty) {
      return false;
    }

    final normalized = categoryPath
        .replaceAll('\\', '/')
        .replaceAll(', ', '/')
        .replaceAll(',', '/')
        .trim();
    if (normalized.isEmpty) {
      return false;
    }

    final firstSegment = normalized
        .split('/')
        .map((segment) => segment.trim())
        .firstWhere((segment) => segment.isNotEmpty, orElse: () => '');
    return firstSegment == _personalRootTitle;
  }

  /// מאתר ספר לפי מאפייניו במסדי הספרייה.
  ///
  /// [preferSource] נבדק ראשון; [officialOnly] מונע fallback ל-`user_books.db`.
  /// [throwIfUnavailable] מדווח על מסד קיים שקריאה ממנו אינה זמינה.
  static Future<ResolvedDbBookRecord?> resolveBook({
    required String title,
    int? categoryId,
    String? fileType,
    String? filePath,
    BookSource preferSource = BookSource.official,
    bool officialOnly = false,
    bool throwIfUnavailable = false,
  }) async {
    // כל מסד נטען רק כשמגיעים אליו: ספר שנמצא במסד המועדף אינו פותח את
    // user_books.db ואינו בודק את הרשאת הכתיבה של תיקיית המסדים.
    final candidates = <ResolvedBookRepositoryCandidate>[];
    final sources = officialOnly
        ? const {BookSource.official}
        : _candidateSources(preferSource);
    for (final source in sources) {
      final repository = await _loadRepositoryFor(source);
      if (repository != null) {
        candidates.add(
          ResolvedBookRepositoryCandidate(
            repository: repository,
            source: source,
          ),
        );
      }
      if (throwIfUnavailable && identical(source, sources.first)) {
        if (!preferSource.isAttached &&
            SqliteDataProvider.instance.isClosedForExternalWrite) {
          throw const DbReadWorkerSuspended();
        }
        if (candidates.isEmpty &&
            preferSource is AttachedBookSource &&
            AttachedLibraryRegistry.instance.libraryFor(preferSource.slug) !=
                null) {
          throw StateError('Cannot read attached library ${preferSource.slug}');
        }
      }
      final book = repository == null
          ? null
          : await resolveBookInCandidates(
              title: title,
              candidates: [candidates.last],
              categoryId: categoryId,
              fileType: fileType,
              filePath: filePath,
              allowLegacyOfficialTitle: false,
            );
      if (book != null) return book;
    }

    return filePath == null || filePath.trim().isEmpty
        ? resolveLegacyOfficialBook(title, candidates, fileType: fileType)
        : null;
  }

  /// מאתר ספר ב-DB לפי `bookId` במסד של [source] בלבד — מרחבי ה-id של
  /// המסדים חופפים, ולכן הקורא חייב לדעת את המקור.
  static Future<ResolvedDbBookRecord?> resolveBookById(
    int bookId, {
    BookSource source = BookSource.official,
  }) async {
    final repository = await _loadRepositoryFor(source);
    if (repository == null) return null;
    final book = await repository.getBook(bookId);
    if (book == null) return null;
    return ResolvedDbBookRecord(
      book: book,
      repository: repository,
      source: source,
    );
  }

  static Future<ResolvedDbBookRecord?> resolveBookInCandidates({
    required String title,
    required List<ResolvedBookRepositoryCandidate> candidates,
    int? categoryId,
    String? fileType,
    String? filePath,
    bool allowLegacyOfficialTitle = true,
  }) async {
    final normalizedFileType = fileType?.trim().toLowerCase();
    final normalizedFilePath = filePath?.trim();

    for (final candidate in candidates) {
      final repository = candidate.repository;
      // categoryId טבעי לכל מסד: categoryId של seforim על מועמד user_books
      // פשוט מחזיר null, וממשיכים למועמד הבא.
      final candidateCategoryId = categoryId;

      // filePath ו-fileType שייכים רק לסכמת user_books; ל-seforim.db v3 אין
      // עמודות אלה, ולכן מריצים את החיפושים האלה רק על מועמד user_books.
      if (candidate.source.isUser &&
          normalizedFilePath != null &&
          normalizedFilePath.isNotEmpty) {
        final bookByPath = await repository.getExternalBookByFilePath(
          normalizedFilePath,
        );
        if (bookByPath != null) {
          return ResolvedDbBookRecord(
            book: bookByPath,
            repository: repository,
            source: candidate.source,
          );
        }
      }

      if (candidate.source.isUser &&
          candidateCategoryId != null &&
          normalizedFileType != null &&
          normalizedFileType.isNotEmpty) {
        final bookByCompositeKey = await repository
            .getBookByTitleCategoryAndFileType(
              title,
              candidateCategoryId,
              normalizedFileType,
            );
        if (bookByCompositeKey != null) {
          return ResolvedDbBookRecord(
            book: bookByCompositeKey,
            repository: repository,
            source: candidate.source,
          );
        }
      }

      final book = await findBookInRepository(
        repository,
        title,
        categoryId: candidateCategoryId,
      );
      if (book != null) {
        return ResolvedDbBookRecord(
          book: book,
          repository: repository,
          source: candidate.source,
        );
      }
    }

    return allowLegacyOfficialTitle &&
            (normalizedFilePath == null || normalizedFilePath.isEmpty)
        ? resolveLegacyOfficialBook(title, candidates, fileType: fileType)
        : null;
  }

  /// פותר שם קודם של ספר רשמי לאחר שכל ההתאמות המדויקות מוצו.
  static Future<ResolvedDbBookRecord?> resolveLegacyOfficialBook(
    String title,
    List<ResolvedBookRepositoryCandidate> candidates, {
    String? fileType,
  }) async {
    if (BookCompositeKey.normalizeFileType(fileType) != 'txt') return null;
    final rename = officialBookTitleRenames[title];
    if (rename == null) return null;
    for (final candidate in candidates) {
      if (!candidate.source.isOfficial) continue;
      final book = await candidate.repository.getBook(rename.id);
      if (book != null && book.title == rename.title) {
        return ResolvedDbBookRecord(
          book: book,
          repository: candidate.repository,
          source: candidate.source,
        );
      }
    }
    return null;
  }

  /// מאתר את [title] ב-[repository] לפי [categoryId], ואחרת לפי השם בלבד — קטגוריה
  /// שנשמרה בכרטיסייה או בהיסטוריה מתיישנת כשהספרייה מוחלפת.
  static Future<migration_models.Book?> findBookInRepository(
    SeforimRepository repository,
    String title, {
    int? categoryId,
    bool includeRelations = true,
  }) async {
    final dao = includeRelations ? null : repository.database.bookDao;
    if (categoryId != null) {
      final book =
          await (dao?.getBookByTitleAndCategory(title, categoryId) ??
              repository.getBookByTitleAndCategory(title, categoryId));
      if (book != null) return book;
    }
    return dao?.getBookByTitle(title) ?? repository.getBookByTitle(title);
  }

  static Future<String> buildCategoryPath(
    SeforimRepository repository,
    int categoryId,
  ) => repository.getCategoryPath(categoryId);

  /// מועמדי המסדים לפי הסדר: [preferSource] תחילה, ואחריו רשמי ואז אישי.
  /// מסד מצורף אינו נופל לשאר המסדים — ספר בשם זהה שם הוא ספר אחר.
  static Future<List<ResolvedBookRepositoryCandidate>>
  loadRepositoryCandidates({
    BookSource preferSource = BookSource.official,
  }) async {
    final candidates = <ResolvedBookRepositoryCandidate>[];
    for (final source in _candidateSources(preferSource)) {
      final repository = await _loadRepositoryFor(source);
      if (repository != null) {
        candidates.add(
          ResolvedBookRepositoryCandidate(
            repository: repository,
            source: source,
          ),
        );
      }
    }
    return candidates;
  }

  static Set<BookSource> _candidateSources(BookSource preferSource) =>
      preferSource.isAttached
      ? {preferSource}
      : {preferSource, BookSource.official, BookSource.user};

  /// המאגר של [source], או null כשהמסד אינו קיים או אינו נגיש.
  static Future<SeforimRepository?> _loadRepositoryFor(BookSource source) {
    return switch (source) {
      OfficialBookSource() => _loadOfficialRepository(),
      UserBookSource() => _loadUserBooksRepositoryIfExists(),
      AttachedBookSource(:final slug) =>
        AttachedLibraryRegistry.instance.repositoryFor(slug),
    };
  }

  static Future<SeforimRepository?> _loadOfficialRepository() async {
    final provider = SqliteDataProvider.instance;
    if (!provider.isInitialized) {
      await provider.initialize();
    }
    return provider.repository;
  }

  static Future<SeforimRepository?> _loadUserBooksRepositoryIfExists() async {
    final userBooksDbPath = await UserBooksDatabaseHolder.resolveDbPath();
    if (!await File(userBooksDbPath).exists()) {
      return null;
    }

    return UserBooksDatabaseHolder.instance.repository;
  }
}

import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/book_common/utils/commentator_name_matching.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/external_link_core.dart'
    show kExternalTargetOfficial;
import 'package:otzaria/attached_libraries/repository/external_link_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/migration/database/book_read.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/settings/services/category_commentators_service.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' show splitByEra;

typedef _CommentatorDefault = ({
  String title,
  int position,
  BookSource source,
  int? bookId,
});

/// מחלקה לניהול מפרשי ברירת המחדל ("מפרשים בסיסיים") של ספר.
///
/// המפרשים קודמים לתרגומים. `position` קובע את מיקומי צורת הדף בכל סוג,
/// ו-[getBaseCommentators] קובע את סדר הקריאה.
class DefaultCommentators {
  /// מחזיר את מפרשי ותרגומי ברירת המחדל של [book], ממוינים לפי `position`.
  ///
  /// נקרא מהמסד של הספר (seforim.db או מסד מצורף); לספר אישי — ריק. אחריהם
  /// באים מפרשים ממסדים מצורפים אחרים (`external_default_commentator`).
  static Future<
    ({List<({String title, int position})> commentators, List<String> targums})
  >
  fetchDefaults(Book book) async {
    final data = await _fetchDefaults(book);
    return (
      commentators: [
        for (final c in data.commentators)
          (title: c.title, position: c.position),
      ],
      targums: data.targums,
    );
  }

  static Future<
    ({List<_CommentatorDefault> commentators, List<String> targums})
  >
  _fetchDefaults(Book book) async {
    const empty = (
      commentators: <_CommentatorDefault>[],
      targums: <String>[],
    );

    final source = book.source;
    final repository = switch (source) {
      OfficialBookSource() =>
        _needsReopen ? await _reopenedRepository() : _provider.repository,
      UserBookSource() => null,
      AttachedBookSource(:final slug) =>
        await AttachedLibraryRegistry.instance.repositoryFor(slug),
    };
    if (repository == null) return empty;

    final rows = source.isOfficial
        ? await repository.database.readBooks<DefaultCommentatorRows?>(
            BookReadOperation.defaultCommentators,
            [book.title, book.categoryId],
          )
        : await _selectAttachedDefaultRows(repository, book);
    if (rows == null) return empty;

    final commentators = <_CommentatorDefault>[
      for (final row in rows.commentators)
        (
          title: row['targetBookTitle'] as String,
          position: (row['position'] as num).toInt(),
          source: source,
          bookId: source.isOfficial ? row['targetBookId'] as int? : null,
        ),
    ];
    final targums = [
      for (final row in rows.targums) row['targetBookTitle'] as String,
    ];
    if (AttachedLibraryRegistry.instance.visibleLibraries.isEmpty) {
      return (commentators: commentators, targums: targums);
    }
    final external = await _externalDefaults(book);
    var next = commentators.fold(-1, (m, c) => c.position > m ? c.position : m);
    for (final MapEntry(key: title, value: source)
        in external.commentators.entries) {
      final existing = commentators.indexWhere((c) => c.title == title);
      if (existing != -1) {
        final c = commentators[existing];
        // הכותרת המשותפת מציגה קישורים משני המקורות ולכן השנה עמומה.
        commentators[existing] = (
          title: c.title,
          position: c.position,
          source: c.source,
          bookId: null,
        );
        continue;
      }
      commentators.add((
        title: title,
        position: ++next,
        source: source,
        bookId: null,
      ));
    }
    for (final title in external.targums) {
      if (!targums.contains(title)) targums.add(title);
    }
    return (commentators: commentators, targums: targums);
  }

  /// מפרשים ותרגומים שמסדים מצורפים אחרים מציעים ל-[book], לפי עדיפות המסד
  /// ואז `position`. נכלל רק ספר שמקושר בפועל ל-[book] ומוצג ברשימת מפרשיו.
  static Future<({Map<String, BookSource> commentators, List<String> targums})>
  _externalDefaults(Book book) async {
    final commentators = <String, BookSource>{};
    final targums = <String>[];
    final ownSlug = switch (book.source) {
      AttachedBookSource(:final slug) => slug,
      _ => null,
    };
    final linked = await ExternalLinkRepository.instance.commentatorSources(
      title: book.title,
      categoryId: book.categoryId,
      source: book.source,
    );
    final registry = AttachedLibraryRegistry.instance;
    for (final library in registry.visibleLibraries) {
      final source = BookSource.attached(library.slug);
      if (library.slug == ownSlug || !linked.containsValue(source)) continue;
      final repository = await registry.repositoryFor(library.slug);
      if (repository == null) continue;
      final rows = await repository.database.linkDao
          .selectExternalDefaultCommentators(book.title);
      for (final row in rows) {
        final title = row['commentatorTitle'] as String;
        if (linked[title] != source) continue;
        if (!_targetsBook(row['targetSource'] as String?, ownSlug)) continue;
        switch (row['kind']) {
          case 'commentator':
            commentators[title] = source;
          case 'targum':
            targums.add(title);
        }
      }
    }
    return (commentators: commentators, targums: targums);
  }

  /// `targetSource`: NULL — כל מקור; 'official' — הספרייה הרשמית; אחרת
  /// library_id של המסד שבו הספר.
  static bool _targetsBook(String? targetSource, String? ownSlug) {
    final value = targetSource?.trim() ?? '';
    if (value.isEmpty) return true;
    if (value.toLowerCase() == kExternalTargetOfficial) return ownSlug == null;
    return AttachedLibraryProbe.sanitizeSlug(value) == ownSlug;
  }

  static Future<DefaultCommentatorRows?> _selectAttachedDefaultRows(
    SeforimRepository repository,
    Book book,
  ) async {
    final dbBook = await BookDatabaseResolver.findBookInRepository(
      repository,
      book.title,
      categoryId: book.categoryId,
    );
    if (dbBook == null) return null;
    final linkDao = repository.database.linkDao;
    return (
      commentators: await linkDao.selectDefaultCommentators(dbBook.id),
      targums: await linkDao.selectDefaultTargums(dbBook.id),
    );
  }

  static SqliteDataProvider get _provider => SqliteDataProvider.instance;

  /// חיבור שמעולם לא נפתח שייך לאתחול האפליקציה.
  static bool get _needsReopen =>
      !_provider.isInitialized && _provider.canReopenAfterClose;

  static Future<SeforimRepository?> _reopenedRepository() async {
    await _provider.initialize();
    return _provider.repository;
  }

  /// מחזיר את רשימת המפרשים הבסיסיים של [book] (מפרשים ואחריהם תרגומים)
  /// בסדר הקריאה (issue #7781): המפרשים לפי דורות כמו בקבוצות הבחירה, ובתוך
  /// דור לפי שנת פטירה; התרגומים לפי `position`. מפרש בלי שנה ידועה נשאר
  /// במקומו, ו-`position` ממשיך לקבוע את עמודות צורת הדף.
  /// משמש לבחירה ההתחלתית ולהקדמת המפרשים הבסיסיים בתוך קבוצות הדורות.
  static Future<List<String>> getBaseCommentators(
    Book book, {
    BookChronologyRepository? chronologyRepository,
  }) async {
    final data = await _fetchDefaults(book);
    final titles = [for (final c in data.commentators) c.title];
    if (titles.length < 2) return [...titles, ...data.targums];
    final eras = await splitByEra(
      titles,
      source: book.source,
      sourceByTitle: {
        for (final c in data.commentators)
          if (c.source != book.source) c.title: c.source,
      },
    );
    final officialIds = <String, int?>{};
    for (final c in data.commentators) {
      if (c.source.isOfficial) {
        officialIds.update(c.title, (_) => null, ifAbsent: () => c.bookId);
      }
    }
    final deathYears = <String, int>{};
    if (eras.values.any(
      (era) => era.where((title) => officialIds[title] != null).length > 1,
    )) {
      final chronology =
          chronologyRepository ?? BookChronologyRepository.instance;
      await chronology.warmUpDeathYearsById();
      for (final MapEntry(key: title, value: id) in officialIds.entries) {
        if (id == null) continue;
        if (chronology.cachedDeathYearById(id) case final int year) {
          deathYears[title] = year;
        }
      }
    }
    return [
      for (final era in eras.values) ..._byDeathYearInPlace(era, deathYears),
      ...data.targums,
    ];
  }

  /// בעלי שנה מתחלפים ביניהם לפי השנה; מי שאין לו שנה נשאר במקומו.
  static List<String> _byDeathYearInPlace(
    List<String> group,
    Map<String, int> deathYears,
  ) {
    final dated = group.where(deathYears.containsKey).toList()
      ..sort((a, b) {
        final byYear = deathYears[a]!.compareTo(deathYears[b]!);
        return byYear != 0
            ? byYear
            : group.indexOf(a).compareTo(group.indexOf(b));
      });
    final next = dated.iterator;
    return [
      for (final title in group)
        deathYears.containsKey(title) && next.moveNext() ? next.current : title,
    ];
  }

  /// מחזיר את בחירת המפרשים ההתחלתית לפאנל/כרטסיית המפרשים של [book]:
  /// מפרשים קבועים שהמשתמש קבע לקטגוריה (אם יש), אחרת מפרשי ברירת המחדל
  /// מה-DB, אחרת כל המפרשים אם יש עד 4.
  /// כשאין ברירת מחדל ויש יותר מ-4 מפרשים — מחזיר רשימה ריקה (בחירה ידנית).
  /// [availableCommentators] = המפרשים הזמינים בפועל לספר.
  static Future<List<String>> getInitialSelection(
    Book book, {
    required List<String> availableCommentators,
    List<String>? baseCommentators,
  }) async {
    if (availableCommentators.isEmpty) return const [];
    final migration = DataRepository.activeCategorySettingsMigration;
    if (migration != null &&
        CategoryCommentatorsService.hasLegacySettingsFor(
          bookCategoriesSource(book),
        )) {
      await migration;
    }
    if (CategoryCommentatorsService.loadsAll(bookCategoriesSource(book))) {
      return List<String>.from(availableCommentators);
    }

    final categorySelection = _resolveCategorySelection(
      book,
      availableCommentators,
    );
    if (categorySelection != null) return categorySelection;

    final base = baseCommentators ?? await getBaseCommentators(book);
    final resolved = <String>[];
    for (final name in base) {
      final match = findMatchingCommentator(name, availableCommentators);
      if (match != null && !resolved.contains(match)) {
        resolved.add(match);
      }
    }
    if (resolved.isNotEmpty) return resolved;

    if (availableCommentators.length <= 4) {
      return List<String>.from(availableCommentators);
    }
    return const [];
  }

  /// המפרשים הקבועים שהמשתמש קבע לקטגוריה של [book], כשמות מלאים מתוך
  /// הזמינים. null כשאין קביעה או כשאף שם לא נפתר בספר הזה (ואז נופלים
  /// לברירת המחדל מה-DB). רשימה ריקה שנקבעה במפורש מוחזרת כמות שהיא.
  static List<String>? _resolveCategorySelection(
    Book book,
    List<String> availableCommentators,
  ) {
    final baseNames = CategoryCommentatorsService.loadBaseNames(
      bookCategoriesSource(book),
    );
    if (baseNames == null) return null;
    if (baseNames.isEmpty) return const [];

    final resolved = <String>[];
    for (final name in baseNames) {
      final match = findMatchingCommentator(
        name,
        availableCommentators,
        commentedBookTitle: book.title,
      );
      if (match != null && !resolved.contains(match)) {
        resolved.add(match);
      }
    }
    return resolved.isEmpty ? null : resolved;
  }

  /// מחליט את בחירת המפרשים האוטומטית לפתיחה, בהתחשב בבחירה שמורה פר-ספר.
  /// בחירה שמורה (גם ריקה) היא מקור-האמת ולכן מבטלת אוטו-בחירה — מחזיר null.
  /// אחרת מחזיר את מפרשי ברירת המחדל ([getInitialSelection]), או null אם אין.
  static Future<List<String>?> resolveAutoSelection(
    Book book, {
    required List<String> availableCommentators,
    required List<String>? savedSelection,
  }) async {
    if (savedSelection != null) return null;
    final defaults = await getInitialSelection(
      book,
      availableCommentators: availableCommentators,
    );
    return defaults.isEmpty ? null : defaults;
  }
}

import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/model_adapters.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/attached_find_ref_worker.dart';
import 'package:otzaria/migration/models/toc_entry.dart' as db_models;

/// עץ כותרות לפי מזהה ומסד שכבר אומתו.
Future<List<TocEntry>> readBookTocTree(
  ResolvedDbBookRecord resolvedBook,
) async {
  final migrationTocEntries = await readBookTocEntries(
    resolvedBook.repository,
    resolvedBook.book.id,
  );

  final Map<int, TocEntry> idToEntry = {};
  final List<TocEntry> rootEntries = [];

  for (final migrationToc in migrationTocEntries) {
    TocEntry? parent;
    if (migrationToc.parentId != null) {
      parent = idToEntry[migrationToc.parentId];
    }

    final otzariaToc = migrationTocToOtzariaToc(migrationToc, parent);
    idToEntry[migrationToc.id] = otzariaToc;

    if (parent != null) {
      parent.children.add(otzariaToc);
    } else {
      rootEntries.add(otzariaToc);
    }
  }

  return rootEntries;
}

/// ערכי ה-TOC של [bookId]. TOC יכול למנות אלפי שורות, ולכן אינו נקרא ב-UI
/// isolate: מסדים מצורפים ב-worker שלהם, וספרי משתמש ב-isolate חד-פעמי.
Future<List<db_models.TocEntry>> readBookTocEntries(
  SeforimRepository repository,
  int bookId,
) async {
  final database = repository.database;
  if (database.isOfficial) {
    return (await FindRefDbIsolate.instance()).getBookTocEntries(bookId);
  }
  if (database.isUntrusted) {
    final target = database.readOnlyTarget;
    final fingerprint = AttachedLibraryRegistry.instance.libraries
        .where((library) => library.path == target.path)
        .firstOrNull
        ?.fingerprint;
    return AttachedFindRefWorker.instance.run(
      target.path,
      immutable: target.immutable,
      version: fingerprint == null
          ? ''
          : '${fingerprint.size}:${fingerprint.modifiedMs}',
      job: _bookTocJob(bookId),
    );
  }
  final userBooks = UserBooksDatabaseHolder.instance;
  if (!identical(userBooks.repositoryIfInitialized, repository)) {
    return database.tocDao.selectByBookIdInIsolate(bookId);
  }
  // הסגירה של user_books.db ממתינה לקריאה, כדי שהחיבור הזמני לא יחזיק את הקובץ.
  var entries = const <db_models.TocEntry>[];
  await userBooks.trackRead(() async {
    entries = await database.tocDao.selectByBookIdInIsolate(bookId);
  });
  return entries;
}

AttachedDbJob<List<db_models.TocEntry>> _bookTocJob(int bookId) =>
    (repository) => repository.getBookTocs(bookId);

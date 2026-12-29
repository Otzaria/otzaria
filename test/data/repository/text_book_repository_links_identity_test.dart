import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/category.dart' as db_model;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:path/path.dart' as path;

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('regular range loader chooses the exact official book ID even when its composite key is shared', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final root = await Directory.systemTemp.createTemp('otzaria-link-book-id-');
    final oldRoot = AppPaths.cachedDataRootPath;
    final provider = DatabaseLibraryProvider.instance;
    final manager = LibraryProviderManager.instance;
    final databasePath = path.join(
      root.path,
      DatabaseConstants.databaseFileName,
    );
    final writer = MyDatabase.withPath(databasePath);
    final seforim = SeforimRepository(writer);
    addTearDown(() async {
      manager.resetForTesting();
      await provider.sqliteProvider.dispose();
      provider.clearCache();
      await UserBooksDatabaseHolder.instance.close();
      writer.close();
      AppPaths.debugOverrideDataRootPath(oldRoot);
      await root.delete(recursive: true);
    });
    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(path.join(root.path, 'data'));
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      path.join(root.path, 'databases'),
    );
    await Settings.setValue(SettingsRepository.keyLibraryPath, root.path);
    await Settings.setValue(SettingsRepository.keyLibraryFolderName, '');
    await Settings.setValue(
      SettingsRepository.keyDbEffectivePath,
      databasePath,
    );
    await seforim.ensureInitialized();
    final source = await seforim.insertSource('source-identity', 1);
    final category = await seforim.insertCategory(
      const db_model.Category(title: 'כללי', level: 0),
    );
    final db = await writer.database;
    db.execute(
      "INSERT OR IGNORE INTO connection_type(name) VALUES ('COMMENTARY'), ('REFERENCE')",
    );
    final commentaryType = db
        .select("SELECT id FROM connection_type WHERE name='COMMENTARY'")
        .single['id'];
    final referenceType = db
        .select("SELECT id FROM connection_type WHERE name='REFERENCE'")
        .single['id'];
    for (final (id, title) in [
      (1, 'ספר זהה'),
      (2, 'ספר זהה'),
      (3, 'מפרש א'),
      (4, 'מפרש ב'),
    ]) {
      db.execute(
        'INSERT INTO book(id,categoryId,sourceId,title,totalLines,fileType) VALUES(?,?,?,?,1,?)',
        [id, category, source, title, 'txt'],
      );
      db.execute(
        'INSERT INTO line(id,bookId,lineIndex,content,heRef) VALUES(?,?,0,?,?)',
        [id, id, 'תוכן', id <= 2 ? 'כתובת זהה' : title],
      );
    }
    for (final (base, target) in [(1, 3), (2, 4)]) {
      db.execute(
        'INSERT INTO link(sourceBookId,sourceLineId,targetBookId,targetLineId,connectionTypeId) VALUES(?,?,?,?,?)',
        [base, base, target, target, commentaryType],
      );
      db.execute(
        'INSERT INTO link(sourceBookId,sourceLineId,targetBookId,targetLineId,connectionTypeId) VALUES(?,?,?,?,?)',
        [target, target, base, base, referenceType],
      );
    }
    await provider.initialize();
    expect(provider.isInitialized, isTrue);
    TextBook book(int id, {bool withCategory = true}) => TextBook(
      id: id,
      title: 'ספר זהה',
      categoryId: withCategory ? category : null,
      fileType: 'txt',
    );
    expect(
      BookCompositeKey.fromBook(book(1)),
      BookCompositeKey.fromBook(book(2)),
    );
    manager.seedMappingsForTesting(
      mapping: {BookCompositeKey.fromBook(book(1))!: provider},
      providers: [provider],
    );
    final repository = TextBookRepository(fileSystem: FileSystemData.instance);
    Future<Set<int?>> outgoing(TextBook book) async => {
      for (final link in await repository.getBookLinksInRange(
        book,
        startIndex: 0,
        endIndex: 0,
      ))
        link.targetBookId,
    };
    for (final (id, target) in [(1, 3), (2, 4)]) {
      expect(await outgoing(book(id)), {target});
      final incoming = await repository.getIncomingLinksInRange(
        book(id),
        startIndex: 0,
        endIndex: 0,
      );
      expect(incoming.map((link) => link.targetBookId).toSet(), {target});
    }
    // הספר המוסתר ראשון בסדר השאילתה; עליו להסתנן לפני LIMIT.
    db.execute(
      'UPDATE link SET connectionTypeId = ? WHERE sourceBookId = 3 AND targetBookId = 1',
      [commentaryType],
    );
    db.execute(
      'INSERT INTO link(sourceBookId,sourceLineId,targetBookId,targetLineId,connectionTypeId) VALUES(4,4,1,1,?)',
      [commentaryType],
    );
    final visibleIncoming = await repository.getIncomingLinksInRange(
      book(1),
      startIndex: 0,
      endIndex: 0,
      hiddenCommentaryBookIds: {3},
      limit: 1,
    );
    expect(visibleIncoming.single.targetBookId, 4);
    final visibleCommentators = await repository.getCommentatorsInLineRange(
      book(1),
      startLine: 0,
      endLine: 0,
      hidesTarget: (_, source, id) => source.isOfficial && id == 3,
    );
    expect(visibleCommentators, isEmpty);
    db.execute('DELETE FROM link WHERE sourceBookId = 4 AND targetBookId = 1');
    db.execute(
      'UPDATE link SET connectionTypeId = ? WHERE sourceBookId = 3 AND targetBookId = 1',
      [referenceType],
    );
    await expectLater(outgoing(book(999)), throwsStateError);

    // Before building the provider map, or even before enriching the category,
    // an already-known database ID must not fall back to another book by name.
    manager.resetForTesting();
    expect(await outgoing(book(2)), {4});
    expect(await outgoing(book(2, withCategory: false)), {4});

    // User links identify the official side by title/category, not book ID.
    // Preserve such links after loading the exact official base links.
    final userDb = (await UserBooksDatabaseHolder.instance.repository).database;
    final userRaw = await userDb.database;
    userRaw.execute('PRAGMA foreign_keys = OFF');
    userRaw.execute(
      'INSERT INTO book(categoryId,sourceId,title) VALUES(1,1,?)',
      ['מפרש אישי'],
    );
    await UserContentRepository(userDb).upsertUserLink(
      UserLinkRecord(
        sourceTitle: 'ספר זהה',
        sourceCategoryId: category,
        sourceIsUserBook: false,
        sourceLineIndex: 0,
        targetTitle: 'מפרש אישי',
        targetIsUserBook: true,
        targetLineIndex: 0,
        connectionType: 'COMMENTARY',
      ),
    );
    manager.seedMappingsForTesting(
      mapping: {BookCompositeKey.fromBook(book(1))!: provider},
      providers: [provider],
    );
    for (final (id, target) in [(1, 3), (2, 4)]) {
      final links = await repository.getBookLinksInRange(
        book(id),
        startIndex: 0,
        endIndex: 0,
      );
      expect(
        links.where((link) => link.targetSource.isOfficial).single.targetBookId,
        target,
      );
      final user = links
          .where((link) => link.targetSource == BookSource.user)
          .single;
      expect(user.path2, 'מפרש אישי');
      expect(user.targetBookId, isNull);
    }

    db.execute("UPDATE book SET title = 'בסיס ייחודי' WHERE id = 1");
    db.execute("UPDATE book SET title = 'מפרש משותף' WHERE id IN (3, 4)");
    db.execute(
      "INSERT INTO author(id, name) VALUES (1, 'מחבר מוסתר'), (2, 'מחבר גלוי')",
    );
    db.execute(
      "INSERT INTO book_author(bookId, authorId) VALUES (3, 1), (4, 2)",
    );
    db.execute(
      'INSERT INTO link(sourceBookId,sourceLineId,targetBookId,targetLineId,connectionTypeId) VALUES(1,1,4,4,?)',
      [commentaryType],
    );
    final summary = await provider.getBookLinkTargetsSummary(
      'בסיס ייחודי',
      category,
      hiddenCommentaryIds: {
        BookSource.official: {3},
      },
    );
    final target = summary!.targets.singleWhere(
      (target) => target.connectionType == 'COMMENTARY',
    );
    expect(target.targetBookIds, [4]);
    expect(target.linkCount, 1);
    final ordinary = await repository.getCommentatorsDetailed(
      TextBook(id: 1, title: 'בסיס ייחודי', categoryId: category),
    );
    expect(
      ordinary.commentators
          .singleWhere(
            (entry) => entry.title == 'מפרש משותף',
          )
          .targets,
      {
        (source: BookSource.official, bookId: 3),
        (source: BookSource.official, bookId: 4),
      },
    );
    final detailed = await repository.getVisibleCommentatorsDetailed(
      TextBook(id: 1, title: 'בסיס ייחודי', categoryId: category),
      hidesTarget: (_, source, id) => source.isOfficial && id == 3,
    );
    final commentator = detailed.commentators.singleWhere(
      (entry) => entry.title == 'מפרש משותף',
    );
    expect(commentator.author, 'מחבר גלוי');
    expect(commentator.linkCount, 1);
    expect(commentator.targets, {(source: BookSource.official, bookId: 4)});
  });
}

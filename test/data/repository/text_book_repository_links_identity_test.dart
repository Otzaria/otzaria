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
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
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
    await expectLater(outgoing(book(999)), throwsStateError);

    // Before building the provider map, or even before enriching the category,
    // an already-known database ID must not fall back to another book by name.
    manager.resetForTesting();
    expect(await outgoing(book(2)), {4});
    expect(await outgoing(book(2, withCategory: false)), {4});
  });
}

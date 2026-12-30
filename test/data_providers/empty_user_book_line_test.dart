import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/migration/models/book.dart' as models;
import 'package:otzaria/migration/models/category.dart' as models;
import 'package:otzaria/migration/models/line.dart' as models;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('שורה ריקה במסד אישי קיימת גם כשאין בה תווים', () async {
    final dir = await Directory.systemTemp.createTemp('empty-user-line-');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(dir.path);
    final dbPath = SeforimFixtureDb.create(dir, SeforimFixtureVariant.full);
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      dir.path,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      dbPath,
    );
    try {
      final repo = await UserBooksDatabaseHolder.instance.repository;
      final category = await repo.insertCategory(
        const models.Category(title: 'אישי'),
      );
      final source = await repo.insertSource('personal', -1);
      final id = await repo.insertBook(
        models.Book(
          categoryId: category,
          sourceId: source,
          title: 'ספר אישי',
          fileType: 'txt',
          totalLines: 3,
        ),
      );
      for (final entry in ['ראשון', '', 'שלישי'].indexed) {
        await repo.insertLine(
          models.Line(bookId: id, lineIndex: entry.$1, content: entry.$2),
        );
      }
      await SqliteDataProvider.instance.dispose();
      await SqliteDataProvider.instance.initialize();
      final book = TextBook(
        id: id,
        title: 'ספר אישי',
        categoryId: category,
        source: BookSource.user,
      );
      final repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
      );
      expect(await repository.getBookContentLine(book, 1), '');
      expect(await repository.getBookContentLine(book, 9), isNull);
      final defaultRange = await TextBookRepository(
        fileSystem: FileSystemData.instance,
      ).getBookContentRange(book, startLine: 1, endLine: 1);
      expect(defaultRange, isNull);
    } finally {
      await SqliteDataProvider.instance.dispose();
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(null);
      await dir.delete(recursive: true);
    }
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

/// #8402: רשימת המפרשים של ספר סורקת את כל קישורי הספר (עד 142,239 שורות
/// link ב"שולחן ערוך, אורח חיים" ב-v44). בספר ממסד מצורף היא רצה על חיבור
/// ה-UI והקפיאה את החלון.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AttachedLibraryRegistry registry;
  late AttachedLibrariesRepository attached;
  final provider = DatabaseLibraryProvider.instance;
  final previousRegistry = AttachedLibraryRegistry.instance;
  final previousRepository = AttachedLibrariesRepository.instance;
  final previousDataRoot = AppPaths.cachedDataRootPath;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_attached_ui');
    final libraryPath = p.join(tempDir.path, 'library');
    Directory(libraryPath).createSync();
    File(
      SeforimFixtureDb.create(
        Directory(libraryPath),
        SeforimFixtureVariant.full,
      ),
    ).renameSync(p.join(libraryPath, DatabaseConstants.databaseFileName));
    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data_root'));
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');
    registry = AttachedLibraryRegistry(idleTimeout: null);
    AttachedLibraryRegistry.instance = registry;
    attached = AttachedLibrariesRepository(
      registry: registry,
      probe: (path) async => AttachedLibraryProbe.probeSync(path),
      copyByDefault: false,
    );
    AttachedLibrariesRepository.instance = attached;
  });

  tearDown(() async {
    LibraryProviderManager.instance.resetForTesting();
    provider.clearCache();
    await provider.sqliteProvider.dispose();
    await registry.closeAll();
    AttachedLibraryRegistry.instance = previousRegistry;
    AttachedLibrariesRepository.instance = previousRepository;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(previousDataRoot);
    await attached.dispose();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('רשימת המפרשים של ספר מצורף אינה נשלפת על חיבור ה-UI', () async {
    final dir = Directory(p.join(tempDir.path, 'attached'))..createSync();
    final result = await attached.importFile(
      SeforimFixtureDb.create(dir, SeforimFixtureVariant.full),
    );
    expect(result.isOk, isTrue, reason: '${result.problem}');
    final slug = result.library!.slug;
    provider.clearCache();
    await provider.initialize();
    final catalog = await provider.buildLibraryCatalog(
      {},
      Settings.getValue<String>(SettingsRepository.keyLibraryPath)!,
    );
    final book = catalog.getAllBooks().whereType<TextBook>().firstWhere(
      (b) =>
          b.title == SeforimFixtureIds.bereshitTitle &&
          b.source == BookSource.attached(slug),
    );
    final repository = TextBookRepository(fileSystem: FileSystemData.instance);
    final expected = [
      for (final c in (await repository.getCommentatorsDetailed(
        book,
      )).commentators)
        c.title,
    ];
    expect(expected, isNotEmpty);

    // טבלת temp מסתירה את link בחיבור של ה-UI בלבד: שאילתה עליו מחזירה ריק.
    final uiDb = await (await registry.repositoryFor(slug))!.database.database;
    uiDb.execute('PRAGMA query_only=OFF');
    uiDb.execute('CREATE TEMP TABLE link AS SELECT * FROM main.link WHERE 0');

    final detailed = await repository.getCommentatorsDetailed(book);
    expect([for (final c in detailed.commentators) c.title], expected);
  });
}

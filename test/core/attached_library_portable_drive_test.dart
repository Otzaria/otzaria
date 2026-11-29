import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_store.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:path/path.dart' as p;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Windows: העברה, rescan ופתיחת ספר ממסד חיצוני אמיתי',
    () async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      final previousPortability = AttachedLibraryPortability.instance;
      final previousRegistry = AttachedLibraryRegistry.instance;
      final previousRepository = AttachedLibrariesRepository.instance;
      final previousGate = AttachedLibraryRegistry.startupGate;
      final previousMigrationGate =
          AttachedLibrariesRepository.portableMigrationGate;
      final previousEngine = AttachedLibraryRegistry.configureEngineSource;
      final root = await Directory.systemTemp.createTemp('portable-real-db');
      final portability = AttachedLibraryPortability();
      final registry = AttachedLibraryRegistry(idleTimeout: null);
      final repository = AttachedLibrariesRepository(
        registry: registry,
        probe: (path) async => AttachedLibraryProbe.probeSync(path),
        copyByDefault: false,
      );
      AttachedLibraryPortability.instance = portability;
      AttachedLibraryRegistry.instance = registry;
      AttachedLibrariesRepository.instance = repository;
      AttachedLibrariesRepository.portableMigrationGate = () async {};
      AttachedLibraryRegistry.startupGate = repository.preparePortablePaths;
      AttachedLibraryRegistry.configureEngineSource =
          ({required slug, dbPath, required immutable}) async {};
      addTearDown(() async {
        try {
          await registry.closeAll();
          await repository.dispose();
        } finally {
          AttachedLibraryPortability.instance = previousPortability;
          AttachedLibraryRegistry.instance = previousRegistry;
          AttachedLibrariesRepository.instance = previousRepository;
          AttachedLibraryRegistry.startupGate = previousGate;
          AttachedLibrariesRepository.portableMigrationGate =
              previousMigrationGate;
          AttachedLibraryRegistry.configureEngineSource = previousEngine;
          await root.delete(recursive: true);
        }
      });

      final folder = await Directory(p.join(root.path, 'books')).create();
      final file = SeforimFixtureDb.create(folder, SeforimFixtureVariant.full);
      final result = AttachedLibraryProbe.probeSync(file);
      final currentDrive = p.windows.rootPrefix(root.path);
      final previousDrive = p.windows.equals(currentDrive, 'Z:\\')
          ? 'Y:\\'
          : 'Z:\\';
      String oldPath(String path) =>
          previousDrive + path.substring(currentDrive.length);
      final library = AttachedLibrary(
        slug: result.slug,
        displayName: 'מסד אמיתי',
        path: oldPath(file),
        folderPath: oldPath(folder.path),
        fingerprint: result.fingerprint,
        bookCount: result.bookCount,
        capabilities: result.capabilities,
        updateSource: result.updateSource,
        updateSourceProbed: true,
        rootFolder: result.rootFolder,
        rootFolderProbed: true,
        addedAt: DateTime(2026),
      );
      await const AttachedLibraryStore().saveLibraries([library]);
      await const AttachedLibraryStore().saveFolders([oldPath(folder.path)]);

      await portability.recordMove(
        oldPath(p.join(root.path, 'otzaria_data')),
        p.join(root.path, 'otzaria_data'),
      );
      expect(registry.libraries.single.path, oldPath(file));
      await repository.rescan();
      expect(registry.libraries.single.path, file);
      expect(registry.libraries.single.folderPath, folder.path);
      expect(registry.libraries.single.isOk, isTrue);
      final opened = await registry.repositoryFor(result.slug);
      expect(await opened!.getBook(SeforimFixtureIds.bereshitId), isNotNull);
    },
    skip: Platform.isWindows ? null : 'נדרשת מערכת קבצים של Windows',
  );
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../helpers/memory_settings_cache.dart';
import 'semantic_test_support.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = Directory.systemTemp.createTempSync('semantic_paths_');
    await Settings.init(cacheProvider: MemorySettingsCache());
  });
  tearDown(() => root.deleteSync(recursive: true));

  for (final portable in [false, true]) {
    test(
      'נתיבי ${portable ? 'נייד' : 'מותקן'} נפתרים בלי הורדה או יצירת תיקיות',
      () async {
        final dataRoot = p.join(root.path, portable ? 'portable' : 'user-data');
        final library = p.join(dataRoot, 'library');
        await Settings.setValue(SettingsRepository.keyLibraryPath, library);
        await Settings.setValue(
          SettingsRepository.keyLibraryFolderName,
          'ספרים',
        );
        final backend = FakeBackend();
        final downloads = FakeDownloads();
        final settings = FakeSettingsStore()..isOfflineMode = true;
        final repository = SemanticSearchRepository(
          backend: backend,
          settings: settings,
          download: downloads.call,
        );
        for (final model in SemanticModelChoice.values) {
          settings.modelChoice = model;
          final first = await repository.dataPaths();
          final second = await repository.dataPaths();
          expect(first.databaseDirectory, p.join(library, 'ספרים'));
          expect(first.vectorsDirectory, p.join(dataRoot, 'vectors'));
          expect(
            first.modelDirectory,
            SemanticPaths(p.join(library, 'ספרים'))
                .forModel(model)
                .modelDirectory,
          );
          expect(second.modelDirectory, first.modelDirectory);
          expect(second.vectorsDirectory, first.vectorsDirectory);
        }
        expect(backend.calls, isEmpty);
        expect(downloads.urls, isEmpty);
        expect(Directory(dataRoot).existsSync(), isFalse);
      },
    );
  }

  test('קריאה חדשה רואה העברת שורש ושינוי תיקיית מסד', () async {
    final repository = SemanticSearchRepository(
      backend: FakeBackend(),
      settings: FakeSettingsStore(),
    );
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root.path, 'old', 'library'),
    );
    final before = await repository.dataPaths();
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root.path, 'new', 'library'),
    );
    await Settings.setValue(
      SettingsRepository.keyLibraryFolderName,
      'database',
    );
    final after = await repository.dataPaths();
    expect(
      after.modelDirectory,
      p.join(root.path, 'new', 'library', 'database', kSemanticModelFolderName),
    );
    expect(after.vectorsDirectory, p.join(root.path, 'new', 'vectors'));
    expect(after.modelDirectory, isNot(before.modelDirectory));
    expect(after.vectorsDirectory, isNot(before.vectorsDirectory));
  });

  test('נתיבים מוזרקים שומרים שורש וקטורים נפרד מתיקיית המסד', () async {
    final repository = SemanticSearchRepository(
      backend: FakeBackend(),
      settings: FakeSettingsStore(),
      paths: () async => SemanticPaths(
        p.join(root.path, 'database'),
        root: p.join(root.path, 'data'),
      ),
    );
    final paths = await repository.dataPaths();
    expect(
      paths.modelDirectory,
      p.join(root.path, 'database', kSemanticModelFolderName),
    );
    expect(paths.vectorsDirectory, p.join(root.path, 'data', 'vectors'));
  });

  test('הנתיב המוצג תואם למנוע כשממתינים למודל אחר', () async {
    installModelFiles(root);
    final backend = FakeBackend()..vectors = installedV30;
    final settings = FakeSettingsStore();
    final repository = buildRepository(
      root: root,
      backend: backend,
      settings: settings,
    );
    await repository.refresh();
    await repository.setModelChoice(SemanticModelChoice.pardesQa491);
    final paths = await repository.dataPaths();
    await repository.ensureOpen();
    expect(repository.modelChoice, SemanticModelChoice.pardesQa491);
    expect(paths.modelChoice, SemanticModelChoice.meivin);
    expect(
      backend.openRequests.single.modelPath,
      paths.modelFile(repository.quantization),
    );
    expect(backend.openRequests.single.vectorsDir, paths.vectorsDirectory);
    await repository.releaseForLibraryMove();
  });
}

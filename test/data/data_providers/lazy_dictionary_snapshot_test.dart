import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/settings_exports.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  test(
    'טעינת מילון בשימוש ראשון אינה פוסלת דפדוף בחיפוש שאינו משתמש בו',
    () async {
      final root = await Directory.systemTemp.createTemp('lazy_lexicon_');
      AppPaths.debugOverrideDataRootPath('${root.path}/data');
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue(
        SettingsRepository.keyIndexPath,
        '${root.path}/index',
      );
      final provider = TantivyDataProvider.instance;
      addTearDown(() async {
        await provider.dispose();
        AppPaths.debugOverrideDataRootPath(null);
        await Settings.clearCache();
        await root.delete(recursive: true);
      });
      final engine = await provider.engine;
      const lines = ['אביו ואמו', 'או"א', 'אביו ואחיו'];
      for (var i = 0; i < lines.length; i++) {
        await engine.addDocument(
          ordinal: i,
          title: 'ספר',
          reference: 'שורה $i',
          topics: '/test/lazy',
          text: lines[i],
          segment: BigInt.from(i),
          isPdf: false,
          filePath: 'id:1',
        );
      }
      await engine.commit();
      final before = await engine.searchSnapshot();
      const repository = SearchRepository();
      SearchEngineRequest acronyms({String? snapshot}) => SearchEngineRequest(
        query: 'או"א',
        facets: const ['/test/lazy'],
        limit: 10,
        searchMode: SearchMode.advanced,
        searchOptions: const {
          'או"א_0': {'ראשי תיבות': true},
        },
        expectedSnapshot: snapshot,
      );
      await repository.searchTexts(acronyms());
      expect(await engine.hasAcronymsDictionary(), isTrue);
      expect(await engine.searchSnapshot(), isNot(before));

      final exact = await repository.searchTexts(
        SearchEngineRequest(
          query: 'אביו',
          facets: const ['/test/lazy'],
          limit: 1,
          offset: 1,
          expectedSnapshot: before,
        ),
      );
      expect(exact, hasLength(1));
      await expectLater(
        repository.searchTexts(acronyms(snapshot: before)),
        throwsA(isA<SearchSnapshotChanged>()),
      );
    },
    skip: ready ? false : searchEngineSkipReason,
  );
}

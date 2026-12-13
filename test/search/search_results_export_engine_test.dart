import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  test('ייצוא מקוטלג ממשיך מעבר למטמון 20,000 בתוצאות מנוע אמיתי', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final directory = await Directory.systemTemp.createTemp('search-export-');
    final engine = await SearchEngine.newInstance(path: directory.path);
    addTearDown(() async {
      engine.dispose();
      if (!Platform.isWindows) await directory.delete(recursive: true);
      DataRepository.instance.invalidateLibraryCache();
    });
    const count = 20201;
    await engine.addTextBook(
      title: 'ספר בדיקה',
      topics: '/בדיקה',
      filePath: 'id:1',
      text: List.filled(count, 'שלום עולם בדיקת איחוד הטקסט').join('\n'),
      textStorage: TextStorage.inIndex,
    );
    await engine.commit();

    DataRepository.instance.library = Future.value(Library(categories: []));
    final search = SearchBloc(
      repository: SearchRepository(
        engineProvider: () async => RustSearchEngineOperations(engine),
      ),
      initialConfiguration: const SearchConfiguration(
        sortBy: ResultsOrder.catalogue,
        resultGrouping: ResultGroupingMode.identicalText,
      ),
    );
    addTearDown(search.close);

    final completed = search.stream.firstWhere((state) => !state.isLoading);
    search.add(UpdateSearchQuery('שלום'));
    await completed;
    expect(search.state.totalResults, count);
    expect(search.state.results, hasLength(1));

    final export = search.createResultsExport(
      formatResult: (result) async => result.segment.toString(),
    )!;
    addTearDown(export.close);
    await export.load();

    expect(export.state.warnings, isEmpty);
    final segments = export.state.text.split('\n\n').map(int.parse).toList();
    expect(segments, hasLength(count));
    expect(segments, List.generate(count, (i) => segments.first + i));
  }, skip: ready ? false : searchEngineSkipReason);
}

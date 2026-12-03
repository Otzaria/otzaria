import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchCountProgress;
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'search_results_export_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    FileSystemData.instance = _FileSystem();
  });

  late ExportTestRepository repository;
  late SearchBloc search;

  setUp(() {
    repository = ExportTestRepository(
      (request) async => request.facets.contains('/הלכה/id:1')
          ? [exportResult(1)]
          : List.generate(5, exportResult),
    );
    DataRepository.instance.library = Future.value(
      Library(categories: [])
        ..books.addAll([
          TextBook(id: 1, title: 'ספר 1', categoryPath: 'הלכה'),
          TextBook(id: 2, title: 'ספר 2', categoryPath: 'אגדה'),
        ]),
    );
  });

  tearDown(() async {
    final closing = search.close();
    for (final stream in repository.streams) {
      await stream.close();
    }
    await closing;
    DataRepository.instance.invalidateLibraryCache();
  });

  Future<void> finish({
    int total = 5,
    int? groups,
    bool snapshot = true,
    List<SearchResult>? results,
  }) async {
    final update = SearchStreamUpdate(
      totalCount: total,
      groupCount: groups,
      results: results ?? [exportResult(1)],
      truncated: false,
    );
    repository.streams.last.add(
      snapshot ? SearchSnapshotUpdate('index-one', update) : update,
    );
    await repository.streams.last.close();
    await _until(() => !search.state.isLoading);
  }

  test(
    'צילום החיפוש המוצג גובר על אפשרויות שטרם הופעלו ועל חיפוש חדש',
    () async {
      final facets = ['/original'];
      search = SearchBloc(
        repository: repository,
        initialConfiguration: SearchConfiguration(
          numResults: 1,
          currentFacets: facets,
          searchScopeFacets: facets,
          distance: 4,
          resultGrouping: ResultGroupingMode.identicalText,
        ),
      );
      final alternatives = <int, List<String>>{
        0: ['אורה'],
      };
      final options = <String, Map<String, bool>>{
        'אור_0': {'קידומות': true},
      };
      final spacing = {'0-1': '2'};
      search.add(
        UpdateSearchQuery(
          'אור עולם',
          negativeQuery: 'חושך',
          alternativeWords: alternatives,
          searchOptions: options,
          customSpacing: spacing,
        ),
      );
      await _until(() => repository.streams.isNotEmpty);
      expect(search.canExportResults, isFalse);
      await finish(groups: 1);
      expect(search.canExportResults, isTrue);
      expect(search.state.displayTotal, 1);

      alternatives[0]!.add('אחר');
      options['אור_0']!['קידומות'] = false;
      spacing['0-1'] = '99';
      facets[0] = '/mutated';
      search.add(SetFacetsWithoutSearch(['/future']));
      search.add(UpdateDistanceWithoutSearch(8));
      await _until(() => search.state.distance == 8);
      final export = search.createResultsExport(
        formatResult: (r) async => r.text,
      )!;
      addTearDown(export.close);

      search.add(UpdateSearchQuery('חדש'));
      await _until(() => repository.streams.length == 2);
      expect(search.canExportResults, isFalse);
      await export.load();
      final page = repository.pages.single;
      expect(export.query, 'אור עולם');
      expect(export.total, 5, reason: 'סופרים מופעים ולא את כרטיס הקבוצה');
      expect(export.state.collected, 5);
      expect(page.query, 'אור עולם');
      expect(page.negativeQuery, 'חושך');
      expect(page.facets, ['/original']);
      expect(page.distance, 4);
      expect(page.alternativeWords, {
        0: ['אורה'],
      });
      expect(page.searchOptions, {
        'אור_0': {'קידומות': true},
      });
      expect(page.customSpacing, {'0-1': '2'});
      expect(page.expectedSnapshot, 'index-one');
      expect(page.grouping, isNull);
      expect(
        page.cancelRequestId,
        isNot(repository.initialRequests.first.cancelRequestId),
      );
      expect(search.state.searchQuery, 'חדש');
    },
  );

  test('צמצום facets מקומי מעדכן גם את הייצוא בלי להריץ חיפוש חדש', () async {
    search = SearchBloc(repository: repository);
    search.add(UpdateSearchQuery('שלום'));
    await _until(() => repository.streams.isNotEmpty);
    await finish(total: 2, results: [exportResult(1), exportResult(2)]);
    search.add(
      ReplaceFacetCounts(
        {'/': 2, '/הלכה/id:1': 1},
        requestId: 1,
        signature: search.facetRecountSignatureForTesting(
          UpdateSearchQuery('שלום'),
        ),
      ),
    );
    await _until(() => search.facetCountsSignatureForTesting != null);
    search.add(SetFacet('/הלכה/id:1'));
    await _until(() => search.state.results.length == 1);
    expect(repository.initialRequests, hasLength(1));

    final export = search.createResultsExport(
      formatResult: (r) async => r.text,
    )!;
    addTearDown(export.close);
    expect(export.total, 1);
    await export.load();
    expect(repository.pages.single.facets, ['/הלכה/id:1']);
    expect(repository.pages.single.expectedSnapshot, 'index-one');
  });

  test('יישור מונה התצוגה אינו מסתיר תוצאות שלא נשלפו', () async {
    repository = ExportTestRepository((_) async => [exportResult(1)]);
    search = SearchBloc(repository: repository);
    search.add(UpdateSearchQuery('שלום'));
    await _until(() => repository.streams.isNotEmpty);
    await finish(total: 2);
    expect(search.state.totalResults, 1);

    final export = search.createResultsExport(
      formatResult: (r) async => r.text,
    )!;
    addTearDown(export.close);
    await export.load();

    expect(export.total, 2);
    expect(export.state.collected, 1);
    expect(export.state.warnings, {SearchResultsExportWarning.missingResults});
  });

  test('מופעים שנאספו לפני ספירה סופית אינם ניתנים לייצוא', () async {
    search = SearchBloc(repository: repository);
    search.add(UpdateSearchQuery('/שלום .*/'));
    await _until(() => repository.streams.isNotEmpty);
    final stream = repository.streams.single;
    stream
      ..add(
        SearchSnapshotUpdate(
          'index-one',
          const SearchCountProgress(foundSoFar: 2, truncated: false),
        ),
      )
      ..add(SearchStreamUpdate(results: [exportResult(1)], truncated: false));
    await stream.close();
    await _until(() => !search.state.isLoading);

    expect(search.state.results, hasLength(1));
    expect(search.canExportResults, isFalse);
  });

  test('אין ייצוא לפני ספירה סופית, בלי snapshot או אחרי איפוס', () async {
    search = SearchBloc(repository: repository);
    expect(search.canExportResults, isFalse);
    expect(
      search.createResultsExport(formatResult: (r) async => r.text),
      isNull,
    );
    search.add(UpdateSearchQuery('שלום'));
    await _until(() => repository.streams.isNotEmpty);
    await finish(snapshot: false);
    expect(search.canExportResults, isFalse);
    expect(
      search.createResultsExport(formatResult: (r) async => r.text),
      isNull,
    );

    search.add(UpdateSearchQuery('שני'));
    await _until(() => repository.streams.length == 2);
    await finish();
    expect(search.canExportResults, isTrue);
    search.add(ResetSearch());
    await _until(() => search.state.results.isEmpty);
    expect(search.canExportResults, isFalse);
  });
}

Future<void> _until(bool Function() predicate) async {
  for (var i = 0; i < 100 && !predicate(); i++) {
    await pumpEventQueue();
  }
  expect(predicate(), isTrue);
}

class _FileSystem extends Fake implements FileSystemData {
  @override
  Future<Library> getLibrary({bool sharePendingReaderMetadata = false}) async =>
      Library(categories: []);
}

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/recording_search_engine.dart';
import '../support/search_engine_test_init.dart';

Future<void> main() async {
  final ready = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    final previousLibrary =
        DataRepository.instance.cachedLibraryFutureForTesting;
    DataRepository.instance.library = Future.value(Library(categories: []));
    addTearDown(() {
      if (previousLibrary == null) {
        DataRepository.instance.invalidateLibraryCache();
      } else {
        DataRepository.instance.library = previousLibrary;
      }
    });
  });

  test(
    'configuration, tab JSON and in-book policy round-trip source scope',
    () {
      const configuration = SearchConfiguration(boldOnly: true, anyOrder: true);
      expect(SearchConfiguration.fromMap(configuration.toMap()), configuration);
      expect(SearchConfiguration.fromMap({}).boldOnly, isFalse);
      expect(
        SearchConfiguration.fromMap({'boldOnly': 'true'}).boldOnly,
        isFalse,
      );
      final tab = SearchingTab(
        'חיפוש',
        'דין',
        initialConfiguration: configuration,
      );
      final restored = SearchingTab.fromJson(tab.toJson());
      addTearDown(tab.dispose);
      addTearDown(restored.dispose);
      expect(restored.searchBloc.state.configuration.boldOnly, isTrue);
      final policy = configuration.matchPolicy;
      expect(SearchMatchPolicy.fromJson(policy.toJson()), policy);
      expect(policy.forQuery('דין').boldOnly, isTrue);
      expect(policy.isStandard, isFalse);
      expect(
        const SearchMatchPolicy(boldOnly: true).hasStandardWordMatching,
        isTrue,
      );
      expect(
        InBookSearchRouting.canRunAsSimpleSearch(
          searchMode: SearchMode.exact,
          distance: 0,
          searchOptions: const {},
          alternativeWords: const {},
          spacingValues: const {},
          matchPolicy: policy,
        ),
        isFalse,
      );
      expect(
        inBookSearchRequest(
          query: 'דין',
          bookPath: '/book',
          settings: InBookSearchSettings(
            searchMode: SearchMode.exact,
            matchPolicy: policy,
          ),
        ).copyWith(offset: 2).boldOnly,
        isTrue,
      );
    },
    skip: !ready,
  );

  test('staged edits alter facet identity without starting a query', () async {
    final engine = _CapableEngine();
    final bloc = SearchBloc(
      repository: SearchRepository(engineProvider: () async => engine),
    );
    addTearDown(bloc.close);
    final before = bloc.facetRecountSignatureForTesting(
      UpdateSearchQuery('דין'),
    );
    final changed = bloc.stream.firstWhere(
      (state) => state.configuration.boldOnly,
    );
    bloc.add(const UpdateBoldTextSearch(true, triggerSearch: false));
    await changed;
    expect(engine.lastRequest, isNull);
    expect(
      bloc.facetRecountSignatureForTesting(UpdateSearchQuery('דין')),
      isNot(before),
    );
    final complete = bloc.stream.firstWhere(
      (state) => state.searchQuery == 'דין' && !state.isLoading,
    );
    bloc.add(UpdateSearchQuery('דין'));
    await complete;
    expect(engine.lastRequest!.boldOnly, isTrue);
  }, skip: !ready);

  test('an old index reports rebuild availability and still serves ordinary searches', () async {
    final engine = _CapableEngine(supported: false);
    final repository = SearchRepository(engineProvider: () async => engine);
    const request = SearchEngineRequest(
      query: 'דין',
      facets: ['/'],
      boldOnly: true,
    );
    await expectLater(
      repository.searchTexts(request),
      throwsA(isA<BoldTextSearchRequiresRebuild>()),
    );
    await expectLater(
      repository.searchTextsStreamWithCounts(request),
      emitsError(isA<BoldTextSearchRequiresRebuild>()),
    );
    expect(engine.lastRequest, isNull);
    await repository.searchTexts(request.copyWith(boldOnly: false));
    expect(engine.lastRequest!.boldOnly, isFalse);

    final bloc = SearchBloc(
      repository: repository,
      initialConfiguration: const SearchConfiguration(boldOnly: true),
    );
    addTearDown(bloc.close);
    final failed = bloc.stream.firstWhere(
      (state) => state.errorMessage != null,
    );
    bloc.add(UpdateSearchQuery('דין'));
    expect(
      (await failed).errorMessage,
      LibraryMessages.boldTextSearchRequiresRebuild,
    );
    expect(bloc.state.isLoading, isFalse);
  }, skip: !ready);
}

class _CapableEngine extends RecordingSearchEngine
    implements BoldTextSearchEngineOperations {
  _CapableEngine({this.supported = true});
  final bool supported;
  @override
  Future<bool> supportsBoldTextSearch() async => supported;
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

Future<void> main() async {
  // sanitizeQuery מאציל למנוע ה-Rust.
  final engineReady = await tryInitSearchEngine();

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  group('חיפוש שהוחלף בזמן ריצה', () {
    late _ControlledSearchRepository repository;
    late SearchBloc bloc;

    setUp(() {
      repository = _ControlledSearchRepository();
    });

    tearDown(() async {
      await bloc.close();
      await repository.stream.close();
    });

    Future<void> waitFor(bool Function(SearchState) predicate) =>
        bloc.stream.firstWhere(predicate).timeout(const Duration(seconds: 5));

    test(
      'deep pagination requests only the remaining native result window',
      () async {
        const window = 1000000;
        unawaited(repository.stream.stream.drain<void>());
        bloc = SearchBloc(repository: repository);
        final hit = _result('last');
        bloc.emit(
          SearchState(
            searchQuery: 'query',
            totalResults: window + 1,
            results: List.filled(window - 1, hit),
          ),
        );
        bloc.add(LoadMoreResults());
        await waitFor((s) => s.isLoading);
        final firstPageRequest = repository.lastPageRequest;
        repository.loadMore!.complete([hit]);
        await waitFor((s) => !s.isLoading);
        expect(firstPageRequest?.offset, window - 1);
        expect(firstPageRequest?.limit, 1);
        expect(bloc.state.totalResults, window + 1);
        expect(bloc.state.results.length, window);
        final request = repository.lastPageRequest;
        bloc.add(LoadMoreResults());
        await pumpEventQueue();
        expect(repository.lastPageRequest, same(request));
      },
    );

    test('חיפוש חדש מנקה תוצאות וספירות לפני המקטע הראשון', () async {
      bloc = SearchBloc(repository: repository);
      bloc.emit(
        SearchState(
          searchQuery: 'ישן',
          results: [_result('old-1')],
          totalResults: 50,
          totalGroups: 20,
        ),
      );
      bloc.add(UpdateSearchQuery('חדש'));
      await waitFor((s) => s.isLoading);
      expect(bloc.state.results, isEmpty);
      expect(bloc.state.totalResults, 0);
      expect(bloc.state.totalGroups, isNull);
    });

    test('תוצאות זמינות לפני ספירה; התקדמות אינה ספירה סופית', () async {
      bloc = SearchBloc(repository: repository);
      bloc.add(UpdateSearchQuery('חדש'));
      await waitFor((s) => s.isLoading);
      expect(bloc.state.isCounting, isTrue);
      repository.stream.add(_chunk(['new-1']));
      await waitFor((s) => s.results.isNotEmpty);
      expect(bloc.state.isCounting, isTrue);
      repository.stream.add(
        const SearchCountProgress(foundSoFar: 1, truncated: false),
      );
      await waitFor((s) => s.totalResults == 1);
      expect(bloc.state.isCounting, isTrue);
      repository.stream.add(
        const SearchStreamUpdate(totalCount: 3, results: [], truncated: false),
      );
      await waitFor((s) => s.totalResults == 3);
      expect(bloc.state.isCounting, isFalse);
      expect(bloc.state.isLoading, isTrue);
      expect(bloc.state.results.single.text, 'new-1');
      await repository.stream.close();
      await pumpEventQueue();
      expect(bloc.state.isLoading, isFalse);
      expect(bloc.state.isCounting, isFalse);
    });

    for (final replace in [false, true]) {
      test('מקטע ראשון לפני הקטלוג, ספירות מאוחרות: החלפה=$replace', () async {
        final catalogue = Completer<Library>();
        DataRepository.instance.library = catalogue.future;
        final library = Library(categories: [])
          ..books.add(TextBook(id: 1, title: 'ספר'));
        addTearDown(() {
          if (!catalogue.isCompleted) catalogue.complete(library);
        });
        bloc = SearchBloc(repository: repository);
        bloc.add(UpdateSearchQuery('ראשון'));
        await waitFor((s) => s.isLoading);
        repository.stream.add(
          const SearchStreamUpdate(
            results: [],
            totalCount: 1,
            bookCounts: {'id:1': 1},
            truncated: false,
          ),
        );
        repository.stream.add(_chunk(['ראשון']));
        await waitFor((s) => s.results.isNotEmpty);
        expect(bloc.state.totalResults, 1);
        expect(bloc.state.isCounting, isFalse);
        expect(bloc.state.facetCounts, isEmpty);
        expect(bloc.state.facetCountsPending, isTrue);
        final finished = waitFor((s) => !s.isLoading);
        await repository.stream.close();
        await finished;
        if (replace) {
          bloc.add(UpdateSearchQuery(''));
          await waitFor((s) => s.searchQuery.isEmpty);
        }
        catalogue.complete(library);
        await pumpEventQueue();
        expect(bloc.state.facetCounts['/'], replace ? isNull : 1);
        expect(bloc.state.facetCountsPending, isFalse);
        expect(
          bloc.facetCountsSignatureForTesting,
          replace ? isNull : isNotNull,
        );
      });
    }

    test(
      'warm catalogue maps only the newest final counts after the result frame',
      () async {
        final library = Library(categories: [])
          ..books.add(TextBook(id: 1, title: 'ספר'));
        DataRepository.instance.library = Future.value(library);
        final frame = Completer<void>();
        bloc = SearchBloc(
          repository: repository,
          waitForFirstResultFrame: () => frame.future,
        );
        bloc.add(UpdateSearchQuery('שלום'));
        await waitFor((s) => s.isLoading);
        for (final total in [1, 2]) {
          repository.stream.add(
            SearchStreamUpdate(
              results: const [],
              totalCount: total,
              bookCounts: {'id:1': total},
              truncated: false,
            ),
          );
        }
        repository.stream.add(_chunk(['a', 'b']));
        await waitFor((s) => s.results.length == 2);
        expect(bloc.state.totalResults, 2);
        expect(bloc.state.facetCounts, isEmpty);
        expect(bloc.state.facetCountsPending, isTrue);
        frame.complete();
        await waitFor((s) => s.facetCounts['/'] == 2);
        expect(bloc.state.facetCountsPending, isFalse);
      },
    );

    test('מקטעים חדשים שומרים על תוצאות שכבר נמסרו', () async {
      bloc = SearchBloc(repository: repository);
      bloc.add(UpdateSearchQuery('שלום'));
      await waitFor((s) => s.isLoading);

      repository.stream.add(_chunk(['first', 'second']));
      await waitFor((s) => s.results.length == 2);
      final firstResults = bloc.state.results;
      expect(() => firstResults.clear(), throwsUnsupportedError);

      repository.stream.add(_chunk(['third']));
      await waitFor((s) => s.results.length == 3);
      expect(bloc.state.isLoading, isTrue);
      expect(bloc.state.results[2].text, 'third');
      expect(firstResults.map((r) => r.text), ['first', 'second']);
      expect(() => firstResults[2], throwsRangeError);

      final finished = waitFor((s) => !s.isLoading);
      await repository.stream.close();
      await finished;
      expect(bloc.state.results.map((r) => r.text), [
        'first',
        'second',
        'third',
      ]);
      bloc.state.results[0] = _result('replacement');
      expect(firstResults.map((r) => r.text), ['first', 'second']);
    });

    test('ביטול פעיל מסיים גם את מצב הספירה', () async {
      bloc = SearchBloc(repository: repository);
      bloc.add(UpdateSearchQuery('שלום'));
      await waitFor((s) => s.isLoading);
      expect(bloc.state.isCounting, isTrue);
      repository.stream.addError(Exception('lexical search cancelled'));
      await waitFor((s) => !s.isLoading);
      expect(bloc.state.isCounting, isFalse);
      expect(bloc.state.errorMessage, isNull);
    });

    test('שגיאה פעילה מסיימת את הספירה', () async {
      bloc = SearchBloc(repository: repository);
      bloc.add(UpdateSearchQuery('שלום'));
      await waitFor((s) => s.isLoading);
      repository.stream.addError(StateError('search failed'));
      await waitFor((s) => !s.isLoading);
      expect(bloc.state.isCounting, isFalse);
      expect(bloc.state.errorMessage, 'אירעה שגיאה בעת החיפוש');
    });

    test('ניקוי השאילתה בזמן חיפוש רץ מחזיר isLoading ל-false', () async {
      bloc = SearchBloc(repository: repository);

      bloc.add(UpdateSearchQuery('שלום'));
      await waitFor((s) => s.isLoading);

      bloc.add(UpdateSearchQuery(''));
      await waitFor((s) => s.searchQuery.isEmpty);

      repository.stream.add(_chunk(['old-1']));
      await repository.stream.close();
      await pumpEventQueue();

      expect(bloc.state.searchQuery, isEmpty);
      expect(bloc.state.results, isEmpty);
      expect(bloc.state.isLoading, isFalse);
      expect(bloc.state.isCounting, isFalse);
    });

    test('שגיאת חיפוש ישן אחרי ניקוי אינה משנה את המצב', () async {
      bloc = SearchBloc(repository: repository);

      bloc.add(UpdateSearchQuery('שלום'));
      await waitFor((s) => s.isLoading);

      bloc.add(UpdateSearchQuery(''));
      await waitFor((s) => s.searchQuery.isEmpty);

      repository.stream.addError(StateError('stale search failure'));
      await pumpEventQueue();

      expect(bloc.state.searchQuery, isEmpty);
      expect(bloc.state.results, isEmpty);
      expect(bloc.state.isLoading, isFalse);
      expect(bloc.state.isCounting, isFalse);
      expect(bloc.state.errorMessage, isNull);
    });

    test(
      'LoadMoreResults שחוזר אחרי חיפוש חדש אינו מצרף עמוד ישן ואינו מאפס טעינה',
      () async {
        bloc = SearchBloc(repository: repository);
        bloc.emit(
          SearchState(
            searchQuery: 'ישן',
            results: [_result('old-1')],
            totalResults: 5,
            configuration: const SearchConfiguration(),
          ),
        );

        bloc.add(LoadMoreResults());
        await waitFor((s) => s.isLoading);
        expect(repository.loadMore, isNotNull);

        bloc.add(UpdateSearchQuery('חדש'));
        repository.stream.add(_chunk(['new-1']));
        await waitFor((s) => s.results.any((r) => r.text == 'new-1'));

        repository.loadMore!.complete([_result('stale-loadmore')]);
        await pumpEventQueue();

        expect(bloc.state.results.map((r) => r.text), ['new-1']);
        expect(bloc.state.isLoading, isTrue);

        await repository.stream.close();
        await pumpEventQueue();

        expect(bloc.state.results.map((r) => r.text), ['new-1']);
        expect(bloc.state.isLoading, isFalse);
        expect(bloc.state.isCounting, isFalse);
      },
    );
  }, skip: engineReady ? false : searchEngineSkipReason);
}

SearchStreamUpdate _chunk(List<String> texts) => SearchStreamUpdate(
  results: [for (final text in texts) _result(text)],
  truncated: false,
);

SearchResult _result(String text) => SearchResult(
  id: BigInt.from(text.hashCode.abs()),
  title: 'ספר',
  reference: 'סימן',
  text: text,
  segment: BigInt.zero,
  isPdf: false,
  filePath: 'book.txt',
  mergedCount: 1,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

class _ControlledSearchRepository extends SearchRepository {
  final stream = StreamController<SearchStreamUpdate>();
  Completer<List<SearchResult>>? loadMore;
  SearchEngineRequest? lastPageRequest;

  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) => stream.stream;

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) {
    lastPageRequest = request;
    loadMore = Completer<List<SearchResult>>();
    return loadMore!.future;
  }
}

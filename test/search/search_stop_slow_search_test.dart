import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_completion.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchCountProgress;
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../test_helpers/memory_cache_provider.dart';

SearchResult _result(int id) => SearchResult(
  id: BigInt.from(id),
  title: 'ספר $id',
  reference: 'סימן $id',
  text: 'שיעור הילוך מיל',
  segment: BigInt.one,
  isPdf: false,
  filePath: 'id:$id',
  mergedCount: 1,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

/// מנוע שנתקע עד שמבטלים אותו; כמו המנוע האמיתי, ביטול סוגר את הזרם בשקט.
class _StuckRepository extends SearchRepository {
  bool closeOnCancel = true;
  final List<StreamController<SearchStreamUpdate>> streams = [];
  final List<int?> requestIds = [];
  final List<int> cancelled = [];

  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) {
    requestIds.add(request.cancelRequestId);
    final controller = StreamController<SearchStreamUpdate>();
    streams.add(controller);
    return controller.stream;
  }

  @override
  Future<void> cancelLexicalSearch(int requestId) async {
    cancelled.add(requestId);
    final index = requestIds.indexOf(requestId);
    if (closeOnCancel && index >= 0) await streams[index].close();
  }
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  group('עצירת חיפוש איטי', () {
    late _StuckRepository repository;
    late SearchBloc bloc;
    late List<SearchCompletion> completions;

    setUp(() {
      repository = _StuckRepository();
      completions = [];
      bloc = SearchBloc(
        initialConfiguration: const SearchConfiguration(
          currentFacets: ['/'],
          searchScopeFacets: ['/'],
        ),
        repository: repository,
        slowSearchAfter: const Duration(milliseconds: 50),
      );
      bloc.completions.listen(completions.add);
      addTearDown(() async {
        if (!bloc.isClosed) await bloc.close();
      });
    });

    Future<void> startStuckSearch() async {
      bloc.add(UpdateSearchQuery('לא נתכונו אצלי'));
      await pumpEventQueue();
    }

    Future<void> waitForSlowSearch() async {
      if (!bloc.state.isSlowSearch) {
        await bloc.stream.firstWhere((state) => state.isSlowSearch);
      }
    }

    test('חיפוש שלא החזיר תוצאה אחרי הזמן שנקבע מסומן כאיטי', () async {
      await startStuckSearch();
      expect(bloc.state.isLoading, isTrue);
      expect(bloc.state.isSlowSearch, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(bloc.state.isSlowSearch, isTrue);
      expect(bloc.state.isLoading, isTrue);
    });

    test('חיפוש שהחזיר תוצאה לפני הזמן אינו מסומן כאיטי', () async {
      await startStuckSearch();
      repository.streams.single.add(
        SearchStreamUpdate(
          totalCount: 1,
          results: [_result(1)],
          truncated: false,
        ),
      );
      await pumpEventQueue();

      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(bloc.state.isSlowSearch, isFalse);
    });

    test('עצירה מבטלת את הבקשה במנוע ומסמנת שהחיפוש הופסק', () async {
      await startStuckSearch();
      await waitForSlowSearch();

      bloc.add(const StopSearch());
      await pumpEventQueue();

      expect(repository.cancelled, [repository.requestIds.single]);
      expect(bloc.state.isLoading, isFalse);
      expect(bloc.state.isCounting, isFalse);
      expect(bloc.state.isSlowSearch, isFalse);
      expect(bloc.state.searchStopped, isTrue);
      expect(bloc.state.results, isEmpty);
      expect(bloc.state.errorMessage, isNull);
      expect(completions, isEmpty, reason: 'חיפוש שהופסק אינו חיפוש שהסתיים');
    });

    test('חיפוש חדש אחרי עצירה מאפס את הסימון', () async {
      await startStuckSearch();
      await waitForSlowSearch();
      bloc.add(const StopSearch());
      await pumpEventQueue();
      expect(bloc.state.searchStopped, isTrue);

      bloc.add(UpdateSearchQuery('משה'));
      await pumpEventQueue();

      expect(bloc.state.searchStopped, isFalse);
      expect(bloc.state.isLoading, isTrue);
    });

    test('עצירה משחררת את המאזין גם כשהמנוע טרם סגר את הזרם', () async {
      await startStuckSearch();
      await waitForSlowSearch();
      repository.closeOnCancel = false;
      final stream = repository.streams.single;
      addTearDown(stream.close);

      bloc.add(const StopSearch());
      await pumpEventQueue();

      expect(repository.cancelled, [repository.requestIds.single]);
      expect(bloc.state.searchStopped, isTrue);
      expect(bloc.state.isLoading, isFalse);
      expect(stream.hasListener, isFalse);
    });

    test('עצירה משליכה תוצאות וספירות שכבר נשלחו מהמנוע', () async {
      await startStuckSearch();
      await waitForSlowSearch();
      repository.closeOnCancel = false;
      final stream = repository.streams.single;
      stream.add(const SearchCountProgress(foundSoFar: 3, truncated: true));
      await pumpEventQueue();
      expect(bloc.state.totalResults, 3);
      final observed = <List<SearchResult>>[];
      final subscription = bloc.stream.listen(
        (state) => observed.add(state.results),
      );
      addTearDown(subscription.cancel);

      bloc.add(const StopSearch());
      stream.add(
        SearchStreamUpdate(
          totalCount: 1,
          results: [_result(1)],
          truncated: false,
        ),
      );
      bloc.add(ReplaceFacetCounts({'/ישן': 1}, requestId: 1));
      await stream.close();
      await pumpEventQueue();

      expect(observed.expand((results) => results), isEmpty);
      expect(bloc.state.totalResults, 0);
      expect(bloc.state.resultsTruncated, isFalse);
      expect(bloc.state.facetCounts, isEmpty);
      expect(bloc.state.searchStopped, isTrue);
      expect(completions, isEmpty);
    });

    test('חיפוש חדש וסגירה אינם מחכים לסיום ביטול המנוי הקודם', () async {
      await startStuckSearch();
      await waitForSlowSearch();
      repository.closeOnCancel = false;
      final first = repository.streams.single;
      final releaseCancel = Completer<void>();
      var cancelStarted = false;
      first.onCancel = () {
        cancelStarted = true;
        return releaseCancel.future;
      };
      addTearDown(() async {
        releaseCancel.complete();
        await first.close();
      });

      bloc.add(const StopSearch());
      bloc.add(UpdateSearchQuery('משה'));
      await pumpEventQueue();

      expect(cancelStarted, isTrue);
      expect(repository.streams, hasLength(2));
      await repository.streams.last.close();
      await pumpEventQueue();
      expect(completions.map((completion) => completion.query), ['משה']);

      var closed = false;
      unawaited(bloc.close().then((_) => closed = true));
      await pumpEventQueue();
      expect(closed, isTrue);
    });

    test('לחיצה מתור של חיפוש איטי אינה עוצרת חיפוש חדש', () async {
      await startStuckSearch();
      await waitForSlowSearch();
      final firstRequestId = repository.requestIds.single;

      bloc.add(UpdateSearchQuery('משה'));
      bloc.add(const StopSearch());
      await pumpEventQueue();

      expect(repository.cancelled, [firstRequestId]);
      expect(bloc.state.searchQuery, 'משה');
      expect(bloc.state.isLoading, isTrue);
      expect(bloc.state.searchStopped, isFalse);
    });

    test('תוצאה ראשונה בחיפוש איטי מבטלת את מצב האיטיות בזמן הזרימה', () async {
      await startStuckSearch();
      await waitForSlowSearch();
      repository.streams.single.add(
        SearchStreamUpdate(results: [_result(1)], truncated: false),
      );
      await pumpEventQueue();

      expect(bloc.state.isLoading, isTrue);
      expect(bloc.state.results, hasLength(1));
      expect(bloc.state.isSlowSearch, isFalse);
    });

    test('סיום בלי תוצאות אחרי הטיימר מבטל את מצב האיטיות', () async {
      await startStuckSearch();
      await waitForSlowSearch();
      repository.streams.single.add(
        const SearchStreamUpdate(totalCount: 0, results: [], truncated: false),
      );
      await repository.streams.single.close();
      await pumpEventQueue();

      expect(bloc.state.isLoading, isFalse);
      expect(bloc.state.isSlowSearch, isFalse);
      expect(bloc.state.searchStopped, isFalse);
      expect(completions, hasLength(1));
    });

    test('עצירה כשאין חיפוש רץ אינה משנה דבר', () async {
      bloc.add(const StopSearch());
      await pumpEventQueue();

      expect(repository.cancelled, isEmpty);
      expect(bloc.state.searchStopped, isFalse);
    });
  });
}

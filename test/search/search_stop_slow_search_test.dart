import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_completion.dart';
import 'package:otzaria/search/models/search_configuration.dart';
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
    if (index >= 0) await streams[index].close();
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
      addTearDown(bloc.close);
    });

    Future<void> startStuckSearch() async {
      bloc.add(UpdateSearchQuery('לא נתכונו אצלי'));
      await pumpEventQueue();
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
      await Future<void>.delayed(const Duration(milliseconds: 120));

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
      bloc.add(const StopSearch());
      await pumpEventQueue();
      expect(bloc.state.searchStopped, isTrue);

      bloc.add(UpdateSearchQuery('משה'));
      await pumpEventQueue();

      expect(bloc.state.searchStopped, isFalse);
      expect(bloc.state.isLoading, isTrue);
    });

    test('עצירה כשאין חיפוש רץ אינה משנה דבר', () async {
      bloc.add(const StopSearch());
      await pumpEventQueue();

      expect(repository.cancelled, isEmpty);
      expect(bloc.state.searchStopped, isFalse);
    });
  });
}

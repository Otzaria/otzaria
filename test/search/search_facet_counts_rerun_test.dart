import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/recording_search_engine.dart';
import '../support/search_engine_test_init.dart';

/// חיפוש חוזר של אותה שאילתה (מיון אחר, חזרה לשורש העץ) מחזיר מהמנוע אותן
/// ספירות לפי ספר. אין לחשב מהן שוב את עץ הסינון.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  group('ספירות העץ בחיפוש חוזר', () {
    late _CountsEngine engine;
    _CountingBloc? bloc;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      FileSystemData.instance = _EmptyFileSystem();
    });

    setUp(() {
      engine = _CountsEngine();
      DataRepository.instance.library = Future.value(
        Library(categories: [])
          ..books.addAll([
            TextBook(id: 1, title: 'א', categoryPath: '/תנך'),
            TextBook(id: 2, title: 'ב', categoryPath: '/הלכה'),
          ]),
      );
    });

    tearDown(() async {
      await bloc?.close();
      bloc = null;
      DataRepository.instance.invalidateLibraryCache();
    });

    Future<_CountingBloc> searched({
      Future<void> Function()? firstFrame,
    }) async {
      final search = bloc = _CountingBloc(
        SearchRepository(engineProvider: () async => engine),
        firstFrame: firstFrame,
      );
      search.add(UpdateSearchQuery('שלום'));
      await _settle(search);
      expect(search.state.facetCounts['/'], 5);
      expect(search.replaceCounts, 1);
      return search;
    }

    test('שינוי מיון אינו בונה שוב את ספירות העץ', () async {
      final search = await searched();
      final counts = search.state.facetCounts;
      search.replaceCounts = 0;
      search.add(UpdateSortOrder(ResultsOrder.relevance));
      await _settle(search);
      expect(engine.streams, 2);
      expect(search.replaceCounts, 0);
      expect(search.state.facetCounts, same(counts));
    });

    test('חזרה לשורש העץ אינה בונה שוב את ספירות העץ', () async {
      final search = await searched();
      final counts = search.state.facetCounts;
      search.add(SetFacet('/תנך'));
      await _settle(search);
      search.replaceCounts = 0;
      search.add(SetFacet('/'));
      await _settle(search);
      expect(engine.streams, 3);
      expect(search.replaceCounts, 0);
      expect(search.state.facetCounts, same(counts));
    });

    test('ספירות שהשתנו (אינדוקס בינתיים) מעדכנות את העץ', () async {
      final search = await searched();
      search.replaceCounts = 0;
      engine.bookCounts = const {'id:1': 3, 'id:2': 4};
      search.add(UpdateSortOrder(ResultsOrder.relevance));
      await _settle(search);
      expect(search.replaceCounts, 1);
      expect(search.state.facetCounts['/'], 7);
    });

    test('קטלוג שהוחלף בינתיים בונה את העץ מחדש', () async {
      final search = await searched();
      DataRepository.instance.library = Future.value(
        Library(categories: [])
          ..books.addAll([
            TextBook(id: 1, title: 'א', categoryPath: '/מוסר'),
            TextBook(id: 2, title: 'ב', categoryPath: '/הלכה'),
          ]),
      );
      search.replaceCounts = 0;
      search.add(UpdateSortOrder(ResultsOrder.relevance));
      await _settle(search);
      expect(search.replaceCounts, 1);
      expect(search.state.facetCounts['/מוסר'], 3);
      expect(search.state.facetCounts.containsKey('/תנך'), isFalse);
    });
    test('רענון קטלוג אחרי הספירות ולפני ציור התוצאות', () async {
      var frames = 0;
      final search = await searched(
        firstFrame: () async {
          if (++frames != 2) return;
          DataRepository.instance.library = Future.value(
            Library(categories: [])
              ..books.addAll([
                TextBook(id: 1, title: 'א', categoryPath: '/מוסר'),
                TextBook(id: 2, title: 'ב', categoryPath: '/הלכה'),
              ]),
          );
        },
      );
      search.add(UpdateSortOrder(ResultsOrder.relevance));
      await _settle(search);
      expect(frames, 2);
      expect(search.state.facetCounts['/מוסר'], 3);
      expect(search.state.facetCounts.containsKey('/תנך'), isFalse);
    });
  }, skip: ready ? false : searchEngineSkipReason);
}

Future<void> _settle(SearchBloc bloc) async {
  for (var i = 0; i < 200; i++) {
    await pumpEventQueue();
    final s = bloc.state;
    if (!s.isLoading && !s.isCounting && !s.facetCountsPending) break;
  }
  await pumpEventQueue();
}

class _CountingBloc extends SearchBloc {
  _CountingBloc(
    SearchRepository repository, {
    Future<void> Function()? firstFrame,
  }) : super(
         repository: repository,
         waitForFirstResultFrame: firstFrame,
         initialConfiguration: const SearchConfiguration(numResults: 1),
       );

  int replaceCounts = 0;

  @override
  void onEvent(SearchEvent event) {
    super.onEvent(event);
    if (event is ReplaceFacetCounts) replaceCounts++;
  }
}

class _CountsEngine extends RecordingSearchEngine {
  Map<String, int> bookCounts = const {'id:1': 3, 'id:2': 2};
  int streams = 0;

  @override
  Stream<SearchStreamUpdate> searchStreamWithCounts(
    SearchEngineRequest request, {
    required int chunkSize,
  }) async* {
    streams++;
    // כל קריאה מחזירה מפה חדשה, כמו המנוע.
    final counts = Map.of(bookCounts);
    yield SearchStreamUpdate(
      totalCount: counts.values.fold<int>(0, (a, b) => a + b),
      bookCounts: counts,
      results: const [],
      truncated: false,
    );
    yield SearchStreamUpdate(
      results: [
        SearchResult(
          id: BigInt.one,
          title: 'א',
          reference: 'שורה',
          text: 'שלום',
          segment: BigInt.zero,
          isPdf: false,
          filePath: 'id:1',
          mergedCount: 1,
          merged: const [],
          textStatus: TextStatus.ok,
          continuesToNextLine: false,
        ),
      ],
      truncated: false,
    );
  }
}

class _EmptyFileSystem extends Fake implements FileSystemData {
  @override
  Future<Library> getLibrary({bool sharePendingReaderMetadata = false}) async =>
      Library(categories: []);
}

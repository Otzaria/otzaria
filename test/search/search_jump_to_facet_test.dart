import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';

/// #7625: לחיצה על קטגוריה בעץ התוצאות גוללת אליה. הממצאים של הסקירה של
/// #7915: המשך שעובר להרצה אחרת, סריקה של רשימה אחרת, קטגוריה שנמצאת רק
/// במופע מאוחד, וטעינה של כל העמודים שלפני היעד.
void main() {
  late _Repository repository;
  late _Bloc bloc;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() {
    DataRepository.instance.library = Future.value(
      Library(categories: [])
        ..books.addAll([
          TextBook(id: 1, title: 'ראשון', categoryPath: '/א'),
          TextBook(id: 2, title: 'שני', categoryPath: '/ב'),
        ]),
    );
    repository = _Repository();
    bloc = _Bloc(
      repository,
      SearchState(
        searchQuery: 'אמר',
        totalResults: 10,
        results: [_result(1, 0), _result(1, 1)],
        configuration: const SearchConfiguration(numResults: 2),
      ),
    );
  });

  tearDown(() async {
    await bloc.close();
    DataRepository.instance.invalidateLibraryCache();
  });

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(done(), isTrue);
  }

  test('קטגוריה רחוקה: עמוד אחד מהשורה שלה, בלי העמודים שלפניה', () async {
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    expect(repository.rows.single.facet, '/ב');
    repository.rows.single.row.complete(7);

    await until(() => repository.pages.isNotEmpty);
    expect(repository.pages.single.request.offset, 7);
    expect(repository.pages.single.request.limit, 2);
    repository.pages.single.result.complete([_result(2, 7), _result(2, 8)]);

    await until(() => !bloc.state.isLoading);
    expect(bloc.state.resultsStart, 7);
    expect(bloc.state.results.map((r) => r.segment.toInt()), [7, 8]);
    expect(bloc.state.jump?.row, 7);
    expect(repository.pages, hasLength(1));
    expect(bloc.received.whereType<LoadMoreResults>(), isEmpty);

    // עמוד המשך מתחיל אחרי החלון, ועמוד קודם נוסף לפניו
    bloc.add(LoadMoreResults());
    await until(() => repository.pages.length == 2);
    expect(repository.pages[1].request.offset, 9);
    repository.pages[1].result.complete([_result(2, 9)]);
    await until(() => !bloc.state.isLoading);
    bloc.add(LoadEarlierResults());
    await until(() => repository.pages.length == 3);
    expect(repository.pages[2].request.offset, 5);
    expect(repository.pages[2].request.limit, 2);
    repository.pages[2].result.complete([_result(1, 5), _result(1, 6)]);
    await until(() => !bloc.state.isLoading);
    expect(bloc.state.resultsStart, 5);
    expect(bloc.state.results.map((r) => r.segment.toInt()), [5, 6, 7, 8, 9]);
  });

  test('אחרי קפיצה: קטגוריה שמתחילה לפני החלון אינה נמצאת בתוכו', () async {
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    repository.rows.single.row.complete(7);
    await until(() => repository.pages.isNotEmpty);
    // בחלון יש גם תוצאה של '/א', אבל הראשונה שלה בשורה 0
    repository.pages.single.result.complete([_result(2, 7), _result(1, 8)]);
    await until(() => !bloc.state.isLoading);

    // שורה שבתוך החלון: גלילה אליה בלי לטעון עמוד
    final first = bloc.state.jump;
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.length == 2);
    repository.rows[1].row.complete(7);
    await until(() => !identical(bloc.state.jump, first));
    expect(bloc.state.jump?.row, 7);
    expect(repository.pages, hasLength(1));

    bloc.add(JumpToFacet('/א', run: bloc.searchRunId));
    await until(() => repository.rows.length == 3);
    repository.rows[2].row.complete(0);
    await until(() => repository.pages.length == 2);
    expect(repository.pages[1].request.offset, 0);
    repository.pages[1].result.complete([_result(1, 0), _result(1, 1)]);
    await until(() => !bloc.state.isLoading);
    expect(bloc.state.resultsStart, 0);
    expect(bloc.state.jump?.row, 0);
  });

  test('עמוד ריק אחרי החלון: הסך מיושר לסוף החלון, לא לאורכו', () async {
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    repository.rows.single.row.complete(7);
    await until(() => repository.pages.isNotEmpty);
    repository.pages.single.result.complete([_result(2, 7), _result(2, 8)]);
    await until(() => !bloc.state.isLoading);

    bloc.add(LoadMoreResults());
    await until(() => repository.pages.length == 2);
    repository.pages[1].result.complete([]);
    await until(() => !bloc.state.isLoading);
    expect(bloc.state.totalResults, 9);
    expect(bloc.state.hasMoreEngineResults, isFalse);
    expect(bloc.state.hasEarlierResults, isTrue);
  });

  test(
    'שתי לחיצות רצופות: הלחיצה האחרונה קובעת, גם כשהעמוד שלה מגיע ראשון',
    () async {
      DataRepository.instance.library = Future.value(
        Library(categories: [])
          ..books.addAll([
            TextBook(id: 1, title: 'ראשון', categoryPath: '/א'),
            TextBook(id: 2, title: 'שני', categoryPath: '/ב'),
            TextBook(id: 3, title: 'שלישי', categoryPath: '/ג'),
          ]),
      );
      bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
      bloc.add(JumpToFacet('/ג', run: bloc.searchRunId));
      await until(() => repository.rows.length == 2);
      repository.rows[0].row.complete(5);
      repository.rows[1].row.complete(8);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await until(() => repository.pages.isNotEmpty);
      final last = repository.pages.singleWhere((p) => p.request.offset == 8);
      last.result.complete([_result(3, 8), _result(3, 9)]);
      for (final page in repository.pages) {
        if (!page.result.isCompleted) {
          page.result.complete([_result(2, 5), _result(2, 6)]);
        }
      }
      await until(() => !bloc.state.isLoading);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.resultsStart, 8);
      expect(bloc.state.jump?.row, 8);
      expect(repository.pages, hasLength(1));
    },
  );

  test('לחיצה חדשה בזמן טעינת העמוד גוברת על העמוד הישן', () async {
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    repository.rows.single.row.complete(7);
    await until(() => repository.pages.isNotEmpty);

    try {
      bloc.add(JumpToFacet('/א', run: bloc.searchRunId));
      await until(() => bloc.state.jump?.row == 0);
    } finally {
      repository.pages.single.result.complete([_result(2, 7), _result(2, 8)]);
    }

    await until(() => !bloc.state.isLoading);
    expect(bloc.state.resultsStart, 0);
    expect(bloc.state.jump?.row, 0);
  });

  test('שורה מעבר למגבלת הדפדוף משתמשת בסינון הקיים', () async {
    bloc.publish(
      bloc.state.copyWith(
        totalResults: SearchState.engineResultWindow + 1,
      ),
    );
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    repository.rows.single.row.complete(SearchState.engineResultWindow);

    await until(() => bloc.received.any((event) => event is SetFacet));
    expect(repository.pages, isEmpty);
    expect(bloc.state.isLoading, isFalse);
  });

  test('הרצה חדשה בזמן האיתור: הקפיצה הישנה אינה חלה עליה', () async {
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    // עצירה (כמו כל הרצה חדשה) מחליפה את מזהה ההרצה, בלי להחליף את הרשימה
    final run = bloc.searchRunId;
    bloc.publish(bloc.state.copyWith(isSlowSearch: true));
    bloc.add(StopSearch());
    await until(() => bloc.searchRunId != run);
    repository.rows.single.row.complete(7);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(repository.pages, isEmpty);
    expect(bloc.state.resultsStart, 0);
    expect(bloc.state.jump, isNull);
  });

  test('לחיצה מהרצה קודמת אינה מגיעה למנוע', () async {
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId - 1));
    await Future<void>.delayed(Duration.zero);
    expect(repository.rows, isEmpty);
    expect(bloc.state.jump, isNull);
  });

  test('קטגוריה של מופע מאוחד בכרטיס שכבר מוצג: גלילה אליו בלי מנוע', () async {
    bloc.publish(
      bloc.state.copyWith(
        results: [
          _result(1, 0),
          _result(1, 1, merged: [_sibling(2, 4)]),
        ],
      ),
    );
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => bloc.state.jump != null);
    expect(bloc.state.jump!.row, 1);
    expect(repository.rows, isEmpty);
    expect(repository.pages, isEmpty);
  });

  test('הסינון החלופי שומר על ממדים פעילים ועל ההיקף', () async {
    bloc.publish(
      bloc.state.copyWith(
        configuration: const SearchConfiguration(
          currentFacets: ['/', '/base'],
          searchScopeFacets: ['/', '/base'],
        ),
      ),
    );
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    repository.rows.single.row.complete(null);

    await until(() => bloc.received.any((event) => event is RerunSearch));
    final filter = bloc.received.whereType<SetFacetsWithoutSearch>().single;
    expect(filter.facets, ['/ב', '/base']);
    expect(filter.keepScope, isTrue);
    expect(bloc.received.whereType<SetFacet>(), isEmpty);
  });

  test('לחיצה בזמן טעינת עמוד המשך אינה הולכת לאיבוד', () async {
    // עמוד המשך בטעינה: isLoading, ואין קפיצה שממתינה
    bloc.add(LoadMoreResults());
    await until(() => repository.pages.isNotEmpty);
    expect(bloc.state.isLoading, isTrue);

    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    // הלחיצה מחכה לסוף הטעינה, ולא מתחרה בעמוד ההמשך
    expect(repository.rows, isEmpty);
    repository.pages.single.result.complete([_result(1, 2), _result(1, 3)]);

    // כשהטעינה נגמרת הלחיצה מתבצעת: גלילה לקטגוריה, לא סינון
    await until(() => repository.rows.isNotEmpty);
    expect(repository.rows.single.facet, '/ב');
    repository.rows.single.row.complete(7);
    await until(() => repository.pages.length == 2);
    expect(repository.pages[1].request.offset, 7);
    repository.pages[1].result.complete([_result(2, 7), _result(2, 8)]);
    await until(() => bloc.state.jump?.row == 7);
    expect(bloc.received.whereType<SetFacet>(), isEmpty);
  });

  test('בזמן טעינה: הלחיצה האחרונה מחליפה את הקודמת', () async {
    bloc.add(LoadMoreResults());
    await until(() => repository.pages.isNotEmpty);

    bloc.add(JumpToFacet('/א', run: bloc.searchRunId));
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await Future<void>.delayed(Duration.zero);
    repository.pages.single.result.complete([_result(1, 2), _result(1, 3)]);

    await until(() => repository.rows.isNotEmpty);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(repository.rows.map((r) => r.facet), ['/ב']);
  });

  test('בזמן טעינה: חיפוש חדש מבטל את הלחיצה ששמורה', () async {
    bloc.add(LoadMoreResults());
    await until(() => repository.pages.isNotEmpty);
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await Future<void>.delayed(Duration.zero);

    // עצירה (כמו כל הרצה חדשה) מחליפה את מזהה ההרצה
    final run = bloc.searchRunId;
    bloc.publish(bloc.state.copyWith(isSlowSearch: true));
    bloc.add(StopSearch());
    await until(() => bloc.searchRunId != run);
    repository.pages.single.result.complete([_result(1, 2), _result(1, 3)]);
    await until(() => !bloc.state.isLoading);
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(repository.rows, isEmpty);
    expect(bloc.state.jump, isNull);
    expect(bloc.received.whereType<SetFacet>(), isEmpty);
  });

  test('בזמן טעינה: עמוד המשך שנכשל אינו מבטל את הלחיצה', () async {
    // הודעת השגיאה של עמוד שנכשל צריכה binding
    TestWidgetsFlutterBinding.ensureInitialized();
    bloc.add(LoadMoreResults());
    await until(() => repository.pages.isNotEmpty);
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await Future<void>.delayed(Duration.zero);
    expect(repository.rows, isEmpty);

    repository.pages.single.result.completeError(StateError('engine'));
    await until(() => repository.rows.isNotEmpty);
    expect(repository.rows.single.facet, '/ב');
    repository.rows.single.row.complete(1);
    // השורה כבר בחלון: גלילה בלי עמוד נוסף
    await until(() => bloc.state.jump?.row == 1);
    expect(repository.pages, hasLength(1));
    expect(bloc.received.whereType<SetFacet>(), isEmpty);
  });

  test('בזמן טעינה: סגירת החיפוש משחררת את הלחיצה ששמורה', () async {
    bloc.add(LoadMoreResults());
    await until(() => repository.pages.isNotEmpty);
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await Future<void>.delayed(Duration.zero);

    await bloc.close().timeout(const Duration(seconds: 2));
    repository.pages.single.result.complete([_result(1, 2)]);
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(repository.rows, isEmpty);
  });

  test('לחיצה בזמן טעינת העמוד הקודם מתבצעת בסופה', () async {
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    repository.rows.single.row.complete(7);
    await until(() => repository.pages.isNotEmpty);
    repository.pages.single.result.complete([_result(2, 7), _result(2, 8)]);
    await until(() => !bloc.state.isLoading);

    bloc.add(LoadEarlierResults());
    await until(() => repository.pages.length == 2);
    expect(bloc.state.isLoading, isTrue);
    bloc.add(JumpToFacet('/א', run: bloc.searchRunId));
    await Future<void>.delayed(Duration.zero);
    expect(repository.rows, hasLength(1));
    repository.pages[1].result.complete([_result(1, 5), _result(1, 6)]);

    await until(() => repository.rows.length == 2);
    expect(repository.rows[1].facet, '/א');
    repository.rows[1].row.complete(0);
    await until(() => repository.pages.length == 3);
    expect(repository.pages[2].request.offset, 0);
    repository.pages[2].result.complete([_result(1, 0), _result(1, 1)]);
    await until(() => bloc.state.jump?.row == 0);
    expect(bloc.received.whereType<SetFacet>(), isEmpty);
  });

  test('בלי שורה מדויקת (רלוונטיות, איחוד) הלחיצה מסננת כמו קודם', () async {
    bloc.add(JumpToFacet('/ב', run: bloc.searchRunId));
    await until(() => repository.rows.isNotEmpty);
    repository.rows.single.row.complete(null);
    await until(() => bloc.received.any((e) => e is SetFacet));
    expect(bloc.received.whereType<SetFacet>().single.facet, '/ב');
    expect(repository.pages, isEmpty);
  });
}

class _Bloc extends SearchBloc {
  _Bloc(SearchRepository repository, SearchState initial)
    : super(repository: repository) {
    emit(initial);
  }

  final received = <SearchEvent>[];

  void publish(SearchState state) => emit(state);

  @override
  void add(SearchEvent event) {
    received.add(event);
    // הסינון עצמו אינו נבדק כאן
    if (event is! SetFacet && event is! RerunSearch) super.add(event);
  }
}

class _Repository extends SearchRepository {
  final rows = <({String facet, Completer<int?> row})>[];
  final pages =
      <({SearchEngineRequest request, Completer<List<SearchResult>> result})>[];

  @override
  Future<int?> firstRowOf(SearchEngineRequest request, String facet) {
    final row = Completer<int?>();
    rows.add((facet: facet, row: row));
    return row.future;
  }

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) {
    final result = Completer<List<SearchResult>>();
    pages.add((request: request, result: result));
    return result.future;
  }
}

SearchResult _result(
  int book,
  int line, {
  List<MergedSibling> merged = const [],
}) => SearchResult(
  title: 'ספר $book',
  reference: 'ספר $book $line',
  text: 'אמר $line',
  id: BigInt.from(book * 100 + line),
  segment: BigInt.from(line),
  isPdf: false,
  filePath: 'id:$book',
  mergedCount: merged.length,
  merged: merged,
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

MergedSibling _sibling(int book, int line) => MergedSibling(
  title: 'ספר $book',
  reference: 'ספר $book $line',
  id: BigInt.from(book * 100 + line),
  segment: BigInt.from(line),
  isPdf: false,
  filePath: 'id:$book',
);

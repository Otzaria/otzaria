import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/recording_search_engine.dart';
import '../support/search_engine_test_init.dart';

/// רגרסיה: חיפוש-מחדש פנימי (מיון/קיבוץ/היקף) חייב לשאת את האפשרויות
/// פר-מילה. "ניקוד" מעביר את המנוע לשדה המנוקד, ובלעדיו תוצאות התנ"ך
/// (הטקסט המנוקד בספרייה) נושרות.
Future<void> main() async {
  // sanitizeQuery מאציל למנוע ה-Rust הנייטיבי.
  final engineReady = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  const query = 'בראשית ברא';
  const tanakhFacet = '/תנך';
  const nikudOptions = {
    'בראשית_0': {'ניקוד': true},
  };
  const spacing = {'0-1': '3'};
  const alternatives = {
    1: ['יצר'],
  };
  const negativeOptions = {
    'תוהו_0': {'טעמים': true},
  };

  late RecordingSearchEngine engine;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  SearchBloc buildBloc({List<String> currentFacets = const ['/']}) {
    final recordingEngine = engine = RecordingSearchEngine();
    return SearchBloc(
      initialConfiguration: SearchConfiguration(currentFacets: currentFacets),
      repository: SearchRepository(engineProvider: () async => recordingEngine),
    );
  }

  Future<void> runAndWaitForSearch(
    SearchBloc bloc,
    SearchEvent event, {
    String? facet,
  }) async {
    final completed = bloc.completions.firstWhere(
      (completion) =>
          (event is! UpdateSortOrder ||
              completion.configuration.sortBy == event.order) &&
          (facet == null || completion.facets.contains(facet)),
    );
    bloc.add(event);
    await completed;
  }

  Future<void> changeFacet(SearchBloc bloc, SearchEvent event) async {
    final selected = bloc.stream.firstWhere(
      (state) => state.currentFacets.contains(tanakhFacet),
    );
    bloc.add(event);
    await selected;
  }

  /// מריץ חיפוש משתמש מלא ואז את [settingsChange], ומחזיר את הבקשה
  /// האחרונה שהגיעה למנוע.
  Future<SearchEngineRequest> requestAfter(
    SearchEvent settingsChange, {
    String negativeQuery = '',
  }) async {
    final bloc = buildBloc();
    await runAndWaitForSearch(
      bloc,
      UpdateSearchQuery(
        query,
        negativeQuery: negativeQuery,
        searchOptions: nikudOptions,
        customSpacing: spacing,
        alternativeWords: alternatives,
        negativeSearchOptions: negativeQuery.isEmpty ? null : negativeOptions,
      ),
    );
    await runAndWaitForSearch(bloc, settingsChange);
    await bloc.close();
    return engine.lastRequest!;
  }

  group(
    'חיפוש-מחדש פנימי משמר את האפשרויות המתקדמות',
    () {
      test('החיפוש הראשוני מעביר את האפשרויות למנוע', () async {
        final request = await requestAfter(UpdateNumResults(200));
        expect(request.searchOptions, nikudOptions);
      });

      test('שינוי סדר המיון אינו מאבד את אפשרויות הניקוד', () async {
        final request = await requestAfter(
          UpdateSortOrder(ResultsOrder.relevance),
        );

        expect(request.order, ResultsOrder.relevance);
        expect(request.searchOptions, nikudOptions);
        expect(request.customSpacing, spacing);
        expect(request.alternativeWords, alternatives);
      });

      test('שינוי קיבוץ התוצאות אינו מאבד את האפשרויות', () async {
        final request = await requestAfter(
          UpdateResultGrouping(ResultGroupingMode.sameSection),
        );

        expect(request.searchOptions, nikudOptions);
      });

      // צמצום היקף עם תוצאות מלאות ביד מסונן מקומית ואינו פונה למנוע, ולכן
      // נמדד כאן המיון שאחריו — הוא זה שחייב לשאת את האפשרויות.
      test('צמצום היקף ואחריו מיון אינם מאבדים את האפשרויות', () async {
        final bloc = buildBloc();
        await runAndWaitForSearch(
          bloc,
          UpdateSearchQuery(
            query,
            searchOptions: nikudOptions,
            customSpacing: spacing,
          ),
        );
        await changeFacet(bloc, AddFacet(tanakhFacet));
        expect(bloc.state.currentFacets, contains(tanakhFacet));

        await runAndWaitForSearch(
          bloc,
          UpdateSortOrder(ResultsOrder.catalogue),
          facet: tanakhFacet,
        );
        await bloc.close();

        expect(engine.lastRequest!.facets, contains(tanakhFacet));
        expect(engine.lastRequest!.searchOptions, nikudOptions);
        expect(engine.lastRequest!.customSpacing, spacing);
      });

      test('הפרמטרים השליליים שורדים לחיצת קטגוריה ואחריה מיון', () async {
        final bloc = buildBloc();
        await runAndWaitForSearch(
          bloc,
          UpdateSearchQuery(
            query,
            negativeQuery: 'תוהו',
            searchOptions: nikudOptions,
            negativeSearchOptions: negativeOptions,
          ),
        );
        // SetFacet נושא רק את הפרמטרים החיוביים — השליליים חייבים להישמר.
        await changeFacet(
          bloc,
          SetFacet(tanakhFacet, searchOptions: nikudOptions),
        );

        await runAndWaitForSearch(
          bloc,
          UpdateSortOrder(ResultsOrder.catalogue),
          facet: tanakhFacet,
        );
        await bloc.close();

        expect(engine.lastRequest!.searchOptions, nikudOptions);
        expect(engine.lastRequest!.negativeSearchOptions, negativeOptions);
      });

      test('איפוס החיפוש אינו מדליף אפשרויות לחיפוש הבא', () async {
        final bloc = buildBloc();
        await runAndWaitForSearch(
          bloc,
          UpdateSearchQuery(query, searchOptions: nikudOptions),
        );

        bloc.add(ResetSearch());
        await runAndWaitForSearch(
          bloc,
          UpdateSearchQuery(
            'שמות',
            // חיפוש נקי, בלי אפשרויות.
          ),
        );
        await bloc.close();

        expect(engine.lastRequest!.searchOptions, isEmpty);
      });

      test('חיפוש שנעצר בהיעדר היקף אינו מדליף אפשרויות לחיפוש הבא', () async {
        final bloc = buildBloc(currentFacets: const []);
        final withoutScope = bloc.stream.first;
        bloc.add(UpdateSearchQuery(query, searchOptions: nikudOptions));
        await withoutScope;
        expect(engine.lastRequest, isNull);

        bloc.add(SetFacetsWithoutSearch(const ['/']));
        await runAndWaitForSearch(bloc, UpdateSearchQuery('שמות'));
        await bloc.close();

        expect(engine.lastRequest!.searchOptions, isEmpty);
      });
    },
    skip: engineReady ? null : searchEngineSkipReason,
  );
}

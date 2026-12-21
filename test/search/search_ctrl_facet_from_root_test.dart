import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/recording_search_engine.dart';
import '../support/search_engine_test_init.dart';

/// סקירת PR #7737 (#7625): Ctrl+לחיצה על קטגוריה כשהסינון הוא השורש מחליפה
/// את השורש. OR עם '/' היה משאיר את כל הספרייה בבקשת המנוע ובסינון המקומי.
Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  const tanakh = '/תנך';

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  test(
    'AddFacet מהשורש מחליף את השורש',
    () async {
      final engine = RecordingSearchEngine();
      final bloc = SearchBloc(
        initialConfiguration: const SearchConfiguration(currentFacets: ['/']),
        repository: SearchRepository(engineProvider: () async => engine),
      );
      final searched = bloc.completions.first;
      bloc.add(UpdateSearchQuery('בראשית ברא'));
      await searched;

      final rerun = bloc.completions.firstWhere(
        (completion) => completion.facets.contains(tanakh),
      );
      bloc.add(AddFacet(tanakh));
      await rerun;
      final facets = bloc.state.currentFacets;
      await bloc.close();

      expect(facets, [tanakh]);
      expect(engine.lastRequest!.facets, [tanakh]);
    },
    skip: engineReady ? null : searchEngineSkipReason,
  );

  test(
    'AddFacet של תת-קטגוריה מחליף את ההורה שנבחר',
    () async {
      const torah = '$tanakh/תורה';
      final engine = RecordingSearchEngine();
      final bloc = SearchBloc(
        initialConfiguration: const SearchConfiguration(
          currentFacets: [tanakh],
        ),
        repository: SearchRepository(engineProvider: () async => engine),
      );
      final searched = bloc.completions.first;
      bloc.add(UpdateSearchQuery('בראשית ברא'));
      await searched;

      final rerun = bloc.completions.firstWhere(
        (completion) => completion.facets.contains(torah),
      );
      bloc.add(AddFacet(torah));
      await rerun;
      final facets = bloc.state.currentFacets;
      await bloc.close();

      expect(facets, [torah]);
      expect(engine.lastRequest!.facets, [torah]);
    },
    skip: engineReady ? null : searchEngineSkipReason,
  );
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../test_helpers/memory_cache_provider.dart';

/// החיפוש כפי שהוא נראה בהתקנה חדשה, לפני שיש ספרייה: המנוע זורק את מה
/// ש-SeforimBackend._openNow זורק כשאין seforim.db.
class _NoLibraryRepository extends SearchRepository {
  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) => Stream.error(StateError('seforim.db not found'));

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async =>
      throw StateError('seforim.db not found');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test(
    'בלי ספרייה החיפוש אומר שאין ספרייה, ולא "אירעה שגיאה בעת החיפוש" (firstrun0101)',
    () async {
      final bloc = SearchBloc(
        initialConfiguration: SearchConfiguration(
          currentFacets: const ['/'],
          searchScopeFacets: const ['/'],
        ),
        repository: _NoLibraryRepository(),
      );
      addTearDown(bloc.close);

      bloc.add(UpdateSearchQuery('ברכות'));
      await pumpEventQueue();
      await pumpEventQueue();

      expect(bloc.state.errorMessage, isNotNull);
      expect(
        bloc.state.errorMessage,
        isNot('אירעה שגיאה בעת החיפוש'),
        reason: 'משתמש חדש בלי ספרייה מקבל שגיאה כללית שאינה אומרת לו מה לעשות',
      );
      expect(bloc.state.errorMessage, contains('ספרייה'));
    },
  );
}

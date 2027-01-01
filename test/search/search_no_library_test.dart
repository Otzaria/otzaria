import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../test_helpers/memory_cache_provider.dart';

/// מנוע שנכשל ב-[failure]. בהתקנה חדשה, לפני שיש ספרייה, זה מה ש-
/// SeforimBackend._openNow זורק כשאין seforim.db.
class _FailingRepository extends SearchRepository {
  _FailingRepository(this.failure);

  final Object failure;

  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) => Stream.error(failure);

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async =>
      throw failure;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<String?> failedSearchMessage(Object failure) async {
    final bloc = SearchBloc(
      initialConfiguration: SearchConfiguration(
        currentFacets: const ['/'],
        searchScopeFacets: const ['/'],
      ),
      repository: _FailingRepository(failure),
    );
    addTearDown(bloc.close);

    bloc.add(UpdateSearchQuery('ברכות'));
    await pumpEventQueue();
    await pumpEventQueue();
    return bloc.state.errorMessage;
  }

  test(
    'בלי ספרייה החיפוש אומר שאין ספרייה, ולא "אירעה שגיאה בעת החיפוש" (firstrun0101)',
    () async {
      final message = await failedSearchMessage(LibraryMissingError());

      expect(message, isNotNull);
      expect(
        message,
        isNot('אירעה שגיאה בעת החיפוש'),
        reason: 'משתמש חדש בלי ספרייה מקבל שגיאה כללית שאינה אומרת לו מה לעשות',
      );
      expect(message, contains('ספרייה'));
    },
  );

  test('כשל אחר של המנוע עדיין מוצג כשגיאה (nolib0101)', () async {
    expect(
      await failedSearchMessage(StateError('engine failed')),
      'אירעה שגיאה בעת החיפוש',
    );
  });
}

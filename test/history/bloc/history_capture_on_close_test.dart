import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/pre_close_registry.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/search/models/search_engine_types.dart'
    show SearchScope;

import '../../helpers/memory_settings_cache.dart';
import '../../support/search_engine_test_init.dart';
import '../../helpers/inline_worker_mutation.dart';

/// הכרטיסיה הפעילה נלכדת בסגירה. בלי זה הספר שנקרא עכשיו לא נרשם כלל:
/// הלכידה שבפתיחתו רצה לפני שה-bloc שלו נטען ומחזירה null, ואחריה אין
/// לכידה נוספת כל עוד הוא נשאר הכרטיסיה הפעילה.
///
/// הכרטיסיה כאן היא טאב חיפוש — היחיד שמייצר רשומת היסטוריה בלי מסך חי.
class _MemoryHistoryRepository extends HistoryRepository
    with InlineWorkerMutation<Bookmark> {
  List<Bookmark> stored = [];
  Object? writeError;
  int failedWrites = 0;

  @override
  Future<List<Bookmark>> load() async => stored;

  @override
  Future<List<Bookmark>> mutate(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async {
    if (writeError case final error?) {
      failedWrites++;
      throw error;
    }
    stored = List<Bookmark>.from(apply(List<Bookmark>.from(stored)));
    return List<Bookmark>.from(stored);
  }
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engineReady = await tryInitSearchEngine();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  SearchingTab search(String query) {
    final tab = SearchingTab(query, query);
    addTearDown(tab.dispose);
    return tab;
  }

  Future<HistoryBloc> loadedBloc(
    _MemoryHistoryRepository repository,
    OpenedTab? Function() currentTab,
  ) async {
    final bloc = HistoryBloc(repository, currentTab: currentTab);
    addTearDown(bloc.close);
    await bloc.stream.firstWhere((state) => state is HistoryLoaded);
    return bloc;
  }

  test(
    'סגירת התוכנה רושמת את הכרטיסיה הפעילה שלא נלכדה',
    () async {
      final repository = _MemoryHistoryRepository();
      final current = search('הכרטיסיה הפעילה');
      await loadedBloc(repository, () => current);

      // אף לכידה לא הצליחה עד כה — בדיוק המצב של ספר שנפתח ונשאר פעיל.
      expect(repository.stored, isEmpty);

      await PreCloseRegistry.runAll();

      expect(repository.stored.map((b) => b.book.title), [
        'הכרטיסיה הפעילה',
      ]);
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  test(
    'FlushHistory לוכד את הכרטיסיה הפעילה יחד עם הממתינים',
    () async {
      final repository = _MemoryHistoryRepository();
      final current = search('הפעילה');
      final bloc = await loadedBloc(repository, () => current);

      bloc.add(CaptureStateForHistory(search('קודמת')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      bloc.add(FlushHistory());
      await bloc.stream.firstWhere((s) => s.history.length == 2);

      expect(
        bloc.state.history.map((b) => b.book.title),
        containsAll(['הפעילה', 'קודמת']),
      );
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  test(
    'כשל דיסק ב-FlushHistory נרשם פעם אחת ואינו שגיאה לא מטופלת',
    () async {
      final tmp = Directory.systemTemp.createTempSync('otzaria_history_flush_');
      AppPaths.debugOverrideDataRootPath(tmp.path);
      addTearDown(() async {
        await ErrorLogFile.flushPending();
        AppPaths.debugOverrideDataRootPath(null);
        tmp.deleteSync(recursive: true);
      });
      final repository = _MemoryHistoryRepository();
      final active = search('הפעילה');
      OpenedTab? current = active;
      final bloc = await loadedBloc(repository, () => current);

      repository.writeError = SqliteException(
        extendedResultCode: 266,
        message: 'disk I/O error',
      );
      bloc.add(FlushHistory());
      await pumpEventQueue();
      // שמירה שלא היה בה מה לכתוב אינה שמירה מוצלחת.
      current = null;
      bloc.add(FlushHistory());
      await pumpEventQueue();
      current = active;
      bloc.add(FlushHistory());
      await pumpEventQueue();
      expect(repository.failedWrites, 2);
      await ErrorLogFile.flushPending();
      expect(
        'שמירת ההיסטוריה נכשלה'.allMatches(
          File('${tmp.path}/logs/errors.txt').readAsStringSync(),
        ),
        hasLength(1),
      );
      expect(repository.stored, isEmpty);
      expect(bloc.state, isA<HistoryLoaded>());

      repository.writeError = null;
      bloc.add(FlushHistory());
      await bloc.stream.firstWhere((s) => s is HistoryLoaded);
      expect(repository.stored.map((b) => b.book.title), ['הפעילה']);
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  test(
    'בלי ספק לכרטיסיה הפעילה הסגירה אינה כותבת דבר',
    () async {
      final repository = _MemoryHistoryRepository();
      final bloc = HistoryBloc(repository);
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((state) => state is HistoryLoaded);

      await PreCloseRegistry.runAll();

      expect(repository.stored, isEmpty);
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  for (final filter in <List<String>>[
    ['/scope/a'],
    [],
    ['/scope'],
  ]) {
    test('לכידת חיפוש שומרת סינון בעץ התוצאות: $filter', () async {
      final repository = _MemoryHistoryRepository();
      final tab = SearchingTab(
        'ממון מזיק',
        'ממון מזיק',
        initialConfiguration: SearchConfiguration(
          currentFacets: filter,
          searchScopeFacets: const ['/scope'],
        ),
      );
      addTearDown(tab.dispose);
      await loadedBloc(repository, () => tab);
      await PreCloseRegistry.runAll();

      final saved = repository.stored.single;
      expect(saved.searchScopeFacets, ['/scope']);
      expect(
        saved.searchFilterFacets,
        filter.singleOrNull == '/scope' ? isNull : filter,
      );
    }, skip: engineReady ? false : searchEngineSkipReason);
  }

  for (final filter in <List<String>?>[
    null,
    const [],
    const ['/new/book'],
  ]) {
    test(
      'שמירת היקף חדש מחליפה את הסינון הקודם בסינון הדיאלוג: $filter',
      () async {
        final repository = _MemoryHistoryRepository();
        final tab = SearchingTab(
          'ממון מזיק',
          'ממון מזיק',
          initialConfiguration: const SearchConfiguration(
            currentFacets: ['/old/book'],
            searchScopeFacets: ['/old'],
          ),
        );
        addTearDown(tab.dispose);
        final bloc = await loadedBloc(repository, () => null);
        bloc.add(
          AddHistory(
            tab,
            scopeFacets: const ['/new'],
            filterFacets: filter,
            proximityScope: SearchScope.sameSection,
          ),
        );
        final saved = (await bloc.stream.firstWhere(
          (s) => s.history.isNotEmpty,
        )).history.single;
        expect(saved.searchScopeFacets, ['/new']);
        expect(saved.searchFilterFacets, filter);
        expect(
          SearchConfiguration.fromMap(
            saved.searchConfiguration!,
          ).proximityScope,
          SearchScope.sameSection,
        );
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );
  }
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/personal_notes_query_plan.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:path/path.dart' as p;

import '../support/recording_search_engine.dart';
import '../test_helpers/memory_cache_provider.dart';

PersonalNote _note(String id, String text) => PersonalNote(
  id: id,
  bookId: PersonalNote.generalBookId,
  lineNumber: null,
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.book,
  content: text,
  contentPlain: text,
  contentFormat: PersonalNoteContentFormat.plain,
  createdAt: DateTime.utc(2025),
  updatedAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;
  late PersonalNotesSearch search;

  setUp(() async {
    expect(
      AppPaths.debugProfileDataRootPath,
      startsWith(p.join(Directory.systemTemp.path, 'otzaria_test_data_')),
    );
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_query_plan_');
    AppPaths.debugOverrideDataRootPath(root.path);
    final databases = p.join(root.path, 'databases');
    await Settings.setValue(SettingsRepository.keyDatabasesPath, databases);
    expect(await AppPaths.getDataRootPath(), root.path);
    expect(await AppPaths.getDatabasesPath(), databases);
    expect(
      await AppPaths.resolveNotesDbPath('personal_notes.db'),
      p.join(databases, 'personal_notes.db'),
    );
    search = PersonalNotesSearch(database: database);
  });

  tearDown(() async {
    await search.dispose();
    await database.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await root.delete(recursive: true);
  });

  Future<PersonalNotesSearchPage> run(SearchQuerySnapshot input) async {
    final plan = await planPersonalNotesQuery(input);
    expect(plan.unsupported, isEmpty);
    return search.query(input.query, textQuery: plan.query!);
  }

  Future<Set<String>> ids(SearchQuerySnapshot input) async =>
      (await run(input)).hits.map((hit) => hit.note.id).toSet();

  test(
    'fresh user defaults find notes without enabling extra options',
    () async {
      expect(SearchDefaults.loadExactDefaults(), isEmpty);
      await database.batchInsertNotes([
        _note('exact', 'תורה'),
        _note('affix', 'בתורה'),
      ]);
      final input = SearchQuerySnapshot(
        query: 'תורה',
        configuration: const SearchConfiguration(searchMode: SearchMode.exact),
      );
      expect(await ids(input), {'exact'});
    },
  );

  test(
    'exact discards inactive advanced scope, threshold and negative maps',
    () async {
      await database.batchInsertNotes([
        _note('phrase', 'תורה הלכה'),
        _note('reverse', 'הלכה תורה'),
        _note('gap', 'תורה כאן הלכה'),
        _note('alternative', 'מצוה הלכה'),
      ]);
      final input = SearchQuerySnapshot(
        query: 'תורה הלכה',
        negativeQuery: 'תורה',
        configuration: const SearchConfiguration(
          searchMode: SearchMode.exact,
          proximityScope: SearchScope.sameSection,
          wordMatchMode: WordMatchMode.anyWord,
        ),
        customSpacing: const {'0-1': '3'},
        alternativeWords: const {
          0: ['מצוה'],
        },
        searchOptions: const {
          'תורה_0': {'ניקוד': true},
        },
        negativeSearchOptions: const {
          'תורה_0': {'שגיאות כתיב': true},
        },
      );
      expect(await ids(input), {'phrase'});
    },
  );

  test('manual per-pair gaps retain ordering and override anyOrder', () async {
    await database.batchInsertNotes([
      _note('allowed', 'תורה כאן הלכה מצוה'),
      _note('second-gap', 'תורה הלכה כאן מצוה'),
      _note('reverse', 'מצוה הלכה תורה'),
    ]);
    expect(
      await ids(
        SearchQuerySnapshot(
          query: 'תורה הלכה מצוה',
          configuration: const SearchConfiguration(distance: 4, anyOrder: true),
          customSpacing: const {'0-1': '1', '1-2': '0'},
        ),
      ),
      {'allowed'},
    );
  });

  test(
    'duplicate source word retains alternatives without counting twice',
    () async {
      await database.batchInsertNotes([
        _note('second-branch', 'מצוה הלכה'),
        _note('one-vote', 'תורה מצוה'),
        _note('original', 'תורה הלכה'),
      ]);
      expect(
        await ids(
          SearchQuerySnapshot(
            query: 'תורה תורה הלכה',
            configuration: const SearchConfiguration(
              wordMatchMode: WordMatchMode.atLeast,
              wordMatchCount: 2,
            ),
            alternativeWords: const {
              1: ['מצוה'],
            },
          ),
        ),
        {'second-branch', 'original'},
      );
    },
  );

  test(
    'most in wordDistance stays in a paragraph; sameSection spans a note',
    () async {
      await database.batchInsertNotes([
        _note('one-paragraph', 'תורה הלכה'),
        _note('two-paragraphs', 'תורה\nהלכה'),
        _note('one', 'תורה'),
      ]);
      const configuration = SearchConfiguration(
        wordMatchMode: WordMatchMode.mostWords,
      );
      expect(
        await ids(
          SearchQuerySnapshot(
            query: 'תורה הלכה מצוה',
            configuration: configuration,
          ),
        ),
        {'one-paragraph'},
      );
      final input = SearchQuerySnapshot(
        query: 'תורה הלכה מצוה',
        configuration: configuration.copyWith(
          proximityScope: SearchScope.sameSection,
        ),
      );
      expect((await planPersonalNotesQuery(input)).noteIsSection, isTrue);
      expect(await ids(input), {'one-paragraph', 'two-paragraphs'});
    },
  );

  test(
    'negative remains all-words and inherits effective order and gaps',
    () async {
      await database.batchInsertNotes([
        _note('keep', 'תורה שמאי'),
        _note('exclude', 'תורה הלל שמאי'),
        _note('far', 'תורה הלל כאן שמאי'),
      ]);
      expect(
        await ids(
          SearchQuerySnapshot(
            query: 'תורה הלכה',
            negativeQuery: 'שמאי הלל',
            configuration: const SearchConfiguration(
              anyOrder: true,
              wordMatchMode: WordMatchMode.anyWord,
            ),
          ),
        ),
        {'keep', 'exclude', 'far'},
      );
      // anyOrder אינו אפקטיבי בחיובי anyWord, ולכן השלילה עדיין לפי הסדר.
      expect(
        await ids(
          SearchQuerySnapshot(
            query: 'תורה',
            negativeQuery: 'הלל שמאי',
            configuration: const SearchConfiguration(),
          ),
        ),
        {'keep', 'far'},
      );
    },
  );

  test(
    'paragraph result survives a negative confined to another paragraph',
    () async {
      await database.batchInsertNotes([
        _note('keep', 'תורה הלכה\nשמאי'),
        _note('exclude', 'תורה הלכה שמאי'),
      ]);
      final page = await run(
        SearchQuerySnapshot(
          query: 'תורה הלכה',
          negativeQuery: 'שמאי',
          configuration: const SearchConfiguration(
            proximityScope: SearchScope.sameParagraph,
          ),
        ),
      );
      expect(page.hits.map((hit) => hit.note.id), ['keep']);
      expect(page.hits.single.snippet, 'תורה הלכה');
    },
  );

  test(
    'regex uses its native matcher before fuzzy and lexical options',
    () async {
      await database.batchInsertNotes([
        _note('pointed', 'תחילה מֹשֶׁה רבנו ואחר כך'),
        _note('variant', 'מושה רבנו'),
        _note('substring', 'משהו רבנו'),
      ]);
      final page = await run(
        SearchQuerySnapshot(
          query: '/מו?שה רבנו/',
          negativeQuery: 'רבנו',
          configuration: const SearchConfiguration(
            searchMode: SearchMode.fuzzy,
            wordMatchMode: WordMatchMode.anyWord,
          ),
          searchOptions: const {
            'משה_0': {'שגיאות כתיב': true},
          },
        ),
      );
      expect(page.hits.map((hit) => hit.note.id).toSet(), {
        'pointed',
        'variant',
      });
      expect(page.hits.every((hit) => hit.highlights.isNotEmpty), isTrue);
      final pointed = page.hits.firstWhere((hit) => hit.note.id == 'pointed');
      expect(
        pointed.snippet.substring(
          pointed.highlights.first.start,
          pointed.highlights.first.end,
        ),
        'מֹשֶׁה רבנו',
      );
    },
  );

  test('invalid wrapped regex remains ordinary lexical input', () async {
    final plan = await planPersonalNotesQuery(
      SearchQuerySnapshot(
        query: '/[/',
        configuration: const SearchConfiguration(),
      ),
    );
    expect(plan.query!.isRegex, isFalse);
  });

  test('dictionary, typo and vocalized requests are explicit unavailable capabilities', () async {
    for (final option in [
      'שגיאות כתיב',
      'תרגום ארמי',
      'ראשי תיבות',
      'ניקוד',
      'טעמים',
    ]) {
      final plan = await planPersonalNotesQuery(
        SearchQuerySnapshot(
          query: 'תורה',
          configuration: const SearchConfiguration(),
          searchOptions: {
            'תורה_0': {option: true},
          },
        ),
      );
      expect(plan.query, isNull, reason: option);
      expect(plan.unsupported, [option]);
    }
  });

  test(
    'false options and negative options without a negative do not block',
    () async {
      await database.insertNote(_note('note', 'תורה'));
      expect(
        await ids(
          SearchQuerySnapshot(
            query: 'תורה',
            configuration: const SearchConfiguration(),
            searchOptions: const {
              'תורה_0': {'ניקוד': false},
            },
            negativeSearchOptions: const {
              'תורה_0': {'שגיאות כתיב': true},
            },
          ),
        ),
        {'note'},
      );
    },
  );

  test(
    'invalid per-word state is reported instead of silently ignored',
    () async {
      final plan = await planPersonalNotesQuery(
        SearchQuerySnapshot(
          query: 'תורה',
          configuration: const SearchConfiguration(),
          alternativeWords: const {
            3: ['מצוה'],
          },
        ),
      );
      expect(plan.query, isNull);
      expect(plan.unsupported, ['אפשרויות שאינן תואמות למילות החיפוש']);
    },
  );

  test('holy-name substitution uses the same explicit alternatives', () async {
    await database.insertNote(_note('name', 'יהוה'));
    expect(
      await ids(
        SearchQuerySnapshot(
          query: 'יקוק',
          configuration: const SearchConfiguration(
            searchMode: SearchMode.exact,
          ),
        ),
      ),
      {'name'},
    );
  });

  test(
    'queued and rerun search keep immutable options and executed scope',
    () async {
      final alternatives = <int, List<String>>{
        0: ['מצוה'],
      };
      final options = <String, Map<String, bool>>{
        'תורה_0': {'כתיב מלא/חסר': true},
      };
      final event = UpdateSearchQuery(
        'תורה',
        alternativeWords: alternatives,
        searchOptions: options,
      );
      alternatives[0]!.add('שבת');
      options['תורה_0']!['שגיאות כתיב'] = true;
      final engine = RecordingSearchEngine();
      final bloc = SearchBloc(
        repository: SearchRepository(engineProvider: () async => engine),
      );
      addTearDown(bloc.close);
      bloc.add(event);
      await bloc.stream.firstWhere(
        (state) => state.executedQuery != null && !state.isLoading,
      );
      final first = bloc.state.executedQuery!;
      expect(first.alternativeWords[0], ['מצוה']);
      expect(first.searchOptions['תורה_0'], {'כתיב מלא/חסר': true});
      bloc.add(UpdateDistanceWithoutSearch(3));
      await bloc.stream.firstWhere((state) => state.distance == 3);
      expect(identical(bloc.state.executedQuery, first), isTrue);
      expect(first.configuration.distance, 0);
      bloc.add(UpdateWordOrder(true));
      await bloc.stream.firstWhere(
        (state) => !state.isLoading && !identical(state.executedQuery, first),
      );
      expect(bloc.state.executedQuery!.alternativeWords[0], ['מצוה']);
      expect(bloc.state.executedQuery!.configuration.distance, 3);
      expect(
        () => first.alternativeWords[0]!.add('שבת'),
        throwsUnsupportedError,
      );
      bloc.add(ResetSearch());
      await bloc.stream.firstWhere((state) => state.executedQuery == null);
    },
  );
}

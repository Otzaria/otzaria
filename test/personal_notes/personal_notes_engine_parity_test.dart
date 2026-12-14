import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/models/personal_notes_query_plan.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;
  late SearchEngine engine;
  SearchEngine? initializedEngine;
  late SearchRepository books;
  late PersonalNotesSearch notes;
  const corpus = [
    'תורה',
    'תּוֹרָה',
    'בתורה',
    'והתורה',
    'אבתורה',
    'מתורנה',
    'תורהם',
    'ספר',
    'ספרים',
    'ספריו',
    'מספרים',
    'כספרא',
    'ספררררררררררר',
    'מצות',
    'מצוות',
    'מצוה',
    'מצה',
    'כמצות',
    'מלך',
    'דמלך',
    'דלמלך',
    'מלכה',
    'מלכא',
    'מלכם',
    'רמבם',
    'רמב"ם',
    'רמב״ם',
    'הרמב"ם',
    'דבר אחר',
  ];

  setUpAll(() async {
    expect(
      AppPaths.debugProfileDataRootPath,
      startsWith(p.join(Directory.systemTemp.path, 'otzaria_test_data_')),
    );
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_engine_parity_');
    AppPaths.debugOverrideDataRootPath(root.path);
    final databases = p.join(root.path, 'databases');
    await Settings.setValue(SettingsRepository.keyDatabasesPath, databases);
    expect(await AppPaths.getDataRootPath(), root.path);
    expect(await AppPaths.getDatabasesPath(), databases);
    expect(
      await AppPaths.resolveNotesDbPath('personal_notes.db'),
      p.join(databases, 'personal_notes.db'),
    );
    notes = PersonalNotesSearch(database: database);
    final index = await Directory(p.join(root.path, 'index')).create();
    engine = await SearchEngine.newInstance(path: index.path);
    initializedEngine = engine;
    books = SearchRepository(
      engineProvider: () async => RustSearchEngineOperations(engine),
    );
    for (var i = 0; i < corpus.length; i++) {
      await engine.addDocument(
        ordinal: i,
        title: 'מקור $i',
        reference: 'שורה 1',
        topics: '/notes',
        text: corpus[i],
        segment: BigInt.from(i),
        isPdf: false,
        // מסמך נפרד לכל הערה: אין לחבר מילות הערות שונות בחיפוש חוצה שורות.
        filePath: 'id:$i',
      );
    }
    await engine.addDocument(
      ordinal: corpus.length,
      title: 'ספר במדף הערות אישיות',
      reference: 'שורה 1',
      topics: BookFacet.buildFacetPath(
        title: 'ספר במדף הערות אישיות',
        topics: '',
        categoryPath: '/הערות אישיות',
        bookId: 1000,
      ),
      text: 'קוגניציה',
      segment: BigInt.zero,
      isPdf: false,
      filePath: 'id:1000',
    );
    await engine.commit();
    await database.batchInsertNotes([
      for (var i = 0; i < corpus.length; i++)
        PersonalNote(
          id: '$i',
          bookId: PersonalNote.generalBookId,
          lineNumber: null,
          lastKnownLineNumber: null,
          status: PersonalNoteStatus.book,
          content: corpus[i],
          contentPlain: corpus[i],
          contentFormat: PersonalNoteContentFormat.plain,
          createdAt: DateTime.utc(2025),
          updatedAt: DateTime.utc(2026),
        ),
    ]);
  });

  test('המנוע מבדיל בין תיקיית הערות ספרייתית לפאסט הסינתטי', () async {
    Future<Iterable<String>> paths(List<String> facets) async {
      final hits = await books.searchTexts(
        SearchEngineRequest(
          query: 'קוגניציה',
          facets: facets,
          searchMode: SearchMode.exact,
          limit: 10,
        ),
      );
      return hits.map((hit) => hit.filePath);
    }

    expect(await paths(['/הערות אישיות']), ['id:1000']);
    expect(await paths([FacetHelper.personalNotesFacet]), isEmpty);
    expect(await paths(['/הערות אישיות', FacetHelper.personalNotesFacet]), [
      'id:1000',
    ]);
  });

  tearDownAll(() async {
    await notes.dispose();
    await database.close();
    initializedEngine?.dispose();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    // Tantivy's Windows mapping can outlive the disposed Dart wrapper.
    if (!Platform.isWindows) await root.delete(recursive: true);
  });

  for (final (option, query, expanded) in const [
    ('קידומות דקדוקיות', 'תורה', 'בתורה'),
    ('סיומות דקדוקיות', 'ספר', 'ספריו'),
    ('קידומות', 'תורה', 'אבתורה'),
    ('סיומות', 'ספר', 'ספרים'),
    ('כתיב מלא/חסר', 'מצות', 'מצוות'),
    ('חלק ממילה', 'ספר', 'מספרים'),
    ('קידומות ארמיות', 'מלך', 'דמלך'),
    ('סיומות ארמיות', 'מלכה', 'מלכא'),
    ('התעלם מגרשיים', 'רמב"ם', 'רמבם'),
  ]) {
    test('notes match the index engine for $option', () async {
      final options = {
        '${query}_0': {option: true},
      };
      final input = SearchQuerySnapshot(
        query: query,
        configuration: const SearchConfiguration(),
        searchOptions: options,
      );
      final plan = await planPersonalNotesQuery(input);
      expect(plan.unsupported, isEmpty);
      final withoutOption = (await books.searchTexts(
        SearchEngineRequest(
          query: query,
          facets: const ['/'],
          searchMode: SearchMode.advanced,
          limit: 100,
        ),
      )).map((hit) => hit.segment.toString()).toSet();
      final expected = (await books.searchTexts(
        SearchEngineRequest(
          query: query,
          facets: const ['/'],
          searchMode: SearchMode.advanced,
          searchOptions: options,
          limit: 100,
        ),
      )).map((hit) => hit.segment.toString()).toSet();
      final actual = (await notes.query(
        query,
        textQuery: plan.query!,
      )).hits.map((hit) => hit.note.id).toSet();
      final expandedId = '${corpus.indexOf(expanded)}';
      expect(withoutOption, isNot(contains(expandedId)));
      expect(expected, contains(expandedId));
      expect(expected, contains('${corpus.indexOf(query)}'));
      expect(expected.length, lessThan(corpus.length));
      expect(
        actual,
        expected,
        reason: 'Public index search, not the display matcher, is the control.',
      );
    });
  }
}

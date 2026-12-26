import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/search/models/personal_notes_query_plan.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/utils/facet_helper.dart';

import '../support/seforim_test_library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late SeforimTestLibrary fixture;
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
    await database.close();
    fixture = await SeforimTestLibrary.create([
      // ספר נפרד לכל הערה: אין לחבר מילות הערות שונות בחיפוש חוצה שורות.
      for (final (i, line) in corpus.indexed)
        TestLibraryBook(i + 1, 'מקור $i', [line]),
      const TestLibraryBook(1000, 'ספר במדף הערות אישיות', [
        'קוגניציה',
      ], rootCategory: 'הערות אישיות'),
    ]);
    notes = PersonalNotesSearch(database: database);
    await database.batchInsertNotes([
      for (var i = 0; i < corpus.length; i++)
        PersonalNote(
          id: 'id:${i + 1}',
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
      final hits = await fixture.repository.searchTexts(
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
    await fixture.dispose();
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
      final withoutOption = (await fixture.repository.searchTexts(
        SearchEngineRequest(
          query: query,
          facets: const ['/'],
          searchMode: SearchMode.advanced,
          limit: 100,
        ),
      )).map((hit) => hit.filePath).toSet();
      final expected = (await fixture.repository.searchTexts(
        SearchEngineRequest(
          query: query,
          facets: const ['/'],
          searchMode: SearchMode.advanced,
          searchOptions: options,
          limit: 100,
        ),
      )).map((hit) => hit.filePath).toSet();
      final actual = (await notes.query(
        query,
        textQuery: plan.query!,
      )).hits.map((hit) => hit.note.id).toSet();
      final expandedId = 'id:${corpus.indexOf(expanded) + 1}';
      expect(withoutOption, isNot(contains(expandedId)));
      expect(expected, contains(expandedId));
      expect(expected, contains('id:${corpus.indexOf(query) + 1}'));
      expect(expected.length, lessThan(corpus.length));
      expect(
        actual,
        expected,
        reason: 'Public index search, not the display matcher, is the control.',
      );
    });
  }
}

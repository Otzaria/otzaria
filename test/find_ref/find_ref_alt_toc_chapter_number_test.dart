import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';

import 'support/seeded_reference_library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(resetSeededLibrary);

  FindRefRepository repository({required bool numbered}) {
    seedLibrary(
      const [(id: 1, title: 'ברכות', acronyms: <String>[])],
      categoryPaths: const {1: 'תלמוד בבלי, סדר זרעים'},
    );
    final finder = FindRefRepository(
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      getTocEntriesForReference: (id, title, {queryTokens}) async => [
        if (queryTokens?.join(' ') == 'ג')
          {
            'reference': 'ברכות דף ג.',
            'segment': 8,
            'level': 2,
            'dbLineId': 0,
          },
      ],
      getAltTocEntriesForReference: (id, title, {queryTokens}) async => [
        {
          'reference': 'מי שמתו',
          'segment': 40,
          'level': 0,
          'dbLineId': 0,
          if (numbered) 'chapter': 3,
        },
      ],
      getAllAltTocFlatEntries: () async => [],
      getCategoryPath: (_) async => '',
    );
    addTearDown(finder.dispose);
    return finder;
  }

  Future<bool> reachesChapter(FindRefRepository finder, String query) async =>
      (await finder.findRefs(
        query,
      )).any((r) => r.title == 'ברכות' && r.reference.contains('מי שמתו'));

  test('"ברכות פרק ג" מגיע לפרק שמספרו 3', () async {
    expect(
      await reachesChapter(repository(numbered: true), 'ברכות פרק ג'),
      isTrue,
    );
  });

  test('בלי "פרק" המספר אינו מתאים לפרק ("ברכות ג" הוא דף)', () async {
    final results = await repository(numbered: true).findRefs('ברכות ג');
    expect(results.map((r) => r.reference), contains('ברכות דף ג.'));
    expect(results.any((r) => r.reference.contains('מי שמתו')), isFalse);
  });

  test('פרק בלי מספר אינו מתאים ל"פרק ג"', () async {
    expect(
      await reachesChapter(repository(numbered: false), 'ברכות פרק ג'),
      isFalse,
    );
  });
}

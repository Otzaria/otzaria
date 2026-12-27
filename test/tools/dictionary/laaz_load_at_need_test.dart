import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';

void main() {
  test('חימום המילונים בהפעלה אינו קורא את ספר לעזי רש"י', () async {
    var laazEntryLoads = 0;
    final repository = DictionaryLookupRepository(
      loadAcronyms: () async => const {},
      loadAramaicEntries: () async => const [],
      loadLaazEntries: () async {
        laazEntryLoads++;
        return const [];
      },
      loadLaazLinks: () async => const [],
    );

    await repository.ensureLoaded();

    expect(repository.areAcronymsLoaded, isTrue);
    expect(repository.areAramaicLoaded, isTrue);
    expect(laazEntryLoads, 0);
  });

  test('ערכי הלעז והקישורים שלו נטענים במקביל כשבלוק הלעז מוצג', () async {
    final entries = Completer<List<LaazDictionaryEntry>>();
    var linkLoads = 0;
    final repository = DictionaryLookupRepository(
      loadLaazEntries: () => entries.future,
      loadLaazLinks: () async {
        linkLoads++;
        return <Link>[
          Link(
            heRef: 'ref',
            index1: 4,
            path2: 'רש"י על בראשית',
            index2: 15,
            connectionType: 'COMMENTARY',
          ),
        ];
      },
    );

    final loading = repository.ensureLaazLinksLoaded();
    await Future<void>.delayed(Duration.zero);
    expect(linkLoads, 1, reason: 'הקישורים אינם ממתינים לערכים');

    entries.complete([
      const LaazDictionaryEntry(
        entryNumber: '1',
        sourceReference: 'בראשית א,א',
        lemma: 'כרתי',
        laazHebrew: 'פוריל"ש',
        laazLatin: 'porels',
        meaning: 'כרשים',
        sourceLineIndex: 4,
      ),
    ]);
    await loading;

    expect(
      repository
          .laazForRashiLine(
            rashiBookTitle: 'רש"י על בראשית',
            rashiLineIndex: 15,
          )
          .single
          .lemma,
      'כרתי',
    );
    expect(linkLoads, 1);
  });

  test('כשל בטעינת הקישורים אינו משאיר שגיאה לא מטופלת', () async {
    final repository = DictionaryLookupRepository(
      loadLaazEntries: () async {
        throw StateError('entries');
      },
      loadLaazLinks: () async {
        throw StateError('links');
      },
    );

    await expectLater(repository.ensureLaazLinksLoaded(), throwsStateError);
    expect(repository.areLaazLinksLoaded, isFalse);
  });
}

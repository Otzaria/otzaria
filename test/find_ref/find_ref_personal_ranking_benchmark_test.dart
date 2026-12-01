// מדידת עלות הסידור האישי. רץ רק עם OTZARIA_BENCH=1:
// OTZARIA_BENCH=1 flutter test test/find_ref/find_ref_personal_ranking_benchmark_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

class _MockDataRepository extends Mock implements DataRepository {}

const _commentators = [
  'ריטבא',
  'רשבא',
  'רמבן',
  'מאירי',
  'תוספות רי"ד',
  'פני יהושע',
  'מהרש"א',
  'רש"י',
  'ר"ן',
  'נמוקי יוסף',
  'שיטה מקובצת',
  'חתם סופר',
  'רעק"א',
  'קרן אורה',
  'ערוך לנר',
  'מהר"ם שיף',
  'צל"ח',
  'שפת אמת',
  'בית הלוי',
  'אבני מילואים',
];
const _tractates = [
  'ברכות',
  'שבת',
  'עירובין',
  'פסחים',
  'יומא',
  'סוכה',
  'ביצה',
  'תענית',
  'מגילה',
  'חגיגה',
];

/// 200 ספרים נלמדים בשמות כמו בספרייה, בניקודים מפוזרים מתחת ומעל הסף.
FindRefPreferences _learned() {
  final books = <String, FindRefPreferenceEntry>{};
  final bases = <String, FindRefPreferenceEntry>{};
  var id = 1000;
  for (final c in _commentators) {
    for (final t in _tractates) {
      final score = 0.3 + (id % 37) * 0.4;
      books['o|$id'] = (score: score, title: '$c על $t');
      bases['o|$id'] = (score: score, title: '$c על $t');
      id++;
    }
  }
  return FindRefPreferences(books: books, bases: bases);
}

({double median, double p95}) _stats(List<int> micros) {
  micros.sort();
  return (
    median: micros[micros.length ~/ 2] / 1000,
    p95: micros[(micros.length * 0.95).floor()] / 1000,
  );
}

void main() {
  final enabled = Platform.environment['OTZARIA_BENCH'] != null;
  const iterations = 2000;

  // 100 שורות: 50 ספרים × 2 ערכי תוכן, שחלקם קרובים בשמם לספרים הנלמדים.
  final library = [
    for (var i = 0; i < 50; i++)
      (
        id: i + 1,
        title: i.isEven
            ? 'אוצר ${_commentators[i % 20]} ${_tractates[i % 10]} $i'
            : 'אוצר חלק $i',
      ),
  ];

  FindRefRepository repo() {
    final byId = {for (final b in library) b.id: b};
    final repo = FindRefRepository(
      dataRepository: _MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => [
        for (var i = 0; i < library.length; i++)
          ReferenceBookHit(
            bookId: library[i].id,
            title: library[i].title,
            normalizedTitle: normalizeForFindRefMatch(library[i].title),
            filePath: '',
            fileType: 'txt',
            matchRank: 0,
            orderIndex: i + 1.0,
          ),
      ],
      getTocEntriesForReference: (bookId, title, {queryTokens}) async => [
        for (var s = 0; s < 2; s++)
          {
            'reference': '${byId[bookId]!.title} פרק ${s == 0 ? 'ב' : 'ג'}',
            'segment': s,
            'level': 2,
            'dbLineId': 0,
          },
      ],
      getAltTocEntriesForReference: (bookId, title, {queryTokens}) async =>
          const [],
      getAllAltTocFlatEntries: () async => const [],
      getCategoryPathSync: (id) => null,
      getCategoryPath: (id) async => '',
      loadBookBaseTexts: () async => const [],
    );
    addTearDown(repo.dispose);
    return repo;
  }

  test('findRefs מקצה לקצה: 200 ספרים נלמדים מול כבוי (100 שורות)', () async {
    final r = repo();
    final preferences = _learned();
    final plain = <int>[];
    final personal = <int>[];
    for (var i = 0; i < 200; i++) {
      await r.findRefs('אוצר ב');
      await r.findRefs('אוצר ב', preferences: preferences);
    }
    for (var i = 0; i < iterations; i++) {
      final a = Stopwatch()..start();
      await r.findRefs('אוצר ב');
      plain.add(a.elapsedMicroseconds);
      final b = Stopwatch()..start();
      final rows = await r.findRefs('אוצר ב', preferences: preferences);
      personal.add(b.elapsedMicroseconds);
      expect(rows, isNotEmpty);
    }
    final p = _stats(plain), q = _stats(personal);
    // ignore: avoid_print
    print(
      'BENCH e2e off median=${p.median}ms p95=${p.p95}ms | '
      'on median=${q.median}ms p95=${q.p95}ms | '
      'delta median=${(q.median - p.median).toStringAsFixed(3)}ms',
    );
  }, skip: enabled ? false : 'OTZARIA_BENCH לא הוגדר');

  test('שלב הסידור לבדו: זיקה ישירה מול ישירה + לפי שם', () {
    final preferences = _learned();
    final query = FindRefRankQuery(
      normalizeForFindRefMatch('אוצר ב').split(' '),
    );
    final decorated = <FindRefRankKey<DbReferenceResult>>[
      for (var i = 0; i < 100; i++)
        FindRefRankKey<DbReferenceResult>(
          item: DbReferenceResult(
            title: library[i ~/ 2].title,
            reference: '${library[i ~/ 2].title} פרק ב',
            segment: i.isEven ? 0 : 1,
            bookId: library[i ~/ 2].id,
          ),
          normTitle: normalizeForFindRefMatch(library[i ~/ 2].title),
          fuzzyBookMatch: false,
          exactMatch: false,
          startsWithMatch: true,
          titleWordMatches: const [true],
          citationMatch: true,
          bookRank: (foundationalTier: null, eraOrder: 1),
          isOfficial: true,
          orderIndex: i ~/ 2 + 1.0,
          specificity: findRefSpecificityRank(
            isSourceLine: false,
            isAltToc: false,
            tocLevel: 2,
            isPartialTocMatch: false,
          ),
          reference: 'פרק ב',
          segment: i,
          bookId: library[i ~/ 2].id,
        ),
    ];
    const cutoff = 20;
    final kept = [for (var i = 0; i < cutoff; i++) i];

    List<int> rank({required bool proximity, required bool cold}) {
      final books = <String?>[];
      final affinities = <double>[];
      for (final key in decorated) {
        final r = key.item;
        final book = FindRefPreferences.bookKey(
          source: BookSource.official,
          bookId: r.bookId,
        );
        books.add(book);
        affinities.add(preferences.affinity(key: book, title: r.title));
      }
      if (proximity) {
        // אותו מסלול כמו FindRefRepository: מטמון לכל תמונת מצב, ולכל כותרת.
        final p = cold
            ? FindRefPreferences(
                books: preferences.books,
                bases: preferences.bases,
              )
            : preferences;
        final index = FindRefTitleProximity.of(p);
        final byTitle = <String, double>{};
        for (var i = 0; i < decorated.length && i < cutoff + 64; i++) {
          if (affinities[i] > 0) continue;
          affinities[i] = byTitle.putIfAbsent(
            decorated[i].normTitle,
            () => index.affinity(decorated[i].normTitle),
          );
        }
      }
      return personalizeFindRefOrder(
        decorated,
        kept,
        query,
        cutoff: cutoff,
        books: books,
        affinities: affinities,
      );
    }

    for (final (label, proximity, cold) in [
      ('before', false, false),
      ('after-warm', true, false),
      ('after-cold', true, true),
    ]) {
      for (var i = 0; i < 500; i++) {
        rank(proximity: proximity, cold: cold);
      }
      final times = <int>[];
      for (var i = 0; i < iterations * 5; i++) {
        final sw = Stopwatch()..start();
        rank(proximity: proximity, cold: cold);
        times.add(sw.elapsedMicroseconds);
      }
      final s = _stats(times);
      // ignore: avoid_print
      print('BENCH rank $label median=${s.median}ms p95=${s.p95}ms');
    }
  }, skip: enabled ? false : 'OTZARIA_BENCH לא הוגדר');
}
